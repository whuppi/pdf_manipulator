// Measurement, not a test of behaviour: times open + extract and merge of one
// large generated PDF in the web I/O modes (OPFS includes its pre-copy of
// every input). Skipped unless a size is given:
//
//   dart test test/ops/runners/web_io_measure_test.dart -p chrome \
//       --dart2js-args=-DMEASURE_MB=300 \
//       --dart2js-args=-DMEASURE_MODES=asyncify+opfs \
//       --dart2js-args=-DMEASURE_SOURCE=blob
//
// MEASURE_MODES lists jspi, atomics, opfs, asyncify joined by `+` (default all
// four; `dart test` splits --dart2js-args at a comma, so only `+` gets
// through); each runs twice, alternating. A mode the platform cannot run is
// skipped. MEASURE_SOURCE is `memory` (default: an in-memory source), `blob`
// (a browser Blob built from the same bytes, read on the main thread with
// Blob.slice) or `blobsource` (the same Blob as a BlobSource, which the worker
// reads in place).
//
// -DMEASURE_COPY=true times the main-thread copy of a MemorySource into the
// buffer a job transfers, at 1, 4 and 16 MiB.
//
// -DMEASURE_SAVES=true saves a small document 1,000 times in OPFS mode, whose
// output the page reads back from the worker, and counts the message buffers
// still reachable after a collection. What it counts is the workers' message
// buffers, not the page's heap. It needs `-p chrome-gc`.
//
// A Blob of 250 MB or more built from one part fails to read with
// FileReaderSync in Chrome, so a large Blob here is built from 8 MiB parts.
//
// Each line is `MEASURE mode source bytes open+extract merge reads ...`. The
// PDF is built once in memory, as uncompressed text pages, so extraction does
// real work on every page.

@TestOn('browser')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:pdf_manipulator/pdf_manipulator.dart';
import 'package:pdf_manipulator/web.dart';
import 'package:test/test.dart';
import 'package:web/web.dart' as web;

import '../../fixtures/handwritten.dart';
import '../../harness/test_source_sink.dart';
import '../../harness/timeouts.dart';

const _megabytes = int.fromEnvironment('MEASURE_MB');
const _modeList = String.fromEnvironment(
  'MEASURE_MODES',
  defaultValue: 'jspi,atomics,opfs,asyncify',
);
const _sourceKind = String.fromEnvironment(
  'MEASURE_SOURCE',
  defaultValue: 'memory',
);
const _measureSaves = bool.fromEnvironment('MEASURE_SAVES');
const _measureCopy = bool.fromEnvironment('MEASURE_COPY');
const _extractPages = 50;

/// A [DataSource] over a browser `Blob`: each read is `Blob.slice` then
/// `arrayBuffer`, on the main thread, as a Blob source read before BlobSource.
class _BlobSource implements DataSource {
  _BlobSource(this._blob, {required this.onRead});

  final web.Blob _blob;
  final void Function() onRead;

  @override
  int get length => _blob.size;

  @override
  Future<Uint8List> readAt(int offset, int count) async {
    onRead();
    if (offset >= length) return Uint8List(0);
    final end = (offset + count).clamp(0, length);
    final buffer = await _blob.slice(offset, end).arrayBuffer().toDart;
    return buffer.toDart.asUint8List();
  }

  @override
  void close() {}
}

/// A text PDF of about [megabytes] MB: pages of 48 KiB of content each.
Uint8List _bigPdf(int megabytes) {
  const pageBytes = 48 * 1024;
  final pages = megabytes * 1024 * 1024 ~/ pageBytes;
  final out = BytesBuilder(copy: false);
  final offsets = <int>[];
  var length = 0;
  void add(List<int> bytes) {
    out.add(bytes);
    length += bytes.length;
  }

  void object(int number, String body) {
    offsets.add(length);
    add(ascii.encode('$number 0 obj\n$body\nendobj\n'));
  }

  add(ascii.encode('%PDF-1.7\n'));
  object(1, '<< /Type /Catalog /Pages 2 0 R >>');
  final kids = [for (var i = 0; i < pages; i++) '${4 + 2 * i} 0 R'].join(' ');
  object(2, '<< /Type /Pages /Kids [$kids] /Count $pages >>');
  object(3, '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>');
  final line = ascii.encode(
    'BT /F1 10 Tf 40 700 Td (The quick brown fox jumps over the lazy dog) Tj ET\n',
  );
  final stream = BytesBuilder(copy: false);
  for (var n = 0; n < pageBytes ~/ line.length; n++) {
    stream.add(line);
  }
  final content = stream.takeBytes();
  for (var i = 0; i < pages; i++) {
    final page = 4 + 2 * i;
    object(
      page,
      '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] '
      '/Resources << /Font << /F1 3 0 R >> >> /Contents ${page + 1} 0 R >>',
    );
    offsets.add(length);
    add(
      ascii.encode(
        '${page + 1} 0 obj\n<< /Length ${content.length} >>\nstream\n',
      ),
    );
    add(content);
    add(ascii.encode('\nendstream\nendobj\n'));
  }
  final xref = length;
  final count = offsets.length + 1;
  final table = StringBuffer('xref\n0 $count\n0000000000 65535 f \n');
  for (final o in offsets) {
    table.write('${o.toString().padLeft(10, '0')} 00000 n \n');
  }
  add(ascii.encode(table.toString()));
  add(
    ascii.encode(
      'trailer\n<< /Size $count /Root 1 0 R >>\nstartxref\n$xref\n%%EOF\n',
    ),
  );
  return out.takeBytes();
}

class _CountingSink implements DataSink {
  int bytes = 0;

  @override
  FutureOr<void> write(Uint8List chunk) => bytes += chunk.length;

  @override
  FutureOr<void> close() {}

  @override
  FutureOr<void> abort(Object reason) {}
}

@JS('gc')
external void _collectGarbage();

@JS('eval')
external JSAny? _evaluate(String script);

/// Wraps the page's `Worker` so every buffer a worker's message carries is
/// held weakly: the page copies what it is sent, so only the message's own
/// buffer shows whether something still holds the message.
const _watchWorkerBuffers = """
  self.watchedBuffers = [];
  self.Worker = class extends self.Worker {
    constructor(...args) {
      super(...args);
      this.addEventListener('message', (event) => {
        const data = event.data && event.data.data;
        if (!data) return;
        const buffer = ArrayBuffer.isView(data) ? data.buffer : data;
        self.watchedBuffers.push(new WeakRef(buffer));
      });
    }
  };
""";

void main() {
  late Uint8List big;
  late web.Blob blob;
  late String workerUrl;

  setUpAll(() async {
    if (_megabytes == 0) return;
    final channel = spawnHybridUri(
      '/test/harness/asset_server.dart',
      stayAlive: true,
    );
    final port = (await channel.stream.first as double).toInt();
    workerUrl = 'http://localhost:$port/web_assets/executor_worker.js';
    big = _bigPdf(_megabytes);
    const part = 8 * 1024 * 1024;
    blob = web.Blob(
      [
        for (var at = 0; at < big.length; at += part)
          big.sublist(at, at + part > big.length ? big.length : at + part).toJS,
      ].toJS,
    );
  });

  final modes = [
    for (final name in _modeList.split(RegExp('[,+]')))
      PdfIoMode.values.singleWhere((m) => m.name == name.trim()),
  ];
  assert(const {'memory', 'blob', 'blobsource'}.contains(_sourceKind));

  // Each mode twice, alternating, so a warm-up shows as the first pair.
  for (final mode in [...modes, ...modes]) {
    test(
      '${mode.name} (source=$_sourceKind): open + extract, then merge, of a '
      '$_megabytes MB PDF',
      () async {
        var reads = 0;
        DataSource source() => switch (_sourceKind) {
          'blob' => _BlobSource(blob, onRead: () => reads++),
          'blobsource' => BlobSource(blob),
          _ => TestSource(big, onRead: (_, _) => reads++),
        };

        final pdf = Pdf(
          config: PdfConfig(webWorkerUrl: workerUrl, webIoMode: mode),
        );
        try {
          final clock = Stopwatch()..start();
          final PdfDocumentHandle doc;
          try {
            doc = await pdf.open(PdfInput(source()));
          } on PdfUnsupported catch (e) {
            markTestSkipped('${mode.name}: ${e.message}');
            return;
          }
          final extracted = _CountingSink();
          await doc.extractText(
            extracted,
            pages: PdfPages.range(0, _extractPages),
          );
          final openExtract = clock.elapsedMilliseconds;
          final openReads = reads;
          await doc.dispose();

          reads = 0;
          clock
            ..reset()
            ..start();
          final merged = _CountingSink();
          await pdf.merge([PdfInput(source()), PdfInput(source())], merged);
          final merge = clock.elapsedMilliseconds;
          print(
            'MEASURE mode=${mode.name} source=$_sourceKind bytes=${big.length} '
            'open+extract=${openExtract}ms reads=$openReads '
            'merge=${merge}ms reads=$reads '
            'extracted=${extracted.bytes} merged=${merged.bytes}',
          );
        } finally {
          await pdf.dispose();
        }
      },
      timeout: t(3600),
      skip: _megabytes == 0 ? 'pass --dart2js-args=-DMEASURE_MB=<size>' : false,
    );
  }

  test(
    'opfs: 1,000 saves leave no output in page memory',
    () async {
      final channel = spawnHybridUri(
        '/test/harness/asset_server.dart',
        stayAlive: true,
      );
      final port = (await channel.stream.first as double).toInt();
      _evaluate(_watchWorkerBuffers);
      final pdf = Pdf(
        config: PdfConfig(
          webWorkerUrl: 'http://localhost:$port/web_assets/executor_worker.js',
          webIoMode: PdfIoMode.opfs,
        ),
      );
      addTearDown(pdf.dispose);
      final editor = await pdf.edit(PdfInput(TestSource(standard14TextPdf)));
      final sink = TestSink();
      for (var save = 0; save < 1000; save++) {
        await editor.save(sink);
      }
      // A weak reference is cleared between turns of the event loop.
      for (var turn = 0; turn < 3; turn++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        _collectGarbage();
      }
      final seen = (_evaluate('self.watchedBuffers.length')! as JSNumber);
      final kept =
          (_evaluate('self.watchedBuffers.filter((b) => b.deref()).length')!
              as JSNumber);
      final keptBytes =
          (_evaluate(
                'self.watchedBuffers.reduce('
                '(sum, b) => sum + (b.deref()?.byteLength ?? 0), 0)',
              )!
              as JSNumber);
      print(
        'MEASURE saves=1000 buffers=${seen.toDartInt} kept=${kept.toDartInt} '
        'keptBytes=${keptBytes.toDartInt}',
      );
      expect(seen.toDartInt, greaterThanOrEqualTo(1000));
      expect(kept.toDartInt, lessThan(20));
    },
    timeout: t(600),
    skip: _measureSaves ? false : 'pass --dart2js-args=-DMEASURE_SAVES=true',
  );

  // The lane's whole read of a MemorySource (_readWhole): 64 KB bites into
  // one fresh buffer. The transfer that follows moves no bytes.
  for (final mib in [1, 4, 16]) {
    test(
      'copy of a MemorySource of $mib MiB',
      () {
        final source = MemorySource(Uint8List(mib * 1024 * 1024));
        const bite = 65536;
        double once() {
          final clock = Stopwatch()..start();
          final whole = Uint8List(source.length);
          for (var at = 0; at < source.length; at += bite) {
            whole.setRange(at, at + bite, source.readAt(at, bite));
          }
          return clock.elapsedMicroseconds / 1000;
        }

        once();
        final runs = [for (var i = 0; i < 20; i++) once()]..sort();
        final median = runs[runs.length ~/ 2];
        print(
          'MEASURE copy mib=$mib median=${median.toStringAsFixed(2)}ms '
          'per-mib=${(median / mib).toStringAsFixed(2)}ms',
        );
      },
      timeout: t(30),
      skip: _measureCopy ? false : 'pass --dart2js-args=-DMEASURE_COPY=true',
    );
  }
}
