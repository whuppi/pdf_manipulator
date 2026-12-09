// CHARTER — this battery alone proves: an instance's `PdfConfig.fonts`
// decide what draws and embeds a font the document does not carry, and the
// result says so. A render reports each such font with the face that drew it,
// or as missing when none did and boxes stand for its glyphs; a PDF/A
// conversion that needs a face the instance lacks throws PdfFontMissing and
// leaves the editor as it was.
//
// Diet: the handwritten standard14TextPdf (twelve unembedded standard faces)
// and the subset CJK face as a family of the caller's.

import 'dart:convert';
import 'dart:typed_data';

import 'package:pdf_manipulator/pdf_manipulator.dart';
import 'package:test/test.dart';

import '../../fixtures/handwritten.dart';
import '../../fixtures/subset_fallback_font.dart';
import '../../harness/test_source_sink.dart';
import '../../harness/timeouts.dart';

const _twelve = [
  'Helvetica',
  'Helvetica-Bold',
  'Helvetica-Oblique',
  'Helvetica-BoldOblique',
  'Times-Roman',
  'Times-Bold',
  'Times-Italic',
  'Times-BoldItalic',
  'Courier',
  'Courier-Bold',
  'Courier-Oblique',
  'Courier-BoldOblique',
];

/// Registers the font tests against [createPdf], with [createPdfWithFonts]
/// making an instance whose [PdfConfig.fonts] is the argument.
void registerFontsTests(
  Pdf Function() createPdf, {
  required Pdf Function(PdfFonts fonts) createPdfWithFonts,
}) {
  group('fonts of an instance', () {
    Future<List<PdfRenderedPage>> renderAll(Pdf pdf) async {
      final doc = await pdf.open(PdfInput(src(standard14TextPdf)));
      try {
        return await doc.render(
          (page) => TestSink(),
          pages: const PdfPages.all(),
          size: const PdfRenderSize.fit(maxWidth: 200, maxHeight: 200),
        );
      } finally {
        await doc.dispose();
      }
    }

    test(
      'a render names each unembedded font with the face that drew it',
      () async {
        final pages = await renderAll(createPdf());
        expect(pages, hasLength(1));
        final fonts = {
          for (final f in pages.single.substitutedFonts) f.requested: f,
        };
        expect(fonts.keys, unorderedEquals(_twelve));
        for (final f in fonts.values) {
          expect(f.isMissing, isFalse, reason: '${f.requested} has a face');
          expect(f.drawnWith, startsWith('Liberation '));
        }
        expect(fonts['Helvetica']!.drawnWith, 'Liberation Sans');
        expect(fonts['Times-Italic']!.drawnWith, 'Liberation Serif');
        expect(fonts['Courier-Bold']!.drawnWith, 'Liberation Mono');
      },
      timeout: t(10),
    );

    test('with no standard faces the render still succeeds and reports every '
        'font as missing', () async {
      final pdf = createPdfWithFonts(
        const PdfFonts(standard: PdfStandardFonts.none()),
      );
      addTearDown(pdf.dispose);
      final pages = await renderAll(pdf);
      expect(pages.single.width, greaterThan(0));
      final fonts = pages.single.substitutedFonts;
      expect(fonts.map((f) => f.requested), unorderedEquals(_twelve));
      expect(
        fonts.every((f) => f.isMissing && f.drawnWith == null),
        isTrue,
        reason: 'boxes stand for the glyphs, and the page says so',
      );
    }, timeout: t(10));

    test('a family of the caller draws its name and is reported', () async {
      final pdf = createPdfWithFonts(
        PdfFonts(
          families: {
            'Helvetica': PdfFontFamily(
              regular: PdfFont(src(subsetCjkFallbackFont)),
            ),
          },
        ),
      );
      addTearDown(pdf.dispose);
      final fonts = {
        for (final f in (await renderAll(pdf)).single.substitutedFonts)
          f.requested: f,
      };
      expect(fonts['Helvetica']!.isMissing, isFalse);
      expect(
        fonts['Helvetica']!.drawnWith,
        isNot(startsWith('Liberation')),
        reason: 'the family of the caller drew Helvetica',
      );
      expect(fonts['Times-Roman']!.drawnWith, 'Liberation Serif');
    }, timeout: t(10));

    Future<Uint8List> saved(PdfEditorHandle editor) async {
      final sink = TestSink();
      await editor.save(
        sink,
        save: const PdfSave.full(
          deflate: PdfDeflate.none,
          garbageCollect: false,
          useObjectStreams: false,
        ),
      );
      return sink.takeBytes();
    }

    test('a PDF/A conversion with no face for a font throws PdfFontMissing '
        'and leaves the editor as it was', () async {
      final pdf = createPdfWithFonts(
        const PdfFonts(standard: PdfStandardFonts.none()),
      );
      addTearDown(pdf.dispose);
      final editor = await pdf.edit(PdfInput(src(standard14TextPdf)));
      addTearDown(editor.dispose);
      await expectLater(
        editor.convertToPdfA(),
        throwsA(
          isA<PdfFontMissing>()
              .having((e) => e.op, 'op', 'convertToPdfA')
              .having((e) => _twelve.contains(e.query.fontName), 'font', true),
        ),
      );
      final text = latin1.decode(await saved(editor));
      expect(text, isNot(contains('pdfaid')), reason: 'nothing was staged');
      expect(text, isNot(contains('FontFile')), reason: 'no font was staged');
    }, timeout: t(10));

    test('a PDF/A conversion embeds the faces of the instance', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(standard14TextPdf)));
      addTearDown(editor.dispose);
      await editor.convertToPdfA();
      final bytes = await saved(editor);
      final doc = await pdf.open(PdfInput(src(bytes)));
      addTearDown(doc.dispose);
      expect((await doc.validatePdfA()).isCompliant, isTrue);
      expect(latin1.decode(bytes), contains('FontFile2'));
    }, timeout: t(10));
  });
}
