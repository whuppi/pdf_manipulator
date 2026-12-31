// CHARTER — this battery alone proves which page each per-page edit lands on
// once the editor's pages are no longer the source's: after a delete, a move
// and a merge, an edit of page `n` changes the page shown at `n` and no
// other, or is refused and changes nothing. What each edit writes there is
// the editor battery's claim, not this one's. No edit inserts a page: a
// merge appends them.

import 'dart:typed_data';

import 'package:pdf_manipulator/pdf_manipulator.dart';
import 'package:test/test.dart';

import '../../fixtures/handwritten.dart';
import '../../harness/test_source_sink.dart';
import '../../harness/timeouts.dart';

/// One per-page edit, on the page at `n` of the editor.
typedef _Edit = Future<void> Function(PdfEditor editor, int n);

const _corner = PdfRect(x: 30, y: 120, width: 60, height: 30);
const _overText = PdfRect(x: 10, y: 90, width: 120, height: 30);

/// The edits of one page. The ones in [_onMerged] also edit a page that came
/// from a merge; the others refuse it.
final _edits = <String, _Edit>{
  'rotatePages': (e, n) =>
      e.rotatePages(pages: PdfPages.single(n), by: PdfRotation.r90),
  'setMediaBox': (e, n) => e.setMediaBox(
    const PdfRect(x: 0, y: 0, width: 150, height: 150),
    pages: PdfPages.single(n),
  ),
  'setCropBox': (e, n) => e.setCropBox(
    const PdfRect(x: 0, y: 0, width: 140, height: 140),
    pages: PdfPages.single(n),
  ),
  'watermark over': (e, n) => e.addWatermark('OVER', pages: PdfPages.single(n)),
  'watermark under': (e, n) => e.addWatermark(
    'UNDER',
    pages: PdfPages.single(n),
    layer: PdfWatermarkLayer.background,
  ),
  'addStamp': (e, n) =>
      e.addStamp(PdfStamp.approved, bounds: _corner, pages: PdfPages.single(n)),
  'addImageStamp': (e, n) => e.addImageStamp(
    src(minimalPng),
    bounds: _corner,
    pages: PdfPages.single(n),
  ),
  'flattenForms': (e, n) => e.flattenForms(pages: PdfPages.single(n)),
  'flattenAnnotations': (e, n) =>
      e.flattenAnnotations(pages: PdfPages.single(n)),
  'redact': (e, n) => e.redact(n, const [_overText]),
  'markRedaction and apply': (e, n) async {
    await e.markRedaction(n, const [_overText]);
    expect(await e.redactionCount(n), 1, reason: 'counted where it was marked');
    await e.applyRedactions();
  },
  'setImageBounds': (e, n) async {
    final image = (await e.pageImages(n)).single;
    await e.setImageBounds(
      n,
      image,
      const PdfRect(x: 100, y: 100, width: 30, height: 30),
    );
  },
};

const _onMerged = {'rotatePages', 'setMediaBox', 'setCropBox'};

/// The edits that add to a page and take nothing from it.
const _adds = {'watermark over', 'addStamp', 'addImageStamp'};

/// The annotations a page's description lists, one by one.
List<String> _notes(String page) {
  final line = page.split('\n').firstWhere((l) => l.startsWith('notes '));
  return line.substring('notes ['.length, line.length - 1).split(', ');
}

/// The changes of the page order, each with the letters it leaves and the
/// index to edit.
final _orders =
    <
      ({
        String name,
        Future<void> Function(PdfEditor) apply,
        String left,
        int n,
      })
    >[
      (name: 'as opened', apply: (e) async {}, left: 'ABC', n: 1),
      (
        name: 'after a delete',
        apply: (e) => e.removePages(const PdfPages.single(0)),
        left: 'BC',
        n: 0,
      ),
      (
        name: 'after a move',
        apply: (e) => e.movePage(from: 2, to: 0),
        left: 'CAB',
        n: 0,
      ),
      (
        name: 'on a source page after a delete and a merge',
        apply: (e) async {
          await e.removePages(const PdfPages.single(0));
          await e.appendPages(
            PdfInput(src(distinctPagesPdf(letters: 'DEF', base: 100))),
          );
        },
        left: 'BCDEF',
        n: 1,
      ),
      (
        name: 'on a merged page',
        apply: (e) async {
          await e.removePages(const PdfPages.single(0));
          await e.appendPages(
            PdfInput(src(distinctPagesPdf(letters: 'DEF', base: 100))),
          );
        },
        left: 'BCDEF',
        n: 3,
      ),
    ];

void registerPageNumberTests(Pdf Function() createPdf) {
  group('page numbers', () {
    /// What a reader sees of each page of [bytes].
    Future<List<String>> pages(Uint8List bytes) async {
      final doc = await createPdf().open(PdfInput(src(bytes)));
      final editor = await createPdf().edit(PdfInput(src(bytes)));
      try {
        final infos = await doc.pageInfo();
        return [
          for (var i = 0; i < doc.pageCount; i++)
            [
              'size ${infos[i].mediaBox} crop ${infos[i].cropBox} turn ${infos[i].rotation}',
              'text ${(await doc.text(pages: PdfPages.single(i))).trim()}',
              'notes ${[for (final a in await doc.annotations(i)) '${a.subtypeName} ${a.contents} ${a.fieldName}']}',
              'images ${[for (final p in await editor.pageImages(i)) p.bounds]}',
            ].join('\n'),
        ];
      } finally {
        await editor.dispose();
        await doc.dispose();
      }
    }

    Future<Uint8List> saved(Future<void> Function(PdfEditor) edit) async {
      final editor = await createPdf().edit(PdfInput(src(distinctPagesPdf())));
      try {
        await edit(editor);
        final sink = TestSink();
        await editor.save(sink);
        return sink.takeBytes();
      } finally {
        await editor.dispose();
      }
    }

    for (final order in _orders) {
      // The height says which page of which document it is. The pages opened
      // are turned by their place; the appended ones are upright.
      final letter = order.left[order.n];
      final of = 'ABC'.contains(letter) ? 'ABC' : 'DEF';
      final height = (of == 'ABC' ? 200 : 300) + 10 * of.indexOf(letter);
      final turn = of == 'ABC' ? of.indexOf(letter) : 0;

      /// An editor of the turned pages in this order.
      Future<PdfEditorHandle> turned() async {
        final editor = await createPdf().edit(
          PdfInput(src(distinctPagesPdf(turned: true))),
        );
        addTearDown(editor.dispose);
        await order.apply(editor);
        return editor;
      }

      test('pageInfo ${order.name} reads the page it was asked for', () async {
        final editor = await turned();
        try {
          final info = (await editor.pageInfo(
            pages: PdfPages.single(order.n),
          )).single;
          expect(info.height, height);
          expect(info.rotation, PdfRotation.values[turn]);
        } finally {
          await editor.dispose();
        }
      }, timeout: t(2));

      test('a turn ${order.name} starts from the page\'s own', () async {
        final editor = await turned();
        final sink = TestSink();
        try {
          await editor.rotatePages(
            pages: PdfPages.single(order.n),
            by: PdfRotation.r90,
          );
          await editor.save(sink);
        } finally {
          await editor.dispose();
        }
        final doc = await createPdf().open(PdfInput(src(sink.takeBytes())));
        addTearDown(doc.dispose);
        expect(
          (await doc.pageInfo())[order.n].rotation,
          PdfRotation.values[(turn + 1) % 4],
        );
        await doc.dispose();
      }, timeout: t(2));

      final merged = order.name == 'on a merged page';
      for (final MapEntry(key: name, value: edit) in _edits.entries) {
        test('$name ${order.name} lands on the page it was given', () async {
          final before = await pages(await saved(order.apply));
          if (merged && !_onMerged.contains(name)) {
            final after = await pages(
              await saved((editor) async {
                await order.apply(editor);
                await expectLater(
                  edit(editor, order.n),
                  throwsA(isA<PdfUnsupported>()),
                );
              }),
            );
            expect(after, before, reason: 'a refused edit changes nothing');
            return;
          }
          final after = await pages(
            await saved((editor) async {
              await order.apply(editor);
              await edit(editor, order.n);
            }),
          );
          expect(after, hasLength(before.length));
          expect(
            [
              for (var i = 0; i < before.length; i++)
                if (after[i] != before[i]) order.left[i],
            ],
            [order.left[order.n]],
            reason: 'the pages that changed',
          );
          if (_adds.contains(name)) {
            expect(
              _notes(after[order.n]),
              containsAll(_notes(before[order.n])),
              reason: 'what was on the page is still on it',
            );
          }
        }, timeout: t(5));
      }
    }

    // The pages of this document draw the same forms and look alike, so only
    // the page order says which one an edit of an image in a form reached.
    test(
      'an image a form draws is moved on the page it was given after a move',
      () async {
        final editor = await createPdf().edit(PdfInput(src(formImagesPdf)));
        addTearDown(editor.dispose);
        await editor.movePage(from: 1, to: 0);
        const target = PdfRect(x: 250, y: 260, width: 40, height: 40);
        final image = (await editor.pageImages(
          0,
        )).firstWhere((i) => i.name == 'Im1');
        await editor.setImageBounds(0, image, target);
        final sink = TestSink();
        await editor.save(sink);
        await editor.dispose();
        final saved = await createPdf().edit(PdfInput(src(sink.takeBytes())));
        addTearDown(saved.dispose);
        Future<PdfRect> im1(int page) async => (await saved.pageImages(
          page,
        )).singleWhere((i) => i.name == 'Im1').bounds;
        expect((await im1(0)).x, closeTo(250, 0.5));
        expect((await im1(1)).x, closeTo(10, 0.5));
        await saved.dispose();
      },
      timeout: t(2),
    );
  });
}
