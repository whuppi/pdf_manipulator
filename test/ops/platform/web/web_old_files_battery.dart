// CHARTER — this battery alone proves what a call does on web files of another
// version that no record gives away: a worker that does not say its engine
// gives a job its own sources alone is refused at boot, with the setup command,
// and a document that got no byte fails. What the record decides is the wasm
// parts battery's claim.
//
// The files are the current ones with an altered worker, which the test server
// serves.

import 'package:pdf_manipulator/pdf_manipulator.dart';
import 'package:pdf_manipulator/src/runtime/web/lease.dart';
import 'package:test/test.dart';

import '../../../fixtures/handwritten.dart';
import '../../../fixtures/handwritten_docx.dart';
import '../../../harness/test_source_sink.dart';
import '../../../harness/timeouts.dart';

void registerOldWebFilesTests({
  required String Function() serverUrl,
  required PdfIoMode mode,
}) {
  group('web files of an older version', () {
    Pdf pdfOn(String set) {
      final pdf = Pdf(
        config: PdfConfig(
          webWorkerUrl: '${serverUrl()}/$set/executor_worker.js',
          webIoMode: mode,
        ),
      );
      addTearDown(pdf.dispose);
      return pdf;
    }

    final refused = throwsA(
      isA<PdfUnsupported>().having(
        (e) => e.message,
        'message',
        contains('pdf_manipulator:setup'),
      ),
    );

    // A release, so the record is asked for; the server never answers it.
    test(
      'a silent worker is refused although its record cannot be reached',
      () async {
        final wait = WebExecutorBooter.recordWait;
        WebExecutorBooter.assetVersion = '7.7.7';
        WebExecutorBooter.recordWait = const Duration(milliseconds: 200);
        WebExecutorBooter.forgetAssetChecks();
        addTearDown(() {
          WebExecutorBooter.assetVersion = '0.0.0';
          WebExecutorBooter.recordWait = wait;
          WebExecutorBooter.forgetAssetChecks();
        });
        final pdf = pdfOn('silent_assets');
        await expectLater(pdf.open(PdfInput(src(minimalPdf))), refused);
        await expectLater(pdf.build(), refused);
      },
      timeout: t(2),
    );

    test('a worker whose engine lacks the door is refused', () async {
      final pdf = pdfOn('old_engine_assets');
      await expectLater(pdf.open(PdfInput(src(minimalPdf))), refused);
      await expectLater(pdf.build(), refused);
    }, timeout: t(2));

    // Every call that writes a document file: none may answer ok over a sink
    // that got nothing.
    test('a document that got no byte fails and its sink aborts', () async {
      final unsunk = pdfOn('no_sink_assets');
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
              !'$e'.contains('pdf_manipulator:setup')) {
            wrong.add('$name: no setup command in $e');
          }
        }
      }
      expect(wrong, isEmpty);
    }, timeout: t(3));
  });
}
