// CHARTER — this battery alone proves how a page gets the faces a
// non-embedded standard font is drawn with: they are files beside the worker,
// never in the wasm, fetched when a font first needs one, once for the page's
// life of that worker, and each checked against the engine's catalogue. A file
// that is missing, corrupt or short is never drawn with: the render still
// succeeds and the page reports the font as missing, so an app can tell.
//
// The wasm itself carrying none of them is the size wall's claim
// (test/guards/wasm_size_test.dart); that a render is drawn from them when
// they are served is the fonts battery's.

import 'dart:async';
import 'dart:typed_data';

import 'package:pdf_manipulator/pdf_manipulator.dart';
import 'package:test/test.dart';

import '../../../fixtures/handwritten.dart';
import '../../../harness/audited_server.dart';
import '../../../harness/test_source_sink.dart';
import '../../../harness/timeouts.dart';

String _facePath(String file) => 'web_assets/fonts/$file';

const _sans = 'LiberationSans-Regular.ttf.br';

void registerWebFacesTests({
  required String Function() workerUrl,
  required PdfIoMode mode,
}) {
  group('web faces (${mode.name})', () {
    // Instances here carry their own server's URL, which becomes the page's
    // inherited default; point it back at the suite's.
    Future<void> restoreSuiteConfig() async {
      final restored = Pdf(
        config: PdfConfig(webWorkerUrl: workerUrl(), webIoMode: mode),
      );
      final doc = await restored.open(PdfInput(src(minimalPdf)));
      await doc.dispose();
      await restored.dispose();
    }

    Pdf pdfOn(AuditedServer server) => Pdf(
      config: PdfConfig(webWorkerUrl: server.workerUrl, webIoMode: mode),
    );

    /// Renders the first page of [bytes] [times] times and returns the fonts
    /// the last render reports.
    Future<List<PdfSubstitutedFont>> render(
      Pdf pdf,
      List<int> bytes, {
      int times = 1,
    }) async {
      final doc = await pdf.open(PdfInput(src(Uint8List.fromList(bytes))));
      try {
        late List<PdfRenderedPage> pages;
        for (var i = 0; i < times; i++) {
          pages = await doc.render(
            (target) => TestSink(),
            pages: const PdfPages.single(0),
            size: const PdfRenderSize.fit(maxWidth: 200, maxHeight: 200),
          );
        }
        return pages.single.substitutedFonts;
      } finally {
        await doc.dispose();
      }
    }

    test(
      'one font fetches one face, once, however often it is drawn',
      () async {
        final server = await AuditedServer.start(const []);
        final pdf = pdfOn(server);
        final fonts = await render(pdf, standardEncodingQuotesPdf, times: 3);
        await pdf.dispose();
        await server.settle();

        expect(fonts.single.drawnWith, 'Liberation Sans');
        expect(server.asked('.ttf.br'), ['GET ${_facePath(_sans)}']);
        await restoreSuiteConfig();
      },
      timeout: t(8),
    );

    test('twelve fonts fetch twelve files, one each', () async {
      final server = await AuditedServer.start(const []);
      final pdf = pdfOn(server);
      final fonts = await render(pdf, standard14TextPdf);
      await pdf.dispose();
      await server.settle();

      expect(fonts, hasLength(12));
      expect(fonts.any((f) => f.isMissing), isFalse);
      final asked = server.asked('.ttf.br');
      expect(asked, hasLength(12));
      expect(asked.toSet(), hasLength(12), reason: 'no file twice');
      await restoreSuiteConfig();
    }, timeout: t(8));

    test('no face is fetched for a page with no unembedded font', () async {
      final server = await AuditedServer.start(const []);
      final pdf = pdfOn(server);
      final fonts = await render(pdf, minimalPdf);
      await pdf.dispose();
      await server.settle();

      expect(fonts, isEmpty);
      expect(server.asked('.ttf.br'), isEmpty);
      await restoreSuiteConfig();
    }, timeout: t(8));

    test('a face file that is another valid face is refused by its hash, '
        'not drawn with', () async {
      // Courier's stored file under Helvetica's name decodes cleanly into a
      // face: only the catalogue's hash tells it is the wrong one.
      final server = await AuditedServer.start(
        const [],
        swap: {_facePath(_sans): _facePath('LiberationMono-Regular.ttf.br')},
      );
      final pdf = pdfOn(server);
      final fonts = await render(pdf, standardEncodingQuotesPdf);
      await pdf.dispose();
      await server.settle();

      expect(fonts.single.requested, 'Helvetica');
      expect(fonts.single.isMissing, isTrue, reason: fonts.single.toString());
      await restoreSuiteConfig();
    }, timeout: t(8));

    for (final (label, fault) in [
      ('is missing', 'hide'),
      ('is corrupt', 'corrupt'),
      ('is short', 'truncate'),
    ]) {
      test('a face file that $label is never drawn with: the render '
          'succeeds and reports the font missing', () async {
        final path = _facePath(_sans);
        final server = await AuditedServer.start(
          fault == 'hide' ? [path] : const [],
          corrupt: fault == 'corrupt' ? [path] : const [],
          truncate: fault == 'truncate' ? [path] : const [],
        );
        final pdf = pdfOn(server);
        final fonts = await render(pdf, standardEncodingQuotesPdf);
        await pdf.dispose();
        await server.settle();

        expect(server.asked(_sans), isNotEmpty, reason: 'it was asked for');
        expect(fonts.single.requested, 'Helvetica');
        expect(fonts.single.isMissing, isTrue);
        await restoreSuiteConfig();
      }, timeout: t(8));
    }
  });
}
