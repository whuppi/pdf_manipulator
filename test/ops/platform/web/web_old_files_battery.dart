// CHARTER — this battery alone proves what a call does on web files of an
// older version, whose worker says nothing about passing a call's sources
// apart from those its handle holds: a call whose source such files would swap
// for another is refused and changes nothing, and every other call works. What
// the calls write is the other batteries' claim.
//
// The files are the current ones under `silent_assets/`, where the test server
// leaves the worker's mark out. A refusal is decided before the worker sees
// the job, so the older engine itself is not needed.

import 'dart:convert';
import 'dart:typed_data';

import 'package:pdf_manipulator/pdf_manipulator.dart';
import 'package:test/test.dart';

import '../../../fixtures/handwritten.dart';
import '../../../fixtures/handwritten_docx.dart';
import '../../../harness/test_source_sink.dart';
import '../../../harness/timeouts.dart';

final _refusal = throwsA(
  isA<PdfUnsupported>().having(
    (e) => e.message,
    'message',
    contains('pdf_manipulator:setup --force web'),
  ),
);

void registerOldWebFilesTests({
  required String Function() serverUrl,
  required PdfIoMode mode,
}) {
  group('web files of an older version', () {
    late Pdf pdf;

    setUp(() {
      pdf = Pdf(
        config: PdfConfig(
          webWorkerUrl: '${serverUrl()}/silent_assets/executor_worker.js',
          webIoMode: mode,
        ),
      );
    });
    tearDown(() => pdf.dispose());

    DataSource file(String text) => src(utf8.encode(text));

    DataSource document(String letters) =>
        src(distinctPagesPdf(letters: letters));

    Future<Uint8List> saved(PdfEditor editor) async {
      final sink = TestSink();
      await (editor as PdfEditorHandle).save(sink);
      return sink.takeBytes();
    }

    Future<int> pageCount(Uint8List bytes) async {
      final doc = await pdf.open(PdfInput(src(bytes)));
      final count = doc.pageCount;
      await doc.dispose();
      return count;
    }

    test('a second attachment is refused and the first is kept', () async {
      final editor = await pdf.edit(PdfInput(src(minimalPdf)));
      await editor.addAttachment('first.txt', file('the first'));
      await expectLater(
        editor.addAttachment('second.txt', file('the second')),
        _refusal,
      );
      final doc = await pdf.open(PdfInput(src(await saved(editor))));
      expect([for (final a in await doc.attachments()) a.name], ['first.txt']);
      final out = TestSink();
      await doc.extractAttachment('first.txt', out);
      expect(utf8.decode(out.takeBytes()), 'the first');
      await doc.dispose();
      await editor.dispose();
    }, timeout: t(2));

    test(
      'a second image stamp and a second appended file are refused',
      () async {
        final editor = await pdf.edit(PdfInput(src(minimalPdf)));
        const bounds = PdfRect(x: 10, y: 10, width: 40, height: 40);
        await editor.addImageStamp(src(minimalPng), bounds: bounds);
        await expectLater(
          editor.addImageStamp(src(minimalPng), bounds: bounds),
          _refusal,
        );
        await expectLater(
          editor.appendPages(PdfInput(document('AB'))),
          _refusal,
        );
        expect(await pageCount(await saved(editor)), 1);
        await editor.dispose();
      },
      timeout: t(2),
    );

    test('a first appended file works', () async {
      final editor = await pdf.edit(PdfInput(src(minimalPdf)));
      await editor.appendPages(PdfInput(document('AB')));
      expect(await pageCount(await saved(editor)), 3);
      await editor.dispose();
    }, timeout: t(2));

    test('a second image of a builder is refused', () async {
      final builder = await pdf.build();
      await builder.addImagePage(src(minimalPng));
      await expectLater(builder.addImagePage(src(minimalPng)), _refusal);
      final page = await builder.addPage();
      await expectLater(
        page.image(
          src(minimalPng),
          const PdfRect(x: 10, y: 10, width: 40, height: 40),
        ),
        _refusal,
      );
      final sink = TestSink();
      await builder.save(sink);
      await builder.dispose();
      expect(await pageCount(sink.takeBytes()), 2);
    }, timeout: t(2));

    test('a merge of two files works', () async {
      final sink = TestSink();
      await pdf.merge([
        PdfInput(document('AB')),
        PdfInput(document('CD')),
      ], sink);
      expect(await pageCount(sink.takeBytes()), 4);
    }, timeout: t(2));

    // The older worker asks the engine for `execute`, which this one does not
    // have, so nothing it does can answer ok.
    test('an older worker on this engine fails and says why', () async {
      final older = Pdf(
        config: PdfConfig(
          webWorkerUrl: '${serverUrl()}/old_call_assets/executor_worker.js',
          webIoMode: mode,
        ),
      );
      final named = throwsA(
        predicate(
          (e) => '$e'.contains('pdf_manipulator:setup --force web'),
          'names the setup command',
        ),
      );
      await expectLater(older.open(PdfInput(src(minimalPdf))), named);
      await expectLater(older.build(), named);
      await older.dispose();
    }, timeout: t(2));

    // Every call that writes a document file: none may answer ok over a sink
    // that got nothing.
    test('a document that got no byte fails and its sink aborts', () async {
      final unsunk = Pdf(
        config: PdfConfig(
          webWorkerUrl: '${serverUrl()}/no_sink_assets/executor_worker.js',
          webIoMode: mode,
        ),
      );
      final source = PdfInput(src(minimalPdf));
      final calls = <String, Future<void> Function(TestSink)>{
        'builder save': (sink) async {
          final builder = await unsunk.build();
          await builder.addPage();
          try {
            await builder.save(sink);
          } finally {
            await builder.dispose();
          }
        },
        'editor save': (sink) => unsunk.resave(source, sink),
        'a split part': (sink) =>
            unsunk.split(source, (_) => sink, by: const PdfSplitRule.every(1)),
        'form data': (sink) async {
          final doc = await unsunk.open(source);
          try {
            await doc.exportFormData(sink, format: PdfFormDataFormat.fdf);
          } finally {
            await doc.dispose();
          }
        },
        'sign': (sink) => unsunk.sign(
          source,
          sink,
          credentials: const PdfSigningCredentials.pem(testCertPem, testKeyPem),
        ),
        'convert to office': (sink) =>
            unsunk.convertToOffice(source, sink, format: PdfOfficeFormat.docx),
        'convert from office': (sink) => unsunk.convertFromOffice(
          src(buildWideTableDocx()),
          sink,
          format: PdfOfficeFormat.docx,
        ),
      };
      // The engine refuses the rest itself when it has no sink; these it
      // answers ok.
      const quiet = {'builder save', 'convert to office'};
      final wrong = <String>[];
      for (final MapEntry(key: name, value: call) in calls.entries) {
        final sink = TestSink();
        try {
          await call(sink);
          wrong.add('$name: answered ok');
        } on PdfError catch (e) {
          if (sink.aborts == 0 || sink.takeBytes().isNotEmpty) {
            wrong.add('$name: the sink was not aborted, $e');
          } else if (quiet.contains(name) &&
              !'$e'.contains('pdf_manipulator:setup --force web')) {
            wrong.add('$name: no setup command in $e');
          }
        }
      }
      expect(wrong, isEmpty);
      await unsunk.dispose();
    }, timeout: t(3));

    test('a merge of three files is refused before a byte is out', () async {
      final sink = TestSink();
      await expectLater(
        pdf.merge([
          PdfInput(document('AB')),
          PdfInput(document('CD')),
          PdfInput(document('EF')),
        ], sink),
        _refusal,
      );
      expect(sink.aborts, 1);
      expect(sink.takeBytes(), isEmpty);
    }, timeout: t(2));
  });
}
