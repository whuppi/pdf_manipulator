// Runs every code sample of README.md and asserts what the page says it does.
// The samples themselves are in the files beside this one, each region a copy
// of one fence. The BlobSource sample is only analyzed: it needs a browser.

// io-exempt: the samples open files by relative name and read over HTTP.
@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:pdf_manipulator/io.dart';
import 'package:pdf_manipulator/pdf_manipulator.dart';
import 'package:test/test.dart';

import '../fixtures/handwritten_docx.dart';
import '../fixtures/subset_fallback_font.dart';
import '../harness/extract_text.dart';
import '../harness/timeouts.dart';
import 'fixtures.dart';
import 'readme.dart';
import 'readme_data_sink.dart' as page_sink;
import 'readme_data_source.dart' as page_source;
import 'readme_merge_bytes.dart';
import 'readme_merge_files.dart';
import 'readme_url_source.dart';

/// Runs [body] with every relative `File` inside [dir], as the samples that
/// name `report.pdf` or `merged.pdf` expect their own folder.
Future<T> _inFolder<T>(Directory dir, Future<T> Function() body) =>
    IOOverrides.runZoned(
      body,
      createFile: (path) => Zone.root.run(
        () => File(path.startsWith('/') ? path : '${dir.path}/$path'),
      ),
    );

/// Runs [body] and returns what it printed.
Future<List<String>> _printed(Future<void> Function() body) async {
  final lines = <String>[];
  await runZoned(
    body,
    zoneSpecification: ZoneSpecification(
      print: (_, _, _, line) => lines.add(line),
    ),
  );
  return lines;
}

Directory _temp() {
  final dir = Directory.systemTemp.createTempSync('doc_samples_');
  addTearDown(() => dir.deleteSync(recursive: true));
  return dir;
}

PdfInput _input(Uint8List bytes, {String? password}) =>
    PdfInput(MemorySource(bytes), password: password);

/// A document of [pages] pages, each reading `Page n`.
Uint8List _pages(int pages) => textPdf([
  for (var n = 1; n <= pages; n++) [(700, 'Page $n')],
]);

int _occurrences(Uint8List bytes, String marker) =>
    String.fromCharCodes(bytes).split(marker).length - 1;

/// A source whose every read waits for [gate]; [entered] completes when the
/// first read arrives.
class _GatedSource implements DataSource {
  _GatedSource(this.bytes, this.gate);

  final Uint8List bytes;
  final Future<void> gate;
  final entered = Completer<void>();

  @override
  int get length => bytes.length;

  @override
  Future<Uint8List> readAt(int offset, int count) async {
    if (!entered.isCompleted) entered.complete();
    await gate;
    return MemorySource(bytes).readAt(offset, count);
  }

  @override
  void close() {}
}

/// The page's two interfaces and the library's, on one class: it compiles only
/// while their signatures agree.
class _Source implements page_source.DataSource, DataSource {
  _Source(this.bytes);

  final Uint8List bytes;

  @override
  int get length => bytes.length;

  @override
  FutureOr<Uint8List> readAt(int offset, int count) =>
      MemorySource(bytes).readAt(offset, count);

  @override
  FutureOr<void> close() {}
}

class _Sink implements page_sink.DataSink, DataSink {
  final chunks = BytesBuilder();

  @override
  FutureOr<void> write(Uint8List chunk) {
    chunks.add(chunk);
  }

  @override
  FutureOr<void> abort(Object reason) {
    chunks.clear();
  }

  @override
  FutureOr<void> close() {}
}

class _Bundle implements AssetBytes {
  final asked = <String>[];

  @override
  Future<ByteData> load(String key) async {
    asked.add(key);
    return ByteData.sublistView(subsetCjkFallbackFont);
  }
}

void main() {
  late Pdf pdf;

  setUpAll(() => pdf = Pdf());
  tearDownAll(() => pdf.dispose());

  Future<int> pageCount(Uint8List bytes) async =>
      (await pdf.info(_input(bytes))).pageCount;

  test('merge two PDFs from memory', () async {
    final merged = await mergeBytes(_pages(1), _pages(2));
    expect(await pageCount(merged), 3);
  }, timeout: t(10));

  test('merge two files', () async {
    final dir = _temp();
    File('${dir.path}/passport.pdf').writeAsBytesSync(_pages(1));
    File('${dir.path}/utility-bill.pdf').writeAsBytesSync(_pages(2));
    await _inFolder(dir, mergeFiles);
    expect(
      await pageCount(
        File('${dir.path}/application-pack.pdf').readAsBytesSync(),
      ),
      3,
    );
  }, timeout: t(10));

  test('one read and one edit', () async {
    final dir = _temp();
    File('${dir.path}/bank-statement.pdf').writeAsBytesSync(_pages(1));
    final printed = await _printed(() => _inFolder(dir, () => oneShots(pdf)));
    expect(printed.single, contains('Page 1'));
    final draft = File('${dir.path}/statement-copy.pdf').readAsBytesSync();
    final annotations = await pdf.readOnce(_input(draft)).annotations(0);
    expect(annotations, hasLength(1));
  }, timeout: t(10));

  test('keep one page of a long document', () async {
    final output = MemorySink();
    await keepOnePage(pdf, _input(_pages(5)), output);
    final kept = await pdf.readOnce(_input(output.takeBytes())).text();
    expect(kept, contains('Page 4'), reason: 'page 3, counted from 0');
    expect(RegExp('Page ').allMatches(kept), hasLength(1));
  }, timeout: t(10));

  test('await a task', () async {
    final output = MemorySink();
    final printed = await _printed(
      () => awaitTask(pdf, _input(_pages(1)), _input(_pages(2)), output),
    );
    expect(int.parse(printed.single), greaterThan(0));
    expect(output.takeBytes(), isEmpty, reason: 'the sample takes the bytes');
  }, timeout: t(10));

  test('a disposed Pdf ends the awaited task as cancelled', () async {
    final own = Pdf();
    final gate = Completer<void>();
    addTearDown(gate.complete);
    final slow = _GatedSource(_pages(1), gate.future);
    final run = awaitTask(own, PdfInput(slow), _input(_pages(1)), MemorySink());
    await slow.entered.future;
    await own.dispose();
    await expectLater(run, completes);
  }, timeout: t(10));

  test('cancel a task', () async {
    final gate = Completer<void>();
    addTearDown(gate.complete);
    final slow = _GatedSource(_pages(1), gate.future);
    final task = pdf.merge([PdfInput(slow)], MemorySink());
    final ended = expectLater(task, throwsA(isA<PdfCancelled>()));
    await slow.entered.future;
    cancelTask(task);
    await ended;
  }, timeout: t(10));

  test('eight operations run at once with concurrency 8', () async {
    final own = withConcurrency();
    addTearDown(own.dispose);
    final gate = Completer<void>();
    final sources = [
      for (var i = 0; i < 8; i++) _GatedSource(_pages(1), gate.future),
    ];
    final opened = [for (final s in sources) own.open(PdfInput(s))];
    await Future.wait([for (final s in sources) s.entered.future]);
    gate.complete();
    for (final doc in await Future.wait(opened)) {
      await doc.dispose();
    }
  }, timeout: t(20));

  test('the DataSource the page shows is the library\'s', () async {
    final doc = await pdf.open(PdfInput(_Source(_pages(2))));
    addTearDown(doc.dispose);
    expect(doc.pageCount, 2);
    await doc.dispose();
  }, timeout: t(10));

  test('the DataSink the page shows is the library\'s', () async {
    final sink = _Sink();
    await pdf.merge([_input(_pages(1)), _input(_pages(1))], sink);
    expect(await pageCount(sink.chunks.takeBytes()), 2);
  }, timeout: t(10));

  test('a source over HTTP reads byte ranges', () async {
    // Larger than the largest 1 MiB read, so a wrong range end shows.
    final bytes = textPdf([
      for (var n = 0; n < 3; n++)
        [for (var line = 0; line < 12000; line++) (700, 'Line $line')],
    ]);
    expect(bytes.length, greaterThan(1024 * 1024));
    var ranged = 0;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      final range = RegExp(
        r'bytes=(\d+)-(\d+)',
      ).firstMatch(request.headers.value('range') ?? '');
      if (range != null) ranged++;
      final start = int.parse(range![1]!);
      final end = int.parse(range[2]!) + 1;
      request.response.statusCode = HttpStatus.partialContent;
      request.response.add(
        bytes.sublist(start, end > bytes.length ? bytes.length : end),
      );
      await request.response.close();
    });
    final doc = await openFromUrl(
      pdf,
      Uri.parse('http://${server.address.host}:${server.port}/a.pdf'),
      bytes.length,
    );
    addTearDown(doc.dispose);
    expect(doc.pageCount, 3);
    expect(ranged, greaterThan(0));
    await doc.dispose();
  }, timeout: t(10));

  test('one call, a function and a handle', () async {
    final output = MemorySink();
    final (text, cover) = await threeStyles(pdf, _input(_pages(2)), output);
    expect(text, contains('Page 1'));
    expect(cover.bytes.sublist(1, 4), 'PNG'.codeUnits);
    // The one-call edit and the function each write a document into the sink.
    expect(_occurrences(output.takeBytes(), '%PDF-'), 2);
  }, timeout: t(10));

  test('read a document', () async {
    final dir = _temp();
    final input = textPdf([
      [(700, 'rent paid in March')],
      [(700, 'no rent due in April')],
    ]);
    late PdfSearchResults hits;
    final lines = await _printed(
      () => _inFolder(dir, () async {
        hits = await readDocument(pdf, _input(input));
      }),
    );
    expect(lines, contains('2 pages · encrypted: false'));
    expect(lines, contains(contains('no rent due in April')));
    expect(hits.hits.map((h) => h.page), [0, 1]);
    for (final page in [0, 1]) {
      final png = File('${dir.path}/page-$page.png').readAsBytesSync();
      expect(png.sublist(1, 4), 'PNG'.codeUnits);
    }
    final fields = await _printed(
      () => _inFolder(_temp(), () => readDocument(pdf, _input(sampleFormPdf))),
    );
    expect(fields, contains(startsWith('name: textField = ')));
  }, timeout: t(20));

  test('edit a document', () async {
    final output = MemorySink();
    final lines = await _printed(
      () => editDocument(
        pdf,
        _input(_pages(6)),
        output,
        MemorySource(_pages(1)),
      ),
    );
    final info = await pdf.info(_input(output.takeBytes()));
    expect(info.pageCount, 6);
    expect(info.metadata.title, 'Rental application');
    expect(lines, contains(matches(r'^\d+ images, \d+ → \d+ bytes$')));
  }, timeout: t(10));

  test('fill form fields', () async {
    final output = MemorySink();
    await pdf.rewrite(_input(sampleFormPdf), output, formValues);
    final fields = await pdf.readOnce(_input(output.takeBytes())).formFields();
    final values = {for (final f in fields) f.name: f.value};
    expect(values['name'], const PdfFormFieldValue.none());
    expect(values['agree'], const PdfFormFieldValue.checked(true));
    expect(values['country'], const PdfFormFieldValue.choice('DE'));
    expect(values['tags'], const PdfFormFieldValue.choices(['a', 'c']));
  }, timeout: t(10));

  test('redact', () async {
    final input = textPdf([
      [(700, 'first secret'), (650, 'second secret'), (500, 'kept')],
    ]);
    final output = MemorySink();
    final lines = await _printed(
      () => pdf.rewrite(_input(input), output, redaction),
    );
    final text = await pdf.readOnce(_input(output.takeBytes())).text();
    expect(text, isNot(contains('secret')));
    expect(text, contains('kept'));
    expect(lines.first, '1', reason: 'one mark pending before applying');
    expect(
      lines.last,
      matches(r'^[1-9]\d* glyphs and 0 images removed$'),
    );
  }, timeout: t(10));

  test('build from scratch', () async {
    final output = MemorySink();
    await build(pdf, output);
    final doc = await pdf.open(_input(output.takeBytes()));
    addTearDown(doc.dispose);
    expect(doc.metadata.title, 'Receipts for the deposit');
    final text = await extractTextToString(doc);
    for (final word in [
      'Receipts',
      'Paid in March',
      'Item',
      'Amount',
      'Deposit',
      '1200',
    ]) {
      expect(text, contains(word));
    }
    expect((await doc.formFields()).map((f) => f.name), ['notes']);
    expect(
      (await doc.annotations(0)).map((a) => a.subtype),
      contains(PdfAnnotationSubtype.link),
    );
    await doc.dispose();
  }, timeout: t(10));

  test('whole-file jobs', () async {
    final dir = _temp();
    final encrypted = MemorySink();
    await pdf.resave(
      _input(_pages(1)),
      encrypted,
      save: const PdfSave.full(
        encryption: PdfEncryption.password(ownerPassword: 'secret'),
      ),
    );
    final output = MemorySink();
    final (parts, info) = await _inFolder(
      dir,
      () => wholeFiles(
        pdf,
        _input(_pages(6)),
        output,
        MemorySource(encrypted.takeBytes()),
        MemorySource(sampleCertificate),
        MemorySource(buildParagraphDocx('From Word')),
      ),
    );
    expect(parts.map((p) => (p.start, p.end)), [(0, 5), (5, 6)]);
    expect(File('${dir.path}/part-0.pdf').existsSync(), isTrue);
    expect(File('${dir.path}/part-1.pdf').existsSync(), isTrue);
    expect(info.pageCount, 6);
    final written = output.takeBytes();
    // compress twice, resave twice, sign and convertFromOffice write a PDF
    // each, convertToOffice a zip.
    expect(_occurrences(written, '%PDF-'), greaterThanOrEqualTo(6));
    expect(_occurrences(written, 'PK\u0003\u0004'), greaterThan(0));
  }, timeout: t(20));

  test('a fallback font from the app\'s assets draws CJK', () async {
    final bundle = _Bundle();
    final own = await fallbackFonts(bundle);
    addTearDown(own.dispose);
    expect(bundle.asked, ['assets/fonts/NotoSansSC-Regular.ttf']);
    final output = MemorySink();
    await own.buildTo(output, (b) async {
      final page = await b.addPage();
      await page.paragraph('東京都');
    });
    final text = await pdf.readOnce(_input(output.takeBytes())).text();
    expect(text, contains('東京都'));
  }, timeout: t(10));

  test('each error reaches its own catch', () async {
    final sink = MemorySink();
    await pdf.resave(
      _input(_pages(1)),
      sink,
      save: const PdfSave.full(
        encryption: PdfEncryption.password(
          ownerPassword: 'owner',
          userPassword: 'user',
        ),
      ),
    );
    final locked = sink.takeBytes();
    for (final input in [_input(locked), _input(locked, password: 'no')]) {
      expect(await _printed(() => errors(pdf, input)), isEmpty);
    }
    final broken = Uint8List.fromList('not a PDF'.codeUnits);
    final corrupted = await _printed(() => errors(pdf, _input(broken)));
    expect(corrupted, [startsWith('Not a valid PDF: ')]);
  }, timeout: t(10));

  // The page's catch-all names I/O failures among what it catches.
  test('a file that cannot be read reaches the catch-all', () async {
    final missing = PdfFile(File('${_temp().path}/absent.pdf'));
    final printed = await _printed(() => errors(pdf, missing));
    expect(printed, hasLength(1));
  }, timeout: t(10));

  test('a web I/O mode is ignored on native', () async {
    final (own, mode) = await webMode();
    addTearDown(own.dispose);
    expect(mode, PdfIoMode.native);
  }, timeout: t(10));
}
