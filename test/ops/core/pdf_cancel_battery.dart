// CHARTER — this battery alone proves: a cancel reaches a running op
// and a streamed render stops within a page of it. Each CPU loop's
// stop-within-one-item contract is proven in Rust (CancelCheck::each);
// here the transport carries the cancel end to end.

import 'dart:async';
import 'dart:typed_data';

import 'package:pdf_manipulator/pdf_manipulator.dart';
import 'package:pdf_manipulator/src/bridge/shared_bridge.dart'
    show onEngineFrame;
import 'package:test/test.dart';

import '../../harness/cancel_pages.dart';
import '../../harness/test_source_sink.dart';
import '../../harness/timeouts.dart';

const _pageCount = 200;

/// Frames the engine may write after the consumer cancelled: the frames of
/// one page (header, data, end) already in flight when the cancel lands.
const _framesAfterCancelBound = 3;

/// A sink that counts its closes and the bytes it was given.
class _ClosesCounted implements DataSink {
  int closes = 0;
  int aborts = 0;
  int bytes = 0;

  @override
  void abort(Object reason) {
    aborts++;
    bytes = 0;
  }

  @override
  void close() => closes++;

  @override
  FutureOr<void> write(Uint8List chunk) {
    bytes += chunk.length;
  }
}

/// A sink that cancels its job at the first chunk it is given.
class _CancelsOnWrite implements DataSink {
  _CancelsOnWrite(this.cancel);

  final void Function() cancel;
  int aborts = 0;

  @override
  void abort(Object reason) => aborts++;

  @override
  void close() {}

  @override
  FutureOr<void> write(Uint8List chunk) {
    cancel();
  }
}

Future<Uint8List> _buildPages(Pdf pdf) =>
    buildBulkyTextPages(pdf, count: _pageCount, label: 'cancel battery');

/// [skipExtract] is a reason when the runner's engine makes no source read
/// after open to mark that an op started (OPFS pre-copies its sources).
/// [skipEngineFrames] is a reason when the engine's frames reach the consumer
/// only after the op ended, so no count of them can show a cancel stopping the
/// engine (OPFS spools the output and delivers it once the engine returned).
void registerCancelTests(
  Pdf Function() createPdf, {
  String? skipExtract,
  String? skipEngineFrames,
}) {
  group('cancel mid-loop', () {
    Uint8List? built;

    Future<Uint8List> pages200(Pdf pdf) async =>
        built ??= await _buildPages(pdf);

    test(
      'extract of all pages cancelled mid-op ends PdfCancelled',
      () async {
        final pdf = createPdf();
        final bytes = await pages200(pdf);

        var reads = 0;
        var opened = -1;
        late final PdfTask<void> task;
        final doc = await pdf.open(
          PdfInput(
            TestSource(
              bytes,
              onRead: (_, _) {
                // The engine waits on this read's answer, and cancel() sets
                // the job's flag before it returns: the op's next poll sees it.
                if (++reads > opened && opened >= 0) task.cancel();
              },
            ),
          ),
        );
        addTearDown(doc.dispose);
        expect(doc.pageCount, _pageCount);

        opened = reads;
        task = doc.extractText(MemorySink(), pages: const PdfPages.all());
        await task.then<void>((_) {}, onError: (_) {});
        expect(
          reads,
          greaterThan(opened),
          reason:
              'extractText made no source read after the open: the '
              "fixture no longer exceeds the engine's read cache",
        );
        await expectLater(task, throwsA(isA<PdfCancelled>()));
      },
      timeout: t(5),
      skip: skipExtract,
    );

    test(
      'a cancel made while the output is written ends the task PdfCancelled '
      'and aborts the sink once',
      () async {
        final pdf = createPdf();
        final bytes = await pages200(pdf);
        final doc = await pdf.open(PdfInput(src(bytes)));
        addTearDown(doc.dispose);

        late final PdfTask<void> task;
        final sink = _CancelsOnWrite(() => task.cancel());
        task = doc.extractText(sink, pages: const PdfPages.all());
        await expectLater(task, throwsA(isA<PdfCancelled>()));
        expect(sink.aborts, 1);
      },
      timeout: t(5),
      skip: skipEngineFrames,
    );

    test('render cancelled on the first frame stops the engine', () async {
      final pdf = createPdf();
      // Pages of ordinary size: a render of the bulky pages is far past the
      // test's bound, and a render needs no source read after the open.
      final bytes = await buildTextPages(
        pdf,
        count: _pageCount,
        label: 'cancel battery',
      );
      final doc = await pdf.open(PdfInput(src(bytes)));
      addTearDown(doc.dispose);

      var written = 0;
      onEngineFrame = () => written++;
      addTearDown(() => onEngineFrame = null);

      var opened = 0;
      var writtenAtCancel = -1;
      final sinks = <_ClosesCounted>[];
      late final PdfTask<List<PdfRenderedPage>> task;
      task = doc.render(
        (page) {
          opened++;
          if (opened == 1) {
            writtenAtCancel = written;
            task.cancel();
          }
          final sink = _ClosesCounted();
          sinks.add(sink);
          return sink;
        },
        pages: const PdfPages.all(),
        size: const PdfRenderSize.fit(maxWidth: 120, maxHeight: 120),
      );
      await expectLater(task, throwsA(isA<PdfCancelled>()));

      // The lane runs one job at a time: once this read returns, the
      // render job is over.
      await doc.extractText(MemorySink(), pages: const PdfPages.single(0));

      expect(opened, lessThanOrEqualTo(2));
      if (skipEngineFrames == null) {
        expect(
          written - writtenAtCancel,
          lessThanOrEqualTo(_framesAfterCancelBound),
          reason:
              'frames the engine wrote after the cancel: '
              '${written - writtenAtCancel} of $_pageCount pages',
        );
      }
      expect(
        sinks.map((s) => s.closes),
        everyElement(1),
        reason: 'the sink of the page in flight is closed, once',
      );
      expect(
        sinks.first.bytes,
        0,
        reason: 'a cancel stops the writes: the first page got no data',
      );
    }, timeout: t(5));
  });
}
