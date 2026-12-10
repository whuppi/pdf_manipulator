// CHARTER — this battery alone proves that each call on one open handle reads
// the source it was given, not one an earlier call left with the handle: a
// second and a third attachment, image stamp, appended document and builder
// image, the kinds in turn, and each of them after a call that failed. What a
// call writes from its source is the editor and builder batteries' claim.

import 'dart:convert';
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:pdf_manipulator/pdf_manipulator.dart';
import 'package:test/test.dart';

import '../../fixtures/handwritten.dart';
import '../../harness/extract_images.dart';
import '../../harness/render_pages.dart';
import '../../harness/test_source_sink.dart';
import '../../harness/timeouts.dart';

/// Bytes no op can read as an image or as a document.
final _garbage = Uint8List.fromList(const [1, 2, 3, 4, 5, 6, 7, 8]);

/// Pictures that differ in width and in colour, so each names itself.
const _colors = {
  11: [200, 10, 10],
  13: [10, 200, 10],
  17: [10, 10, 200],
};

Uint8List _picture(int width) {
  final [r, g, b] = _colors[width]!;
  final image = img.Image(width: width, height: width);
  img.fill(image, color: img.ColorRgb8(r, g, b));
  return img.encodePng(image);
}

const _files = {'a.txt': 'the first', 'b.txt': 'the second', 'c.txt': 'third'};

const _appended = ['DEF', 'GHI', 'JKL'];

PdfRect _slot(int i) => PdfRect(x: 20 + 50.0 * i, y: 60, width: 40, height: 40);

void registerHeldSourceTests(Pdf Function() createPdf) {
  group('held sources', () {
    Future<void> attach(PdfEditor editor, String name) =>
        editor.addAttachment(name, src(utf8.encode(_files[name]!)));

    Future<void> stamp(PdfEditor editor, int width) => editor.addImageStamp(
      src(_picture(width)),
      bounds: _slot(_colors.keys.toList().indexOf(width)),
      pages: const PdfPages.single(0),
    );

    Future<void> append(PdfEditor editor, String letters) => editor.appendPages(
      PdfInput(src(distinctPagesPdf(letters: letters, base: 100))),
    );

    /// A call that brings a source and fails on it.
    Future<void> failStamp(PdfEditor editor) => expectLater(
      editor.addImageStamp(
        src(_garbage),
        bounds: _slot(0),
        pages: const PdfPages.single(0),
      ),
      throwsA(isA<PdfEngineFailed>()),
    );

    Future<void> failAppend(PdfEditor editor) => expectLater(
      editor.appendPages(PdfInput(src(_garbage))),
      throwsA(isA<PdfError>()),
    );

    /// Runs [edit] on an editor of the three pages `ABC`, saves, and hands
    /// the saved document to [read].
    Future<void> saved(
      Future<void> Function(PdfEditor) edit,
      Future<void> Function(PdfDocument) read,
    ) async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(distinctPagesPdf())));
      final sink = TestSink();
      try {
        await edit(editor);
        await editor.save(sink);
      } finally {
        await editor.dispose();
      }
      final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
      try {
        await read(doc);
      } finally {
        await doc.dispose();
      }
    }

    Future<void> expectFiles(PdfDocument doc) async {
      for (final MapEntry(key: name, value: text) in _files.entries) {
        final extracted = TestSink();
        await doc.extractAttachment(name, extracted);
        expect(utf8.decode(extracted.takeBytes()), text, reason: name);
      }
    }

    /// The pictures of the first [pages] pages, each as its width and the
    /// colour of its first pixel.
    Future<List<String>> pictures(PdfDocument doc, PdfPages pages) async => [
      for (final found in await extractToMemory(doc, pages: pages))
        if (_colors.containsKey(found.image.width))
          () {
            final pixel = img.decodeImage(found.data)!.getPixel(0, 0);
            return '${found.image.width}: ${pixel.r} ${pixel.g} ${pixel.b}';
          }(),
    ];

    final every = [
      for (final MapEntry(key: width, value: rgb) in _colors.entries)
        '$width: ${rgb.join(' ')}',
    ];

    /// The stamps are annotations, so the first page is drawn and the middle
    /// of each slot read. At 72 dpi a point is a pixel, counted from the top
    /// of the 200 point page.
    Future<void> expectStamps(PdfDocument doc) async {
      final page = (await renderToMemory(
        doc,
        pages: const PdfPages.single(0),
        size: const PdfRenderSize.dpi(72),
      )).single;
      final drawn = img.decodeImage(page.data)!;
      expect([
        for (var i = 0; i < _colors.length; i++)
          () {
            final pixel = drawn.getPixel(40 + 50 * i, 120);
            return [pixel.r, pixel.g, pixel.b];
          }(),
      ], _colors.values.toList());
    }

    Future<void> expectAppended(PdfDocument doc) async {
      final letters = 'ABC${_appended.join()}';
      expect(doc.pageCount, letters.length);
      for (var i = 0; i < letters.length; i++) {
        expect(
          (await doc.text(pages: PdfPages.single(i))).trim(),
          'PAGE-${letters[i]}',
        );
      }
    }

    test('a merge of four documents holds each one once, in order', () async {
      final pdf = createPdf();
      final sink = TestSink();
      await pdf.merge([
        PdfInput(src(distinctPagesPdf())),
        for (final letters in _appended)
          PdfInput(src(distinctPagesPdf(letters: letters, base: 100))),
      ], sink);
      final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
      addTearDown(doc.dispose);
      await expectAppended(doc);
      await doc.dispose();
    }, timeout: t(2));

    for (final failing in [false, true]) {
      final after = failing ? ', each after a call that failed' : '';

      test('three attachments keep their own bytes$after', () async {
        await saved((editor) async {
          for (final name in _files.keys) {
            if (failing) await failStamp(editor);
            await attach(editor, name);
          }
        }, expectFiles);
      }, timeout: t(2));

      test('three image stamps keep their own pixels$after', () async {
        await saved((editor) async {
          for (final width in _colors.keys) {
            if (failing) await failStamp(editor);
            await stamp(editor, width);
          }
        }, expectStamps);
      }, timeout: t(2));

      test('three appended documents keep their own pages$after', () async {
        await saved((editor) async {
          for (final letters in _appended) {
            if (failing) await failAppend(editor);
            await append(editor, letters);
          }
        }, expectAppended);
      }, timeout: t(2));

      test('the kinds in turn keep their own sources$after', () async {
        final names = _files.keys.toList();
        final widths = _colors.keys.toList();
        await saved(
          (editor) async {
            for (var i = 0; i < 3; i++) {
              if (failing) await failAppend(editor);
              await append(editor, _appended[i]);
              if (failing) await failStamp(editor);
              await attach(editor, names[i]);
              await stamp(editor, widths[i]);
            }
          },
          (doc) async {
            await expectAppended(doc);
            await expectFiles(doc);
            await expectStamps(doc);
          },
        );
      }, timeout: t(2));

      test('three builder image pages keep their own pixels$after', () async {
        final pdf = createPdf();
        final builder = await pdf.build();
        final sink = TestSink();
        try {
          for (final width in _colors.keys) {
            if (failing) {
              await expectLater(
                builder.addImagePage(src(_garbage)),
                throwsA(isA<PdfError>()),
              );
            }
            await builder.addImagePage(src(_picture(width)));
          }
          await builder.save(sink);
        } finally {
          await builder.dispose();
        }
        final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
        addTearDown(doc.dispose);
        expect(doc.pageCount, 3);
        for (var i = 0; i < 3; i++) {
          expect(await pictures(doc, PdfPages.single(i)), [every[i]]);
        }
        await doc.dispose();
      }, timeout: t(2));

      test(
        'three images on a built page keep their own pixels$after',
        () async {
          final pdf = createPdf();
          final builder = await pdf.build();
          final sink = TestSink();
          try {
            final page = await builder.addPage();
            for (final (i, width) in _colors.keys.indexed) {
              if (failing) {
                await expectLater(
                  page.image(src(_garbage), _slot(i)),
                  throwsA(isA<PdfEngineFailed>()),
                );
              }
              await page.image(src(_picture(width)), _slot(i));
            }
            await builder.save(sink);
          } finally {
            await builder.dispose();
          }
          final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
          addTearDown(doc.dispose);
          expect(await pictures(doc, const PdfPages.single(0)), every);
          await doc.dispose();
        },
        timeout: t(2),
      );
    }
  });
}
