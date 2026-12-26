// CHARTER — this battery alone proves: an instance's `PdfConfig.fonts`
// decide what draws and embeds a font the document does not carry, and the
// result says so. A render reports each such font with the face that drew it,
// or as missing when none did and boxes stand for its glyphs; a PDF/A
// conversion that needs a face the instance lacks throws PdfFontMissing and
// leaves the editor as it was.
//
// Diet: the handwritten standard14TextPdf (twelve unembedded standard faces),
// zapfCheckFormPdf (a ticked box drawn in ZapfDingbats) and the subset CJK face as a family of the caller's.

import 'dart:convert';
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:pdf_manipulator/pdf_manipulator.dart';
import 'package:test/test.dart';

import '../../fixtures/generated/fixtures.dart';
import '../../fixtures/handwritten.dart';
import '../../fixtures/handwritten_docx.dart';
import '../../fixtures/latin_subset_font.dart';
import '../../fixtures/subset_fallback_font.dart';
import '../../harness/extract_text.dart';
import '../../harness/render_pages.dart';
import '../../harness/test_source_sink.dart';
import '../../harness/timeouts.dart';

const _fieldName = 'Prüfstraße und Hausnr';

/// Where the table [tag] of the sfnt [font] starts.
int _tableOffset(Uint8List font, String tag) {
  final data = ByteData.sublistView(font);
  for (var i = 0; i < data.getUint16(4); i++) {
    final record = 12 + 16 * i;
    if ([0, 1, 2, 3].every((k) => font[record + k] == tag.codeUnitAt(k))) {
      return data.getUint32(record + 8);
    }
  }
  throw StateError('the font has no $tag table');
}

/// [font] with the `fsType` licence flags of its OS/2 table set to [flags]:
/// 0x0002 forbids embedding the font, 0x0100 forbids embedding a subset.
Uint8List withFsType(Uint8List font, int flags) {
  final out = Uint8List.fromList(font);
  ByteData.sublistView(out).setUint16(_tableOffset(out, 'OS/2') + 8, flags);
  return out;
}

/// [font] with its `name` records of the ids [ids] read as records of no
/// known kind.
Uint8List withoutNames(Uint8List font, Set<int> ids) {
  final out = Uint8List.fromList(font);
  final data = ByteData.sublistView(out);
  final table = _tableOffset(out, 'name');
  for (var n = 0; n < data.getUint16(table + 2); n++) {
    final id = table + 6 + 12 * n + 6;
    if (ids.contains(data.getUint16(id))) data.setUint16(id, 999);
  }
  return out;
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

    test(
      'a ticked box draws its ZapfDingbats mark, filled and flattened',
      () async {
        final pdf = createPdf();
        Future<void> expectMark(Uint8List bytes) async {
          final doc = await pdf.open(PdfInput(src(bytes)));
          addTearDown(doc.dispose);
          final sink = TestSink();
          final pages = await doc.render(
            (page) => sink,
            pages: const PdfPages.single(0),
            size: const PdfRenderSize.fit(maxWidth: 300, maxHeight: 300),
          );
          final fonts = pages.single.substitutedFonts;
          final zapf = fonts.singleWhere((f) => f.requested == 'ZapfDingbats');
          expect(zapf.drawnWith, 'PdfManipulator Dingbats');
          final page = img.decodePng(sink.takeBytes())!;
          // The box spans x 20..120 and y 250..270 of a 300 pt page; the mark
          // is the only thing drawn in it.
          var ink = 0;
          for (var y = 30; y < 50; y++) {
            for (var x = 20; x < 120; x++) {
              if (page.getPixel(x, y).r < 128) ink++;
            }
          }
          expect(ink, greaterThan(20), reason: 'the check mark left no ink');
        }

        await expectMark(zapfCheckFormPdf);
        final editor = await pdf.edit(PdfInput(src(zapfCheckFormPdf)));
        addTearDown(editor.dispose);
        await editor.flattenForms();
        await expectMark(await saved(editor));
      },
      timeout: t(10),
    );

    Future<(PdfSubstitutedFont, int)> renderBox(Pdf pdf) async {
      final doc = await pdf.open(PdfInput(src(zapfCheckFormPdf)));
      addTearDown(doc.dispose);
      final sink = TestSink();
      final pages = await doc.render(
        (page) => sink,
        pages: const PdfPages.single(0),
        size: const PdfRenderSize.fit(maxWidth: 300, maxHeight: 300),
      );
      final zapf = pages.single.substitutedFonts.singleWhere(
        (f) => f.requested == 'ZapfDingbats',
      );
      final page = img.decodePng(sink.takeBytes())!;
      var ink = 0;
      for (var y = 30; y < 50; y++) {
        for (var x = 20; x < 120; x++) {
          if (page.getPixel(x, y).r < 128) ink++;
        }
      }
      return (zapf, ink);
    }

    test(
      'faces of your own for the standard fonts keep the bundled ZapfDingbats',
      () async {
        PdfFontFamily own() =>
            PdfFontFamily(regular: PdfFont(src(subsetCjkFallbackFont)));
        final pdf = createPdfWithFonts(
          PdfFonts(
            standard: PdfStandardFonts.custom(
              sans: own(),
              serif: own(),
              mono: own(),
            ),
          ),
        );
        addTearDown(pdf.dispose);
        final (zapf, ink) = await renderBox(pdf);
        expect(zapf.drawnWith, 'PdfManipulator Dingbats');
        expect(ink, greaterThan(20), reason: 'the check mark left no ink');
      },
      timeout: t(10),
    );

    test('with no standard fonts a ZapfDingbats mark is reported missing and '
        'paints nothing', () async {
      final pdf = createPdfWithFonts(
        const PdfFonts(standard: PdfStandardFonts.none()),
      );
      addTearDown(pdf.dispose);
      final (zapf, ink) = await renderBox(pdf);
      expect(zapf.isMissing, isTrue);
      expect(ink, 0, reason: 'a missing face painted something');
    }, timeout: t(10));

    test(
      'a PDF/A conversion embeds the fonts annotation appearances draw with',
      () async {
        final pdf = createPdf();
        final builder = await pdf.build();
        addTearDown(builder.dispose);
        final page = await builder.addPage();
        await page.checkbox(
          'box',
          const PdfRect(x: 20, y: 700, width: 20, height: 20),
          isChecked: true,
        );
        final built = TestSink();
        await builder.save(built);
        for (final bytes in [
          zapfCheckFormPdf,
          appearanceHelveticaPdf,
          appearanceNestedPdf,
          built.takeBytes(),
        ]) {
          for (final level in PdfALevel.values) {
            final editor = await pdf.edit(PdfInput(src(bytes)));
            addTearDown(editor.dispose);
            await editor.convertToPdfA(level: level);
            final out = await saved(editor);
            final doc = await pdf.open(PdfInput(src(out)));
            addTearDown(doc.dispose);
            expect((await doc.validatePdfA(level: level)).isCompliant, isTrue);
          }
        }
      },
      timeout: t(30),
    );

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

    test(
      'a family whose face has no PostScript name still draws its name',
      () async {
        final pdf = createPdfWithFonts(
          PdfFonts(
            families: {
              'Helvetica': PdfFontFamily(
                regular: PdfFont(src(withoutNames(latinSubsetFont, {6}))),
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
        expect(fonts['Helvetica']!.drawnWith, 'DejaVu Sans');
      },
      timeout: t(10),
    );

    test('a face with no name at all is refused when it is added', () async {
      final pdf = createPdfWithFonts(
        PdfFonts(
          families: {
            'Brand Sans': PdfFontFamily(
              regular: PdfFont(src(withoutNames(latinSubsetFont, {1, 4, 6}))),
            ),
          },
        ),
      );
      addTearDown(pdf.dispose);
      await expectLater(
        pdf.open(PdfInput(src(minimalPdf))),
        throwsA(
          isA<PdfIoFailed>().having(
            (e) => e.message,
            'message',
            allOf(
              contains('the regular face of the family "Brand Sans"'),
              contains('has no name'),
            ),
          ),
        ),
      );
    }, timeout: t(2));

    test('a font whose bytes are no font file fails every operation with '
        'PdfIoFailed, never as a missing font', () async {
      final junk = Uint8List.fromList(List.filled(64, 7));
      for (final (fonts, named) in [
        (
          PdfFonts(
            families: {
              'Brand Sans': PdfFontFamily(regular: PdfFont(src(junk))),
            },
          ),
          'Brand Sans',
        ),
        (PdfFonts(fallbacks: [PdfFont(src(junk))]), 'fallback 1'),
      ]) {
        final pdf = createPdfWithFonts(fonts);
        for (var call = 0; call < 2; call++) {
          await expectLater(
            pdf.open(PdfInput(src(minimalPdf))),
            throwsA(
              isA<PdfIoFailed>().having(
                (e) => e.message,
                'message',
                contains(named),
              ),
            ),
          );
        }
      }
    }, timeout: t(2));

    group('a flatten of a value no font draws', () {
      for (final (op, flatten) in [
        ('flattenForms', (PdfEditorHandle e) => e.flattenForms()),
        ('flattenAnnotations', (PdfEditorHandle e) => e.flattenAnnotations()),
      ]) {
        Matcher missing() =>
            throwsA(isA<PdfFontMissing>().having((e) => e.op, 'op', op));

        test('set in the session: $op throws and keeps the editor', () async {
          final pdf = createPdf();
          final editor = await pdf.edit(PdfInput(src(fFormFields)));
          addTearDown(editor.dispose);
          await editor
              .field('fullname')
              .setValue(PdfFormFieldValue.text('日本語'));
          await expectLater(flatten(editor), missing());
          final doc = await pdf.open(PdfInput(src(await saved(editor))));
          addTearDown(doc.dispose);
          expect(
            (await doc.formFields()).map((f) => f.name),
            contains('fullname'),
          );
          expect(await doc.annotations(0), isNotEmpty);
        }, timeout: t(2));

        test('in the file, to be rebuilt: $op throws', () async {
          final pdf = createPdf();
          final first = await pdf.edit(PdfInput(src(fFormFields)));
          addTearDown(first.dispose);
          await first.field('fullname').setValue(PdfFormFieldValue.text('日本語'));
          final filled = await saved(first);
          final editor = await pdf.edit(PdfInput(src(filled)));
          addTearDown(editor.dispose);
          await expectLater(flatten(editor), missing());
        }, timeout: t(2));

        test('with an appearance of its own: $op flattens it', () async {
          final pdf = createPdf();
          final editor = await pdf.edit(
            PdfInput(src(cjkValueWithAppearanceForm)),
          );
          addTearDown(editor.dispose);
          await flatten(editor);
          final doc = await pdf.open(PdfInput(src(await saved(editor))));
          addTearDown(doc.dispose);
          expect(
            await extractTextToString(doc, pages: const PdfPages.all()),
            contains('OLDLOOK'),
          );
        }, timeout: t(2));
      }
    });

    group('a flatten draws list options and captions with a fallback', () {
      for (final (op, flatten) in [
        ('flattenForms', (PdfEditorHandle e) => e.flattenForms()),
        ('flattenAnnotations', (PdfEditorHandle e) => e.flattenAnnotations()),
      ]) {
        test(op, () async {
          final pdf = createPdfWithFonts(
            PdfFonts(fallbacks: [PdfFont(src(subsetCjkFallbackFont))]),
          );
          addTearDown(pdf.dispose);
          final editor = await pdf.edit(PdfInput(src(cjkListAndCaptionForm)));
          addTearDown(editor.dispose);
          await flatten(editor);
          final doc = await pdf.open(PdfInput(src(await saved(editor))));
          addTearDown(doc.dispose);
          final text = await extractTextToString(
            doc,
            pages: const PdfPages.all(),
          );
          for (final drawn in ['東京都', '渋谷区', '東京', 'やあ']) {
            expect(text, contains(drawn));
          }
          expect(text, isNot(contains('?')));
          final page = (await renderToMemory(
            doc,
            pages: PdfPages.single(0),
            size: const PdfRenderSize.fit(maxWidth: 300, maxHeight: 300),
          )).single;
          final pixels = img.decodePng(page.data)!;
          // Each field's rectangle holds dark ink (the page is 300 points).
          for (final (top, bottom) in [(90, 150), (210, 250), (40, 70)]) {
            var ink = 0;
            for (var y = top; y < bottom; y++) {
              for (var x = 20; x < 200; x++) {
                if (pixels.getPixel(x, y).r < 100) ink++;
              }
            }
            expect(ink, greaterThan(20), reason: 'rows $top to $bottom');
          }
        }, timeout: t(2));
      }

      test('a flatten draws Greek and Cyrillic with the standard sans, no '
          'fallback set', () async {
        final pdf = createPdf();
        final editor = await pdf.edit(PdfInput(src(formUtf16NamePdf)));
        addTearDown(editor.dispose);
        await editor
            .field(_fieldName)
            .setValue(PdfFormFieldValue.text('Привет κόσμε'));
        await editor.flattenForms();
        final sink = TestSink();
        await editor.save(sink);
        final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
        addTearDown(doc.dispose);
        final text = await extractTextToString(
          doc,
          pages: const PdfPages.all(),
        );
        expect(text, contains('Привет'));
        expect(text, contains('κόσμε'));
      }, timeout: t(10));

      test('throws when no fallback covers them', () async {
        final pdf = createPdf();
        final editor = await pdf.edit(PdfInput(src(cjkListAndCaptionForm)));
        addTearDown(editor.dispose);
        await expectLater(
          editor.flattenForms(),
          throwsA(isA<PdfFontMissing>()),
        );
      }, timeout: t(2));
    });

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

      test('a PDF/A conversion with no standard fonts names the font a form '
          'field needs', () async {
        final pdf = createPdfWithFonts(
          const PdfFonts(standard: PdfStandardFonts.none()),
        );
        addTearDown(pdf.dispose);
        final editor = await pdf.edit(PdfInput(src(unbuiltHelveticaFieldPdf)));
        addTearDown(editor.dispose);
        await expectLater(
          editor.convertToPdfA(),
          throwsA(
            isA<PdfFontMissing>()
                .having((e) => e.op, 'op', 'convertToPdfA')
                .having((e) => e.query.fontName, 'fontName', 'Helvetica')
                .having(
                  (e) => e.message,
                  'message',
                  contains('PdfConfig.fonts'),
                ),
          ),
        );
      }, timeout: t(2));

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

    group('builder text the standard fonts cannot encode', () {
      const japanese = '東京都渋谷区やあ';

      Pdf withCjkFallback() => createPdfWithFonts(
        PdfFonts(fallbacks: [PdfFont(src(subsetCjkFallbackFont))]),
      );

      Future<Uint8List> built(
        Pdf pdf,
        Future<void> Function(PdfPageBuilder page) draw, {
        bool deflate = true,
      }) async {
        final sink = TestSink();
        await pdf.buildTo(sink, (b) async {
          await draw(await b.addPage(const PdfPageSize.a4()));
        }, deflate: deflate);
        return sink.takeBytes();
      }

      test('is drawn with the fallback that covers it, in every line of a '
          'paragraph that wraps', () async {
        final pdf = withCjkFallback();
        addTearDown(pdf.dispose);
        final bytes = await built(
          pdf,
          (page) => page.paragraph('Latin ${japanese * 14} Latin'),
        );
        final doc = await pdf.open(PdfInput(src(bytes)));
        addTearDown(doc.dispose);
        final text = await extractTextToString(
          doc,
          pages: const PdfPages.all(),
        );
        expect(text, contains(japanese), reason: 'not drawn as ?s: $text');
        expect(text, isNot(contains('?')));
        expect(text, contains('Latin'));
        // 14 repeats of 8 characters at 12 pt overrun one line of A4: the
        // paragraph breaks between characters, where there is no space.
        final lines = text.split('\n').where((l) => l.trim().isNotEmpty);
        expect(lines.length, greaterThan(1), reason: text);
      }, timeout: t(10));

      test('names the embedded face by its own subset name, never one of '
          'ours', () async {
        final pdf = withCjkFallback();
        addTearDown(pdf.dispose);
        final bytes = await built(
          pdf,
          (page) => page.paragraph(japanese),
          deflate: false,
        );
        final text = latin1.decode(bytes);
        expect(text, isNot(contains('Pdfox')));
        expect(text, isNot(contains('fallback:')));
        expect(
          text,
          isNot(contains('+Unknown')),
          reason: 'a face named by nothing',
        );
        expect(
          RegExp(r'/BaseFont /[A-Z]{6}\+\S+').hasMatch(text),
          isTrue,
          reason: 'a subset font named by a generated tag and the face',
        );
      }, timeout: t(10));

      test('no fallback covering a character fails the call that writes it '
          'with the font and the characters', () async {
        final pdf = createPdf();
        await expectLater(
          built(pdf, (page) => page.paragraph('Hi $japanese')),
          throwsA(
            isA<PdfFontMissing>()
                .having((e) => e.op, 'op', 'paragraph')
                .having((e) => e.query.fontName, 'font', 'Helvetica')
                .having((e) => e.query.sampleText, 'characters', japanese),
          ),
        );
      }, timeout: t(10));

      test('a script that needs shaping is refused by name, and a licence '
          'that forbids a subset leaves no fallback', () async {
        final pdf = withCjkFallback();
        addTearDown(pdf.dispose);
        await expectLater(
          built(pdf, (page) => page.paragraph('مرحبا')),
          throwsA(
            isA<PdfUnsupported>().having(
              (e) => e.message,
              'message',
              contains('Arabic'),
            ),
          ),
        );
        final restricted = createPdfWithFonts(
          PdfFonts(
            fallbacks: [
              PdfFont(src(withFsType(subsetCjkFallbackFont, 0x0002))),
            ],
          ),
        );
        addTearDown(restricted.dispose);
        await expectLater(
          built(restricted, (page) => page.paragraph(japanese)),
          throwsA(isA<PdfFontMissing>()),
        );
      }, timeout: t(10));
    });

    group('an office import with text the standard fonts cannot encode', () {
      const japanese = '東京都渋谷区やあ';

      Future<Uint8List> imported(Pdf pdf, String text) async {
        final sink = TestSink();
        await pdf.convertFromOffice(
          src(buildParagraphDocx(text)),
          sink,
          format: PdfOfficeFormat.docx,
        );
        return sink.takeBytes();
      }

      test('draws it with the fallback that covers it', () async {
        final pdf = createPdfWithFonts(
          PdfFonts(fallbacks: [PdfFont(src(subsetCjkFallbackFont))]),
        );
        addTearDown(pdf.dispose);
        final bytes = await imported(pdf, 'Latin $japanese Latin');
        final doc = await pdf.open(PdfInput(src(bytes)));
        addTearDown(doc.dispose);
        final text = await extractTextToString(
          doc,
          pages: const PdfPages.all(),
        );
        expect(text, contains(japanese), reason: text);
        expect(text, isNot(contains('?')));
      }, timeout: t(10));

      test('draws Greek and Cyrillic with the standard sans, no fallback '
          'set', () async {
        final pdf = createPdf();
        final bytes = await imported(pdf, 'Привет κόσμε');
        final doc = await pdf.open(PdfInput(src(bytes)));
        addTearDown(doc.dispose);
        final text = await extractTextToString(
          doc,
          pages: const PdfPages.all(),
        );
        expect(text, contains('Привет'));
        expect(text, contains('κόσμε'));
      }, timeout: t(10));

      test('throws PdfFontMissing when no allowed font covers a glyph, '
          'never writing a ?', () async {
        final pdf = createPdf();
        await expectLater(
          imported(pdf, 'Hello $japanese'),
          throwsA(
            isA<PdfFontMissing>()
                .having((e) => e.op, 'op', 'convertToPdf')
                .having((e) => e.query.sampleText, 'characters', japanese),
          ),
        );
      }, timeout: t(10));

      test('skips a fallback whose licence forbids a subset, and throws when '
          'no other covers the glyph', () async {
        final pdf = createPdfWithFonts(
          PdfFonts(
            fallbacks: [
              PdfFont(src(withFsType(subsetCjkFallbackFont, 0x0100))),
            ],
          ),
        );
        addTearDown(pdf.dispose);
        await expectLater(
          imported(pdf, japanese),
          throwsA(isA<PdfFontMissing>()),
        );
      }, timeout: t(10));

      test('refuses a script that needs shaping by name', () async {
        final pdf = createPdfWithFonts(
          PdfFonts(fallbacks: [PdfFont(src(subsetCjkFallbackFont))]),
        );
        addTearDown(pdf.dispose);
        await expectLater(
          imported(pdf, 'مرحبا'),
          throwsA(
            isA<PdfUnsupported>().having(
              (e) => e.message,
              'message',
              contains('Arabic'),
            ),
          ),
        );
      }, timeout: t(10));
    });
  });
}
