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

const _fieldName = 'Prüfstraße und Hausnr';

/// [font] with the `fsType` licence flags of its OS/2 table set to [flags]:
/// 0x0002 forbids embedding the font, 0x0100 forbids embedding a subset.
Uint8List withFsType(Uint8List font, int flags) {
  final out = Uint8List.fromList(font);
  final data = ByteData.sublistView(out);
  final tables = data.getUint16(4);
  for (var i = 0; i < tables; i++) {
    final record = 12 + 16 * i;
    // The table tag 'OS/2', as its four bytes.
    final isOs2 =
        out[record] == 0x4F &&
        out[record + 1] == 0x53 &&
        out[record + 2] == 0x2F &&
        out[record + 3] == 0x32;
    if (isOs2) {
      data.setUint16(data.getUint32(record + 8) + 8, flags);
      return out;
    }
  }
  throw StateError('the font has no OS/2 table');
}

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

    test('a PDF/A conversion reports the level it claims and each fix with '
        'its clauses', () async {
      final pdf = createPdf();
      for (final level in [PdfALevel.a2, PdfALevel.a3]) {
        final editor = await pdf.edit(PdfInput(src(standard14TextPdf)));
        addTearDown(editor.dispose);
        final report = await editor.convertToPdfA(level: level);
        expect(report.level, level);
        expect(report.fixCount, report.fixes.length);
        final fonts = report.fixes.where((f) => f.kind == PdfAFixKind.font);
        expect(fonts, hasLength(12), reason: 'a fix for each font it embedded');
        for (final fix in report.fixes) {
          expect(fix.description, isNotEmpty);
          for (final clause in fix.clauses) {
            expect(clause, matches(RegExp(r'^\d+(\.\d+)+$')));
          }
        }
        expect(
          fonts.every((f) => f.clauses.isNotEmpty),
          isTrue,
          reason: 'a font problem is a problem of a clause',
        );
        expect(
          report.fixes.map((f) => f.kind),
          containsAll([PdfAFixKind.xmpMetadata, PdfAFixKind.outputIntent]),
        );
      }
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

    group('a font whose licence forbids embedding', () {
      Future<void> flattenCjk(Pdf pdf) async {
        final editor = await pdf.edit(PdfInput(src(formUtf16NamePdf)));
        addTearDown(editor.dispose);
        await editor
            .field(_fieldName)
            .setValue(PdfFormFieldValue.text('東京都渋谷区 123'));
        await editor.flattenForms();
        await editor.save(TestSink());
      }

      for (final (label, flags) in [
        ('restricted', 0x0002),
        ('no-subsetting', 0x0100),
      ]) {
        test('is no fallback for a flatten and save: $label', () async {
          final pdf = createPdfWithFonts(
            PdfFonts(
              fallbacks: [
                PdfFont(src(withFsType(subsetCjkFallbackFont, flags))),
              ],
            ),
          );
          addTearDown(pdf.dispose);
          await expectLater(
            flattenCjk(pdf),
            throwsA(
              isA<PdfFontNotEmbeddable>()
                  .having((e) => e.op, 'op', 'flattenForms')
                  .having((e) => e.reason, 'reason', contains('licence')),
            ),
          );
        });
      }

      test('flattens when the same font allows embedding', () async {
        final pdf = createPdfWithFonts(
          PdfFonts(fallbacks: [PdfFont(src(subsetCjkFallbackFont))]),
        );
        addTearDown(pdf.dispose);
        await flattenCjk(pdf);
      });

      test('is refused by a PDF/A conversion, and the same font without '
          'the flag is not', () async {
        PdfFonts helveticaFrom(Uint8List font) => PdfFonts(
          families: {'Helvetica': PdfFontFamily(regular: PdfFont(src(font)))},
        );
        final restricted = createPdfWithFonts(
          helveticaFrom(withFsType(subsetCjkFallbackFont, 0x0002)),
        );
        addTearDown(restricted.dispose);
        final editor = await restricted.edit(PdfInput(src(standard14TextPdf)));
        addTearDown(editor.dispose);
        await expectLater(
          editor.convertToPdfA(),
          throwsA(
            isA<PdfFontNotEmbeddable>()
                .having((e) => e.op, 'op', 'convertToPdfA')
                .having((e) => e.fontName, 'fontName', isNotEmpty),
          ),
        );

        // The same face without the flag gets past the licence check; it has
        // no Latin glyphs, so the conversion is refused for that instead.
        final open = createPdfWithFonts(helveticaFrom(subsetCjkFallbackFont));
        addTearDown(open.dispose);
        final other = await open.edit(PdfInput(src(standard14TextPdf)));
        addTearDown(other.dispose);
        await expectLater(
          other.convertToPdfA(),
          throwsA(isA<PdfAConversionRefused>()),
        );
      });

      test('still draws a render', () async {
        final pdf = createPdfWithFonts(
          PdfFonts(
            families: {
              'Helvetica': PdfFontFamily(
                regular: PdfFont(
                  src(withFsType(subsetCjkFallbackFont, 0x0002)),
                ),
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
      }, timeout: t(10));
    });
  });
}
