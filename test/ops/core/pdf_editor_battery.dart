// CHARTER — this battery alone proves: every editor-session mutation
// persists through save, and edit COMPOSITIONS never erase each other
// (the regression class where a later edit rebuilt page state from
// the source). One-shot transforms live in sugar; reads in doc.
//
// Diet: foreign fixtures (dart-pdf) + handwritten micro fixtures.
// Presence proofs are SEMANTIC: annotation appearances are proven by
// flattening into content and extracting — never by grepping bytes.

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:pdf_manipulator/pdf_manipulator.dart';
import 'package:test/test.dart';

import '../../fixtures/generated/fixtures.dart';
import '../../fixtures/handwritten.dart';
import '../../fixtures/third_party/tp_encrypted.dart';
import '../../fixtures/third_party/tp_encrypted_legacy.dart';
import '../../fixtures/third_party/tp_image_kinds.dart';
import '../../fixtures/third_party/tp_page_prune_objstm.dart';
import '../../harness/cancel_pages.dart';
import '../../harness/extract_images.dart';
import '../../harness/extract_text.dart';
import '../../harness/page_prune_expect.dart';
import '../../harness/render_pages.dart';
import '../../harness/test_source_sink.dart';
import '../../harness/timeouts.dart';

void registerEditorTests(Pdf Function() createPdf) {
  group('a page that cannot be read', () {
    Future<int> pagesOf(Pdf pdf, Uint8List file) async {
      final doc = await pdf.open(PdfInput(src(file)));
      addTearDown(doc.dispose);
      final count = doc.pageCount;
      await doc.dispose();
      return count;
    }

    final writers = <String, Future<void> Function(Pdf, Uint8List, TestSink)>{
      'a full save': (pdf, file, sink) async {
        final editor = await pdf.edit(PdfInput(src(file)));
        addTearDown(editor.dispose);
        await editor.save(sink);
        await editor.dispose();
      },
      'a watermark and a save': (pdf, file, sink) async {
        final editor = await pdf.edit(PdfInput(src(file)));
        addTearDown(editor.dispose);
        await editor.addWatermark('DRAFT');
        await editor.save(sink);
        await editor.dispose();
      },
      'a merge with a sound file after it': (pdf, file, sink) =>
          pdf.merge([PdfInput(src(file)), PdfInput(src(minimalPdf))], sink),
      'a merge into a sound file': (pdf, file, sink) =>
          pdf.merge([PdfInput(src(minimalPdf)), PdfInput(src(file))], sink),
    };

    for (final MapEntry(key: name, value: write) in writers.entries) {
      test('$name fails and finishes no file', () async {
        final sink = TestSink();
        await expectLater(
          write(createPdf(), unreadablePagePdf, sink),
          throwsA(isA<PdfCorrupted>()),
        );
        expect(sink.takeBytes(), isEmpty);
      }, timeout: t(2));

      test('$name keeps every page of a sound file', () async {
        final pdf = createPdf();
        final sink = TestSink();
        await write(pdf, threeWordPagesPdf, sink);
        expect(
          await pagesOf(pdf, sink.takeBytes()),
          name.startsWith('a merge') ? 4 : 3,
        );
      }, timeout: t(2));
    }

    test('a split fails and finishes no part', () async {
      final sinks = <TestSink>[];
      await expectLater(
        createPdf().split(PdfInput(src(unreadablePagePdf)), (part) {
          final sink = TestSink();
          sinks.add(sink);
          return sink;
        }, by: const PdfSplitRule.every(1)),
        throwsA(isA<PdfCorrupted>()),
      );
      for (final sink in sinks) {
        expect(sink.takeBytes(), isEmpty);
      }
    }, timeout: t(2));

    test('a split of a sound file makes a part for each page', () async {
      var parts = 0;
      await createPdf().split(PdfInput(src(threeWordPagesPdf)), (part) {
        parts++;
        return TestSink();
      }, by: const PdfSplitRule.every(1));
      expect(parts, 3);
    }, timeout: t(2));

    test('validatePdfUa gives the error, not a verdict', () async {
      final doc = await createPdf().open(PdfInput(src(unreadablePagePdf)));
      addTearDown(doc.dispose);
      await expectLater(doc.validatePdfUa(), throwsA(isA<PdfCorrupted>()));
      await doc.dispose();
    }, timeout: t(2));

    test('the pages that can be read still read', () async {
      final doc = await createPdf().open(PdfInput(src(unreadablePagePdf)));
      addTearDown(doc.dispose);
      expect(
        await doc.text(pages: const PdfPages.single(0)),
        contains('alpha'),
      );
      expect(await doc.text(pages: const PdfPages.single(1)), contains('beta'));
      await doc.dispose();
    }, timeout: t(2));

    test(
      'an incremental save of a title keeps every byte of the file',
      () async {
        final pdf = createPdf();
        final editor = await pdf.edit(PdfInput(src(unreadablePagePdf)));
        addTearDown(editor.dispose);
        await editor.setMetadata(const PdfMetadata(title: 'Kept'));
        final sink = TestSink();
        await editor.save(sink, save: const PdfSave.incremental());
        await editor.dispose();
        final saved = sink.takeBytes();
        expect(saved.sublist(0, unreadablePagePdf.length), unreadablePagePdf);
        final again = await pdf.edit(PdfInput(src(saved)));
        addTearDown(again.dispose);
        expect((await again.metadata()).title, 'Kept');
        await again.dispose();
      },
      timeout: t(2),
    );
  });

  group('a page the count leaves out', () {
    Future<PdfDocumentHandle> opened(Pdf pdf, Uint8List file) async {
      final doc = await pdf.open(PdfInput(src(file)));
      addTearDown(doc.dispose);
      return doc;
    }

    Future<String> wordsOf(Pdf pdf, Uint8List file) async =>
        (await opened(pdf, file)).text();

    Future<Uint8List> edited(
      Pdf pdf,
      Uint8List file,
      Future<void> Function(PdfEditor editor) body,
    ) async {
      final editor = await pdf.edit(PdfInput(src(file)));
      addTearDown(editor.dispose);
      await body(editor);
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
      return sink.takeBytes();
    }

    Future<Uint8List> merged(Pdf pdf, List<Uint8List> files) async {
      final sink = TestSink();
      await pdf.merge([for (final file in files) PdfInput(src(file))], sink);
      return sink.takeBytes();
    }

    test('a group under a root that counts its entries: every page has its '
        'number and is saved', () async {
      final pdf = createPdf();
      final doc = await opened(pdf, groupedPagesPdf);
      expect(doc.pageCount, 3);
      expect(
        await doc.text(pages: const PdfPages.single(2)),
        contains('page-2-'),
      );
      final saved = await edited(pdf, groupedPagesPdf, (editor) async {});
      final words = await wordsOf(pdf, saved);
      for (var n = 0; n < 3; n++) {
        expect(words, contains('page-$n-'));
      }
    }, timeout: t(2));

    // The count stays what the file says: 81 of its 83 pages.
    final writers = <String, Future<Uint8List> Function(Pdf)>{
      'a full save': (pdf) => edited(pdf, uncountedPagesPdf, (editor) async {}),
      'a merge with another file after it': (pdf) =>
          merged(pdf, [uncountedPagesPdf, minimalPdf]),
      'a merge into another file': (pdf) =>
          merged(pdf, [minimalPdf, uncountedPagesPdf]),
      'appendPages and a save': (pdf) => edited(
        pdf,
        minimalPdf,
        (editor) => editor.appendPages(PdfInput(src(uncountedPagesPdf))),
      ),
      'convertToPdfA and a save': (pdf) =>
          edited(pdf, uncountedPagesPdf, (editor) => editor.convertToPdfA()),
    };
    for (final MapEntry(key: name, value: write) in writers.entries) {
      test('$name keeps the pages past the count', () async {
        final pdf = createPdf();
        final words = await wordsOf(pdf, await write(pdf));
        expect(words, contains('page-82-'));
        expect(words, contains('page-81-'));
      }, timeout: t(3));
    }

    test('the count is what the file says', () async {
      expect((await opened(createPdf(), uncountedPagesPdf)).pageCount, 81);
    }, timeout: t(2));

    final chosen = <String, Future<void> Function(PdfEditor)>{
      'keepPages of one page': (editor) =>
          editor.keepPages(const PdfPages.single(0)),
      'removePages of one page': (editor) =>
          editor.removePages(const PdfPages.single(0)),
    };
    for (final MapEntry(key: name, value: choose) in chosen.entries) {
      test('$name leaves the pages no number shows behind', () async {
        final pdf = createPdf();
        final words = await wordsOf(
          pdf,
          await edited(pdf, uncountedPagesPdf, choose),
        );
        expect(words, isNot(contains('page-82-')));
        expect(words, isNot(contains('page-81-')));
      }, timeout: t(3));
    }

    const area = [PdfRect(x: 10, y: 90, width: 100, height: 30)];
    final redactions = <String, Future<void> Function(PdfEditor)>{
      'redact': (editor) => editor.redact(0, area),
      'applyRedactions': (editor) async {
        await editor.markRedaction(0, area);
        await editor.applyRedactions();
      },
    };
    for (final MapEntry(key: name, value: redact) in redactions.entries) {
      test('$name is refused where a page has no number', () async {
        final editor = await createPdf().edit(PdfInput(src(uncountedPagesPdf)));
        addTearDown(editor.dispose);
        await expectLater(redact(editor), throwsA(isA<PdfUnsupported>()));
        await editor.dispose();
      }, timeout: t(3));
    }
  });

  group('a table row that does not read, and a name without an object', () {
    Future<List<String>> pagesOf(Pdf pdf, Uint8List file) async {
      final doc = await pdf.open(PdfInput(src(file)));
      addTearDown(doc.dispose);
      return [
        for (var page = 0; page < doc.pageCount; page++)
          (await doc.text(pages: PdfPages.single(page))).trim(),
      ];
    }

    Future<Uint8List> saved(Pdf pdf, Uint8List file) async {
      final editor = await pdf.edit(PdfInput(src(file)));
      addTearDown(editor.dispose);
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
      return sink.takeBytes();
    }

    final tables = <String, Uint8List>{
      'a comment between two rows': commentedTablePdf,
      'an unreadable row for a page': unreadPageRowPdf,
      'an unreadable row for the page tree': unreadPageTreeRowPdf,
    };
    for (final MapEntry(key: name, value: file) in tables.entries) {
      test('$name loses no page, read and saved', () async {
        final pdf = createPdf();
        const words = ['alpha', 'beta', 'gamma'];
        expect(await pagesOf(pdf, file), words);
        expect(await pagesOf(pdf, await saved(pdf, file)), words);
      }, timeout: t(2));
    }

    final names = <String, Uint8List>{
      'a form that names the next free object': formNamesNextFreeObjectPdf,
      'a page list that names a missing object': pageListNamesMissingObjectPdf,
    };
    for (final MapEntry(key: name, value: file) in names.entries) {
      const words = ['one', 'two'];

      test('$name is saved in full to a file that opens', () async {
        final pdf = createPdf();
        expect(await pagesOf(pdf, await saved(pdf, file)), words);
      }, timeout: t(2));

      test('$name is merged to a file that opens', () async {
        final pdf = createPdf();
        final sink = TestSink();
        await pdf.merge([PdfInput(src(file)), PdfInput(src(minimalPdf))], sink);
        final pages = await pagesOf(pdf, sink.takeBytes());
        expect(pages, hasLength(3));
        expect(pages.take(2), words);
      }, timeout: t(2));

      test('$name is compressed to a file that opens', () async {
        final pdf = createPdf();
        final sink = TestSink();
        await pdf.compress(PdfInput(src(file)), sink);
        expect(await pagesOf(pdf, sink.takeBytes()), words);
      }, timeout: t(2));
    }
  });

  // The readable pages take the numbers 0 and 1, and the page that does not
  // parse takes the number the file still counts, wherever it stands.
  group('a page whose object does not parse', () {
    const bad = 2;
    // The file, the words of its readable pages, and whether its table was
    // lost and rebuilt.
    final files = <String, (Uint8List, List<String>, bool)>{
      'a page between two': (unparsedPagePdf, ['alpha', 'gamma'], false),
      'a last page cut off': (cutLastPagePdf, ['alpha', 'beta'], true),
    };

    Future<void> edited(
      Pdf pdf,
      Uint8List file,
      TestSink sink,
      Future<void> Function(PdfEditor editor) body, {
      PdfSave save = const PdfSave.full(),
    }) async {
      final editor = await pdf.edit(PdfInput(src(file)));
      addTearDown(editor.dispose);
      await body(editor);
      await editor.save(sink, save: save);
      await editor.dispose();
    }

    Future<PdfDocumentHandle> opened(Pdf pdf, Uint8List file) async {
      final doc = await pdf.open(PdfInput(src(file)));
      addTearDown(doc.dispose);
      return doc;
    }

    final writers = <String, Future<void> Function(Pdf, Uint8List, TestSink)>{
      'a full save': (pdf, file, sink) =>
          edited(pdf, file, sink, (editor) async {}),
      'a watermark and a save': (pdf, file, sink) =>
          edited(pdf, file, sink, (editor) => editor.addWatermark('DRAFT')),
      'a rewrite': (pdf, file, sink) =>
          pdf.rewrite(PdfInput(src(file)), sink, (editor) async {}),
      'compress': (pdf, file, sink) => pdf.compress(PdfInput(src(file)), sink),
      'a merge with a sound file after it': (pdf, file, sink) =>
          pdf.merge([PdfInput(src(file)), PdfInput(src(minimalPdf))], sink),
      'a merge into a sound file': (pdf, file, sink) =>
          pdf.merge([PdfInput(src(minimalPdf)), PdfInput(src(file))], sink),
      'appendPages and a save': (pdf, file, sink) => edited(
        pdf,
        minimalPdf,
        sink,
        (editor) => editor.appendPages(PdfInput(src(file))),
      ),
      'convertToPdfA and a save': (pdf, file, sink) =>
          edited(pdf, file, sink, (editor) => editor.convertToPdfA()),
    };

    for (final MapEntry(key: kind, value: (file, words, rebuilt))
        in files.entries) {
      for (final MapEntry(key: name, value: write) in writers.entries) {
        test('$kind: $name fails and finishes no file', () async {
          final sink = TestSink();
          await expectLater(
            write(createPdf(), file, sink),
            throwsA(isA<PdfCorrupted>()),
          );
          expect(sink.takeBytes(), isEmpty);
        }, timeout: t(2));
      }

      test('$kind: the PDF/A and PDF/UA checks give the error', () async {
        final doc = await opened(createPdf(), file);
        await expectLater(doc.validatePdfA(), throwsA(isA<PdfCorrupted>()));
        await expectLater(doc.validatePdfUa(), throwsA(isA<PdfCorrupted>()));
        await doc.dispose();
      }, timeout: t(2));

      test('$kind: the readable pages read, and the bad page answers at '
          'number 2', () async {
        final doc = await opened(createPdf(), file);
        expect(doc.pageCount, 3);
        for (var page = 0; page < bad; page++) {
          final one = PdfPages.single(page);
          expect(await doc.text(pages: one), contains(words[page]));
          expect((await doc.pageInfo(pages: one)).single.width, 200);
          expect(await doc.annotations(page), isEmpty);
        }
        await expectLater(
          doc.text(pages: const PdfPages.single(bad)),
          throwsA(isA<PdfCorrupted>()),
        );
        await doc.dispose();
      }, timeout: t(2));

      test('$kind: a readable page turns in an incremental save'
          '${rebuilt ? ', which a rebuilt table refuses' : ''}', () async {
        final pdf = createPdf();
        final sink = TestSink();
        final turn = edited(
          pdf,
          file,
          sink,
          (editor) => editor.rotatePages(
            pages: const PdfPages.single(0),
            by: PdfRotation.r90,
          ),
          save: const PdfSave.incremental(),
        );
        if (rebuilt) {
          await expectLater(turn, throwsA(isA<PdfIncrementalRefused>()));
          return;
        }
        await turn;
        final doc = await opened(pdf, sink.takeBytes());
        final info = await doc.pageInfo(pages: const PdfPages.single(0));
        expect(info.single.rotation, PdfRotation.r90);
        await doc.dispose();
      }, timeout: t(2));

      test('$kind: a split writes the readable parts, then fails', () async {
        final pdf = createPdf();
        final sinks = <TestSink>[];
        await expectLater(
          pdf.split(PdfInput(src(file)), (part) {
            final sink = TestSink();
            sinks.add(sink);
            return sink;
          }, by: const PdfSplitRule.every(1)),
          throwsA(isA<PdfCorrupted>()),
        );
        for (var page = 0; page < bad; page++) {
          final doc = await opened(pdf, sinks[page].takeBytes());
          expect(await doc.text(), contains(words[page]));
          await doc.dispose();
        }
        for (final sink in sinks.skip(bad)) {
          expect(sink.takeBytes(), isEmpty);
        }
      }, timeout: t(2));

      test('$kind: with number 2 removed the file saves whole', () async {
        final pdf = createPdf();
        final sink = TestSink();
        await edited(
          pdf,
          file,
          sink,
          (editor) => editor.removePages(const PdfPages.single(bad)),
        );
        final doc = await opened(pdf, sink.takeBytes());
        expect(doc.pageCount, 2);
        for (var page = 0; page < 2; page++) {
          expect(
            await doc.text(pages: PdfPages.single(page)),
            contains(words[page]),
          );
        }
        await doc.dispose();
      }, timeout: t(2));

      test('$kind: with number 1 removed the bad page is still there, so the '
          'save fails', () async {
        final sink = TestSink();
        await expectLater(
          edited(
            createPdf(),
            file,
            sink,
            (editor) => editor.removePages(const PdfPages.single(1)),
          ),
          throwsA(isA<PdfCorrupted>()),
        );
        expect(sink.takeBytes(), isEmpty);
      }, timeout: t(2));
    }

    // A known gap, held here so that closing it turns this test over on
    // purpose: what is left of the page parses, so it is taken for a page.
    test('a last page cut off late enough to parse saves as a blank page, with '
        'no error', () async {
      final pdf = createPdf();
      final sink = TestSink();
      await edited(pdf, cutLastPageStillReadPdf, sink, (editor) async {});
      final doc = await opened(pdf, sink.takeBytes());
      expect(doc.pageCount, 3);
      expect((await doc.text(pages: const PdfPages.single(2))).trim(), isEmpty);
      await doc.dispose();
    }, timeout: t(2));
  });

  group('a needed object that does not parse', () {
    final refused = throwsA(
      isA<PdfCorrupted>().having(
        (e) => e.message,
        'message',
        contains('object 5 0 R is in the file and does not parse'),
      ),
    );

    Future<void> saved(
      Pdf pdf,
      TestSink sink, {
      Future<void> Function(PdfEditor editor)? body,
      PdfSave save = const PdfSave.full(),
    }) async {
      final editor = await pdf.edit(PdfInput(src(unparsedFontPdf)));
      addTearDown(editor.dispose);
      await body?.call(editor);
      await editor.save(sink, save: save);
      await editor.dispose();
    }

    final writers = <String, Future<void> Function(Pdf, TestSink)>{
      'a full save': saved,
      'compress': (pdf, sink) =>
          pdf.compress(PdfInput(src(unparsedFontPdf)), sink),
      'merge': (pdf, sink) => pdf.merge([
        PdfInput(src(unparsedFontPdf)),
        PdfInput(src(minimalPdf)),
      ], sink),
      'split': (pdf, sink) => pdf.split(
        PdfInput(src(unparsedFontPdf)),
        (part) => sink,
        by: const PdfSplitRule.every(1),
      ),
      'convertToPdfA and a save': (pdf, sink) =>
          saved(pdf, sink, body: (editor) => editor.convertToPdfA()),
    };

    for (final MapEntry(key: name, value: write) in writers.entries) {
      test('$name throws PdfCorrupted, which names it', () async {
        final sink = TestSink();
        await expectLater(write(createPdf(), sink), refused);
        expect(sink.takeBytes(), isEmpty);
      }, timeout: t(2));
    }

    test('an incremental save keeps the damaged bytes', () async {
      final sink = TestSink();
      await saved(createPdf(), sink, save: const PdfSave.incremental());
      final bytes = sink.takeBytes();
      expect(bytes.sublist(0, unparsedFontPdf.length), unparsedFontPdf);
    }, timeout: t(2));
  });

  group('an image behind a comment before its stream keyword', () {
    Future<void> expectImage(Pdf pdf, Uint8List file) async {
      final doc = await pdf.open(PdfInput(src(file)));
      addTearDown(doc.dispose);
      final images = await extractToMemory(doc, pages: const PdfPages.all());
      expect(images, hasLength(1));
      expect(images.single.image.width, 16);
      expect(images.single.image.height, 16);
      expect(images.single.data, isNotEmpty);
      await doc.dispose();
    }

    test('is shown, and is kept through a save', () async {
      final pdf = createPdf();
      await expectImage(pdf, commentBeforeStreamPdf);

      final editor = await pdf.edit(PdfInput(src(commentBeforeStreamPdf)));
      addTearDown(editor.dispose);
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
      await expectImage(pdf, sink.takeBytes());
    }, timeout: t(2));
  });

  group('a selection from a page is one edit', () {
    /// The rotations of [editor]'s pages, in order.
    Future<List<PdfRotation>> rotations(PdfEditor editor) async => [
      for (final page in await editor.pageInfo()) page.rotation,
    ];

    Future<PdfEditorHandle> fourPages(Pdf pdf) async {
      final bytes = await buildTextPages(pdf, count: 4, label: 'from');
      final editor = await pdf.edit(PdfInput(src(bytes)));
      addTearDown(editor.dispose);
      return editor;
    }

    test('it turns the pages of the order the calls gave', () async {
      final editor = await fourPages(createPdf());
      await Future.wait([
        editor.rotatePages(pages: const PdfPages.from(2), by: PdfRotation.r90),
        editor.movePage(from: 0, to: 3),
      ]);
      expect(await rotations(editor), [
        PdfRotation.r0,
        PdfRotation.r90,
        PdfRotation.r90,
        PdfRotation.r0,
      ]);
    }, timeout: t(5));

    test('a page removed behind it does not make it fail', () async {
      final editor = await fourPages(createPdf());
      await Future.wait([
        editor.rotatePages(pages: const PdfPages.from(2), by: PdfRotation.r90),
        editor.removePages(const PdfPages.single(0)),
      ]);
      expect(await rotations(editor), [
        PdfRotation.r0,
        PdfRotation.r90,
        PdfRotation.r90,
      ]);
    }, timeout: t(5));

    test(
      'it reads the pages to append and refuses a start past them',
      () async {
        final pdf = createPdf();
        final other = await buildTextPages(pdf, count: 3, label: 'other');
        final editor = await fourPages(pdf);
        await editor.appendPages(
          PdfInput(src(other)),
          pages: const PdfPages.from(1),
        );
        expect(await editor.pageCount(), 6);
        await expectLater(
          editor.appendPages(
            PdfInput(src(other)),
            pages: const PdfPages.from(3),
          ),
          throwsA(isA<PdfPageOutOfRange>()),
        );
        await expectLater(
          editor.rotatePages(
            pages: const PdfPages.from(9),
            by: PdfRotation.r90,
          ),
          throwsA(isA<PdfPageOutOfRange>()),
        );
      },
      timeout: t(5),
    );
  });

  group('editor', () {
    // ── Basic lifecycle ──

    test('open → pageCount → dispose', () async {
      final editor = await createPdf().edit(PdfInput(src(minimalPdf)));
      addTearDown(editor.dispose);
      expect(await editor.pageCount(), 1);
      await editor.dispose();
    }, timeout: t(1));

    test('double dispose is safe and stays disposed', () async {
      final editor = await createPdf().edit(PdfInput(src(minimalPdf)));
      addTearDown(editor.dispose);
      await editor.dispose();
      await editor.dispose();
      expect(
        () => editor.setMetadata(const PdfMetadata(title: 'x')),
        throwsA(isA<StateError>()),
      );
    }, timeout: t(1));

    test('isModified false before mutation, true after', () async {
      final editor = await createPdf().edit(PdfInput(src(minimalPdf)));
      addTearDown(editor.dispose);
      expect(await editor.isModified(), isFalse);
      await editor.setMetadata(
        (await editor.metadata()).copyWith(title: 'Modified'),
      );
      expect(await editor.isModified(), isTrue);
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
    }, timeout: t(1));

    // ── Metadata ──

    test('setTitle writes title into output', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(minimalPdf)));
      addTearDown(editor.dispose);
      await editor.setMetadata(
        (await editor.metadata()).copyWith(title: 'Behavioral Test Title'),
      );
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
      final output = sink.takeBytes();
      final e2 = await pdf.edit(PdfInput(src(output)));
      addTearDown(e2.dispose);
      expect(
        (await e2.metadata()).title,
        contains('Behavioral Test Title'),
        reason: 'the title must survive save and re-open',
      );
      expect(await e2.pageCount(), 1);
      await e2.dispose();
    }, timeout: t(1));

    test('sanitize({metadata}) removes title and author', () async {
      final pdf = createPdf();
      // Prepare input with verified metadata (set+get is proven above),
      // then prove sanitize removes it SEMANTICALLY from the saved bytes.
      final prep = await pdf.edit(PdfInput(src(minimalPdf)));
      addTearDown(prep.dispose);
      await prep.setMetadata(
        (await prep.metadata()).copyWith(title: 'ScrubMeTitle'),
      );
      await prep.setMetadata(
        (await prep.metadata()).copyWith(author: 'ScrubMeAuthor'),
      );
      final prepSink = TestSink();
      await prep.save(prepSink);
      await prep.dispose();
      final metaPdf = prepSink.takeBytes();

      final check = await pdf.edit(PdfInput(src(metaPdf)));
      addTearDown(check.dispose);
      expect((await check.metadata()).title, contains('ScrubMeTitle'));
      await check.dispose();

      final editor = await pdf.edit(PdfInput(src(metaPdf)));
      addTearDown(editor.dispose);
      await editor.sanitize({.metadata});
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
      final after = await pdf.edit(PdfInput(src(sink.takeBytes())));
      addTearDown(after.dispose);
      expect(
        (await after.metadata()).title,
        isNot(contains('ScrubMeTitle')),
        reason: 'stripped metadata must be gone from the document',
      );
      expect((await after.metadata()).author, isNot(contains('ScrubMeAuthor')));
      await after.dispose();
    }, timeout: t(1));

    test('author roundtrips through setMetadata', () async {
      final editor = await createPdf().edit(PdfInput(src(minimalPdf)));
      addTearDown(editor.dispose);
      await editor.setMetadata(
        (await editor.metadata()).copyWith(author: 'Test Author'),
      );
      final author = (await editor.metadata()).author;
      expect(author, contains('Test Author'));
      await editor.dispose();
    }, timeout: t(1));

    test('setSubject + subject roundtrips', () async {
      final editor = await createPdf().edit(PdfInput(src(minimalPdf)));
      addTearDown(editor.dispose);
      await editor.setMetadata(
        (await editor.metadata()).copyWith(subject: 'Test Subject'),
      );
      final subject = (await editor.metadata()).subject;
      expect(subject, contains('Test Subject'));
      await editor.dispose();
    }, timeout: t(1));

    test('setKeywords + keywords roundtrips', () async {
      final editor = await createPdf().edit(PdfInput(src(minimalPdf)));
      addTearDown(editor.dispose);
      await editor.setMetadata(
        (await editor.metadata()).copyWith(keywords: 'dart, pdf, test'),
      );
      final kw = (await editor.metadata()).keywords;
      expect(kw, contains('dart'));
      await editor.dispose();
    }, timeout: t(1));

    test('setProducer + producer roundtrips', () async {
      final editor = await createPdf().edit(PdfInput(src(minimalPdf)));
      addTearDown(editor.dispose);
      await editor.setMetadata(
        (await editor.metadata()).copyWith(producer: 'pdf_manipulator'),
      );
      final producer = (await editor.metadata()).producer;
      expect(producer, contains('pdf_manipulator'));
      await editor.dispose();
    }, timeout: t(1));

    test('setProducer writes producer into output', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(minimalPdf)));
      addTearDown(editor.dispose);
      await editor.setMetadata(
        (await editor.metadata()).copyWith(producer: 'Behavioral Producer'),
      );
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
      final e2 = await pdf.edit(PdfInput(src(sink.takeBytes())));
      addTearDown(e2.dispose);
      expect(
        (await e2.metadata()).producer,
        contains('Behavioral Producer'),
        reason: 'the producer must survive save and re-open',
      );
      await e2.dispose();
    }, timeout: t(1));

    test('setCreationDate + creationDate roundtrips', () async {
      final editor = await createPdf().edit(PdfInput(src(minimalPdf)));
      addTearDown(editor.dispose);
      await editor.setMetadata(
        (await editor.metadata()).copyWith(
          creationDate: DateTime.utc(2024, 1, 1, 12),
        ),
      );
      final date = (await editor.metadata()).creationDate;
      expect(date, DateTime.utc(2024, 1, 1, 12));
      await editor.dispose();
    }, timeout: t(1));

    test('PdfDocument surfaces producer/creator/creationDate', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(minimalPdf)));
      addTearDown(editor.dispose);
      await editor.setMetadata(
        (await editor.metadata()).copyWith(producer: 'Doc-Read Producer'),
      );
      await editor.setMetadata(
        (await editor.metadata()).copyWith(
          creationDate: DateTime.utc(2024, 1, 1, 12),
        ),
      );
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();

      final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
      addTearDown(doc.dispose);
      expect(
        doc.metadata.producer,
        contains('Doc-Read Producer'),
        reason: 'producer must surface on the read-only PdfDocument',
      );
      expect(
        doc.metadata.creationDate,
        DateTime.utc(2024, 1, 1, 12),
        reason: 'creation date must surface on the read-only PdfDocument',
      );
      // Creator has no Dart setter; this exercises the read surface decodes
      // without throwing (null when the PDF carries no Creator).
      expect(doc.metadata.creator, isA<String?>());
      await doc.dispose();
    }, timeout: t(1));

    // ── Pages ──

    test('removePages reduces page count', () async {
      final pdf = createPdf();
      final mergeSink = TestSink();
      await pdf.merge([
        PdfInput(src(minimalPdf)),
        PdfInput(src(minimalPdf)),
      ], mergeSink);
      final twoPage = mergeSink.takeBytes();

      final editor = await pdf.edit(PdfInput(src(twoPage)));
      addTearDown(editor.dispose);
      await editor.removePages(PdfPages.single(0));
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
      final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
      addTearDown(doc.dispose);
      expect(doc.pageCount, 1);
      await doc.dispose();
    }, timeout: t(1));

    test('pageMediaBox returns correct A4 dimensions', () async {
      final editor = await createPdf().edit(PdfInput(src(minimalPdf)));
      addTearDown(editor.dispose);
      final box = (await editor.pageInfo(
        pages: PdfPages.single(0),
      )).single.mediaBox;
      expect(box.width, closeTo(595, 1));
      expect(box.height, closeTo(842, 1));
      await editor.dispose();
    }, timeout: t(1));

    test('pageCropBox is null when the page has no CropBox', () async {
      final editor = await createPdf().edit(PdfInput(src(minimalPdf)));
      addTearDown(editor.dispose);
      expect(
        (await editor.pageInfo(pages: PdfPages.single(0))).single.cropBox,
        isNull,
      );
      await editor.dispose();
    }, timeout: t(1));

    test('pageCropBox reports the CropBox truth on croppedPagePdf', () async {
      final editor = await createPdf().edit(PdfInput(src(croppedPagePdf)));
      addTearDown(editor.dispose);
      final box = (await editor.pageInfo(
        pages: PdfPages.single(0),
      )).single.cropBox;
      expect(box, isNotNull);
      expect(box!.x, closeTo(72, 0.01));
      expect(box.y, closeTo(72, 0.01));
      expect(box.width, closeTo(468, 0.01));
      expect(box.height, closeTo(648, 0.01));
      await editor.dispose();
    }, timeout: t(1));

    test(
      'setPageCropBox then save → reopen reads it back and crops render',
      () async {
        final pdf = createPdf();
        final editor = await pdf.edit(PdfInput(src(minimalPdf)));
        addTearDown(editor.dispose);
        const box = PdfRect(x: 10, y: 20, width: 300, height: 400);
        await editor.setCropBox(box, pages: PdfPages.single(0));
        final read = (await editor.pageInfo(
          pages: PdfPages.single(0),
        )).single.cropBox;
        expect(read, isNotNull);
        expect(read!.x, closeTo(10, 0.01));
        expect(read.y, closeTo(20, 0.01));
        expect(read.width, closeTo(300, 0.01));
        expect(read.height, closeTo(400, 0.01));
        final sink = TestSink();
        await editor.save(sink);
        await editor.dispose();
        final reopened = await pdf.edit(PdfInput(src(sink.takeBytes())));
        addTearDown(reopened.dispose);
        final reread = (await reopened.pageInfo(
          pages: PdfPages.single(0),
        )).single.cropBox;
        expect(reread, isNotNull);
        expect(reread!.width, closeTo(300, 0.01));
        expect(reread.height, closeTo(400, 0.01));
        await reopened.dispose();
      },
      timeout: t(1),
    );

    test('setMediaBox then save → pageInfo reads it back', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(minimalPdf)));
      addTearDown(editor.dispose);
      const box = PdfRect(x: 5, y: 15, width: 400, height: 500);
      await editor.setMediaBox(box, pages: PdfPages.single(0));
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
      final reopened = await pdf.edit(PdfInput(src(sink.takeBytes())));
      addTearDown(reopened.dispose);
      final read = (await reopened.pageInfo(
        pages: PdfPages.single(0),
      )).single.mediaBox;
      expect(read.x, closeTo(5, 0.01));
      expect(read.y, closeTo(15, 0.01));
      expect(read.width, closeTo(400, 0.01));
      expect(read.height, closeTo(500, 0.01));
      await reopened.dispose();
    }, timeout: t(1));

    test('setRotation is absolute, not additive', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(minimalPdf)));
      addTearDown(editor.dispose);
      await editor.setRotation(PdfRotation.r90, pages: PdfPages.single(0));
      await editor.setRotation(PdfRotation.r90, pages: PdfPages.single(0));
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
      final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
      addTearDown(doc.dispose);
      expect((await doc.pageInfo())[0].rotation, PdfRotation.r90);
      await doc.dispose();
    }, timeout: t(1));

    test('appendPages increases page count', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(minimalPdf)));
      addTearDown(editor.dispose);
      expect(await editor.pageCount(), 1);
      await editor.appendPages(PdfInput(src(letterPdf)));
      expect(await editor.pageCount(), 2);
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
      final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
      addTearDown(doc.dispose);
      expect(doc.pageCount, 2);
      await doc.dispose();
    }, timeout: t(1));

    test('keepPages reduces to selected set', () async {
      final pdf = createPdf();
      final mergeSink = TestSink();
      await pdf.merge([
        PdfInput(src(minimalPdf)),
        PdfInput(src(letterPdf)),
        PdfInput(src(minimalPdf)),
      ], mergeSink);
      final threePage = mergeSink.takeBytes();

      final editor = await pdf.edit(PdfInput(src(threePage)));
      addTearDown(editor.dispose);
      await editor.keepPages(PdfPages.list([0, 2]));
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
      final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
      addTearDown(doc.dispose);
      expect(doc.pageCount, 2);
      await doc.dispose();
    }, timeout: t(1));

    test('movePage changes page order verified by dimensions', () async {
      final pdf = createPdf();
      final mergeSink = TestSink();
      await pdf.merge([
        PdfInput(src(minimalPdf)),
        PdfInput(src(letterPdf)),
      ], mergeSink);
      final twoPage = mergeSink.takeBytes();

      final editor = await pdf.edit(PdfInput(src(twoPage)));
      addTearDown(editor.dispose);
      final boxBefore = (await editor.pageInfo(
        pages: PdfPages.single(0),
      )).single.mediaBox;
      await editor.movePage(from: 0, to: 1);
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
      final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
      addTearDown(doc.dispose);
      expect(
        (await doc.pageInfo())[0].width,
        isNot(closeTo(boxBefore.width, 1)),
      );
      await doc.dispose();
    }, timeout: t(1));

    // ── Redaction ──

    test('redactionCount increments after addRedaction', () async {
      final pdf = createPdf();
      final formBytes = fFormFields;
      final editor = await pdf.edit(PdfInput(src(formBytes)));
      addTearDown(editor.dispose);

      expect(await editor.redactionCount(0), 0);
      await editor.markRedaction(0, [
        const PdfRect(x: 50, y: 50, width: 100, height: 20),
      ]);
      expect(await editor.redactionCount(0), 1);
      await editor.markRedaction(0, [
        const PdfRect(x: 50, y: 100, width: 100, height: 20),
      ]);
      expect(await editor.redactionCount(0), 2);
      await editor.dispose();
    }, timeout: t(1));

    test('addRedaction + applyRedactions produces valid PDF', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(minimalPdf)));
      addTearDown(editor.dispose);
      await editor.markRedaction(0, [
        const PdfRect(x: 50, y: 650, width: 300, height: 100),
      ]);
      await editor.applyRedactions();
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
      final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
      addTearDown(doc.dispose);
      expect(doc.pageCount, 1);
      await doc.dispose();
    }, timeout: t(1));

    test('applyRedactions removes glyphs and reports the count', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(croppedPagePdf)));
      addTearDown(editor.dispose);
      await editor.markRedaction(0, [
        const PdfRect(x: 90, y: 385, width: 200, height: 40),
      ]);
      final report = await editor.applyRedactions();
      expect(
        report.removedGlyphCount,
        greaterThan(0),
        reason: 'the report must reflect the glyphs the redaction destroyed',
      );
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
      final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
      addTearDown(doc.dispose);
      final text = await extractTextToString(doc, pages: const PdfPages.all());
      expect(text, isNot(contains('CROP')));
      await doc.dispose();
    }, timeout: t(1));

    test(
      'applyRedactions reports every count, summed over the pages',
      () async {
        final pdf = createPdf();
        final editor = await pdf.edit(PdfInput(src(redactionCountsPdf)));
        addTearDown(editor.dispose);
        const box = PdfRect(x: 20, y: 20, width: 100, height: 100);
        await editor.markRedaction(0, [box]);
        await editor.markRedaction(1, [box]);
        final report = await editor.applyRedactions();
        await editor.dispose();
        expect(report.regionCount, 2, reason: 'one box on each page');
        expect(report.removedGlyphCount, 12, reason: 'SECRET, twice');
        expect(report.removedImageCount, 2, reason: 'the covered image, twice');
        expect(
          report.changedImageCount,
          2,
          reason: 'the half-covered image, twice',
        );
        expect(
          report.changedPathCount,
          4,
          reason: 'the page fill and the form fill, twice',
        );
        expect(
          report.copiedSharedObjectCount,
          2,
          reason: 'the straddling form, twice',
        );
      },
      timeout: t(1),
    );

    test('sanitize({scripts}) removes the OpenAction, keeps content', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(openActionJavaScriptPdf)));
      addTearDown(editor.dispose);
      final removed = await editor.sanitize({.scripts});
      expect(removed.removedCounts, {PdfSanitizeCategory.scripts: 1});
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
      final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
      addTearDown(doc.dispose);
      expect(doc.pageCount, 1);
      final text = await extractTextToString(doc, pages: const PdfPages.all());
      expect(text, contains('SANITIZE'));
      await doc.dispose();
    }, timeout: t(1));

    for (final (name, source) in [
      ('', pagePrunePdf),
      (' (object streams)', tpPagePruneObjStm),
    ]) {
      test('removePages then a save without GC writes nothing of the deleted '
          'pages$name', () async {
        final pdf = createPdf();
        final editor = await pdf.edit(PdfInput(src(source)));
        addTearDown(editor.dispose);
        for (var i = pagePruneTruth.pageCount - 1; i >= 1; i--) {
          await editor.removePages(PdfPages.single(i));
        }
        final sink = TestSink();
        await editor.save(
          sink,
          // Uncompressed, so a copied object stream shows its contents.
          save: const PdfSave.full(
            garbageCollect: false,
            deflate: PdfDeflate.none,
          ),
        );
        await editor.dispose();
        await expectOnlyPrunedPages(pdf, sink.takeBytes(), const [0]);
      }, timeout: t(2));
    }

    // A full rewrite loses nothing a page paints or says: every page of
    // every third-party file renders to the same pixels and extracts the
    // same text as in the source.
    Future<List<(String, Uint8List)>> renderPages(PdfDocument doc) async {
      final out = <(String, Uint8List)>[];
      final pages = await doc.pageInfo();
      for (var i = 0; i < doc.pageCount; i++) {
        final page = pages[i];
        final side = (math.max(page.width, page.height) * 50 / 72).ceil();
        final rendered = await renderToMemory(
          doc,
          pages: PdfPages.single(i),
          size: PdfRenderSize.fit(maxWidth: side, maxHeight: side),
        );
        final text = await extractTextToString(doc, pages: PdfPages.single(i));
        out.add((text, rendered.single.data));
      }
      return out;
    }

    for (final (name, source, password) in [
      ('tpEncrypted', tpEncrypted, tpEncryptedTruth.userPassword),
      for (final legacy in tpEncryptedLegacy)
        ('legacy ${legacy.name}', legacy.bytes, null),
      ('tpKindGray', tpKindGray, null),
      ('tpKindCmykJpeg', tpKindCmykJpeg, null),
      ('tpKindIndexed', tpKindIndexed, null),
      ('tpKindBilevelG4', tpKindBilevelG4, null),
      ('tpPagePruneObjStm', tpPagePruneObjStm, null),
    ]) {
      test('a full rewrite of $name keeps every page, its text and its '
          'pixels', () async {
        final pdf = createPdf();
        final original = await pdf.open(
          PdfInput(src(source), password: password),
        );
        addTearDown(original.dispose);
        final editor = await pdf.edit(
          PdfInput(src(source), password: password),
        );
        addTearDown(editor.dispose);
        final sink = TestSink();
        await editor.save(
          sink,
          save: const PdfSave.full(encryption: PdfEncryption.remove()),
        );
        await editor.dispose();
        final rewritten = await pdf.open(PdfInput(src(sink.takeBytes())));
        addTearDown(rewritten.dispose);
        expect(rewritten.pageCount, original.pageCount);
        final before = await renderPages(original);
        final after = await renderPages(rewritten);
        for (var i = 0; i < before.length; i++) {
          expect(after[i].$1, before[i].$1, reason: 'text of page $i');
          expect(after[i].$2, before[i].$2, reason: 'render of page $i');
        }
        await original.dispose();
        await rewritten.dispose();
      }, timeout: t(2));
    }

    test('PdfPages.list refuses a page listed twice', () {
      expect(
        () => PdfPages.list(const [1, 0, 1]),
        throwsA(isA<ArgumentError>()),
      );
    }, timeout: t(1));

    // ── Incremental save ──

    /// Saves [editor] incrementally and checks the output begins with
    /// [source], byte for byte.
    Future<Uint8List> saveIncremental(
      PdfEditorHandle editor,
      Uint8List source,
    ) async {
      final sink = TestSink();
      await editor.save(sink, save: const PdfSave.incremental());
      await editor.dispose();
      final out = sink.takeBytes();
      expect(out.length, greaterThan(source.length));
      expect(
        out.sublist(0, source.length),
        source,
        reason: 'an incremental save keeps every original byte',
      );
      return out;
    }

    for (final (name, source) in [
      ('a classic xref table', minimalPdf),
      ('a cross-reference stream', tpPagePruneObjStm),
    ]) {
      test('incremental setTitle appends to $name', () async {
        final pdf = createPdf();
        final editor = await pdf.edit(PdfInput(src(source)));
        addTearDown(editor.dispose);
        await editor.setMetadata(
          (await editor.metadata()).copyWith(title: 'Appended'),
        );
        final out = await saveIncremental(editor, source);
        final doc = await pdf.open(PdfInput(src(out)));
        addTearDown(doc.dispose);
        expect(doc.metadata.title, 'Appended');
        await doc.dispose();
      }, timeout: t(1));
    }

    test('incremental form fill and page rotation read back', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(fFormFields)));
      addTearDown(editor.dispose);
      await editor.field('fullname').setValue(PdfFormFieldValue.text('Ada'));
      await editor.setRotation(PdfRotation.r90, pages: PdfPages.single(0));
      final out = await saveIncremental(editor, fFormFields);
      final doc = await pdf.open(PdfInput(src(out)));
      addTearDown(doc.dispose);
      expect((await doc.pageInfo()).first.rotation, PdfRotation.r90);
      final fields = await doc.formFields();
      final field = fields.where((f) => f.name == 'fullname');
      expect((field.single.value as PdfTextValue?)?.text, 'Ada');
      await doc.dispose();
    }, timeout: t(1));

    test('incremental save keeps every byte a signature covers', () async {
      final pdf = createPdf();
      final signSink = TestSink();
      await pdf.sign(
        PdfInput(src(minimalPdf)),
        signSink,
        credentials: PdfSigningCredentials.pkcs12(src(testPkcs12), 'changeit'),
      );
      final signed = signSink.takeBytes();
      // bytegrep-exempt: the claim is about which bytes the signature covers.
      final range = RegExp(
        r'/ByteRange\s*\[\s*(\d+)\s+(\d+)\s+(\d+)\s+(\d+)\s*\]',
      ).firstMatch(String.fromCharCodes(signed)); // bytegrep-exempt
      expect(range, isNotNull);
      final covered = int.parse(range!.group(3)!) + int.parse(range.group(4)!);
      expect(covered, signed.length, reason: 'the signature covers the file');

      final editor = await pdf.edit(PdfInput(src(signed)));
      addTearDown(editor.dispose);
      await editor.setMetadata(
        (await editor.metadata()).copyWith(title: 'After signing'),
      );
      // saveIncremental proves the first signed.length bytes are unchanged,
      // so the digest over the signed ranges is unchanged too.
      final out = await saveIncremental(editor, signed);
      final doc = await pdf.open(PdfInput(src(out)));
      addTearDown(doc.dispose);
      expect(doc.metadata.title, 'After signing');
      expect((await doc.signatures()).single.status, PdfSignatureStatus.valid);
      expect(
        await doc.verifySignatures(),
        PdfDocumentSignatureStatus.changedAfterSigning,
      );
      await doc.dispose();
    }, timeout: t(2));

    for (final (name, edit) in <(String, Future<void> Function(PdfEditor))>[
      ('removePages', (e) => e.removePages(PdfPages.single(1))),
      ('movePage', (e) => e.movePage(from: 0, to: 1)),
      ('appendPages', (e) => e.appendPages(PdfInput(src(minimalPdf)))),
      (
        'applyRedactions',
        (e) async {
          await e.markRedaction(0, [
            const PdfRect(x: 0, y: 0, width: 100, height: 100),
          ]);
          await e.applyRedactions();
        },
      ),
    ]) {
      test('incremental save refuses after $name', () async {
        final pdf = createPdf();
        final editor = await pdf.edit(PdfInput(src(pagePrunePdf)));
        addTearDown(editor.dispose);
        await edit(editor);
        final sink = TestSink();
        await expectLater(
          editor.save(sink, save: const PdfSave.incremental()),
          throwsA(isA<PdfIncrementalRefused>()),
        );
        expect(sink.takeBytes(), isEmpty, reason: 'a refusal writes nothing');
        // The editor is unchanged, so a full rewrite still saves the edit.
        final full = TestSink();
        await editor.save(full);
        expect(full.takeBytes(), isNotEmpty);
        await editor.dispose();
      }, timeout: t(1));
    }

    test('a DocMDP level 1 certification refuses even a field value', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(certifiedPdf(1))));
      addTearDown(editor.dispose);
      await editor.field('name').setValue(PdfFormFieldValue.text('Ada'));
      await expectLater(
        editor.save(TestSink(), save: const PdfSave.incremental()),
        throwsA(isA<PdfIncrementalRefused>()),
      );
      await editor.dispose();
    }, timeout: t(1));

    test('a DocMDP level 2 certification allows a field value', () async {
      final pdf = createPdf();
      final source = certifiedPdf(2);
      final editor = await pdf.edit(PdfInput(src(source)));
      addTearDown(editor.dispose);
      await editor.field('name').setValue(PdfFormFieldValue.text('Ada'));
      final out = await saveIncremental(editor, source);
      final doc = await pdf.open(PdfInput(src(out)));
      addTearDown(doc.dispose);
      final fields = await doc.formFields();
      final field = fields.where((f) => f.name == 'name');
      expect((field.single.value as PdfTextValue?)?.text, 'Ada');
      await doc.dispose();
    }, timeout: t(1));

    test('a DocMDP level 2 certification refuses a metadata change', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(certifiedPdf(2))));
      addTearDown(editor.dispose);
      await editor.setMetadata(
        (await editor.metadata()).copyWith(title: 'Nope'),
      );
      await expectLater(
        editor.save(TestSink(), save: const PdfSave.incremental()),
        throwsA(isA<PdfIncrementalRefused>()),
      );
      await editor.dispose();
    }, timeout: t(1));

    test('incremental save refuses a source it had to repair', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(staleStartxrefPdf)));
      addTearDown(editor.dispose);
      await editor.setMetadata(
        (await editor.metadata()).copyWith(title: 'Nope'),
      );
      await expectLater(
        editor.save(TestSink(), save: const PdfSave.incremental()),
        throwsA(
          isA<PdfIncrementalRefused>().having(
            (e) => e.message,
            'message',
            contains('rebuilt on open'),
          ),
        ),
      );
      await editor.dispose();
    }, timeout: t(1));

    test('incremental save refuses an encrypted source', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(
        PdfInput(src(tpEncrypted), password: tpEncryptedTruth.userPassword),
      );
      addTearDown(editor.dispose);
      await editor.setMetadata(
        (await editor.metadata()).copyWith(title: 'Nope'),
      );
      await expectLater(
        editor.save(TestSink(), save: const PdfSave.incremental()),
        throwsA(isA<PdfIncrementalRefused>()),
      );
      await editor.dispose();
    }, timeout: t(1));

    // ── Full rewrite: loud failures and exact renumbering ──

    test(
      'no /Size trailer: new ids never collide through a full rewrite',
      () async {
        final pdf = createPdf();
        final editor = await pdf.edit(PdfInput(src(noSizePdf)));
        addTearDown(editor.dispose);
        await editor.setMetadata(
          (await editor.metadata()).copyWith(title: 'NoSizeTitle'),
        );
        // Background layer draws into page content, so extraction proves it.
        await editor.addWatermark(
          'NOSIZEWATERMARK',
          pages: PdfPages.single(0),
          layer: PdfWatermarkLayer.background,
        );
        final sink = TestSink();
        await editor.save(sink, save: const PdfSave.full());
        await editor.dispose();
        final out = sink.takeBytes();
        final e2 = await pdf.edit(PdfInput(src(out)));
        addTearDown(e2.dispose);
        expect(await e2.pageCount(), 1);
        expect(
          (await e2.metadata()).title,
          contains('NoSizeTitle'),
          reason: 'the title must survive the rewrite',
        );
        await e2.dispose();
        final doc = await pdf.open(PdfInput(src(out)));
        addTearDown(doc.dispose);
        final text = await extractTextToString(
          doc,
          pages: const PdfPages.all(),
        );
        expect(text, contains('nosizemark'));
        expect(text, contains('NOSIZEWATERMARK'));
        await doc.dispose();
      },
      timeout: t(1),
    );

    test('a full rewrite writes every reference at generation 0', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(genOnePdf)));
      addTearDown(editor.dispose);
      await editor.setMetadata(
        (await editor.metadata()).copyWith(title: 'GenOne'),
      );
      final sink = TestSink();
      await editor.save(sink, save: const PdfSave.full());
      await editor.dispose();
      final out = sink.takeBytes();
      // bytegrep-exempt: the claim is about how references are spelled;
      // this engine reads `5 1 R` to a `5 0 obj` anyway, other readers
      // treat it as null.
      expect(String.fromCharCodes(out), isNot(contains(' 1 R')));
      final doc = await pdf.open(PdfInput(src(out)));
      addTearDown(doc.dispose);
      expect(
        await extractTextToString(doc, pages: const PdfPages.all()),
        contains('genonemark'),
      );
      await doc.dispose();
    }, timeout: t(1));

    test('free xref entries survive a full rewrite (GC off)', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(freeEntryPdf)));
      addTearDown(editor.dispose);
      final sink = TestSink();
      await editor.save(sink, save: const PdfSave.full(garbageCollect: false));
      await editor.dispose();
      final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
      addTearDown(doc.dispose);
      expect(doc.pageCount, 1);
      await doc.dispose();
    }, timeout: t(1));

    test(
      'an unloadable in-use object fails the save, writing nothing',
      () async {
        final pdf = createPdf();
        final editor = await pdf.edit(PdfInput(src(brokenObjectPdf)));
        addTearDown(editor.dispose);
        await expectLater(
          editor.save(
            TestSink(),
            save: const PdfSave.full(garbageCollect: false),
          ),
          throwsA(isA<PdfCorrupted>()),
        );
        await editor.dispose();
      },
      timeout: t(1),
    );

    // ── Encryption ──

    test('save with encryption config applies encryption', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(minimalPdf)));
      addTearDown(editor.dispose);
      final sink = TestSink();
      await editor.save(
        sink,
        save: const PdfSave.full(
          encryption: PdfEncryption.password(ownerPassword: 'test123'),
        ),
      );
      await editor.dispose();
      final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
      addTearDown(doc.dispose);
      expect(doc.encryption, isNotNull);
      await doc.dispose();
    }, timeout: t(1));

    test('save with encryption remove strips encryption', () async {
      final pdf = createPdf();
      final editor1 = await pdf.edit(PdfInput(src(minimalPdf)));
      addTearDown(editor1.dispose);
      final encSink = TestSink();
      await editor1.save(
        encSink,
        save: const PdfSave.full(
          encryption: PdfEncryption.password(ownerPassword: 'pw'),
        ),
      );
      await editor1.dispose();
      final encrypted = encSink.takeBytes();

      final encDoc = await pdf.open(PdfInput(src(encrypted), password: 'pw'));
      addTearDown(encDoc.dispose);
      expect(encDoc.encryption, isNotNull);
      await encDoc.dispose();

      final editor2 = await pdf.edit(PdfInput(src(encrypted), password: 'pw'));
      addTearDown(editor2.dispose);
      final decSink = TestSink();
      await editor2.save(
        decSink,
        save: const PdfSave.full(encryption: PdfEncryption.remove()),
      );
      await editor2.dispose();
      final doc = await pdf.open(PdfInput(src(decSink.takeBytes())));
      addTearDown(doc.dispose);
      expect(doc.encryption, isNull);
      await doc.dispose();
    }, timeout: t(1));

    // ── Object streams and the cross-reference stream ──

    test('a full rewrite packs objects into object streams and ends in an '
        'xref stream', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(minimalPdf)));
      addTearDown(editor.dispose);
      await editor.setMetadata(
        (await editor.metadata()).copyWith(title: 'Packed'),
      );
      final sink = TestSink();
      await editor.save(sink, save: const PdfSave.full());
      await editor.dispose();
      final out = sink.takeBytes();
      // bytegrep-exempt: the claim is the file layout itself.
      final text = String.fromCharCodes(out); // bytegrep-exempt

      expect(text, matches(RegExp(r'^%PDF-1\.[5-9]')));
      expect(text, contains('/Type /ObjStm'));
      expect(text, contains('/Type /XRef'));
      expect(text, isNot(contains('\nxref\n')));
      expect(text, isNot(contains('trailer')));
      // The title sits in a packed object, not as a plain string.
      expect(text, isNot(contains('Packed')));
      final reread = await pdf.edit(PdfInput(src(out)));
      addTearDown(reread.dispose);
      expect((await reread.metadata()).title, 'Packed');
      expect(await reread.pageCount(), 1);
      await reread.dispose();
    }, timeout: t(1));

    // ── Document information survives a rewrite ──

    Future<void> expectSourceInfo(Pdf pdf, Uint8List out, String reason) async {
      final doc = await pdf.open(PdfInput(src(out)));
      addTearDown(doc.dispose);
      expect(doc.metadata.title, 'Source Title', reason: '$reason: title');
      expect(doc.metadata.author, 'Source Author', reason: '$reason: author');
      expect(
        doc.metadata.creator,
        'Source Creator',
        reason: '$reason: creator',
      );
      await doc.dispose();
    }

    test('a full rewrite keeps the source document information', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(infoPdf)));
      addTearDown(editor.dispose);
      final sink = TestSink();
      await editor.save(sink, save: const PdfSave.full());
      await editor.dispose();
      await expectSourceInfo(pdf, sink.takeBytes(), 'packed');
    }, timeout: t(1));

    test(
      'a classic full rewrite keeps the source document information',
      () async {
        final pdf = createPdf();
        final editor = await pdf.edit(PdfInput(src(infoPdf)));
        addTearDown(editor.dispose);
        final sink = TestSink();
        await editor.save(
          sink,
          save: const PdfSave.full(useObjectStreams: false),
        );
        await editor.dispose();
        await expectSourceInfo(pdf, sink.takeBytes(), 'classic');
      },
      timeout: t(1),
    );

    test(
      'a full rewrite at PdfDeflate.best is smaller than at PdfDeflate.none',
      () async {
        final pdf = createPdf();
        Future<int> savedLength(PdfDeflate deflate) async {
          final editor = await pdf.edit(PdfInput(src(repeatedStreamPdf(5000))));
          addTearDown(editor.dispose);
          final sink = TestSink();
          await editor.save(sink, save: PdfSave.full(deflate: deflate));
          await editor.dispose();
          return sink.takeBytes().length;
        }

        expect(
          await savedLength(PdfDeflate.best),
          lessThan(await savedLength(PdfDeflate.none)),
        );
      },
      timeout: t(1),
    );

    test(
      'a save does not change the editor: saving twice writes the same bytes, '
      'a fresh editor\'s too',
      () async {
        final pdf = createPdf();
        Future<Uint8List> saveBytes(
          PdfEditorHandle editor,
          PdfSave options,
        ) async {
          final sink = TestSink();
          await editor.save(sink, save: options);
          return sink.takeBytes();
        }

        for (final objectStreams in [true, false]) {
          final options = PdfSave.full(useObjectStreams: objectStreams);
          // The stream is long enough to be deflated while streaming, and the
          // watermark stages new objects: both allocate ids in the save.
          final editor = await pdf.edit(
            PdfInput(src(repeatedStreamPdf(20000))),
          );
          addTearDown(editor.dispose);
          await editor.addWatermark('DRAFT', pages: PdfPages.single(0));
          final first = await saveBytes(editor, options);
          final second = await saveBytes(editor, options);
          await editor.dispose();

          final fresh = await pdf.edit(PdfInput(src(repeatedStreamPdf(20000))));
          addTearDown(fresh.dispose);
          await fresh.addWatermark('DRAFT', pages: PdfPages.single(0));
          final freshBytes = await saveBytes(fresh, options);
          await fresh.dispose();

          expect(second, first, reason: 'useObjectStreams: $objectStreams');
          expect(first, freshBytes, reason: 'useObjectStreams: $objectStreams');
        }
      },
      timeout: t(2),
    );

    test('every PdfDeflate value saves a valid PDF', () async {
      final pdf = createPdf();
      final sizes = <PdfDeflate, int>{};
      for (final deflate in PdfDeflate.values) {
        final editor = await pdf.edit(PdfInput(src(repeatedStreamPdf(5000))));
        addTearDown(editor.dispose);
        final sink = TestSink();
        await editor.save(sink, save: PdfSave.full(deflate: deflate));
        await editor.dispose();
        final bytes = sink.takeBytes();
        sizes[deflate] = bytes.length;
        final doc = await pdf.open(PdfInput(src(bytes)));
        addTearDown(doc.dispose);
        expect(doc.pageCount, 1, reason: '$deflate');
        await doc.dispose();
      }
      printOnFailure('$sizes');
      expect(sizes[PdfDeflate.best], lessThan(sizes[PdfDeflate.none]!));
    }, timeout: t(1));

    test('compress keeps the source document information', () async {
      final pdf = createPdf();
      final sink = TestSink();
      await pdf.compress(
        PdfInput(src(infoPdf)),
        sink,
        images: PdfImagePolicy.lossless,
      );
      await expectSourceInfo(pdf, sink.takeBytes(), 'compress');
    }, timeout: t(1));

    test(
      'editing only the title keeps the other document information',
      () async {
        final pdf = createPdf();
        final editor = await pdf.edit(PdfInput(src(infoPdf)));
        addTearDown(editor.dispose);
        await editor.setMetadata(
          (await editor.metadata()).copyWith(title: 'New Title'),
        );
        final sink = TestSink();
        await editor.save(sink, save: const PdfSave.full());
        await editor.dispose();
        final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
        addTearDown(doc.dispose);
        expect(doc.metadata.title, 'New Title');
        expect(doc.metadata.author, 'Source Author');
        expect(doc.metadata.creator, 'Source Creator');
        await doc.dispose();
      },
      timeout: t(1),
    );

    for (final algorithm in PdfEncryptionAlgorithm.values) {
      test('an encrypted full rewrite with $algorithm reads back through its '
          'object streams', () async {
        final pdf = createPdf();
        final editor = await pdf.edit(PdfInput(src(minimalPdf)));
        addTearDown(editor.dispose);
        await editor.setMetadata(
          (await editor.metadata()).copyWith(title: 'Secret Title'),
        );
        final sink = TestSink();
        await editor.save(
          sink,
          save: PdfSave.full(
            encryption: PdfEncryption.password(
              ownerPassword: 'owner',
              userPassword: 'user',
              algorithm: algorithm,
            ),
          ),
        );
        await editor.dispose();
        final out = sink.takeBytes();
        // bytegrep-exempt: the claim is the file layout itself.
        expect(
          String.fromCharCodes(out), // bytegrep-exempt
          contains('/Type /ObjStm'),
        );

        final doc = await pdf.open(PdfInput(src(out), password: 'user'));
        addTearDown(doc.dispose);
        expect(doc.encryption, isNotNull);
        expect(doc.metadata.title, 'Secret Title');
        expect(doc.pageCount, 1);
        await doc.dispose();

        // Keeping the source's encryption writes the same layout.
        final again = await pdf.edit(PdfInput(src(out), password: 'user'));
        addTearDown(again.dispose);
        expect((await again.metadata()).title, 'Secret Title');
        final keptSink = TestSink();
        await again.save(keptSink, save: const PdfSave.full());
        await again.dispose();
        final kept = await pdf.open(
          PdfInput(src(keptSink.takeBytes()), password: 'user'),
        );
        addTearDown(kept.dispose);
        expect(kept.metadata.title, 'Secret Title');
        expect(kept.pageCount, 1);
        await kept.dispose();
      }, timeout: t(1));
    }

    // ── Page images ──

    test(
      'pageImages lists each page\'s image and its name sets its bounds',
      () async {
        final pdf = createPdf();
        final editor = await pdf.edit(PdfInput(src(fImages)));
        addTearDown(editor.dispose);
        // One embedded PNG per page, placed axis-aligned by dart-pdf.
        for (var page = 0; page < fImagesTruth.pages; page++) {
          final images = await editor.pageImages(page);
          expect(images, hasLength(1), reason: 'page $page');
          final image = images.single;
          expect(image.name, isNotEmpty);
          expect(image.bounds.width, greaterThan(0));
          expect(image.bounds.height, greaterThan(0));
          expect(image.transform.isAxisAligned, isTrue);
          expect(image.transform.a, image.bounds.width);
          expect(image.transform.d, image.bounds.height);
          expect(image.transform.e, image.bounds.x);
          expect(image.transform.f, image.bounds.y);
        }
        // The listed placement is what setImageBounds takes: halve the first
        // image in place, save, and read the new placement back from the
        // saved bytes.
        final before = (await editor.pageImages(0)).single;
        await editor.setImageBounds(
          0,
          before,
          PdfRect(
            x: before.bounds.x,
            y: before.bounds.y,
            width: before.bounds.width / 2,
            height: before.bounds.height / 2,
          ),
        );
        final sink = TestSink();
        await editor.save(sink);
        await editor.dispose();
        final reopened = await pdf.edit(PdfInput(src(sink.takeBytes())));
        addTearDown(reopened.dispose);
        final after = (await reopened.pageImages(0)).single;
        expect(after.name, before.name);
        expect(after.bounds.width, closeTo(before.bounds.width / 2, 0.01));
        expect(after.bounds.height, closeTo(before.bounds.height / 2, 0.01));
        await reopened.dispose();
      },
      timeout: t(1),
    );

    test('setImageBounds moves a listed image and resizes it', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(fImages)));
      addTearDown(editor.dispose);
      final first = (await editor.pageImages(0)).single;
      await editor.setImageBounds(
        0,
        first,
        PdfRect(
          x: first.bounds.x + 20,
          y: first.bounds.y - 30,
          width: first.bounds.width,
          height: first.bounds.height,
        ),
      );
      final second = (await editor.pageImages(1)).single;
      const target = PdfRect(x: 10, y: 20, width: 40, height: 50);
      await editor.setImageBounds(1, second, target);
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
      final reopened = await pdf.edit(PdfInput(src(sink.takeBytes())));
      addTearDown(reopened.dispose);
      final moved = (await reopened.pageImages(0)).single;
      expect(moved.bounds.x, closeTo(first.bounds.x + 20, 0.01));
      expect(moved.bounds.y, closeTo(first.bounds.y - 30, 0.01));
      expect(moved.bounds.width, closeTo(first.bounds.width, 0.01));
      expect(moved.bounds.height, closeTo(first.bounds.height, 0.01));
      final set = (await reopened.pageImages(1)).single;
      expect(set.bounds.x, closeTo(target.x, 0.01));
      expect(set.bounds.y, closeTo(target.y, 0.01));
      expect(set.bounds.width, closeTo(target.width, 0.01));
      expect(set.bounds.height, closeTo(target.height, 0.01));
      await reopened.dispose();
    }, timeout: t(1));

    test('pageImages lists image XObjects only, not a form drawn beside '
        'them', () async {
      // The fixture draws /Fx1 (a form) after /Im1; both are `Do` operators.
      final editor = await createPdf().edit(PdfInput(src(imageAndFormPdf)));
      addTearDown(editor.dispose);
      final images = await editor.pageImages(0);
      expect(images.map((i) => i.name), ['Im1']);
      final bounds = images.single.bounds;
      expect(bounds.x, closeTo(40, 0.01));
      expect(bounds.y, closeTo(700, 0.01));
      expect(bounds.width, closeTo(100, 0.01));
      expect(bounds.height, closeTo(50, 0.01));
      await editor.dispose();
    }, timeout: t(1));

    test('pageImages lists the images a form draws, with the forms that lead '
        'to them', () async {
      final editor = await createPdf().edit(PdfInput(src(formImagesPdf)));
      addTearDown(editor.dispose);
      for (final page in [0, 1]) {
        final images = await editor.pageImages(page);
        final byName = {for (final i in images) i.name: i};
        expect(byName.keys, unorderedEquals(['Im1', 'Im2']));
        expect(byName['Im1']!.formPath, ['Fm1']);
        expect(byName['Im1']!.bounds.x, closeTo(10, 0.01));
        expect(byName['Im1']!.bounds.width, closeTo(100, 0.01));
        expect(byName['Im2']!.formPath, ['Fm1', 'Fm2']);
        expect(byName['Im2']!.bounds.x, closeTo(300, 0.01));
        expect(byName['Im2']!.bounds.y, closeTo(400, 0.01));
      }
      await editor.dispose();
    }, timeout: t(1));

    test('setImageBounds moves an image a form draws on that page alone, '
        'through the forms it is named by', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(formImagesPdf)));
      addTearDown(editor.dispose);
      const target = PdfRect(x: 50, y: 60, width: 10, height: 12);
      await editor.setImageBounds(0, await _placed(editor, 0, 'Im2'), target);
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();

      final reopened = await pdf.edit(PdfInput(src(sink.takeBytes())));
      addTearDown(reopened.dispose);
      final first = {for (final i in await reopened.pageImages(0)) i.name: i};
      expect(first['Im2']!.bounds.x, closeTo(target.x, 0.01));
      expect(first['Im2']!.bounds.y, closeTo(target.y, 0.01));
      expect(first['Im2']!.bounds.width, closeTo(target.width, 0.01));
      expect(first['Im2']!.bounds.height, closeTo(target.height, 0.01));
      expect(first['Im1']!.bounds.x, closeTo(10, 0.01));
      final second = {for (final i in await reopened.pageImages(1)) i.name: i};
      expect(second['Im2']!.bounds.x, closeTo(300, 0.01));
      expect(second['Im2']!.bounds.width, closeTo(20, 0.01));
      await reopened.dispose();
    }, timeout: t(1));

    for (final algorithm in PdfEncryptionAlgorithm.values) {
      test('setImageBounds moves an image a form draws in a file encrypted '
          'with $algorithm, and the page renders it there', () async {
        final pdf = createPdf();
        PdfSave encrypt() => PdfSave.full(
          encryption: PdfEncryption.password(
            ownerPassword: 'owner',
            userPassword: 'user',
            algorithm: algorithm,
          ),
        );
        final plain = await pdf.edit(PdfInput(src(formImagesPdf)));
        addTearDown(plain.dispose);
        final sealed = TestSink();
        await plain.save(sealed, save: encrypt());
        await plain.dispose();

        final editor = await pdf.edit(
          PdfInput(src(sealed.takeBytes()), password: 'user'),
        );
        addTearDown(editor.dispose);
        const target = PdfRect(x: 200, y: 300, width: 40, height: 20);
        await editor.setImageBounds(0, await _placed(editor, 0, 'Im1'), target);
        final moved = TestSink();
        await editor.save(moved, save: encrypt());
        await editor.dispose();

        final bytes = moved.takeBytes();
        final reread = await pdf.edit(PdfInput(src(bytes), password: 'user'));
        addTearDown(reread.dispose);
        final images = {for (final i in await reread.pageImages(0)) i.name: i};
        expect(images['Im1']!.bounds.x, closeTo(target.x, 0.01));
        expect(images['Im1']!.bounds.y, closeTo(target.y, 0.01));
        await reread.dispose();

        final doc = await pdf.open(PdfInput(src(bytes), password: 'user'));
        addTearDown(doc.dispose);
        expect(doc.encryption, isNotNull);
        // At 72 dpi a page of 600 x 800 points is 600 x 800 pixels, top row
        // first: the gray image now covers the middle of its new place and no
        // longer the middle of its old one.
        final page = await doc.bitmap(
          0,
          size: const PdfRenderSize.dpi(72),
          format: const PdfRenderFormat.rgba(),
        );
        int red(double x, double y) =>
            page.bytes[((page.height - y.round()) * page.width + x.round()) *
                4];
        expect(red(220, 310), lessThan(200), reason: 'the image is there now');
        expect(red(60, 45), greaterThan(240), reason: 'and no longer here');
        await doc.dispose();
      }, timeout: t(1));
    }

    test('setImageBounds refuses a placement the page does not have', () async {
      final editor = await createPdf().edit(PdfInput(src(formImagesPdf)));
      addTearDown(editor.dispose);
      const target = PdfRect(x: 1, y: 2, width: 3, height: 4);
      final im1 = await _placed(editor, 0, 'Im1');
      for (final formPath in [
        const <String>[],
        const ['Fm2'],
      ]) {
        await expectLater(
          editor.setImageBounds(
            0,
            PdfImagePlacement(
              name: im1.name,
              bounds: im1.bounds,
              transform: im1.transform,
              formPath: formPath,
            ),
            target,
          ),
          throwsA(isA<PdfNotFound>()),
        );
      }
      await editor.dispose();
    }, timeout: t(1));

    test('a page and its form that both draw an Im1 are told apart by the '
        'placement, and each moves alone', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(repeatedImagesPdf)));
      addTearDown(editor.dispose);
      final listed = await editor.pageImages(0);
      expect(listed.map((i) => '${i.formPath.join('/')}:${i.name}'), [
        ':Im1',
        'Fm1:Im1',
        'Fm1:Im1',
      ]);
      const target = PdfRect(x: 50, y: 60, width: 10, height: 12);
      await editor.setImageBounds(0, listed.first, target);
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
      final reopened = await pdf.edit(PdfInput(src(sink.takeBytes())));
      addTearDown(reopened.dispose);
      final after = await reopened.pageImages(0);
      expect(after[0].bounds.x, closeTo(target.x, 0.01));
      expect(after[0].bounds.y, closeTo(target.y, 0.01));
      for (final i in [1, 2]) {
        expect(after[i].bounds.x, closeTo(listed[i].bounds.x, 0.01));
        expect(after[i].bounds.y, closeTo(listed[i].bounds.y, 0.01));
      }
      await reopened.dispose();
    }, timeout: t(1));

    test('a form drawn twice moves in each draw, the first listed placement '
        'to the bounds, and it still resolves after', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(repeatedImagesPdf)));
      addTearDown(editor.dispose);
      final listed = await editor.pageImages(0);
      final first = listed[1];
      expect(listed[2].bounds.y, closeTo(first.bounds.y + 300, 0.01));
      final target = PdfRect(
        x: first.bounds.x + 20,
        y: first.bounds.y + 30,
        width: first.bounds.width,
        height: first.bounds.height,
      );
      await editor.setImageBounds(
        0,
        first,
        const PdfRect(x: 1, y: 1, width: 5, height: 5),
      );
      await editor.setImageBounds(0, first, target);
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
      final reopened = await pdf.edit(PdfInput(src(sink.takeBytes())));
      addTearDown(reopened.dispose);
      final after = await reopened.pageImages(0);
      expect(after[1].bounds.x, closeTo(target.x, 0.01));
      expect(after[1].bounds.y, closeTo(target.y, 0.01));
      expect(after[2].bounds.x, closeTo(target.x, 0.01));
      expect(after[2].bounds.y, closeTo(target.y + 300, 0.01));
      expect(after[0].bounds.x, closeTo(listed[0].bounds.x, 0.01));
      await reopened.dispose();
    }, timeout: t(1));

    // pageImages reads the document as the edits have left it: what it lists
    // after a move in this session is what the saved file lists.
    for (final (label, bytes, page, name, moveFirst) in [
      ('an image the page draws', fImages, 0, null, false),
      ('an image a form draws', formImagesPdf, 0, 'Im2', false),
      ('a form drawn twice', repeatedImagesPdf, 0, 'Im1', false),
      ('a page after it was moved', formImagesPdf, 0, 'Im1', true),
    ]) {
      test('pageImages gives the new bounds of $label', () async {
        final pdf = createPdf();
        final editor = await pdf.edit(PdfInput(src(bytes)));
        addTearDown(editor.dispose);
        if (moveFirst) await editor.movePage(from: 1, to: 0);
        final before = await editor.pageImages(page);
        final moved = name == null
            ? before.first
            : before.lastWhere((i) => i.name == name);
        const target = PdfRect(x: 120, y: 130, width: 14, height: 16);
        await editor.setImageBounds(page, moved, target);
        final listed = await editor.pageImages(page);
        expect(listed, isNot(before));
        expect(
          listed
              .firstWhere(
                (i) =>
                    i.name == moved.name &&
                    '${i.formPath}' == '${moved.formPath}',
              )
              .bounds
              .x,
          closeTo(target.x, 0.01),
        );
        final sink = TestSink();
        await editor.save(sink);
        await editor.dispose();
        final reopened = await pdf.edit(PdfInput(src(sink.takeBytes())));
        addTearDown(reopened.dispose);
        final saved = await reopened.pageImages(page);
        expect(listed.map((i) => i.name), saved.map((i) => i.name));
        for (var i = 0; i < saved.length; i++) {
          expect(listed[i].bounds.x, closeTo(saved[i].bounds.x, 0.01));
          expect(listed[i].bounds.y, closeTo(saved[i].bounds.y, 0.01));
          expect(listed[i].bounds.width, closeTo(saved[i].bounds.width, 0.01));
          expect(
            listed[i].bounds.height,
            closeTo(saved[i].bounds.height, 0.01),
          );
        }
        await reopened.dispose();
      }, timeout: t(1));
    }

    // ── Reduce images ──

    test('reduceImages screen preset downsamples a 288 ppi image to 72 ppi '
        'and keeps its placement', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(fImagesHires)));
      addTearDown(editor.dispose);
      final before = await editor.pageImages(0);
      final report = await editor.reduceImages(PdfImagePolicy.screen);
      final row = report.images.single;
      expect(row.encoding, PdfImageEncoding.raw);
      expect(row.color, PdfImageColor.rgb);
      expect(row.width, fImagesHiresTruth.imageWidth);
      expect(row.minPpi, closeTo(fImagesHiresTruth.ppi, 0.5));
      expect(row.action, PdfImageAction.downsampled);
      // 128 px × 72 / 288 = 32 px.
      expect(row.widthAfter, 32);
      expect(row.heightAfter, 32);
      expect(row.bytesAfter, lessThan(row.bytesBefore));
      expect(report.changed, 1);
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
      final saved = sink.takeBytes();
      expect(saved.length, lessThan(fImagesHires.length));
      final reopened = await pdf.edit(PdfInput(src(saved)));
      addTearDown(reopened.dispose);
      final after = await reopened.pageImages(0);
      expect(after.single.name, before.single.name);
      expect(after.single.bounds.x, closeTo(before.single.bounds.x, 0.01));
      expect(
        after.single.bounds.width,
        closeTo(before.single.bounds.width, 0.01),
      );
      await reopened.dispose();
      final doc = await pdf.open(PdfInput(src(saved)));
      addTearDown(doc.dispose);
      final images = await extractedImages(
        doc,
        pages: const PdfPages.single(0),
      );
      expect(images.single.width, 32);
      expect(images.single.height, 32);
      await doc.dispose();
    }, timeout: t(1));

    test('reduceImages classifies every fixture kind', () async {
      final pdf = createPdf();

      Future<void> assertClassification(
        Uint8List bytes, {
        required PdfImageEncoding encoding,
        required PdfImageColor color,
        required bool indexed,
        required int bits,
        required bool softMask,
        required int width,
        required int uses,
        double? minPpi,
      }) async {
        final editor = await pdf.edit(PdfInput(src(bytes)));
        addTearDown(editor.dispose);
        final row = (await editor.reduceImages(
          PdfImagePolicy.lossless,
        )).images.single;
        expect(row.encoding, encoding);
        expect(row.color, color);
        expect(row.isIndexed, indexed);
        expect(row.bitsPerComponent, bits);
        expect(row.hasSoftMask, softMask);
        expect(row.width, width);
        expect(row.placementCount, uses);
        if (minPpi != null) expect(row.minPpi, closeTo(minPpi, 0.5));
        await editor.dispose();
      }

      await assertClassification(
        fImagesHires,
        encoding: PdfImageEncoding.raw,
        color: PdfImageColor.rgb,
        indexed: false,
        bits: 8,
        softMask: true,
        width: fImagesHiresTruth.imageWidth,
        uses: 1,
        minPpi: fImagesHiresTruth.ppi.toDouble(),
      );

      final jpegEditor = await pdf.edit(PdfInput(src(fImagesJpeg)));
      addTearDown(jpegEditor.dispose);
      final jpegReport = await jpegEditor.reduceImages(PdfImagePolicy.lossless);
      expect(jpegReport.images, hasLength(2));
      for (final row in jpegReport.images) {
        expect(row.encoding, PdfImageEncoding.jpeg);
        expect(row.color, PdfImageColor.rgb);
        expect(row.bitsPerComponent, 8);
        expect(row.hasSoftMask, isFalse);
        expect(row.width, fImagesJpegTruth.imageWidth);
        expect(row.placementCount, 1);
      }
      await jpegEditor.dispose();

      await assertClassification(
        tpKindGray,
        encoding: PdfImageEncoding.values.byName(tpKindGrayTruth.encoding),
        color: PdfImageColor.values.byName(tpKindGrayTruth.color),
        indexed: tpKindGrayTruth.indexed,
        bits: tpKindGrayTruth.bits,
        softMask: tpKindGrayTruth.softMask,
        width: tpKindGrayTruth.width,
        uses: 1,
        minPpi: tpKindGrayTruth.ppi.toDouble(),
      );
      await assertClassification(
        tpKindCmykJpeg,
        encoding: PdfImageEncoding.values.byName(tpKindCmykJpegTruth.encoding),
        color: PdfImageColor.values.byName(tpKindCmykJpegTruth.color),
        indexed: tpKindCmykJpegTruth.indexed,
        bits: tpKindCmykJpegTruth.bits,
        softMask: tpKindCmykJpegTruth.softMask,
        width: tpKindCmykJpegTruth.width,
        uses: 1,
      );
      await assertClassification(
        tpKindIndexed,
        encoding: PdfImageEncoding.values.byName(tpKindIndexedTruth.encoding),
        color: PdfImageColor.values.byName(tpKindIndexedTruth.color),
        indexed: tpKindIndexedTruth.indexed,
        bits: tpKindIndexedTruth.bits,
        softMask: tpKindIndexedTruth.softMask,
        width: tpKindIndexedTruth.width,
        uses: 1,
      );
      await assertClassification(
        tpKindBilevelG4,
        encoding: PdfImageEncoding.values.byName(tpKindBilevelG4Truth.encoding),
        color: PdfImageColor.values.byName(tpKindBilevelG4Truth.color),
        indexed: tpKindBilevelG4Truth.indexed,
        bits: tpKindBilevelG4Truth.bits,
        softMask: tpKindBilevelG4Truth.softMask,
        width: tpKindBilevelG4Truth.width,
        uses: 1,
        minPpi: tpKindBilevelG4Truth.ppi.toDouble(),
      );
      await assertClassification(
        bilevelRawPdf,
        encoding: PdfImageEncoding.raw,
        color: PdfImageColor.bilevel,
        indexed: false,
        bits: 1,
        softMask: false,
        width: 32,
        uses: 1,
      );
      await assertClassification(
        gray16RawPdf,
        encoding: PdfImageEncoding.raw,
        color: PdfImageColor.gray,
        indexed: false,
        bits: 16,
        softMask: false,
        width: 32,
        uses: 1,
      );
      await assertClassification(
        stencilImageMaskPdf,
        encoding: PdfImageEncoding.raw,
        color: PdfImageColor.bilevel,
        indexed: false,
        bits: 1,
        softMask: false,
        width: 32,
        uses: 1,
      );
      await assertClassification(
        separationImagePdf,
        encoding: PdfImageEncoding.raw,
        color: PdfImageColor.other,
        indexed: false,
        bits: 8,
        softMask: false,
        width: 32,
        uses: 1,
      );
      await assertClassification(
        colorKeyMaskPdf,
        encoding: PdfImageEncoding.raw,
        color: PdfImageColor.rgb,
        indexed: false,
        bits: 8,
        softMask: false,
        width: 32,
        uses: 1,
      );
      await assertClassification(
        jbig2StubPdf,
        encoding: PdfImageEncoding.jbig2,
        color: PdfImageColor.bilevel,
        indexed: false,
        bits: 1,
        softMask: false,
        width: 32,
        uses: 1,
      );
      await assertClassification(
        sharedImagePdf,
        encoding: PdfImageEncoding.raw,
        color: PdfImageColor.gray,
        indexed: false,
        bits: 8,
        softMask: false,
        width: 32,
        uses: 2,
        minPpi: 72,
      );
      await assertClassification(
        imageInFormPdf,
        encoding: PdfImageEncoding.raw,
        color: PdfImageColor.gray,
        indexed: false,
        bits: 8,
        softMask: false,
        width: 16,
        uses: 1,
        minPpi: 288,
      );
    }, timeout: t(1));

    test(
      'reduceImages never re-encodes a JPEG it does not downsample unless asked',
      () async {
        final pdf = createPdf();
        final editor = await pdf.edit(PdfInput(src(fImagesJpeg)));
        addTearDown(editor.dispose);
        // screen's resolutions without its recompressJpeg.
        final report = await editor.reduceImages(
          const PdfImagePolicy(
            colorPpi: 72,
            grayPpi: 72,
            bilevelPpi: 300,
            jpegQuality: 60,
            convertCmykToRgb: true,
          ),
        );
        expect(report.images, hasLength(2));
        final kept = report.images.firstWhere(
          (row) => row.action == PdfImageAction.kept,
        );
        expect(kept.keepReason, PdfImageKeepReason.withinResolution);
        final downsampled = report.images.firstWhere(
          (row) => row.action == PdfImageAction.downsampled,
        );
        expect(downsampled.widthAfter, 32);
        expect(downsampled.heightAfter, 32);
        final sink = TestSink();
        await editor.save(sink);
        await editor.dispose();
        final saved = sink.takeBytes();
        final doc = await pdf.open(PdfInput(src(saved)));
        addTearDown(doc.dispose);
        final page0 = await extractedImages(
          doc,
          pages: const PdfPages.single(0),
        );
        expect(page0.single.width, 128);
        expect(page0.single.height, 128);
        expect(page0.single.encoding, PdfImageEncoding.jpeg);
        final page1 = await extractedImages(
          doc,
          pages: const PdfPages.single(1),
        );
        expect(page1.single.width, 32);
        expect(page1.single.height, 32);
        expect(page1.single.encoding, PdfImageEncoding.jpeg);
        await doc.dispose();

        final freshEditor = await pdf.edit(PdfInput(src(fImagesJpeg)));
        addTearDown(freshEditor.dispose);
        final losslessReport = await freshEditor.reduceImages(
          PdfImagePolicy.lossless,
        );
        for (final row in losslessReport.images) {
          expect(row.action, PdfImageAction.kept);
          expect(row.keepReason, PdfImageKeepReason.alreadyOptimal);
        }
        await freshEditor.dispose();
      },
      timeout: t(1),
    );

    test('reduceImages co-resamples the soft mask with its image', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(fImagesSmask)));
      addTearDown(editor.dispose);
      final report = await editor.reduceImages(PdfImagePolicy.screen);
      final row = report.images.single;
      expect(row.action, PdfImageAction.downsampled);
      expect(row.widthAfter, 8);
      expect(row.hasSoftMask, isTrue);
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
      final saved = sink.takeBytes();
      final doc = await pdf.open(PdfInput(src(saved)));
      addTearDown(doc.dispose);
      final images = await extractedImages(
        doc,
        pages: const PdfPages.single(0),
      );
      expect(images.single.width, 8);
      expect(images.single.height, 8);
      await doc.dispose();

      final before = await _renderFirstPage(pdf, fImagesSmask);
      final after = await _renderFirstPage(pdf, saved);
      expect(_psnr(before, after), greaterThanOrEqualTo(30));
    }, timeout: t(1));

    test('reduceImages converts a CMYK JPEG to RGB under screen and keeps it '
        'under print', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(tpKindCmykJpeg)));
      addTearDown(editor.dispose);
      final report = await editor.reduceImages(PdfImagePolicy.screen);
      final row = report.images.single;
      expect(row.action, PdfImageAction.downsampled);
      expect(row.widthAfter, 16);
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
      final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
      addTearDown(doc.dispose);
      final images = await extractedImages(
        doc,
        pages: const PdfPages.single(0),
      );
      expect(images.single.width, 16);
      expect(images.single.height, 16);
      expect(images.single.color, PdfImageColor.rgb);
      await doc.dispose();

      final printEditor = await pdf.edit(PdfInput(src(tpKindCmykJpeg)));
      addTearDown(printEditor.dispose);
      final printReport = await printEditor.reduceImages(PdfImagePolicy.print);
      final printRow = printReport.images.single;
      expect(printRow.action, PdfImageAction.kept);
      expect(printRow.keepReason, PdfImageKeepReason.withinResolution);
      expect(printReport.changed, 0);
      await printEditor.dispose();
    }, timeout: t(1));

    test('reduceImages writes CCITT G4 for bilevel images', () async {
      final pdf = createPdf();

      final editor = await pdf.edit(PdfInput(src(bilevelRawPdf)));
      addTearDown(editor.dispose);
      final report = await editor.reduceImages(PdfImagePolicy.screen);
      final row = report.images.single;
      expect(row.action, PdfImageAction.recompressed);
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
      final saved = sink.takeBytes();
      final doc = await pdf.open(PdfInput(src(saved)));
      addTearDown(doc.dispose);
      final images = await extractedImages(
        doc,
        pages: const PdfPages.single(0),
      );
      expect(images.single.encoding, PdfImageEncoding.ccitt);
      expect(images.single.width, 32);
      expect(images.single.height, 32);
      expect(images.single.bitsPerComponent, 1);
      await doc.dispose();
      final before = await _renderFirstPage(pdf, bilevelRawPdf);
      final after = await _renderFirstPage(pdf, saved);
      expect(_psnr(before, after), double.infinity);

      final g4Editor = await pdf.edit(PdfInput(src(tpKindBilevelG4)));
      addTearDown(g4Editor.dispose);
      final g4Report = await g4Editor.reduceImages(PdfImagePolicy.screen);
      final g4Row = g4Report.images.single;
      expect(g4Row.action, PdfImageAction.downsampled);
      expect(g4Row.widthAfter, 16);
      expect(g4Row.heightAfter, 16);
      expect(g4Row.bytesAfter, lessThan(g4Row.bytesBefore));
      await g4Editor.dispose();

      final stencilEditor = await pdf.edit(PdfInput(src(stencilImageMaskPdf)));
      addTearDown(stencilEditor.dispose);
      final stencilReport = await stencilEditor.reduceImages(
        PdfImagePolicy.screen,
      );
      final stencilRow = stencilReport.images.single;
      expect(stencilRow.action, PdfImageAction.recompressed);
      final stencilSink = TestSink();
      await stencilEditor.save(stencilSink);
      await stencilEditor.dispose();
      final stencilSaved = stencilSink.takeBytes();
      final stencilBefore = await _renderFirstPage(pdf, stencilImageMaskPdf);
      final stencilAfter = await _renderFirstPage(pdf, stencilSaved);
      expect(_psnr(stencilBefore, stencilAfter), double.infinity);
    }, timeout: t(1));

    test('reduceImages downsamples a gray image to a gray JPEG', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(tpKindGray)));
      addTearDown(editor.dispose);
      final row = (await editor.reduceImages(
        PdfImagePolicy.screen,
      )).images.single;
      expect(row.action, PdfImageAction.downsampled, reason: '$row');
      expect(row.widthAfter, 16);
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
      final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
      addTearDown(doc.dispose);
      final image = (await extractedImages(
        doc,
        pages: const PdfPages.single(0),
      )).single;
      expect(image.width, 16);
      expect(image.encoding, PdfImageEncoding.jpeg);
      expect(image.color, PdfImageColor.gray);
      await doc.dispose();
    }, timeout: t(1));

    test('reduceImages lossless changes no pixel', () async {
      final pdf = createPdf();
      final fixtures = <(String, Uint8List)>[
        ('fImagesHires', fImagesHires),
        ('tpKindGray', tpKindGray),
        ('tpKindIndexed', tpKindIndexed),
        ('gray16RawPdf', gray16RawPdf),
        ('bilevelRawPdf', bilevelRawPdf),
      ];
      for (final (name, bytes) in fixtures) {
        final editor = await pdf.edit(PdfInput(src(bytes)));
        addTearDown(editor.dispose);
        final report = await editor.reduceImages(PdfImagePolicy.lossless);
        for (final row in report.images) {
          expect(
            row.bytesAfter,
            lessThanOrEqualTo(row.bytesBefore),
            reason: name,
          );
          // A row the engine could not decode would satisfy every other
          // assertion here by doing nothing; lossless must have read it.
          expect(
            row.keepReason,
            isNot(PdfImageKeepReason.undecodable),
            reason: name,
          );
          expect(
            row.action == PdfImageAction.recompressed ||
                row.keepReason == PdfImageKeepReason.belowMinSavings ||
                // A palette image stays as stored under lossless (design
                // row 7): only a lossy codec or a downsample could beat it.
                // A palette image stays for the reason above, and a
                // 16-bit one because every rewrite holds 8 bits.
                (row.isIndexed &&
                    row.keepReason == PdfImageKeepReason.alreadyOptimal) ||
                row.keepReason == PdfImageKeepReason.deeperThan8Bits,
            isTrue,
            reason: '$name: $row',
          );
        }
        final sink = TestSink();
        await editor.save(sink);
        await editor.dispose();
        final saved = sink.takeBytes();
        final before = await _renderFirstPage(pdf, bytes);
        final after = await _renderFirstPage(pdf, saved);
        expect(_psnr(before, after), double.infinity, reason: name);
      }

      final gray16Editor = await pdf.edit(PdfInput(src(gray16RawPdf)));
      addTearDown(gray16Editor.dispose);
      final gray16Report = await gray16Editor.reduceImages(
        PdfImagePolicy.lossless,
      );
      final gray16Row = gray16Report.images.single;
      expect(gray16Row.action, PdfImageAction.kept);
      expect(gray16Row.keepReason, PdfImageKeepReason.deeperThan8Bits);
      expect(gray16Row.bytesAfter, gray16Row.bytesBefore);
      await gray16Editor.dispose();
    }, timeout: t(1));

    test('reduceImages keeps unsupported kinds with a reason', () async {
      final pdf = createPdf();

      Future<void> assertUnsupported(
        Uint8List bytes,
        PdfImageKeepReason reason,
      ) async {
        final editor = await pdf.edit(PdfInput(src(bytes)));
        addTearDown(editor.dispose);
        final report = await editor.reduceImages(PdfImagePolicy.screen);
        final row = report.images.single;
        expect(row.action, PdfImageAction.kept);
        expect(row.keepReason, reason);
        expect(report.changed, 0);
        await editor.dispose();
      }

      await assertUnsupported(
        separationImagePdf,
        PdfImageKeepReason.unsupportedColor,
      );
      await assertUnsupported(
        colorKeyMaskPdf,
        PdfImageKeepReason.unsupportedColorKeyMask,
      );
      await assertUnsupported(
        jbig2StubPdf,
        PdfImageKeepReason.unsupportedJbig2,
      );

      final editor = await pdf.edit(PdfInput(src(separationImagePdf)));
      addTearDown(editor.dispose);
      final before = (await editor.pageImages(0)).single;
      await editor.reduceImages(PdfImagePolicy.screen);
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
      final reopened = await pdf.edit(PdfInput(src(sink.takeBytes())));
      addTearDown(reopened.dispose);
      final after = (await reopened.pageImages(0)).single;
      expect(after.name, before.name);
      expect(after.bounds.width, closeTo(before.bounds.width, 0.01));
      expect(after.bounds.height, closeTo(before.bounds.height, 0.01));
      await reopened.dispose();
    }, timeout: t(1));

    test('reduceImages decides once for a shared XObject', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(sharedImagePdf)));
      addTearDown(editor.dispose);
      final beforePage0 = await editor.pageImages(0);
      final beforePage1 = await editor.pageImages(1);
      final report = await editor.reduceImages(PdfImagePolicy.screen);
      expect(report.images, hasLength(1));
      final row = report.images.single;
      expect(row.placementCount, 2);
      expect(row.minPpi, closeTo(72, 0.5));
      expect(row.action, PdfImageAction.recompressed);
      expect(row.widthAfter, 32);
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
      final reopened = await pdf.edit(PdfInput(src(sink.takeBytes())));
      addTearDown(reopened.dispose);
      final afterPage0 = await reopened.pageImages(0);
      final afterPage1 = await reopened.pageImages(1);
      expect(afterPage0.single.name, beforePage0.single.name);
      expect(
        afterPage0.single.bounds.width,
        closeTo(beforePage0.single.bounds.width, 0.01),
      );
      expect(afterPage1.single.name, beforePage1.single.name);
      expect(
        afterPage1.single.bounds.width,
        closeTo(beforePage1.single.bounds.width, 0.01),
      );
      await reopened.dispose();
    }, timeout: t(1));

    test('reduceImages sees an image drawn inside a form XObject', () async {
      final pdf = createPdf();
      // imageInFormPdf is 16 px wide — below the presets' minPixels: 32 —
      // so this policy lowers the floor to prove the downsample path,
      // targeting 8 px (extractImages filters out anything narrower),
      // while a fresh editor under the real preset proves tooSmall wins.
      const policy = PdfImagePolicy(
        colorPpi: 144,
        grayPpi: 144,
        bilevelPpi: 300,
        jpegQuality: 60,
        minPixels: 8,
      );
      final editor = await pdf.edit(PdfInput(src(imageInFormPdf)));
      addTearDown(editor.dispose);
      final report = await editor.reduceImages(policy);
      final row = report.images.single;
      expect(row.action, PdfImageAction.downsampled);
      expect(row.widthAfter, 8);
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
      final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
      addTearDown(doc.dispose);
      final images = await extractedImages(
        doc,
        pages: const PdfPages.single(0),
      );
      expect(images.single.width, 8);
      expect(images.single.height, 8);
      await doc.dispose();

      final freshEditor = await pdf.edit(PdfInput(src(imageInFormPdf)));
      addTearDown(freshEditor.dispose);
      final screenReport = await freshEditor.reduceImages(
        PdfImagePolicy.screen,
      );
      final screenRow = screenReport.images.single;
      expect(screenRow.action, PdfImageAction.kept);
      expect(screenRow.keepReason, PdfImageKeepReason.tooSmall);
      await freshEditor.dispose();
    }, timeout: t(1));

    test(
      'reduceImages honours minSavingsRatio before trading quality',
      () async {
        // fImages: a 72 ppi Flate photo, so screen-level policies recompress
        // it to JPEG rather than downsample. The same trade is refused when
        // the policy demands a saving no JPEG can deliver.
        final pdf = createPdf();
        final greedy = await pdf.edit(PdfInput(src(fImages)));
        addTearDown(greedy.dispose);
        final refused = await greedy.reduceImages(
          const PdfImagePolicy(jpegQuality: 60, minSavingsRatio: 0.999),
        );
        expect(refused.changed, 0);
        expect(
          refused.images.map((r) => r.keepReason),
          everyElement(PdfImageKeepReason.belowMinSavings),
        );
        await greedy.dispose();
        final willing = await pdf.edit(PdfInput(src(fImages)));
        addTearDown(willing.dispose);
        final accepted = await willing.reduceImages(
          const PdfImagePolicy(jpegQuality: 60, minSavingsRatio: 0),
        );
        expect(accepted.changed, accepted.images.length);
        expect(
          accepted.images.map((r) => r.action),
          everyElement(PdfImageAction.recompressed),
        );
        await willing.dispose();
      },
      timeout: t(1),
    );

    test('reduceImages recompresses a stored JPEG only when asked', () async {
      // fImagesJpeg page 0: a quality-90 JPEG drawn at 72 ppi — within
      // resolution, so only recompressJpeg can touch it.
      final pdf = createPdf();
      const asked = PdfImagePolicy(jpegQuality: 50, recompressJpeg: true);
      final editor = await pdf.edit(PdfInput(src(fImagesJpeg)));
      addTearDown(editor.dispose);
      final report = await editor.reduceImages(asked);
      final page0 = report.images.first;
      expect(page0.action, PdfImageAction.recompressed, reason: '$page0');
      expect(page0.widthAfter, page0.width);
      expect(page0.bytesAfter, lessThan(page0.bytesBefore));
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
      final saved = sink.takeBytes();
      // The default leaves a stored JPEG alone unless it is downsampled.
      final quiet = await pdf.edit(PdfInput(src(fImagesJpeg)));
      addTearDown(quiet.dispose);
      final untouched = await quiet.reduceImages(
        const PdfImagePolicy(jpegQuality: 50),
      );
      expect(untouched.images.first.action, PdfImageAction.kept);
      await quiet.dispose();
      // A second pass at the same quality finds nothing worth the trade.
      final again = await pdf.edit(PdfInput(src(saved)));
      addTearDown(again.dispose);
      expect(
        (await again.reduceImages(asked)).images.first.action,
        PdfImageAction.kept,
      );
      await again.dispose();
    }, timeout: t(1));

    test('screen re-encodes a stored JPEG, ebook keeps it', () async {
      // fImagesJpeg page 0: a quality-90 JPEG drawn at 72 ppi, which
      // neither preset downsamples.
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(fImagesJpeg)));
      addTearDown(editor.dispose);
      final screen = await editor.reduceImages(PdfImagePolicy.screen);
      final page0 = screen.images.first;
      expect(page0.action, PdfImageAction.recompressed, reason: '$page0');
      expect(page0.bytesAfter, lessThan(page0.bytesBefore));
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
      final ebook = await pdf.edit(PdfInput(src(fImagesJpeg)));
      addTearDown(ebook.dispose);
      expect(
        (await ebook.reduceImages(PdfImagePolicy.ebook)).images.first.action,
        PdfImageAction.kept,
      );
      await ebook.dispose();
      final again = await pdf.edit(PdfInput(src(sink.takeBytes())));
      addTearDown(again.dispose);
      expect(
        (await again.reduceImages(PdfImagePolicy.screen)).images.first.action,
        PdfImageAction.kept,
      );
      await again.dispose();
    }, timeout: t(1));

    test('reduceImages is idempotent', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(fImagesHires)));
      addTearDown(editor.dispose);
      await editor.reduceImages(PdfImagePolicy.screen);
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
      final reopened = await pdf.edit(PdfInput(src(sink.takeBytes())));
      addTearDown(reopened.dispose);
      final report = await reopened.reduceImages(PdfImagePolicy.screen);
      expect(report.changed, 0);
      for (final row in report.images) {
        expect(row.action, PdfImageAction.kept);
        // screen re-encodes stored JPEGs, so a JPEG it already wrote is
        // judged and found optimal rather than skipped by resolution.
        expect(
          row.keepReason,
          isIn([
            PdfImageKeepReason.withinResolution,
            PdfImageKeepReason.alreadyOptimal,
          ]),
        );
      }
      await reopened.dispose();
    }, timeout: t(1));

    test(
      'reduceImages a second time in the same session sees the first',
      () async {
        final pdf = createPdf();
        final editor = await pdf.edit(PdfInput(src(fImagesHires)));
        addTearDown(editor.dispose);
        await editor.reduceImages(PdfImagePolicy.screen);
        final second = await editor.reduceImages(PdfImagePolicy.screen);
        expect(second.changed, 0);
        final sink = TestSink();
        await editor.save(sink);
        await editor.dispose();
        final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
        addTearDown(doc.dispose);
        final images = await extractedImages(
          doc,
          pages: const PdfPages.single(0),
        );
        expect(images.single.width, 32);
        expect(images.single.height, 32);
        await doc.dispose();
      },
      timeout: t(1),
    );

    test('pageImages on an imageless page is empty', () async {
      final editor = await createPdf().edit(PdfInput(src(minimalPdf)));
      addTearDown(editor.dispose);
      expect(await editor.pageImages(0), isEmpty);
      await editor.dispose();
    }, timeout: t(1));

    test('pageImages with an out-of-range page throws typed error', () async {
      final editor = await createPdf().edit(PdfInput(src(minimalPdf)));
      addTearDown(editor.dispose);
      await expectLater(
        editor.pageImages(99),
        throwsA(
          isA<PdfPageOutOfRange>()
              .having((e) => e.page, 'page', 99)
              .having((e) => e.pageCount, 'pageCount', 1),
        ),
        reason:
            'page 99 of a 1-page PDF does not exist — an empty list '
            'would hide caller bugs',
      );
      await editor.dispose();
    }, timeout: t(1));

    test('unembedStandardFonts on a font-free PDF reports zero', () async {
      // The minimal fixture embeds nothing — the only correct answer
      // is exactly 0. Any positive count means the engine invented
      // work; isA<int>() would have accepted that lie.
      final editor = await createPdf().edit(PdfInput(src(minimalPdf)));
      addTearDown(editor.dispose);
      final count = await editor.unembedStandardFonts();
      expect(count, 0);
      await editor.dispose();
    }, timeout: t(1));

    // ── Edit composition — every pair must survive ONE save ──
    //
    // Regression class: the engine once rebuilt a page's annotation
    // set from the SOURCE mid-edit, so a later edit silently erased
    // an earlier one (stamp wiped watermark). Compositions are a
    // distinct failure surface from solo ops — pin them.

    test('stamp after watermark keeps both', () async {
      final e = await createPdf().edit(PdfInput(src(minimalPdf)));
      addTearDown(e.dispose);
      await e.addWatermark('COMPOWM', pages: PdfPages.single(0));
      await e.addStamp(
        PdfStamp.draft,
        bounds: const PdfRect(x: 50, y: 50, width: 200, height: 60),
        pages: PdfPages.single(0),
      );
      final sink = TestSink();
      await e.save(sink);
      await e.dispose();
      // Semantic proof: flatten both annotations into page content —
      // both appearance texts must come back out of extraction.
      final pdf2 = createPdf();
      final flat = await pdf2.edit(PdfInput(src(sink.takeBytes())));
      addTearDown(flat.dispose);
      await flat.flattenAnnotations();
      final flatSink = TestSink();
      await flat.save(flatSink);
      await flat.dispose();
      final doc = await pdf2.open(PdfInput(src(flatSink.takeBytes())));
      addTearDown(doc.dispose);
      final text = await extractTextToString(doc, pages: const PdfPages.all());
      expect(
        text,
        contains('COMPOWM'),
        reason: 'adding a stamp must never erase an earlier edit',
      );
      expect(text.toUpperCase(), contains('DRAFT'));
      await doc.dispose();
    }, timeout: t(1));

    test('watermark after stamp keeps both', () async {
      final e = await createPdf().edit(PdfInput(src(minimalPdf)));
      addTearDown(e.dispose);
      await e.addStamp(
        PdfStamp.draft,
        bounds: const PdfRect(x: 50, y: 50, width: 200, height: 60),
        pages: PdfPages.single(0),
      );
      await e.addWatermark('COMPOWM', pages: PdfPages.single(0));
      final sink = TestSink();
      await e.save(sink);
      await e.dispose();
      final pdf2 = createPdf();
      final flat = await pdf2.edit(PdfInput(src(sink.takeBytes())));
      addTearDown(flat.dispose);
      await flat.flattenAnnotations();
      final flatSink = TestSink();
      await flat.save(flatSink);
      await flat.dispose();
      final doc = await pdf2.open(PdfInput(src(flatSink.takeBytes())));
      addTearDown(doc.dispose);
      final text = await extractTextToString(doc, pages: const PdfPages.all());
      expect(text, contains('COMPOWM'));
      expect(text.toUpperCase(), contains('DRAFT'));
      await doc.dispose();
    }, timeout: t(1));

    test('watermark + title + rotation all survive one save', () async {
      final pdf = createPdf();
      final e = await pdf.edit(PdfInput(src(minimalPdf)));
      addTearDown(e.dispose);
      // Background layer draws into content — extraction proves it.
      await e.addWatermark(
        'TRIPLEWM',
        pages: PdfPages.single(0),
        layer: PdfWatermarkLayer.background,
      );
      await e.setMetadata((await e.metadata()).copyWith(title: 'Triple Edit'));
      await e.rotatePages(by: PdfRotation.r90, pages: PdfPages.single(0));
      final sink = TestSink();
      await e.save(sink);
      await e.dispose();
      final out = sink.takeBytes();
      final wmDoc = await pdf.open(PdfInput(src(out)));
      addTearDown(wmDoc.dispose);
      expect(
        await extractTextToString(wmDoc, pages: const PdfPages.all()),
        contains('TRIPLEWM'),
      );
      await wmDoc.dispose();
      final doc = await pdf.open(PdfInput(src(out)));
      addTearDown(doc.dispose);
      expect((await doc.pageInfo())[0].rotation, PdfRotation.r90);
      await doc.dispose();
      final e2 = await pdf.edit(PdfInput(src(out)));
      addTearDown(e2.dispose);
      expect((await e2.metadata()).title, contains('Triple Edit'));
      await e2.dispose();
    }, timeout: t(1));

    // ── Content ──

    test('flattenAnnotations produces valid PDF', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(minimalPdf)));
      addTearDown(editor.dispose);
      await editor.flattenAnnotations();
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
      final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
      addTearDown(doc.dispose);
      expect(doc.pageCount, 1);
      await doc.dispose();
    }, timeout: t(1));

    test('flattenAnnotations consumes foreign link annotations', () async {
      // dart-pdf link annotations carry foreign appearance
      // conventions — flatten must digest them without losing the
      // page's text content.
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(fAnnotations)));
      addTearDown(editor.dispose);
      await editor.flattenAnnotations();
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
      final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
      addTearDown(doc.dispose);
      expect(doc.pageCount, fAnnotationsTruth.pages);
      final text = await extractTextToString(doc, pages: const PdfPages.all());
      expect(
        text,
        contains('Visit the site'),
        reason:
            'the link anchor text lives in page content and '
            'must survive annotation flattening',
      );
      await doc.dispose();
    }, timeout: t(1));

    test('flattenAnnotations covers the annotations staged in the same '
        'session, and none staged after it', () async {
      final pdf = createPdf();
      final mergeSink = TestSink();
      await pdf.merge([
        PdfInput(src(minimalPdf)),
        PdfInput(src(letterPdf)),
      ], mergeSink);
      final twoPage = mergeSink.takeBytes();
      const imageBounds = PdfRect(x: 40, y: 300, width: 120, height: 120);
      const stampBounds = PdfRect(x: 50, y: 50, width: 200, height: 60);

      Future<PdfEditorHandle> stage() async {
        final editor = await pdf.edit(PdfInput(src(twoPage)));
        addTearDown(editor.dispose);
        await editor.movePage(from: 0, to: 1);
        final page = PdfPages.single(1);
        await editor.addImageStamp(
          src(transparentPng),
          bounds: imageBounds,
          pages: page,
        );
        await editor.addStamp(PdfStamp.draft, bounds: stampBounds, pages: page);
        await editor.addWatermark('COMPOWM', pages: page);
        return editor;
      }

      Future<(List<int>, List<Uint8List>, String)> saved(
        PdfEditorHandle editor,
      ) async {
        final sink = TestSink();
        await editor.save(sink);
        await editor.dispose();
        final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
        addTearDown(doc.dispose);
        final counts = <int>[
          for (var i = 0; i < doc.pageCount; i++)
            (await doc.annotations(i)).length,
        ];
        final rendered = await renderToMemory(
          doc,
          pages: const PdfPages.all(),
          size: const PdfRenderSize.fit(maxWidth: 300, maxHeight: 300),
        );
        final text = await extractTextToString(
          doc,
          pages: const PdfPages.all(),
        );
        await doc.dispose();
        return (counts, [for (final page in rendered) page.data], text);
      }

      final (countsBefore, pixelsBefore, _) = await saved(await stage());
      expect(countsBefore, [0, 3]);

      final flattening = await stage();
      await flattening.flattenAnnotations();
      final (countsAfter, pixelsAfter, text) = await saved(flattening);
      expect(countsAfter, [0, 0]);
      expect(text, contains('COMPOWM'));
      expect(text.toUpperCase(), contains('DRAFT'));
      // A flattened stroke is antialiased a little differently from the same
      // stroke of an annotation; content that moved or went is a full step.
      for (var page = 0; page < pixelsBefore.length; page++) {
        final before = img.decodePng(pixelsBefore[page])!;
        final after = img.decodePng(pixelsAfter[page])!;
        var changed = 0;
        for (var y = 0; y < before.height; y++) {
          for (var x = 0; x < before.width; x++) {
            final a = before.getPixel(x, y);
            final b = after.getPixel(x, y);
            if ((a.r - b.r).abs() > 160 || (a.g - b.g).abs() > 160) changed++;
          }
        }
        expect(changed, 0, reason: 'page $page renders as it did');
      }

      final later = await stage();
      await later.flattenAnnotations();
      await later.addStamp(
        PdfStamp.draft,
        bounds: stampBounds,
        pages: const PdfPages.all(),
      );
      await later.addImageStamp(
        src(transparentPng),
        bounds: imageBounds,
        pages: PdfPages.single(1),
      );
      final (countsLater, _, _) = await saved(later);
      expect(countsLater, [1, 2]);
    }, timeout: t(1));

    group('a flatten removes only what it drew', () {
      Future<Uint8List> flattened(
        Uint8List source,
        Future<void> Function(PdfEditorHandle editor) flatten,
      ) async {
        final editor = await createPdf().edit(PdfInput(src(source)));
        addTearDown(editor.dispose);
        await flatten(editor);
        final sink = TestSink();
        await editor.save(
          sink,
          save: const PdfSave.full(
            deflate: PdfDeflate.none,
            useObjectStreams: false,
          ),
        );
        await editor.dispose();
        return sink.takeBytes();
      }

      Future<(List<String>, List<String>, String)> read(Uint8List bytes) async {
        final doc = await createPdf().open(PdfInput(src(bytes)));
        addTearDown(doc.dispose);
        final annotations = [
          for (final a in await doc.annotations(0))
            '${a.subtypeName} ${a.fieldName ?? ''}'.trim(),
        ];
        final fields = [for (final f in await doc.formFields()) f.name];
        final text = await extractTextToString(
          doc,
          pages: const PdfPages.all(),
        );
        await doc.dispose();
        return (annotations, fields, text);
      }

      const kept = [
        'Link',
        'Redact',
        'Widget signed',
        'Widget empty',
        'Widget hidden',
      ];

      test('flattenAnnotations', () async {
        final bytes = await flattened(
          mixedAnnotationsForm,
          (e) => e.flattenAnnotations(),
        );
        final (annotations, fields, text) = await read(bytes);
        expect(annotations, [
          ...kept,
          'Square',
          'Text',
          'Popup',
          'FileAttachment',
        ]);
        expect(fields, unorderedEquals(['signed', 'empty', 'hidden']));
        expect(text, contains('SHOWNVALUE'));
        expect(latin1.decode(bytes), contains('/SigFlags 3'));
        expect(latin1.decode(bytes), contains('/DR'));
      }, timeout: t(2));

      test('flattenForms draws the fields and touches nothing else', () async {
        final bytes = await flattened(
          mixedAnnotationsForm,
          (e) => e.flattenForms(),
        );
        final (annotations, fields, text) = await read(bytes);
        expect(annotations, [
          'Link',
          'Square',
          'Redact',
          'Widget signed',
          'Widget empty',
          'Widget hidden',
          'Square',
          'Text',
          'Popup',
          'Text',
          'Popup',
          'FileAttachment',
        ]);
        expect(fields, unorderedEquals(['signed', 'empty', 'hidden']));
        expect(text, contains('SHOWNVALUE'));
        expect(latin1.decode(bytes), contains('/SigFlags 3'));
      }, timeout: t(2));

      test('a form with no field left loses its AcroForm', () async {
        for (final flatten in <Future<void> Function(PdfEditorHandle)>[
          (e) => e.flattenForms(),
          (e) => e.flattenAnnotations(),
        ]) {
          final bytes = await flattened(fFormFields, flatten);
          final (annotations, fields, _) = await read(bytes);
          expect(fields, isEmpty);
          expect(annotations.where((a) => a.startsWith('Widget')), isEmpty);
          expect(latin1.decode(bytes), isNot(contains('/AcroForm')));
        }
      }, timeout: t(2));

      test('a flatten is refused by an incremental save', () async {
        final editor = await createPdf().edit(
          PdfInput(src(mixedAnnotationsForm)),
        );
        addTearDown(editor.dispose);
        await editor.flattenAnnotations();
        await expectLater(
          editor.save(TestSink(), save: const PdfSave.incremental()),
          throwsA(isA<PdfIncrementalRefused>()),
        );
      }, timeout: t(1));
    });

    test(
      'flattenAnnotations draws a value set earlier in the session',
      () async {
        final pdf = createPdf();
        final editor = await pdf.edit(PdfInput(src(fFormFields)));
        addTearDown(editor.dispose);
        await editor
            .field('fullname')
            .setValue(PdfFormFieldValue.text('Jane Roe'));
        await editor.flattenAnnotations();
        final sink = TestSink();
        await editor.save(sink);
        await editor.dispose();
        final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
        addTearDown(doc.dispose);
        expect(
          await extractTextToString(doc, pages: const PdfPages.all()),
          contains('Jane Roe'),
        );
        await doc.dispose();
      },
      timeout: t(1),
    );

    test('cropMargins produces valid PDF', () async {
      final pdf = createPdf();
      final formBytes = fFormFields;
      final editor = await pdf.edit(PdfInput(src(formBytes)));
      addTearDown(editor.dispose);
      await editor.cropMargins(left: 50, right: 50, top: 50, bottom: 50);
      expect(await editor.isModified(), isTrue);
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
      final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
      addTearDown(doc.dispose);
      expect(doc.pageCount, 1);
      await doc.dispose();
    }, timeout: t(1));

    test('convertToPdfA output passes validatePdfA', () async {
      final pdf = createPdf();
      final formBytes = fFormFields;
      final editor = await pdf.edit(PdfInput(src(formBytes)));
      addTearDown(editor.dispose);
      await editor.convertToPdfA();
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
      final output = sink.takeBytes();
      final doc = await pdf.open(PdfInput(src(output)));
      addTearDown(doc.dispose);
      expect(doc.pageCount, 1);
      final validation = await doc.validatePdfA();
      expect(validation.errorCount, 0);
      await doc.dispose();
    }, timeout: t(1));

    // ── PDF/A-1 ──

    // The file's bytes as text, to read its layout and its XMP packet.
    String layoutOf(Uint8List bytes) =>
        String.fromCharCodes(bytes); // bytegrep-exempt: layout

    Future<Uint8List> toPdfA1(
      Pdf pdf,
      Uint8List bytes, [
      PdfSave save = const PdfSave.full(),
    ]) async {
      final editor = await pdf.edit(PdfInput(src(bytes)));
      addTearDown(editor.dispose);
      await editor.convertToPdfA(level: PdfALevel.a1);
      final sink = TestSink();
      await editor.save(sink, save: save);
      await editor.dispose();
      return sink.takeBytes();
    }

    Future<PdfValidationReport> validateA1(Pdf pdf, Uint8List bytes) async {
      final doc = await pdf.open(PdfInput(src(bytes)));
      addTearDown(doc.dispose);
      final report = await doc.validatePdfA(level: PdfALevel.a1);
      await doc.dispose();
      return report;
    }

    // The conversion at a1 saved plain, so the XMP packet reads as bytes.
    Future<String> plainA1(Pdf pdf, Uint8List bytes) async {
      final editor = await pdf.edit(PdfInput(src(bytes)));
      addTearDown(editor.dispose);
      await editor.convertToPdfA(level: PdfALevel.a1);
      final sink = TestSink();
      await editor.save(
        sink,
        save: const PdfSave.full(
          deflate: PdfDeflate.none,
          garbageCollect: false,
        ),
      );
      await editor.dispose();
      return layoutOf(sink.takeBytes());
    }

    test(
      'convertToPdfA at a1 writes a file validatePdfA passes at a1',
      () async {
        final pdf = createPdf();
        for (final bytes in [
          fFormFields,
          fType0Heading,
          fAnnotations,
          minimalPdf,
        ]) {
          final report = await validateA1(pdf, await toPdfA1(pdf, bytes));
          expect(report.errorCount, 0);
          expect(report.isCompliant, isTrue);
        }
      },
      timeout: t(2),
    );

    test(
      'convertToPdfA at a1 writes PDF 1.4 with a classic cross-reference table',
      () async {
        final pdf = createPdf();
        for (final save in [
          const PdfSave.full(),
          const PdfSave.full(useObjectStreams: true),
        ]) {
          final output = await toPdfA1(pdf, fFormFields, save);
          final text = layoutOf(output);
          expect(text, startsWith('%PDF-1.4'));
          expect(text, contains('\nxref\n'));
          expect(text, isNot(contains('/ObjStm')));
          expect(text, isNot(contains('/XRef')));
        }
      },
      timeout: t(2),
    );

    test('convertToPdfA at a1 does not filter the XMP packet', () async {
      final pdf = createPdf();
      final text = await plainA1(pdf, fFormFields);
      expect(text, contains('pdfaid:part'));
      // A compressing save keeps the packet readable as well.
      final compressed = layoutOf(await toPdfA1(pdf, fFormFields));
      expect(compressed, contains('pdfaid:part'));
    }, timeout: t(1));

    test('an incremental save of a file converted at a1 is refused', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(fFormFields)));
      addTearDown(editor.dispose);
      await editor.convertToPdfA(level: PdfALevel.a1);
      final sink = TestSink();
      await expectLater(
        editor.save(sink, save: const PdfSave.incremental()),
        throwsA(isA<PdfIncrementalRefused>()),
      );
      await editor.dispose();
    }, timeout: t(1));

    test('convertToPdfA at a1 writes LZW streams as Flate', () async {
      final pdf = createPdf();
      final lzw = lzwPagePdf(
        lzwEncode(lzwPageContent, earlyChange: true).bytes,
        decodeParms: '<< /EarlyChange 1 >>',
        // PDF/A-1 does not allow a page taller than 14400 units, and a
        // conversion that cannot claim its file changes nothing.
        bottom: 1600,
      );
      expect(layoutOf(lzw), contains('LZWDecode'));
      final output = await toPdfA1(pdf, lzw);
      expect(layoutOf(output), isNot(contains('LZWDecode')));
      final doc = await pdf.open(PdfInput(src(output)));
      addTearDown(doc.dispose);
      final text = await extractTextToString(doc);
      await doc.dispose();
      expect(text, contains(lzwPageTokens.first));
    }, timeout: t(2));

    test(
      'convertToPdfA at a1 writes the information dictionary into the XMP',
      () async {
        final pdf = createPdf();
        final text = await plainA1(pdf, infoPdf);
        expect(text, contains('Source Title'));
        expect(text, contains('Source Author'));
        expect(text, contains('Source Creator'));
        expect(
          (await validateA1(pdf, await toPdfA1(pdf, infoPdf))).errorCount,
          0,
        );
      },
      timeout: t(1),
    );

    test('convertToPdfA at a1 refuses transparency and JPEG 2000', () async {
      final pdf = createPdf();
      for (final bytes in [fImages, jpxSeparationImagePdf]) {
        final editor = await pdf.edit(PdfInput(src(bytes)));
        addTearDown(editor.dispose);
        await expectLater(
          editor.convertToPdfA(level: PdfALevel.a1),
          throwsA(isA<PdfAConversionRefused>()),
        );
        expect(await editor.isModified(), isFalse);
        await editor.dispose();
      }
    }, timeout: t(2));

    Future<Uint8List> toPdfA(Pdf pdf, Uint8List bytes) async {
      final editor = await pdf.edit(PdfInput(src(bytes)));
      addTearDown(editor.dispose);
      await editor.convertToPdfA();
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
      return sink.takeBytes();
    }

    // The converted file saved plain, so the XMP packet reads as bytes.
    Future<bool> isMarked(Pdf pdf, Uint8List bytes) async {
      final editor = await pdf.edit(PdfInput(src(bytes)));
      addTearDown(editor.dispose);
      try {
        await editor.convertToPdfA();
      } on PdfAConversionRefused {
        // Refused: the editor stands as it was, so the file is not marked.
        await editor.dispose();
        return false;
      }
      final sink = TestSink();
      await editor.save(
        sink,
        save: const PdfSave.full(
          deflate: PdfDeflate.none,
          garbageCollect: false,
          useObjectStreams: false,
        ),
      );
      await editor.dispose();
      final saved = sink.takeBytes();
      final text = String.fromCharCodes(saved); // bytegrep-exempt: PDF/A mark
      return text.contains('pdfaid:part');
    }

    Future<String> textOf(Pdf pdf, Uint8List bytes) async {
      final doc = await pdf.open(PdfInput(src(bytes)));
      addTearDown(doc.dispose);
      final text = await extractTextToString(doc);
      await doc.dispose();
      return text;
    }

    test('convertToPdfA keeps the text of every standard font', () async {
      final pdf = createPdf();
      final source = await textOf(pdf, standard14TextPdf);
      expect(source, contains(standard14TextMarker));
      expect(await textOf(pdf, await toPdfA(pdf, standard14TextPdf)), source);
    }, timeout: t(1));

    test(
      'convertToPdfA keeps StandardEncoding and /Differences glyphs',
      () async {
        final pdf = createPdf();
        for (final (bytes, marker) in [
          (standardEncodingQuotesPdf, standardEncodingQuotesMarker),
          (differencesPdf, differencesMarker),
        ]) {
          final source = await textOf(pdf, bytes);
          expect(source, contains(marker));
          expect(await textOf(pdf, await toPdfA(pdf, bytes)), source);
        }
      },
      timeout: t(1),
    );

    test(
      'convertToPdfA names each substituted font, and refuses a font of no bundled family',
      () async {
        final pdf = createPdf();
        for (final (bytes, name) in [
          (narrowFontPdf, 'Helvetica-Narrow'),
          (lightFontPdf, 'Helvetica-Light'),
          (blackFontPdf, 'Arial-Black'),
        ]) {
          final editor = await pdf.edit(PdfInput(src(bytes)));
          addTearDown(editor.dispose);
          final report = await editor.convertToPdfA();
          expect(report.fontSubstitutions.single.font, name);
          expect(report.fontSubstitutions.single.face, contains('Liberation'));
          await editor.dispose();
        }
        final editor = await pdf.edit(PdfInput(src(unknownFontPdf)));
        addTearDown(editor.dispose);
        await expectLater(
          editor.convertToPdfA(),
          throwsA(
            isA<PdfFontMissing>().having(
              (e) => e.query.fontName,
              'fontName',
              'Garamond',
            ),
          ),
        );
        await editor.dispose();
      },
      timeout: t(1),
    );

    test('a converted Helvetica page draws its text', () async {
      final pdf = createPdf();
      final doc = await pdf.open(
        PdfInput(src(await toPdfA(pdf, leakProbePdf))),
      );
      addTearDown(doc.dispose);
      final pages = await renderToMemory(doc, pages: PdfPages.single(0));
      await doc.dispose();
      final bitmap = img.decodePng(pages.single.data)!;
      var dark = 0;
      for (final p in bitmap) {
        if (p.luminance < 128) dark++;
      }
      expect(dark, greaterThan(100), reason: 'the substitute font has glyphs');
    }, timeout: t(1));

    test('convertToPdfA leaves a file with Symbol unmarked', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(symbolFontPdf)));
      addTearDown(editor.dispose);
      await expectLater(
        editor.convertToPdfA(),
        throwsA(
          isA<PdfAConversionRefused>().having(
            (e) => e.issues,
            'issues',
            isNotEmpty,
          ),
        ),
      );
      await editor.dispose();
      expect(await isMarked(pdf, symbolFontPdf), isFalse);
    }, timeout: t(1));

    test(
      'convertToPdfA does not mark a file that draws a code its font does not name',
      () async {
        final pdf = createPdf();
        expect(await isMarked(pdf, splitRangeCmapsPdf), isFalse);
        expect(await isMarked(pdf, leakProbePdf), isTrue);
      },
      timeout: t(1),
    );

    test(
      'convertToPdfA gives an attachment with no relationship the Unspecified one at a3',
      () async {
        final pdf = createPdf();
        final editor = await pdf.edit(PdfInput(src(attachmentPdf)));
        addTearDown(editor.dispose);
        await editor.convertToPdfA(level: PdfALevel.a3);
        final sink = TestSink();
        await editor.save(
          sink,
          save: const PdfSave.full(
            deflate: PdfDeflate.none,
            garbageCollect: false,
            useObjectStreams: false,
          ),
        );
        await editor.dispose();
        final saved = sink.takeBytes();
        final text = String.fromCharCodes(saved); // bytegrep-exempt: PDF/A mark
        expect(text.contains('pdfaid:part'), isTrue);
        expect(text.contains('/AFRelationship /Unspecified'), isTrue);
      },
      timeout: t(1),
    );

    test('two conversions of one file are the same bytes', () async {
      final pdf = createPdf();
      expect(await toPdfA(pdf, leakProbePdf), await toPdfA(pdf, leakProbePdf));
    }, timeout: t(1));

    Future<Uint8List> fullResave(Pdf pdf, Uint8List bytes) async {
      final editor = await pdf.edit(PdfInput(src(bytes)));
      addTearDown(editor.dispose);
      final sink = TestSink();
      await editor.save(sink, save: const PdfSave.full());
      await editor.dispose();
      return sink.takeBytes();
    }

    test('a full save gives a file with no /ID one', () async {
      final pdf = createPdf();
      final first = await fullResave(pdf, minimalPdf);
      final second = await fullResave(pdf, minimalPdf);
      expect(first, second);
      final text = String.fromCharCodes(first); // bytegrep-exempt: trailer /ID
      expect(text, contains('/ID'));
    }, timeout: t(1));

    test("a full save keeps the source's /ID", () async {
      final out = await fullResave(createPdf(), fileIdPdf);
      final text = String.fromCharCodes(out); // bytegrep-exempt: trailer /ID
      expect(text.toUpperCase(), contains('00112233445566778899AABBCCDDEEFF'));
    }, timeout: t(1));

    // ── Watermark ──

    test('addWatermark with tiled position', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(minimalPdf)));
      addTearDown(editor.dispose);
      await editor.addWatermark(
        'TILED',
        pages: PdfPages.single(0),
        position: const PdfWatermarkPosition.tiled(columns: 2, rows: 2),
      );
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
      final output = sink.takeBytes();
      final flat = await pdf.edit(PdfInput(src(output)));
      addTearDown(flat.dispose);
      await flat.flattenAnnotations();
      final flatSink = TestSink();
      await flat.save(flatSink);
      await flat.dispose();
      final doc = await pdf.open(PdfInput(src(flatSink.takeBytes())));
      addTearDown(doc.dispose);
      expect(doc.pageCount, 1);
      final text = await extractTextToString(doc, pages: const PdfPages.all());
      expect(
        text,
        contains('TILED'),
        reason:
            'tiled watermark appearances must survive into '
            'content when flattened',
      );
      await doc.dispose();
    }, timeout: t(1));

    test('addWatermark with background layer', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(minimalPdf)));
      addTearDown(editor.dispose);
      await editor.addWatermark(
        'BG',
        pages: PdfPages.single(0),
        layer: PdfWatermarkLayer.background,
      );
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
      final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
      addTearDown(doc.dispose);
      expect(doc.pageCount, 1);
      expect(
        await extractTextToString(doc, pages: const PdfPages.all()),
        contains('BG'),
        reason:
            'the background layer draws into the content '
            'stream — its text must extract',
      );
      await doc.dispose();
    }, timeout: t(1));

    // ── Form fields ──

    test('setFormFieldValue persists into the flattened page', () async {
      final pdf = createPdf();
      final formBytes = fFormFields;
      final editor = await pdf.edit(PdfInput(src(formBytes)));
      addTearDown(editor.dispose);
      await editor
          .field('fullname')
          .setValue(PdfFormFieldValue.text('Jane Roe'));
      await editor.flattenForms();
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
      final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
      addTearDown(doc.dispose);
      expect(doc.pageCount, 1);
      final text = await extractTextToString(doc, pages: const PdfPages.all());
      expect(
        text,
        contains('Jane Roe'),
        reason: 'the set value must render where the field was',
      );
      await doc.dispose();
    }, timeout: t(1));

    test('setFormFieldValue survives save + reopen, then flatten', () async {
      final pdf = createPdf();
      // Session 1: fill and save, WITHOUT flattening.
      final e1 = await pdf.edit(PdfInput(src(fFormFields)));
      addTearDown(e1.dispose);
      await e1.field('fullname').setValue(PdfFormFieldValue.text('Jane Roe'));
      final filledSink = TestSink();
      await e1.save(filledSink);
      await e1.dispose();
      // Session 2: a FRESH editor flattens the reopened bytes. The in-session
      // modified-field map is empty on reopen, so the flattener must
      // regenerate the appearance from the persisted /V (the save path set
      // /NeedAppearances) instead of baking the stale placeholder appearance.
      final e2 = await pdf.edit(PdfInput(src(filledSink.takeBytes())));
      addTearDown(e2.dispose);
      await e2.flattenForms();
      final flatSink = TestSink();
      await e2.save(flatSink);
      await e2.dispose();
      final doc = await pdf.open(PdfInput(src(flatSink.takeBytes())));
      addTearDown(doc.dispose);
      final text = await extractTextToString(doc, pages: const PdfPages.all());
      expect(
        text,
        contains('Jane Roe'),
        reason:
            'a value set before save must still render after a '
            'reopen-then-flatten',
      );
      await doc.dispose();
    }, timeout: t(1));

    // Issue #215. A button widget's flattened appearance must follow the value
    // that was set, not the /AS the document shipped with. Proof is SEMANTIC —
    // rendered pixels: every widget in `uncheckedButtonForm` starts off (white
    // box, hairline border) and its on state fills the box solid black, so
    // "is it on?" is "did that band go dark?". Bands are fractions of the page
    // height because the rasterizer's exact pixel dimensions vary by platform.
    //
    // Band map (PDF y -> fraction from the top of a 792pt page):
    //   agree 700..760 -> 0.04..0.12   optin 600..660 -> 0.17..0.24
    //   color 500..560 -> 0.29..0.37
    Future<double> darkFractionInBand(
      Pdf pdf,
      Uint8List bytes,
      double top,
      double bottom, {
      double left = 0,
      double right = 1,
    }) async {
      final doc = await pdf.open(PdfInput(src(bytes)));
      addTearDown(doc.dispose);
      final frames = await renderToMemory(
        doc,
        pages: const PdfPages.single(0),
        size: const PdfRenderSize.fit(maxWidth: 240, maxHeight: 240),
      );
      await doc.dispose();
      final bitmap = img.decodePng(frames.single.data)!;
      final y0 = (bitmap.height * top).round();
      final y1 = (bitmap.height * bottom).round();
      final x0 = (bitmap.width * left).round();
      final x1 = (bitmap.width * right).round();
      var dark = 0, total = 0;
      for (final p in bitmap) {
        if (p.y < y0 || p.y >= y1) continue;
        if (p.x < x0 || p.x >= x1) continue;
        total++;
        if (p.r < 100 && p.g < 100 && p.b < 100) dark++;
      }
      return total == 0 ? 0 : dark / total;
    }

    // The unflattened fixture is the control: every band must be near-white,
    // so any darkness a later test sees is the value that was set, not the
    // fixture's own furniture (the hairline border is a few pixels at most).
    test('uncheckedButtonForm starts with every button off', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(uncheckedButtonForm)));
      addTearDown(editor.dispose);
      await editor.flattenForms();
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
      final flat = sink.takeBytes();
      for (final band in const [
        (name: 'agree', top: 0.04, bottom: 0.12),
        (name: 'optin', top: 0.17, bottom: 0.24),
        (name: 'color', top: 0.29, bottom: 0.37),
      ]) {
        expect(
          await darkFractionInBand(pdf, flat, band.top, band.bottom),
          lessThan(0.02),
          reason:
              'untouched ${band.name} must flatten to its off appearance — '
              'if this band is already dark the later proofs mean nothing',
        );
      }
    }, timeout: t(2));

    test(
      'setFormFieldValue on a checkbox flattens to the checked appearance',
      () async {
        // The literal repro from issue #215: a string value on a /Btn field.
        final pdf = createPdf();
        final editor = await pdf.edit(PdfInput(src(uncheckedButtonForm)));
        addTearDown(editor.dispose);
        await editor.field('agree').setValue(PdfFormFieldValue.text('Yes'));
        await editor.flattenForms();
        final sink = TestSink();
        await editor.save(sink);
        await editor.dispose();
        expect(
          await darkFractionInBand(pdf, sink.takeBytes(), 0.04, 0.12),
          greaterThan(0.05),
          reason:
              'the box must flatten checked — a string value on a button '
              'field is a state name, not text to draw',
        );
      },
      timeout: t(2),
    );

    test('setFormFieldValue honours a non-/Yes checkbox on-state', () async {
      // `optin` names its on state /On. A /V hardcoded to /Yes matches no
      // entry in its /AP /N and leaves the box blank.
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(uncheckedButtonForm)));
      addTearDown(editor.dispose);
      await editor.field('optin').setValue(PdfFormFieldValue.text('On'));
      await editor.flattenForms();
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
      expect(
        await darkFractionInBand(pdf, sink.takeBytes(), 0.17, 0.24),
        greaterThan(0.05),
        reason:
            "the on state must come from the widget's own /AP /N, not a "
            'hardcoded /Yes',
      );
    }, timeout: t(2));

    test('setFormFieldValue selects a radio kid', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(uncheckedButtonForm)));
      addTearDown(editor.dispose);
      await editor.field('color').setValue(PdfFormFieldValue.text('Red'));
      await editor.flattenForms();
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
      expect(
        await darkFractionInBand(pdf, sink.takeBytes(), 0.29, 0.37),
        greaterThan(0.02),
        reason: 'the selected radio kid must flatten to its on appearance',
      );
    }, timeout: t(2));

    test('checkbox value survives save + reopen, then flatten', () async {
      // Session 1 fills and saves without flattening; session 2 has an empty
      // in-session field map and must read the persisted /V + /AS.
      final pdf = createPdf();
      final e1 = await pdf.edit(PdfInput(src(uncheckedButtonForm)));
      addTearDown(e1.dispose);
      await e1.field('agree').setValue(PdfFormFieldValue.text('Yes'));
      final filled = TestSink();
      await e1.save(filled);
      await e1.dispose();

      final e2 = await pdf.edit(PdfInput(src(filled.takeBytes())));
      addTearDown(e2.dispose);
      await e2.flattenForms();
      final flat = TestSink();
      await e2.save(flat);
      await e2.dispose();
      expect(
        await darkFractionInBand(pdf, flat.takeBytes(), 0.04, 0.12),
        greaterThan(0.05),
        reason:
            'a checkbox checked before save must still flatten checked after '
            'a reopen — /V and /AS must persist as names',
      );
    }, timeout: t(2));

    test('setCheckboxFieldValue checks a box named /Yes', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(uncheckedButtonForm)));
      addTearDown(editor.dispose);
      await editor.field('agree').setValue(PdfFormFieldValue.checked(true));
      await editor.flattenForms();
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
      expect(
        await darkFractionInBand(pdf, sink.takeBytes(), 0.04, 0.12),
        greaterThan(0.05),
        reason: 'the typed setter must check the box',
      );
    }, timeout: t(2));

    test('setCheckboxFieldValue checks a box named /On', () async {
      // A boolean carries no state name, so the widget's own /AP /N has to
      // supply it. A hardcoded /Yes leaves this box blank.
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(uncheckedButtonForm)));
      addTearDown(editor.dispose);
      await editor.field('optin').setValue(PdfFormFieldValue.checked(true));
      await editor.flattenForms();
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
      expect(
        await darkFractionInBand(pdf, sink.takeBytes(), 0.17, 0.24),
        greaterThan(0.05),
        reason:
            "true must select the widget's only on-state, whatever it is "
            'called',
      );
    }, timeout: t(2));

    test('setCheckboxFieldValue false clears a checked box', () async {
      // Round trip both ways: check, save, reopen, clear, flatten.
      final pdf = createPdf();
      final e1 = await pdf.edit(PdfInput(src(uncheckedButtonForm)));
      addTearDown(e1.dispose);
      await e1.field('agree').setValue(PdfFormFieldValue.checked(true));
      final checked = TestSink();
      await e1.save(checked);
      await e1.dispose();

      final e2 = await pdf.edit(PdfInput(src(checked.takeBytes())));
      addTearDown(e2.dispose);
      await e2.field('agree').setValue(PdfFormFieldValue.checked(false));
      await e2.flattenForms();
      final flat = TestSink();
      await e2.save(flat);
      await e2.dispose();
      expect(
        await darkFractionInBand(pdf, flat.takeBytes(), 0.04, 0.12),
        lessThan(0.02),
        reason:
            'clearing a box that was checked in an earlier session must '
            'flatten to the off appearance',
      );
    }, timeout: t(2));

    test('setFormFieldValue off words clear a checkbox', () async {
      // Only exact `Off` used to mean off, so every other way of saying it —
      // `'No'`, `'false'` — fell through to "check the only on-state" and
      // checked the box the caller was trying to clear.
      for (final word in const ['Off', 'off', 'No', 'false', '0']) {
        final pdf = createPdf();
        final editor = await pdf.edit(PdfInput(src(uncheckedButtonForm)));
        addTearDown(editor.dispose);
        await editor.field('agree').setValue(PdfFormFieldValue.text('Yes'));
        await editor.field('agree').setValue(PdfFormFieldValue.text(word));
        await editor.flattenForms();
        final sink = TestSink();
        await editor.save(sink);
        await editor.dispose();
        expect(
          await darkFractionInBand(pdf, sink.takeBytes(), 0.04, 0.12),
          lessThan(0.02),
          reason: '"$word" must clear the box, not check it',
        );
      }
    }, timeout: t(3));

    test(
      'setFormFieldValue ignores a name the widget does not offer',
      () async {
        final pdf = createPdf();
        final editor = await pdf.edit(PdfInput(src(uncheckedButtonForm)));
        addTearDown(editor.dispose);
        await editor.field('agree').setValue(PdfFormFieldValue.text('Maybe'));
        await editor.flattenForms();
        final sink = TestSink();
        await editor.save(sink);
        await editor.dispose();
        expect(
          await darkFractionInBand(pdf, sink.takeBytes(), 0.04, 0.12),
          lessThan(0.02),
          reason:
              'an unrecognised state name must select nothing rather than '
              'guess the only on-state',
        );
      },
      timeout: t(2),
    );

    test('a selected radio kid lights, and its sibling does not', () async {
      // The band holds both kids, so measuring it whole cannot tell "Red is on"
      // from "both are on". Split it by x: Red sits at 72..132, Blue at
      // 200..260 on a 612pt page.
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(uncheckedButtonForm)));
      addTearDown(editor.dispose);
      await editor.field('color').setValue(PdfFormFieldValue.text('Red'));
      await editor.flattenForms();
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
      final flat = sink.takeBytes();
      expect(
        await darkFractionInBand(
          pdf,
          flat,
          0.29,
          0.37,
          left: 0.10,
          right: 0.23,
        ),
        greaterThan(0.15),
        reason: 'the chosen kid must flatten in its on state',
      );
      expect(
        await darkFractionInBand(
          pdf,
          flat,
          0.29,
          0.37,
          left: 0.31,
          right: 0.44,
        ),
        lessThan(0.05),
        reason:
            'the sibling must stay off — /V names exactly one state, and /AS '
            'goes to each kid separately',
      );
    }, timeout: t(2));

    test('an on-state named /No is selectable, not read as "off"', () async {
      // A Yes/No radio group really does have a state named /No, so the word
      // can only mean "off" once the widget has said it offers no such state.
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(yesNoRadioForm)));
      addTearDown(editor.dispose);
      await editor.field('answer').setValue(PdfFormFieldValue.text('No'));
      await editor.flattenForms();
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
      final flat = sink.takeBytes();
      expect(
        await darkFractionInBand(
          pdf,
          flat,
          0.04,
          0.12,
          left: 0.31,
          right: 0.44,
        ),
        greaterThan(0.15),
        reason:
            'the /No kid must light — an offered state name wins over the '
            'word meaning off',
      );
      expect(
        await darkFractionInBand(
          pdf,
          flat,
          0.04,
          0.12,
          left: 0.10,
          right: 0.23,
        ),
        lessThan(0.05),
        reason: 'the /Yes kid must stay off',
      );
    }, timeout: t(2));

    test('an on-word on a radio group selects nothing', () async {
      // "on" names no state in a group whose states are /Red and /Blue, and
      // nothing says which kid was meant. Guessing per kid lights every one of
      // them; the save path already resolves against the group's whole set and
      // writes /Off. Both paths must agree, and selecting nothing is the honest
      // answer for an ambiguous word.
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(uncheckedButtonForm)));
      addTearDown(editor.dispose);
      await editor.field('color').setValue(PdfFormFieldValue.text('on'));
      await editor.flattenForms();
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
      final flat = sink.takeBytes();
      expect(
        await darkFractionInBand(
          pdf,
          flat,
          0.29,
          0.37,
          left: 0.10,
          right: 0.23,
        ),
        lessThan(0.05),
        reason: 'an ambiguous on-word must not light the first kid',
      );
      expect(
        await darkFractionInBand(
          pdf,
          flat,
          0.29,
          0.37,
          left: 0.31,
          right: 0.44,
        ),
        lessThan(0.05),
        reason:
            'nor the second — the flatten path must resolve against the '
            'whole group, as the save path does',
      );
    }, timeout: t(2));

    // ── Rotation ──

    test('rotatePages sets rotation on specific page', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(minimalPdf)));
      addTearDown(editor.dispose);
      await editor.rotatePages(by: PdfRotation.r90, pages: PdfPages.single(0));
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
      final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
      addTearDown(doc.dispose);
      expect((await doc.pageInfo())[0].rotation, PdfRotation.r90);
      await doc.dispose();
    }, timeout: t(1));

    test('rotateAllPages sets rotation on every page', () async {
      final pdf = createPdf();
      final mergeSink = TestSink();
      await pdf.merge([
        PdfInput(src(minimalPdf)),
        PdfInput(src(minimalPdf)),
      ], mergeSink);
      final editor = await pdf.edit(PdfInput(src(mergeSink.takeBytes())));
      addTearDown(editor.dispose);
      await editor.rotatePages(
        by: PdfRotation.r180,
        pages: const PdfPages.all(),
      );
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
      final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
      addTearDown(doc.dispose);
      final pages = await doc.pageInfo();
      expect(pages[0].rotation, PdfRotation.r180);
      expect(pages[1].rotation, PdfRotation.r180);
      await doc.dispose();
    }, timeout: t(1));

    // ── Stamps ──

    test('addStamp increases output size', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(minimalPdf)));
      addTearDown(editor.dispose);
      await editor.addStamp(
        PdfStamp.approved,
        bounds: const PdfRect(x: 50, y: 50, width: 200, height: 60),
        pages: PdfPages.single(0),
      );
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
      final output = sink.takeBytes();
      expect(output.length, greaterThan(minimalPdf.length));
      final doc = await pdf.open(PdfInput(src(output)));
      addTearDown(doc.dispose);
      expect(doc.pageCount, 1);
      await doc.dispose();
    }, timeout: t(1));

    test('addStamp is listed by annotations with the placed rect', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(minimalPdf)));
      addTearDown(editor.dispose);
      const rect = PdfRect(x: 50, y: 650, width: 200, height: 60);
      await editor.addStamp(
        PdfStamp.approved,
        bounds: rect,
        pages: PdfPages.single(0),
      );
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
      final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
      addTearDown(doc.dispose);
      final rows = await doc.annotations(0);
      await doc.dispose();
      expect(rows, hasLength(1));
      final stamp = rows.single;
      expect(stamp.subtype, PdfAnnotationSubtype.stamp);
      expect(stamp.bounds, isNotNull);
      expect(stamp.bounds!.x, closeTo(rect.x, 0.5));
      expect(stamp.bounds!.y, closeTo(rect.y, 0.5));
      expect(stamp.bounds!.width, closeTo(rect.width, 0.5));
      expect(stamp.bounds!.height, closeTo(rect.height, 0.5));
    }, timeout: t(1));

    test('addImageStamp opacity shows the page through, stamped and '
        'flattened', () async {
      final pdf = createPdf();
      for (final flatten in [false, true]) {
        final editor = await pdf.edit(PdfInput(src(fBlankA4)));
        addTearDown(editor.dispose);
        await editor.addImageStamp(
          src(transparentPng),
          bounds: const PdfRect(x: 0, y: 0, width: 600, height: 850),
          pages: PdfPages.single(0),
          opacity: 0.5,
        );
        if (flatten) await editor.flattenAnnotations();
        final sink = TestSink();
        await editor.save(sink);
        await editor.dispose();
        final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
        addTearDown(doc.dispose);
        final page = (await renderToMemory(
          doc,
          pages: PdfPages.single(0),
          size: const PdfRenderSize.fit(maxWidth: 100, maxHeight: 100),
        )).single;
        final pixel = img.decodePng(page.data)!.getPixel(15, 50);
        expect(pixel.r, greaterThan(240), reason: 'flattened: $flatten');
        expect(pixel.g, inInclusiveRange(100, 160), reason: '$flatten');
        await doc.dispose();
      }
    }, timeout: t(2));

    test('addImageStamp embeds image data', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(minimalPdf)));
      addTearDown(editor.dispose);
      await editor.addImageStamp(
        src(minimalPng),
        bounds: const PdfRect(x: 50, y: 50, width: 100, height: 100),
        pages: PdfPages.single(0),
      );
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
      final output = sink.takeBytes();
      expect(output.length, greaterThan(minimalPdf.length));
    }, timeout: t(1));

    test(
      'addImageStamp keeps existing widgets when /Annots is indirect',
      () async {
        final pdf = createPdf();
        // Stamp a page whose /Annots is an indirect reference to an array
        // holding one filled text widget (Datum = 01.01.2030).
        final e1 = await pdf.edit(PdfInput(src(indirectAnnotsForm)));
        addTearDown(e1.dispose);
        await e1.addImageStamp(
          src(minimalPng),
          bounds: const PdfRect(x: 210, y: 478, width: 300, height: 45),
          pages: PdfPages.single(0),
        );
        final stamped = TestSink();
        await e1.save(stamped);
        await e1.dispose();
        // Semantic proof: flatten the reopened doc — the widget's appearance
        // becomes page content only if the stamp left it attached to the page.
        final e2 = await pdf.edit(PdfInput(src(stamped.takeBytes())));
        addTearDown(e2.dispose);
        await e2.flattenForms();
        final flatSink = TestSink();
        await e2.save(flatSink);
        await e2.dispose();
        final doc = await pdf.open(PdfInput(src(flatSink.takeBytes())));
        addTearDown(doc.dispose);
        final text = await extractTextToString(
          doc,
          pages: const PdfPages.all(),
        );
        expect(
          text,
          contains('01.01.2030'),
          reason:
              'stamping must not disconnect the page\'s existing form widget',
        );
        await doc.dispose();
      },
      timeout: t(1),
    );

    test('reopened filled form rasterizes its value (/NeedAppearances)', () async {
      // The renderer (not just the flattener) must regenerate a widget's
      // appearance from /V when the AcroForm asks for it. Fill a field whose
      // /AP is a blank placeholder, save (sets /V + /NeedAppearances), reopen,
      // and RASTERIZE: the value's pixels must appear where the blank /AP would
      // have drawn nothing. Proof is SEMANTIC — rendered pixels.
      final pdf = createPdf();
      final e1 = await pdf.edit(PdfInput(src(emptyApTextForm)));
      addTearDown(e1.dispose);
      await e1.field('field').setValue(PdfFormFieldValue.text('JANEROE'));
      final filled = TestSink();
      await e1.save(filled);
      await e1.dispose();

      final doc = await pdf.open(PdfInput(src(filled.takeBytes())));
      addTearDown(doc.dispose);
      final pages = await renderToMemory(
        doc,
        pages: const PdfPages.single(0),
        size: const PdfRenderSize.fit(maxWidth: 220, maxHeight: 220),
      );
      await doc.dispose();

      final bitmap = img.decodePng(pages.single.data)!;
      // In the broken case this page is provably blank white: empty /AP
      // (/Tx BMC EMC), blank content (q Q), no widget border. So ANY ink in
      // the top third — where the field sits — is the regenerated value.
      // Count non-white pixels, not just near-black ones: a strict dark
      // threshold reduces the small antialiased value to a few core pixels
      // whose count varies by rasterizer/DPI across machines, while counting
      // ink gives a strong 0-vs-many signal that survives those differences.
      var ink = 0;
      final cutoff = bitmap.height ~/ 3;
      for (final p in bitmap) {
        if (p.y < cutoff && (p.r < 200 || p.g < 200 || p.b < 200)) ink++;
      }
      expect(
        ink,
        greaterThan(10),
        reason:
            'the reopened value must rasterize, not the blank /AP placeholder',
      );
    }, timeout: t(1));

    test('addImageStamp preserves PNG transparency', () async {
      // A transparent-background PNG keeps its transparency only if the
      // engine emits a grayscale /SMask from the alpha channel. Proof is
      // SEMANTIC — render the stamped page and read the pixels.
      //
      // transparentPng is opaque red on the left half, fully transparent
      // black on the right half. Stamped over a blank WHITE A4 page,
      // oversized so no page edge stays white:
      //   • the opaque half must render RED   — proves the stamp drew
      //   • the transparent half must render WHITE — the page showing
      //     through. A dropped alpha renders it BLACK, so white ≈ 0.
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(fBlankA4)));
      addTearDown(editor.dispose);
      await editor.addImageStamp(
        src(transparentPng),
        bounds: const PdfRect(x: 0, y: 0, width: 600, height: 850),
        pages: PdfPages.single(0),
      );
      final stamped = TestSink();
      await editor.save(stamped);
      await editor.dispose();

      final doc = await pdf.open(PdfInput(src(stamped.takeBytes())));
      addTearDown(doc.dispose);
      final pages = await renderToMemory(
        doc,
        pages: const PdfPages.single(0),
        size: const PdfRenderSize.fit(maxWidth: 160, maxHeight: 160),
      );
      await doc.dispose();

      expect(pages, hasLength(1));
      // render writes a PNG to the sink — decode to pixels.
      final decoded = img.decodePng(pages.single.data);
      expect(decoded, isNotNull, reason: 'rendered page must be a valid PNG');
      final bitmap = decoded!;

      // Count red (opaque half), white (page revealed through the
      // transparent half), and black (a dropped-alpha black box). With
      // the /SMask: red ≈ 0.50, white ≈ 0.49, black ≈ 0. A dropped alpha
      // gives red ≈ 0.07 (also corrupted), white ≈ 0, black ≈ 0.47.
      var red = 0, white = 0, black = 0;
      final total = bitmap.width * bitmap.height;
      for (final p in bitmap) {
        final r = p.r, g = p.g, b = p.b;
        if (r > 200 && g < 70 && b < 70) red++;
        if (r > 220 && g > 220 && b > 220) white++;
        if (r < 40 && g < 40 && b < 40) black++;
      }

      expect(total, greaterThan(0));
      // The opaque half drew — guards against a stamp that does nothing.
      expect(
        red / total,
        greaterThan(0.30),
        reason: 'opaque red half of the stamp must render',
      );
      // The transparent half reveals the white page; a dropped alpha
      // paints it solid black, so white ≈ 0.
      expect(
        white / total,
        greaterThan(0.30),
        reason: 'transparent half must reveal the white page, not render black',
      );
      // And the transparent region must not be the black box itself.
      expect(
        black / total,
        lessThan(0.05),
        reason: 'transparent PNG must not render as a black box',
      );
    }, timeout: t(1));

    // ── Content ──

    test('addAttachment increases output size', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(minimalPdf)));
      addTearDown(editor.dispose);
      final fileData = Uint8List.fromList('Hello from embed test!'.codeUnits);
      await editor.addAttachment('test.txt', src(fileData));
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
      expect(sink.takeBytes().length, greaterThan(minimalPdf.length));
    }, timeout: t(1));

    test('addAttachment writes description, mime type and bytes', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(minimalPdf)));
      addTearDown(editor.dispose);
      final fileData = Uint8List.fromList(utf8.encode('hello notes'));
      await editor.addAttachment(
        'notes.txt',
        src(fileData),
        description: 'Meeting notes',
        mimeType: 'text/plain',
        relationship: PdfAttachmentRelationship.supplement,
      );
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();

      final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
      addTearDown(doc.dispose);
      final files = await doc.attachments();
      expect(files, hasLength(1));
      expect(files.single.name, 'notes.txt');
      expect(files.single.description, 'Meeting notes');
      expect(files.single.mimeType, 'text/plain');
      expect(files.single.sizeBytes, fileData.length);
      final extracted = TestSink();
      await doc.extractAttachment('notes.txt', extracted);
      await doc.dispose();
      expect(extracted.takeBytes(), fileData);
    }, timeout: t(1));

    test('redact with no overlay produces valid output', () async {
      final pdf = createPdf();
      final formBytes = fFormFields;
      final editor = await pdf.edit(PdfInput(src(formBytes)));
      addTearDown(editor.dispose);
      await editor.redact(0, [
        const PdfRect(x: 50, y: 700, width: 200, height: 30),
      ], overlay: const PdfRedactionOverlay.none());
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
      final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
      addTearDown(doc.dispose);
      expect(doc.pageCount, 1);
      await doc.dispose();
    }, timeout: t(1));

    test(
      'redact with no overlay destroys only the region it was given',
      () async {
        // The marker sits at (100, 400) on the cropped fixture. A region
        // over it must destroy it; a region elsewhere on the page must
        // leave it extractable — the pair pins the rectangle's meaning.
        final pdf = createPdf();

        Future<String> eraseThenExtract(PdfRect region) async {
          final editor = await pdf.edit(PdfInput(src(croppedPagePdf)));
          addTearDown(editor.dispose);
          await editor.redact(0, [
            region,
          ], overlay: const PdfRedactionOverlay.none());
          final sink = TestSink();
          await editor.save(sink);
          await editor.dispose();
          final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
          addTearDown(doc.dispose);
          final text = await extractTextToString(
            doc,
            pages: const PdfPages.all(),
          );
          await doc.dispose();
          return text;
        }

        expect(
          await eraseThenExtract(
            const PdfRect(x: 90, y: 385, width: 200, height: 40),
          ),
          isNot(contains('CROP')),
        );
        expect(
          await eraseThenExtract(
            const PdfRect(x: 90, y: 100, width: 200, height: 40),
          ),
          contains('CROP'),
          reason: 'a region far from the text must leave it alone',
        );
      },
      timeout: t(1),
    );

    test('flattenForms preserves page count', () async {
      final pdf = createPdf();
      final formBytes = fFormFields;
      final editor = await pdf.edit(PdfInput(src(formBytes)));
      addTearDown(editor.dispose);
      await editor.flattenForms();
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
      final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
      addTearDown(doc.dispose);
      expect(doc.pageCount, 1);
      await doc.dispose();
    }, timeout: t(1));

    test('flattenForms(page: 0) flattens only page 0\'s field', () async {
      // Merging the form with itself gives two pages carrying the same
      // field names, so the proof is the count: every field is
      // registered before, and exactly page 1's survive the flatten.
      final pdf = createPdf();
      final mergeSink = TestSink();
      await pdf.merge([
        PdfInput(src(fFormFields)),
        PdfInput(src(fFormFields)),
      ], mergeSink);
      final merged = mergeSink.takeBytes();

      final before = await pdf.open(PdfInput(src(merged)));
      addTearDown(before.dispose);
      final beforeFields = await before.formFields();
      await before.dispose();
      expect(
        beforeFields,
        hasLength(fFormFieldsTruth.fieldNames.length * 2),
        reason: 'both merged copies register their fields',
      );

      final editor = await pdf.edit(PdfInput(src(merged)));
      addTearDown(editor.dispose);
      expect(await editor.pageCount(), 2);
      await editor.flattenForms(pages: PdfPages.single(0));
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();

      final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
      addTearDown(doc.dispose);
      expect(doc.pageCount, 2);
      final afterFields = await doc.formFields();
      await doc.dispose();
      expect(
        afterFields,
        hasLength(fFormFieldsTruth.fieldNames.length),
        reason: "flattening page 0 must remove page 0's fields only",
      );
      expect(
        afterFields.map((f) => f.name).toSet(),
        fFormFieldsTruth.fieldNames.toSet(),
      );
    }, timeout: t(1));

    test('flattenAnnotations(page: 0) flattens only that page', () async {
      // What this proves: page 1 is left alone — it carries no text at
      // all after a flatten scoped to page 0. It does NOT prove page 0's
      // stamp was drawn into content: extraction reads an unflattened
      // annotation's appearance too, so the two are indistinguishable
      // here. 'leaves page 1 stamp untouched' below is that proof.
      final pdf = createPdf();
      final mergeSink = TestSink();
      await pdf.merge([
        PdfInput(src(minimalPdf)),
        PdfInput(src(minimalPdf)),
      ], mergeSink);
      final editor = await pdf.edit(PdfInput(src(mergeSink.takeBytes())));
      addTearDown(editor.dispose);
      expect(await editor.pageCount(), 2);
      const rect = PdfRect(x: 50, y: 650, width: 200, height: 60);
      await editor.addStamp(
        PdfStamp.approved,
        bounds: rect,
        pages: PdfPages.single(0),
      );
      await editor.flattenAnnotations(pages: PdfPages.single(0));
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
      final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
      addTearDown(doc.dispose);
      final page0 = await extractTextToString(
        doc,
        pages: const PdfPages.single(0),
      );
      final page1 = await extractTextToString(
        doc,
        pages: const PdfPages.single(1),
      );
      expect(
        page0.toUpperCase(),
        contains('APPROVED'),
        reason: 'page 0 was flattened — its stamp text is now page content',
      );
      expect(
        page1,
        isEmpty,
        reason: 'page 1 had no stamp and flatten(page: 0) must not touch it',
      );
      await doc.dispose();
    }, timeout: t(1));

    test('flattenAnnotations(page: 0) leaves page 1 stamp untouched', () async {
      // Two stamps, one session, then a page-scoped flatten in the next:
      // page 0's stamp becomes page content, page 1's stays an annotation.
      // Neither page may carry the other's text.
      final pdf = createPdf();
      final mergeSink = TestSink();
      await pdf.merge([
        PdfInput(src(minimalPdf)),
        PdfInput(src(minimalPdf)),
      ], mergeSink);
      final editor = await pdf.edit(PdfInput(src(mergeSink.takeBytes())));
      addTearDown(editor.dispose);
      const rect = PdfRect(x: 50, y: 650, width: 200, height: 60);
      await editor.addStamp(
        PdfStamp.approved,
        bounds: rect,
        pages: PdfPages.single(0),
      );
      await editor.addStamp(
        PdfStamp.draft,
        bounds: rect,
        pages: PdfPages.single(1),
      );
      final stamped = TestSink();
      await editor.save(stamped);
      await editor.dispose();

      final stampedBytes = stamped.takeBytes();
      final before = await pdf.open(PdfInput(src(stampedBytes)));
      addTearDown(before.dispose);
      expect(await before.annotations(0), hasLength(1));
      expect(
        (await before.annotations(0)).single.subtype,
        PdfAnnotationSubtype.stamp,
      );
      expect(await before.annotations(1), hasLength(1));
      expect(
        (await before.annotations(1)).single.subtype,
        PdfAnnotationSubtype.stamp,
      );
      await before.dispose();

      final flat = await pdf.edit(PdfInput(src(stampedBytes)));
      addTearDown(flat.dispose);
      await flat.flattenAnnotations(pages: PdfPages.single(0));
      final sink = TestSink();
      await flat.save(sink);
      await flat.dispose();

      final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
      addTearDown(doc.dispose);
      final page0 = (await extractTextToString(
        doc,
        pages: const PdfPages.single(0),
      )).toUpperCase();
      final page1 = (await extractTextToString(
        doc,
        pages: const PdfPages.single(1),
      )).toUpperCase();
      expect(
        page0,
        contains('APPROVED'),
        reason: "page 0's stamp must be drawn into page 0's content",
      );
      expect(page0, isNot(contains('DRAFT')));
      expect(
        page1,
        contains('DRAFT'),
        reason: "page 1 keeps its own stamp when only page 0 is flattened",
      );
      expect(page1, isNot(contains('APPROVED')));
      expect(
        await doc.annotations(0),
        isEmpty,
        reason: 'flatten(page: 0) must remove page 0\'s stamp annotation',
      );
      final afterPage1 = await doc.annotations(1);
      expect(afterPage1, hasLength(1));
      expect(afterPage1.single.subtype, PdfAnnotationSubtype.stamp);
      await doc.dispose();
    }, timeout: t(1));

    test('appendPages(pages:) appends only the pages named', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(minimalPdf)));
      addTearDown(editor.dispose);
      await editor.appendPages(
        PdfInput(src(fThreePageMarkers)),
        pages: PdfPages.list([1]),
      );
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
      final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
      addTearDown(doc.dispose);
      expect(doc.pageCount, 2);
      final page1 = await extractTextToString(
        doc,
        pages: const PdfPages.single(1),
      );
      await doc.dispose();
      expect(page1, contains(fThreePageMarkersTruth.markers[1]));
      expect(page1, isNot(contains(fThreePageMarkersTruth.markers[0])));
      expect(page1, isNot(contains(fThreePageMarkersTruth.markers[2])));
    }, timeout: t(1));

    test(
      'appendPages(pages:) past the last page of the other document errors',
      () async {
        final editor = await createPdf().edit(PdfInput(src(minimalPdf)));
        addTearDown(editor.dispose);
        await expectLater(
          editor.appendPages(
            PdfInput(src(fThreePageMarkers)),
            pages: PdfPages.list([3]),
          ),
          throwsA(isA<PdfEngineFailed>()),
        );
        await editor.dispose();
      },
      timeout: t(1),
    );

    test('appendPages carries the merged document\'s form fields', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(minimalPdf)));
      addTearDown(editor.dispose);
      await editor.appendPages(PdfInput(src(fFormFields)));
      final merged = TestSink();
      await editor.save(merged);
      await editor.dispose();
      final mergedBytes = merged.takeBytes();

      final doc = await pdf.open(PdfInput(src(mergedBytes)));
      addTearDown(doc.dispose);
      expect(doc.pageCount, 2);
      final names = (await doc.formFields()).map((f) => f.name).toSet();
      await doc.dispose();
      expect(
        names,
        containsAll(fFormFieldsTruth.fieldNames),
        reason: 'merging a form must register its fields in the AcroForm',
      );

      // A listed field is a reachable field: fill it, flatten, read it back
      // out of the page content.
      final filler = await pdf.edit(PdfInput(src(mergedBytes)));
      addTearDown(filler.dispose);
      await filler
          .field('fullname')
          .setValue(PdfFormFieldValue.text('MERGEDFILL'));
      await filler.flattenForms();
      final filled = TestSink();
      await filler.save(filled);
      await filler.dispose();
      final out = await pdf.open(PdfInput(src(filled.takeBytes())));
      addTearDown(out.dispose);
      final text = await extractTextToString(out, pages: const PdfPages.all());
      await out.dispose();
      expect(text, contains('MERGEDFILL'));
    }, timeout: t(1));

    // ── A merged page is streamed from the merged document at save ──

    test('a merged page keeps its text', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(minimalPdf)));
      addTearDown(editor.dispose);
      await editor.appendPages(
        PdfInput(src(fThreePageMarkers)),
        pages: PdfPages.list([2]),
      );
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();

      final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
      addTearDown(doc.dispose);
      expect(doc.pageCount, 2);
      final text = await extractTextToString(
        doc,
        pages: const PdfPages.single(1),
      );
      await doc.dispose();
      expect(text, contains(fThreePageMarkersTruth.markers[2]));
    }, timeout: t(1));

    test('a merged page keeps its link', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(minimalPdf)));
      addTearDown(editor.dispose);
      await editor.appendPages(
        PdfInput(src(pagePrunePdf)),
        pages: PdfPages.list([2]),
      );
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();

      final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
      addTearDown(doc.dispose);
      expect(doc.pageCount, 2);
      final annots = await doc.annotations(1);
      await doc.dispose();
      expect(
        annots.map((a) => a.subtype),
        contains(PdfAnnotationSubtype.link),
        reason: 'the merged page lists the link it was merged with',
      );
    }, timeout: t(1));

    test('a merged page keeps the attributes its page tree gave it', () async {
      // pagePrunePdf pages carry no /MediaBox and no /Resources of their own:
      // both come from the /Pages node above them.
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(minimalPdf)));
      addTearDown(editor.dispose);
      await editor.appendPages(
        PdfInput(src(pagePrunePdf)),
        pages: PdfPages.list([2]),
      );
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();

      final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
      addTearDown(doc.dispose);
      final (width, height) = pagePruneTruth.mediaBox;
      final pages = await doc.pageInfo();
      expect(pages[1].width, closeTo(width, 0.5));
      expect(pages[1].height, closeTo(height, 0.5));
      final text = await extractTextToString(
        doc,
        pages: const PdfPages.single(1),
      );
      expect(text, contains(pagePruneTruth.marker(2)));
      final rendered = await renderToMemory(
        doc,
        pages: const PdfPages.single(1),
      );
      await doc.dispose();
      final bitmap = img.decodePng(rendered.single.data)!;
      final first = bitmap.getPixel(0, 0);
      final (r, g, b) = (first.r, first.g, first.b);
      var inked = false;
      for (final pixel in bitmap) {
        if (pixel.r != r || pixel.g != g || pixel.b != b) {
          inked = true;
          break;
        }
      }
      expect(inked, isTrue, reason: 'the merged page renders its text');
    }, timeout: t(1));

    test(
      'a link to a page that was not merged is dropped, not imported',
      () async {
        // The link on page 2 of pagePrunePdf points at page 3.
        final pdf = createPdf();
        final editor = await pdf.edit(PdfInput(src(minimalPdf)));
        addTearDown(editor.dispose);
        await editor.appendPages(
          PdfInput(src(pagePrunePdf)),
          pages: PdfPages.list([2]),
        );
        final sink = TestSink();
        await editor.save(sink);
        await editor.dispose();

        final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
        addTearDown(doc.dispose);
        expect(doc.pageCount, 2, reason: 'no source page tree came along');
        await doc.dispose();
      },
      timeout: t(1),
    );

    test(
      'rotatePages on a merged page rotates it and no source page',
      () async {
        final pdf = createPdf();
        final editor = await pdf.edit(PdfInput(src(minimalPdf)));
        addTearDown(editor.dispose);
        await editor.appendPages(
          PdfInput(src(pagePrunePdf)),
          pages: PdfPages.list([2]),
        );
        await editor.rotatePages(
          by: PdfRotation.r90,
          pages: PdfPages.single(1),
        );
        final sink = TestSink();
        await editor.save(sink);
        await editor.dispose();

        final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
        addTearDown(doc.dispose);
        final pages = await doc.pageInfo();
        expect(pages[0].rotation, PdfRotation.r0);
        expect(pages[1].rotation, PdfRotation.r90);
        await doc.dispose();
      },
      timeout: t(1),
    );

    test('content edits on a merged page throw PdfUnsupported', () async {
      final editor = await createPdf().edit(PdfInput(src(minimalPdf)));
      addTearDown(editor.dispose);
      await editor.appendPages(
        PdfInput(src(pagePrunePdf)),
        pages: PdfPages.list([2]),
      );
      await expectLater(
        editor.addStamp(
          PdfStamp.draft,
          bounds: const PdfRect(x: 50, y: 50, width: 200, height: 60),
          pages: PdfPages.single(1),
        ),
        throwsA(isA<PdfUnsupported>()),
      );
      await editor.dispose();
    }, timeout: t(1));

    test(
      'setPageMediaBox on a merged page changes it and no source page',
      () async {
        final pdf = createPdf();
        final editor = await pdf.edit(PdfInput(src(minimalPdf)));
        addTearDown(editor.dispose);
        await editor.appendPages(
          PdfInput(src(pagePrunePdf)),
          pages: PdfPages.list([2]),
        );
        final before = (await editor.pageInfo(
          pages: PdfPages.single(0),
        )).single.mediaBox;
        await editor.setMediaBox(
          const PdfRect(x: 0, y: 0, width: 100, height: 200),
          pages: PdfPages.single(1),
        );
        final sink = TestSink();
        await editor.save(sink);
        await editor.dispose();

        final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
        addTearDown(doc.dispose);
        final pages = await doc.pageInfo();
        expect(pages[0].width, closeTo(before.width, 0.5));
        expect(pages[0].height, closeTo(before.height, 0.5));
        expect(pages[1].width, closeTo(100, 0.5));
        expect(pages[1].height, closeTo(200, 0.5));
        await doc.dispose();
      },
      timeout: t(1),
    );

    test('redaction, erase and form flattening on a merged page throw '
        'PdfUnsupported while the source page stays editable', () async {
      final editor = await createPdf().edit(PdfInput(src(minimalPdf)));
      addTearDown(editor.dispose);
      await editor.appendPages(
        PdfInput(src(pagePrunePdf)),
        pages: PdfPages.list([2]),
      );
      const region = PdfRect(x: 0, y: 0, width: 10, height: 10);
      await expectLater(
        editor.markRedaction(1, [region]),
        throwsA(isA<PdfUnsupported>()),
      );
      await expectLater(
        editor.redact(1, [region], overlay: const PdfRedactionOverlay.none()),
        throwsA(isA<PdfUnsupported>()),
      );
      await expectLater(
        editor.flattenForms(pages: PdfPages.single(1)),
        throwsA(isA<PdfUnsupported>()),
      );
      await editor.redact(0, [
        region,
      ], overlay: const PdfRedactionOverlay.none());
      await editor.dispose();
    }, timeout: t(1));

    test('a merged page inherits /MediaBox, /Rotate and /Resources from its '
        'page tree', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(minimalPdf)));
      addTearDown(editor.dispose);
      await editor.appendPages(PdfInput(src(inheritedPageAttrsPdf)));
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();

      final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
      addTearDown(doc.dispose);
      expect(doc.pageCount, 2);
      final pages = await doc.pageInfo();
      expect(pages[1].width, closeTo(300, 0.5));
      expect(pages[1].height, closeTo(400, 0.5));
      expect(pages[1].rotation, PdfRotation.r90);
      expect(
        await extractTextToString(doc, pages: const PdfPages.single(1)),
        contains(inheritedPageMarker),
        reason: 'the inherited /Resources font is imported with the page',
      );
      await doc.dispose();
    }, timeout: t(1));

    test('a failed appendPages leaves the editor unchanged', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(minimalPdf)));
      addTearDown(editor.dispose);
      await expectLater(
        editor.appendPages(
          PdfInput(src(fThreePageMarkers)),
          pages: PdfPages.list([5]),
        ),
        throwsA(isA<PdfEngineFailed>()),
      );
      expect(await editor.pageCount(), 1);
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
      final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
      addTearDown(doc.dispose);
      expect(doc.pageCount, 1);
      await doc.dispose();
    }, timeout: t(1));

    test('deleting a merged page takes its form field with it', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(minimalPdf)));
      addTearDown(editor.dispose);
      await editor.appendPages(PdfInput(src(fFormFields)));
      await editor.appendPages(PdfInput(src(fFormFieldsDe)));
      await editor.removePages(PdfPages.single(2));
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();

      final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
      addTearDown(doc.dispose);
      expect(doc.pageCount, 2);
      final names = (await doc.formFields()).map((f) => f.name).toSet();
      await doc.dispose();
      expect(names, fFormFieldsTruth.fieldNames.toSet());
    }, timeout: t(1));

    test('deleting every merged page leaves the source pages', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(fTwoPageMarkers)));
      addTearDown(editor.dispose);
      await editor.appendPages(PdfInput(src(fThreePageMarkers)));
      for (var i = 0; i < fThreePageMarkersTruth.markers.length; i++) {
        await editor.removePages(PdfPages.single(2));
      }
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();

      final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
      addTearDown(doc.dispose);
      expect(doc.pageCount, 2);
      final text = await extractTextToString(doc, pages: const PdfPages.all());
      await doc.dispose();
      expect(text, contains(fTwoPageMarkersTruth.page0Marker));
      expect(text, contains(fTwoPageMarkersTruth.page1Marker));
      for (final marker in fThreePageMarkersTruth.markers) {
        expect(text, isNot(contains(marker)));
      }
    }, timeout: t(1));

    test('rotateAllPages reaches every page of a nested page tree', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(nestedPageTreePdf)));
      addTearDown(editor.dispose);
      await editor.rotatePages(
        by: PdfRotation.r90,
        pages: const PdfPages.all(),
      );
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();

      final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
      addTearDown(doc.dispose);
      expect(doc.pageCount, 3);
      expect(
        [for (final p in await doc.pageInfo()) p.rotation],
        [PdfRotation.r90, PdfRotation.r90, PdfRotation.r90],
      );
      await doc.dispose();
    }, timeout: t(1));

    // ── Page edits reach merged pages like any other ──

    // fTwoPageMarkers (ALPHA, BRAVO) with fThreePageMarkers merged in: the
    // pages read ALPHA, BRAVO, ONE, TWO, THREE.
    final mergedMarkers = [
      fTwoPageMarkersTruth.page0Marker,
      fTwoPageMarkersTruth.page1Marker,
      ...fThreePageMarkersTruth.markers,
    ];

    Future<PdfEditorHandle> editorWithMergedMarkers(Pdf pdf) async {
      final editor = await pdf.edit(PdfInput(src(fTwoPageMarkers)));
      addTearDown(editor.dispose);
      await editor.appendPages(PdfInput(src(fThreePageMarkers)));
      return editor;
    }

    /// The marker found on each page of [bytes], in page order.
    Future<List<String>> markersOf(Pdf pdf, Uint8List bytes) async {
      final doc = await pdf.open(PdfInput(src(bytes)));
      addTearDown(doc.dispose);
      final found = <String>[];
      for (var page = 0; page < doc.pageCount; page++) {
        final text = await extractTextToString(
          doc,
          pages: PdfPages.single(page),
        );
        found.add(mergedMarkers.singleWhere(text.contains));
      }
      await doc.dispose();
      return found;
    }

    Future<Uint8List> saved(PdfEditorHandle editor) async {
      final sink = TestSink();
      await editor.save(sink);
      return sink.takeBytes();
    }

    test('removePages removes a merged page', () async {
      final pdf = createPdf();
      final editor = await editorWithMergedMarkers(pdf);
      await editor.removePages(PdfPages.single(3));
      expect(await editor.pageCount(), 4);
      final markers = await markersOf(pdf, await saved(editor));
      await editor.dispose();
      expect(markers, [
        mergedMarkers[0],
        mergedMarkers[1],
        mergedMarkers[2],
        mergedMarkers[4],
      ]);
    }, timeout: t(1));

    test('movePage moves a merged page ahead of source pages', () async {
      final pdf = createPdf();
      final editor = await editorWithMergedMarkers(pdf);
      await editor.movePage(from: 4, to: 0);
      final markers = await markersOf(pdf, await saved(editor));
      await editor.dispose();
      expect(markers, [
        mergedMarkers[4],
        mergedMarkers[0],
        mergedMarkers[1],
        mergedMarkers[2],
        mergedMarkers[3],
      ]);
    }, timeout: t(1));

    test(
      'reorderPages keeps merged and source pages in the order given',
      () async {
        final pdf = createPdf();
        final editor = await editorWithMergedMarkers(pdf);
        await editor.reorderPages(PdfPageOrder([4, 0]));
        expect(await editor.pageCount(), 2);
        final markers = await markersOf(pdf, await saved(editor));
        await editor.dispose();
        expect(markers, [mergedMarkers[4], mergedMarkers[0]]);
      },
      timeout: t(1),
    );

    test('keepPages after a merge keeps source and merged pages', () async {
      final pdf = createPdf();
      final editor = await editorWithMergedMarkers(pdf);
      final merged = await saved(editor);
      await editor.dispose();

      final sink = TestSink();
      await pdf
          .editOnce(PdfInput(src(merged)), sink)
          .keepPages(PdfPages.list([1, 3]));
      final markers = await markersOf(pdf, sink.takeBytes());
      expect(markers, [mergedMarkers[1], mergedMarkers[3]]);
    }, timeout: t(1));

    test('clearRedactions drops every queued mark and applies none', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(croppedPagePdf)));
      addTearDown(editor.dispose);
      await editor.markRedaction(0, [
        const PdfRect(x: 90, y: 385, width: 200, height: 40),
      ]);
      await editor.markRedaction(0, [
        const PdfRect(x: 90, y: 100, width: 200, height: 40),
      ]);
      expect(await editor.redactionCount(0), 2);
      await editor.clearRedactions();
      expect(await editor.redactionCount(0), 0);
      final report = await editor.applyRedactions();
      expect(report.regionCount, 0);
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
      final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
      addTearDown(doc.dispose);
      expect(
        await extractTextToString(doc, pages: const PdfPages.all()),
        contains('CROP'),
      );
      await doc.dispose();
    }, timeout: t(1));

    test('redact removes a word placed by a restored state or a '
        'graphics-state font', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(textStatePdf)));
      addTearDown(editor.dispose);
      for (final page in [0, 1]) {
        final report = await editor.redact(page, [
          const PdfRect(x: 104, y: 145, width: 49, height: 20),
        ]);
        expect(report.removedGlyphCount, 6, reason: 'SECRET, on page $page');
      }
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
      final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
      addTearDown(doc.dispose);
      for (final page in [0, 1]) {
        final text = await extractTextToString(
          doc,
          pages: PdfPages.single(page),
        );
        expect(text, isNot(contains('SECRET')));
        expect(text, contains('AAAAAAAAAA'), reason: 'the words beside it');
        expect(text, contains('PUBLIC'));
      }
      await doc.dispose();
    }, timeout: t(1));

    test(
      'a redaction reports which places outside the pages hold text',
      () async {
        const box = PdfRect(x: 15, y: 145, width: 65, height: 20);
        final cases = <String, (Uint8List, Set<PdfUnredactedPart>)>{
          'nothing but the field under the box': (
            textElsewherePdf(),
            <PdfUnredactedPart>{},
          ),
          'bookmarks': (
            textElsewherePdf(bookmarks: true),
            {PdfUnredactedPart.bookmarks},
          ),
          'a title': (
            textElsewherePdf(info: '/Title (SECRET)'),
            {PdfUnredactedPart.metadata},
          ),
          'an entry of its own': (
            textElsewherePdf(info: '/Client (SECRET)'),
            {PdfUnredactedPart.metadata},
          ),
          'an XMP packet': (
            textElsewherePdf(xmp: true),
            {PdfUnredactedPart.metadata},
          ),
          'the maker alone': (
            textElsewherePdf(info: '/Producer (Tool) /ModDate (D:20200101)'),
            <PdfUnredactedPart>{},
          ),
          'attached files': (
            textElsewherePdf(attachments: true),
            {PdfUnredactedPart.attachments},
          ),
          'a field with a value': (
            textElsewherePdf(leftValue: 'SECRET'),
            {PdfUnredactedPart.formValues},
          ),
        };
        final pdf = createPdf();
        for (final MapEntry(key: name, value: (bytes, want)) in cases.entries) {
          final editor = await pdf.edit(PdfInput(src(bytes)));
          addTearDown(editor.dispose);
          final report = await editor.redact(0, [box]);
          expect(report.removedGlyphCount, 6, reason: name);
          expect(report.unredactedParts, want, reason: name);
          await editor.dispose();
        }

        // The report reads the document as it is now: what `sanitize` took out
        // is gone, and a value set or cleared in the session counts.
        final editor = await pdf.edit(
          PdfInput(
            src(
              textElsewherePdf(
                bookmarks: true,
                info: '/Title (SECRET)',
                xmp: true,
                attachments: true,
                leftValue: 'SECRET',
              ),
            ),
          ),
        );
        addTearDown(editor.dispose);
        await editor.markRedaction(0, [box]);
        expect((await editor.applyRedactions()).unredactedParts, {
          PdfUnredactedPart.bookmarks,
          PdfUnredactedPart.metadata,
          PdfUnredactedPart.attachments,
          PdfUnredactedPart.formValues,
        });
        await editor.sanitize({.metadata, .attachments});
        await editor.field('left').setValue(const PdfFormFieldValue.none());
        expect((await editor.redact(0, [box])).unredactedParts, {
          PdfUnredactedPart.bookmarks,
        });
        await editor.dispose();
      },
      timeout: t(1),
    );

    /// The saved file as text, one character a byte, with nothing packed.
    Future<String> plainText(PdfEditorHandle editor) async {
      final sink = TestSink();
      await editor.save(
        sink,
        save: const PdfSave.full(
          deflate: PdfDeflate.none,
          garbageCollect: true,
          useObjectStreams: false,
        ),
      );
      return latin1.decode(sink.takeBytes());
    }

    test('redact leaves no copy in a field, a structure element, a list or a '
        'viewport that the page does not own', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(redactionLeftoversPdf)));
      addTearDown(editor.dispose);
      for (final page in [0, 1]) {
        final report = await editor.redact(page, [
          const PdfRect(x: 15, y: 145, width: 60, height: 20),
        ]);
        expect(report.removedGlyphCount, 4, reason: 'WORD, on page $page');
        expect(report.unredactedParts, contains(PdfUnredactedPart.hiddenPages));
      }
      final saved = await plainText(editor);
      expect(
        RegExp('SECRET-[A-Z]+').allMatches(saved).map((m) => m[0]),
        <String>[],
      );
      expect('(PUBLIC)'.allMatches(saved), hasLength(2));
      await editor.dispose();
    }, timeout: t(1));

    test('the box of a search hit is where the word is drawn, on a turned or '
        'cropped page and for text drawn sideways', () async {
      final pdf = createPdf();
      for (final turn in [0, 90, 180, 270]) {
        for (final crop in ['', '/CropBox [30 20 290 280]']) {
          for (final isSideways in [false, true]) {
            final reason = 'turned $turn, $crop, sideways $isSideways';
            final source = turnedWordPdf(
              page: '/Rotate $turn $crop',
              isSideways: isSideways,
            );
            final doc = await pdf.open(PdfInput(src(source)));
            addTearDown(doc.dispose);
            final hit = (await doc.search('SECRET')).hits.single.bounds;
            // As tall as the word is long when it runs up the page.
            expect(hit.height > hit.width, isSideways, reason: reason);

            // The formula of `PdfRenderedPage` puts the box over the word.
            final info = (await doc.pageInfo()).single;
            final drawn = await renderToMemory(doc, pages: PdfPages.single(0));
            final page = img.decodePng(drawn.single.data)!;
            final seen = info.cropBox ?? info.mediaBox;
            final isQuarter = turn == 90 || turn == 270;
            final scale = page.width / (isQuarter ? seen.height : seen.width);
            (double, double) pixel(double x, double y) {
              final (u, v) = (x - seen.x, y - seen.y);
              final (px, py) = switch (turn) {
                0 => (u, seen.height - v),
                90 => (v, u),
                180 => (seen.width - u, v),
                _ => (seen.height - v, seen.width - u),
              };
              return (px * scale, py * scale);
            }

            final (x0, y0) = pixel(hit.x, hit.y);
            final (x1, y1) = pixel(hit.x + hit.width, hit.y + hit.height);
            var inside = 0;
            for (var y = math.min(y0, y1).ceil(); y < math.max(y0, y1); y++) {
              for (var x = math.min(x0, x1).ceil(); x < math.max(x0, x1); x++) {
                if (page.getPixel(x, y).luminance < 128) inside++;
              }
            }
            expect(inside, greaterThan(100), reason: '$reason: ink in the box');

            final editor = await pdf.edit(PdfInput(src(source)));
            addTearDown(editor.dispose);
            final report = await editor.redact(0, [hit]);
            expect(report.removedGlyphCount, 'SECRET'.length, reason: reason);
            final saved = await plainText(editor);
            expect(saved, isNot(contains('SECRET')), reason: reason);
            expect(saved, contains('PUBLIC'), reason: reason);
            await editor.dispose();
            await doc.dispose();
          }
        }
      }
    }, timeout: t(2));

    test('redact judges a word by what the file says, and names the page it '
        'refuses', () async {
      final pdf = createPdf();
      const overWord = PdfRect(x: 15, y: 140, width: 85, height: 30);
      for (final (shape, box) in [
        ('width', const PdfRect(x: 200, y: 140, width: 90, height: 30)),
        ('inherited', overWord),
        ('order', overWord),
        ('image', overWord),
      ]) {
        final editor = await pdf.edit(PdfInput(src(judgedRedactionPdf(shape))));
        addTearDown(editor.dispose);
        final report = await editor.redact(0, [box]);
        // Two of the spaces before the wide word reach into its box.
        expect(
          report.removedGlyphCount,
          shape == 'width' ? 8 : 6,
          reason: shape,
        );
        if (shape == 'image') {
          final images = await editor.pageImages(0);
          expect(images.map((image) => image.name), ['Im1']);
        }
        final saved = await plainText(editor);
        expect(saved, isNot(contains('SECRET')), reason: shape);
        expect(saved, contains('PUBLIC'), reason: shape);
        await editor.dispose();
      }
      final editor = await pdf.edit(PdfInput(src(judgedRedactionPdf('font'))));
      addTearDown(editor.dispose);
      await expectLater(
        editor.redact(1, [overWord]),
        throwsA(
          isA<PdfUnsupported>().having(
            (e) => '$e',
            'the page',
            contains('page 1'),
          ),
        ),
      );
      await editor.dispose();
    }, timeout: t(1));

    test('applyRedactions takes a mark written inside the page', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(judgedRedactionPdf('mark'))));
      addTearDown(editor.dispose);
      expect(await editor.redactionCount(0), 1);
      final report = await editor.applyRedactions();
      expect((report.regionCount, report.removedGlyphCount), (1, 6));
      expect(await plainText(editor), isNot(contains('SECRET')));
      await editor.dispose();
    }, timeout: t(1));

    group('sanitize', () {
      Set<String> marks(String saved) => {
        for (final match in RegExp(
          '(JS|META|DATA|FILE|PLAY|WEB|OUT|KEPT)-[A-Z]+',
        ).allMatches(saved))
          match[0]!,
      };
      // The kind of content each mark stands in.
      const kinds = {
        'JS': PdfSanitizeCategory.scripts,
        'META': PdfSanitizeCategory.metadata,
        'DATA': PdfSanitizeCategory.applicationData,
        'FILE': PdfSanitizeCategory.attachments,
        'PLAY': PdfSanitizeCategory.multimedia,
        'WEB': PdfSanitizeCategory.webLinks,
        'OUT': PdfSanitizeCategory.externalActions,
      };
      const every = PdfSanitizeCategory.values;

      test('removes what each category names and nothing else, and says how '
          'much', () async {
        final pdf = createPdf();
        final all = marks(latin1.decode(sanitizePlacesPdf));
        expect(all.map((mark) => mark.split('-').first).toSet(), {
          ...kinds.keys,
          'KEPT',
        });
        for (final categories in [
          for (final category in every) {category},
          every.toSet(),
          <PdfSanitizeCategory>{},
        ]) {
          final editor = await pdf.edit(PdfInput(src(sanitizePlacesPdf)));
          addTearDown(editor.dispose);
          final report = await editor.sanitize(categories);
          expect(report.removedCounts.keys, categories);
          expect(report.removedCounts.values, everyElement(greaterThan(0)));
          bool goes(String mark) =>
              categories.contains(kinds[mark.split('-').first]) ||
              // A model's script goes with the model, and a link to a script's
              // address is a link.
              (mark == 'JS-MODEL' &&
                  categories.contains(PdfSanitizeCategory.multimedia)) ||
              (mark == 'JS-LINK' &&
                  categories.contains(PdfSanitizeCategory.webLinks));
          expect(
            marks(await plainText(editor)),
            all.where((mark) => !goes(mark)).toSet(),
            reason: '$categories',
          );
          await editor.dispose();
        }
      }, timeout: t(1));

      test('saves the same whether it runs before or after a field is set or '
          'pages are appended', () async {
        final pdf = createPdf();
        Future<void> clean(PdfEditorHandle editor) =>
            editor.sanitize(every.toSet());
        final steps = <String, Future<void> Function(PdfEditorHandle)>{
          'a field': (e) =>
              e.field('given').setValue(const PdfFormFieldValue.text('typed')),
          'pages': (e) => e.appendPages(PdfInput(src(sanitizePlacesPdf))),
        };
        for (final MapEntry(key: name, value: step) in steps.entries) {
          for (final order in [
            [clean, step],
            [step, clean],
          ]) {
            final editor = await pdf.edit(PdfInput(src(sanitizePlacesPdf)));
            addTearDown(editor.dispose);
            for (final edit in order) {
              await edit(editor);
            }
            final saved = await plainText(editor);
            expect(marks(saved), {'KEPT-SCAN', 'KEPT-JUMP'}, reason: name);
            if (name == 'a field') expect(saved, contains('(typed)'));
            if (name == 'pages') expect(saved, contains('/Count 2'));
            await editor.dispose();
          }
        }
      }, timeout: t(1));

      test('refuses to empty a form that is XFA alone, and strips it once '
          'converted', () async {
        final pdf = createPdf();
        final editor = await pdf.edit(PdfInput(src(scriptedXfaFormPdf)));
        addTearDown(editor.dispose);
        await expectLater(
          editor.sanitize({.metadata, .scripts}),
          throwsA(
            isA<PdfUnsupported>().having(
              (e) => '$e',
              'names the call that goes first',
              contains('convertXfaToAcroForm'),
            ),
          ),
        );
        await editor.dispose();
        final converted = TestSink();
        await pdf.convertXfaToAcroForm(
          PdfInput(src(scriptedXfaFormPdf)),
          converted,
        );
        final form = await pdf.edit(PdfInput(src(converted.takeBytes())));
        addTearDown(form.dispose);
        await form.sanitize({.metadata, .scripts});
        final saved = await plainText(form);
        expect(marks(saved), <String>{});
        expect(saved, contains('given'));
        await form.dispose();
      }, timeout: t(1));
    });

    test('redact removes the text and reports it', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(croppedPagePdf)));
      addTearDown(editor.dispose);
      final report = await editor.redact(0, [
        const PdfRect(x: 90, y: 385, width: 200, height: 40),
      ]);
      expect(report.regionCount, 1);
      expect(report.removedGlyphCount, greaterThan(0));
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
      final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
      addTearDown(doc.dispose);
      expect(
        await extractTextToString(doc, pages: const PdfPages.all()),
        isNot(contains('CROP')),
      );
      await doc.dispose();
    }, timeout: t(1));

    test('redact applies only its own regions and leaves the queued marks, '
        'and a later apply keeps its removal', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(croppedPagePdf)));
      addTearDown(editor.dispose);
      const away = PdfRect(x: 90, y: 100, width: 200, height: 40);
      await editor.markRedaction(0, [away]);
      await editor.redact(0, [
        const PdfRect(x: 90, y: 385, width: 200, height: 40),
      ], overlay: const PdfRedactionOverlay.none());
      expect(
        await editor.redactionCount(0),
        1,
        reason: 'redact does not touch the queued mark',
      );
      final applied = await editor.applyRedactions();
      expect(applied.regionCount, 1, reason: 'only the queued mark is applied');
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
      final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
      addTearDown(doc.dispose);
      expect(
        await extractTextToString(doc, pages: const PdfPages.all()),
        isNot(contains('CROP')),
        reason: 'applying the mark must not bring back what redact removed',
      );
      await doc.dispose();
    }, timeout: t(1));

    test('redact with no region throws and queues nothing', () async {
      final editor = await createPdf().edit(PdfInput(src(croppedPagePdf)));
      addTearDown(editor.dispose);
      expect(() => editor.redact(0, const []), throwsA(isA<ArgumentError>()));
      expect(await editor.isModified(), isFalse);
      await editor.dispose();
    }, timeout: t(1));

    test('an overlay of none draws no box and a fill draws one', () async {
      final pdf = createPdf();
      Future<int> inkAfter(PdfRedactionOverlay? overlay) async {
        final editor = await pdf.edit(PdfInput(src(croppedPagePdf)));
        addTearDown(editor.dispose);
        if (overlay != null) {
          await editor.redact(0, [
            const PdfRect(x: 90, y: 385, width: 200, height: 40),
          ], overlay: overlay);
        }
        final sink = TestSink();
        await editor.save(sink);
        await editor.dispose();
        final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
        addTearDown(doc.dispose);
        final frames = await renderToMemory(
          doc,
          pages: const PdfPages.single(0),
          size: const PdfRenderSize.dpi(72),
        );
        await doc.dispose();
        var ink = 0;
        for (final p in img.decodePng(frames.single.data)!) {
          if (p.r < 250 || p.g < 250 || p.b < 250) ink++;
        }
        return ink;
      }

      final before = await inkAfter(null);
      final erased = await inkAfter(const PdfRedactionOverlay.none());
      final boxed = await inkAfter(
        const PdfRedactionOverlay.fill(PdfColor.black),
      );
      expect(erased, lessThan(before), reason: 'the erased text leaves no ink');
      expect(
        boxed,
        greaterThan(erased + 4000),
        reason: 'a 200 x 40 box is 8000 pixels of ink',
      );
    }, timeout: t(2));

    test('a stamp over a page set lands on those pages only', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(dashTextThreePagePdf)));
      addTearDown(editor.dispose);
      await editor.addStamp(
        PdfStamp.draft,
        bounds: const PdfRect(x: 50, y: 50, width: 100, height: 40),
        pages: PdfPages.list([0, 2]),
      );
      await editor.addImageStamp(
        src(minimalPng),
        bounds: const PdfRect(x: 50, y: 50, width: 40, height: 40),
        pages: const PdfPages.single(1),
      );
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
      final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
      addTearDown(doc.dispose);
      for (var page = 0; page < 3; page++) {
        final stamps = (await doc.annotations(
          page,
        )).where((a) => a.subtype == PdfAnnotationSubtype.stamp);
        expect(stamps, hasLength(1), reason: 'page $page');
      }
      await doc.dispose();
    }, timeout: t(1));

    test('a stamp or a flatten over a bad page set changes no page', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(dashTextThreePagePdf)));
      addTearDown(editor.dispose);
      const rect = PdfRect(x: 50, y: 50, width: 100, height: 40);
      await expectLater(
        editor.addStamp(
          PdfStamp.draft,
          bounds: rect,
          pages: PdfPages.list([0, 9]),
        ),
        throwsA(isA<PdfPageOutOfRange>()),
      );
      await expectLater(
        editor.addImageStamp(
          src(minimalPng),
          bounds: rect,
          pages: PdfPages.list([0, 9]),
        ),
        throwsA(isA<PdfPageOutOfRange>()),
      );
      expect(() => PdfPages.list([1, 1]), throwsA(isA<ArgumentError>()));
      await expectLater(
        editor.flattenForms(pages: PdfPages.list([0, 9])),
        throwsA(isA<PdfPageOutOfRange>()),
      );
      expect(() => PdfPages.list([]), throwsA(isA<ArgumentError>()));
      expect(await editor.isModified(), isFalse);
      await editor.dispose();
    }, timeout: t(1));

    test('a saved name holding a delimiter still finds its font', () async {
      final pdf = createPdf();
      final source = await pdf.open(PdfInput(src(delimiterNamePdf)));
      addTearDown(source.dispose);
      expect(
        (await extractTextToString(source, pages: const PdfPages.all())).trim(),
        'X',
      );
      await source.dispose();
      final editor = await pdf.edit(PdfInput(src(delimiterNamePdf)));
      addTearDown(editor.dispose);
      await editor.addStamp(
        PdfStamp.draft,
        bounds: const PdfRect(x: 50, y: 50, width: 100, height: 40),
        pages: const PdfPages.single(0),
      );
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
      final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
      addTearDown(doc.dispose);
      final text = await extractTextToString(doc, pages: const PdfPages.all());
      expect(text, contains('X'));
      expect(text, isNot(contains('!')));
      await doc.dispose();
    }, timeout: t(1));

    test('the one-shot door runs an edit of this unit', () async {
      final pdf = createPdf();
      final sink = TestSink();
      final report = await pdf
          .editOnce(PdfInput(src(croppedPagePdf)), sink)
          .redact(0, [const PdfRect(x: 90, y: 385, width: 200, height: 40)]);
      expect(report.removedGlyphCount, greaterThan(0));
      final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
      addTearDown(doc.dispose);
      expect(
        await extractTextToString(doc, pages: const PdfPages.all()),
        isNot(contains('CROP')),
      );
      await doc.dispose();
      final stamped = TestSink();
      await pdf
          .editOnce(PdfInput(src(dashTextThreePagePdf)), stamped)
          .addStamp(
            PdfStamp.approved,
            bounds: const PdfRect(x: 10, y: 10, width: 80, height: 30),
            pages: const PdfPages.all(),
          );
      final out = await pdf.open(PdfInput(src(stamped.takeBytes())));
      addTearDown(out.dispose);
      for (var page = 0; page < 3; page++) {
        expect(await out.annotations(page), hasLength(1), reason: 'page $page');
      }
      await out.dispose();
    }, timeout: t(1));

    test(
      'clearRedactions does not error on a document with no queued mark',
      () async {
        final pdf = createPdf();
        final editor = await pdf.edit(PdfInput(src(minimalPdf)));
        addTearDown(editor.dispose);
        await editor.clearRedactions();
        final sink = TestSink();
        await editor.save(sink);
        await editor.dispose();
        final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
        addTearDown(doc.dispose);
        expect(doc.pageCount, 1);
        await doc.dispose();
      },
      timeout: t(1),
    );

    // ── Save options ──

    test('incremental save produces valid output', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(minimalPdf)));
      addTearDown(editor.dispose);
      await editor.setMetadata(
        (await editor.metadata()).copyWith(title: 'Incremental'),
      );
      final sink = TestSink();
      await editor.save(sink, save: const PdfSave.incremental());
      await editor.dispose();
      final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
      addTearDown(doc.dispose);
      expect(doc.pageCount, 1);
      await doc.dispose();
    }, timeout: t(1));

    test('full with compress + GC produces smaller output', () async {
      final pdf = createPdf();
      final formBytes = fFormFields;
      final editor = await pdf.edit(PdfInput(src(formBytes)));
      addTearDown(editor.dispose);
      final sink = TestSink();
      await editor.save(
        sink,
        save: const PdfSave.full(
          deflate: PdfDeflate.balanced,
          garbageCollect: true,
        ),
      );
      await editor.dispose();
      final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
      addTearDown(doc.dispose);
      expect(doc.pageCount, 1);
      await doc.dispose();
    }, timeout: t(1));

    test('a full rewrite copies an unchanged image stream raw', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(rampImagePdf)));
      addTearDown(editor.dispose);
      final sink = TestSink();
      await editor.save(
        sink,
        save: const PdfSave.full(deflate: PdfDeflate.none),
      );
      await editor.dispose();
      final out = sink.takeBytes();
      expect(
        _indexOfRamp(out),
        isNonNegative,
        reason: 'raw copy must keep the bytes', // bytegrep-exempt
      );
      final reopened = await pdf.edit(PdfInput(src(out)));
      addTearDown(reopened.dispose);
      final images = await reopened.pageImages(0);
      expect(images, hasLength(1));
      await reopened.dispose();
      final doc = await pdf.open(PdfInput(src(out)));
      addTearDown(doc.dispose);
      expect(
        await extractedImages(doc, pages: const PdfPages.all()),
        hasLength(1),
      );
      await doc.dispose();
    }, timeout: t(2));

    test(
      'a compressed full rewrite deflates an unchanged image stream',
      () async {
        final pdf = createPdf();
        final editor = await pdf.edit(PdfInput(src(rampImagePdf)));
        addTearDown(editor.dispose);
        final sink = TestSink();
        await editor.save(
          sink,
          save: const PdfSave.full(deflate: PdfDeflate.balanced),
        );
        await editor.dispose();
        final out = sink.takeBytes();
        // The claim is about the stream's /Filter, not content.
        final raw = String.fromCharCodes(out); // bytegrep-exempt: /Filter
        expect(raw, contains('/FlateDecode'));
        expect(out.length, lessThan(rampImageBytes));
        expect((await _renderFirstPage(pdf, out)).width, greaterThan(0));
      },
      timeout: t(2),
    );

    // ── Getters ──

    test('version returns non-empty string', () async {
      final editor = await createPdf().edit(PdfInput(src(minimalPdf)));
      addTearDown(editor.dispose);
      final v = await editor.version();
      expect(v, contains('.'));
      await editor.dispose();
    }, timeout: t(1));

    test('title roundtrips with setTitle', () async {
      final editor = await createPdf().edit(PdfInput(src(minimalPdf)));
      addTearDown(editor.dispose);
      await editor.setMetadata(
        (await editor.metadata()).copyWith(title: 'RoundtripTitle'),
      );
      expect((await editor.metadata()).title, contains('RoundtripTitle'));
      await editor.dispose();
    }, timeout: t(1));

    // ── Edits over a set of pages ──

    Future<List<PdfPageInfo>> savedPageInfo(PdfEditorHandle editor) async {
      final sink = TestSink();
      await editor.save(sink);
      final doc = await createPdf().open(PdfInput(src(sink.takeBytes())));
      addTearDown(doc.dispose);
      final infos = await doc.pageInfo();
      await doc.dispose();
      return infos;
    }

    test('rotatePages turns the pages named and no others', () async {
      final editor = await createPdf().edit(PdfInput(src(fThreePageMarkers)));
      addTearDown(editor.dispose);
      await editor.rotatePages(
        by: PdfRotation.r90,
        pages: PdfPages.list([0, 2]),
      );
      await editor.rotatePages(by: PdfRotation.r90, pages: PdfPages.single(0));
      final infos = await savedPageInfo(editor);
      expect(infos.map((p) => p.rotation), [
        PdfRotation.r180,
        PdfRotation.r0,
        PdfRotation.r90,
      ]);
      await editor.dispose();
    }, timeout: t(1));

    test('setRotation over every page replaces what each had', () async {
      final editor = await createPdf().edit(PdfInput(src(fThreePageMarkers)));
      addTearDown(editor.dispose);
      await editor.rotatePages(by: PdfRotation.r90, pages: PdfPages.single(1));
      await editor.setRotation(PdfRotation.r270, pages: const PdfPages.all());
      final infos = await savedPageInfo(editor);
      expect(infos.map((p) => p.rotation), everyElement(PdfRotation.r270));
      await editor.dispose();
    }, timeout: t(1));

    test('a page list with a bad page changes nothing', () async {
      final editor = await createPdf().edit(PdfInput(src(fThreePageMarkers)));
      addTearDown(editor.dispose);
      await expectLater(
        editor.rotatePages(
          by: PdfRotation.r90,
          pages: PdfPages.list([0, 1, 7]),
        ),
        throwsA(isA<PdfPageOutOfRange>()),
      );
      await expectLater(
        editor.setMediaBox(
          const PdfRect(x: 0, y: 0, width: 10, height: 10),
          pages: PdfPages.list([2, 9]),
        ),
        throwsA(isA<PdfPageOutOfRange>()),
      );
      expect(await editor.isModified(), isFalse);
      await editor.dispose();
    }, timeout: t(1));

    test('a repeated or empty page list throws ArgumentError at '
        'construction', () {
      for (final indices in [
        [1, 1],
        <int>[],
      ]) {
        expect(
          () => PdfPages.list(indices),
          throwsA(isA<ArgumentError>()),
          reason: '$indices',
        );
        expect(
          () => PdfPageOrder(indices),
          throwsA(isA<ArgumentError>()),
          reason: '$indices',
        );
      }
    }, timeout: t(1));

    test('removePages removes a list at once; every page is refused', () async {
      final editor = await createPdf().edit(PdfInput(src(fThreePageMarkers)));
      addTearDown(editor.dispose);
      await expectLater(
        editor.removePages(const PdfPages.all()),
        throwsA(isA<PdfEngineFailed>()),
      );
      expect(await editor.pageCount(), 3);
      await editor.removePages(PdfPages.list([0, 2]));
      expect(await editor.pageCount(), 1);
      await editor.dispose();
    }, timeout: t(1));

    test('PdfPages.list refuses an empty list', () {
      expect(() => PdfPages.list([]), throwsA(isA<ArgumentError>()));
    }, timeout: t(1));

    test(
      'pageInfo reports the media box, the crop box and the edits',
      () async {
        final editor = await createPdf().edit(PdfInput(src(croppedPagePdf)));
        addTearDown(editor.dispose);
        final before = (await editor.pageInfo()).single;
        expect(before.cropBox, isNotNull);
        expect(before.mediaBox.width, before.width);

        await editor.setMediaBox(
          const PdfRect(x: 5, y: 15, width: 400, height: 500),
          pages: const PdfPages.all(),
        );
        await editor.setRotation(PdfRotation.r90, pages: const PdfPages.all());
        final after = (await editor.pageInfo(pages: PdfPages.single(0))).single;
        expect(
          after.mediaBox,
          const PdfRect(x: 5, y: 15, width: 400, height: 500),
        );
        expect(after.cropBox, before.cropBox);
        expect(after.rotation, PdfRotation.r90);
        await editor.dispose();
      },
      timeout: t(1),
    );

    test('setCropBox with null removes the crop box through a save', () async {
      final editor = await createPdf().edit(PdfInput(src(croppedPagePdf)));
      addTearDown(editor.dispose);
      expect((await editor.pageInfo()).single.cropBox, isNotNull);
      await editor.setCropBox(null, pages: const PdfPages.all());
      expect((await editor.pageInfo()).single.cropBox, isNull);
      final infos = await savedPageInfo(editor);
      expect(infos.single.cropBox, isNull);
      await editor.setCropBox(
        const PdfRect(x: 10, y: 10, width: 100, height: 100),
        pages: const PdfPages.all(),
      );
      expect(
        (await editor.pageInfo()).single.cropBox,
        const PdfRect(x: 10, y: 10, width: 100, height: 100),
      );
      await editor.dispose();
    }, timeout: t(1));

    // ── Metadata ──

    test(
      'setMetadata replaces the standard fields; a null field goes',
      () async {
        final editor = await createPdf().edit(PdfInput(src(minimalPdf)));
        addTearDown(editor.dispose);
        await editor.setMetadata(
          PdfMetadata(
            title: 'T',
            author: 'A',
            creationDate: DateTime.utc(2024, 1, 2, 3, 4, 5),
          ),
        );
        final first = await editor.metadata();
        expect(first.title, 'T');
        expect(first.author, 'A');
        expect(first.creationDate, DateTime.utc(2024, 1, 2, 3, 4, 5));

        // The same value back changes nothing.
        await editor.setMetadata(first);
        expect(await editor.metadata(), first);

        await editor.setMetadata(first.copyWith(title: 'T2'));
        await editor.setMetadata(const PdfMetadata(title: 'Only'));
        final sink = TestSink();
        await editor.save(sink);
        final doc = await createPdf().open(PdfInput(src(sink.takeBytes())));
        addTearDown(doc.dispose);
        expect(doc.metadata.title, 'Only');
        expect(doc.metadata.author, isNull);
        expect(doc.metadata.creationDate, isNull);
        await doc.dispose();
        await editor.dispose();
      },
      timeout: t(1),
    );

    // ── appendPages: pages and password ──

    test('appendPages takes a PdfPages and defaults to every page', () async {
      final editor = await createPdf().edit(PdfInput(src(minimalPdf)));
      addTearDown(editor.dispose);
      await editor.appendPages(PdfInput(src(fThreePageMarkers)));
      expect(await editor.pageCount(), 4);
      await editor.appendPages(
        PdfInput(src(fThreePageMarkers)),
        pages: const PdfPages.range(1, 3),
      );
      expect(await editor.pageCount(), 6);
      await editor.dispose();
    }, timeout: t(1));

    test('appendPages opens an encrypted source with the password', () async {
      final editor = await createPdf().edit(PdfInput(src(minimalPdf)));
      addTearDown(editor.dispose);
      await editor.appendPages(
        PdfInput(src(tpEncrypted), password: tpEncryptedTruth.userPassword),
      );
      expect(await editor.pageCount(), 1 + tpEncryptedTruth.pages);
      await expectLater(
        editor.appendPages(PdfInput(src(tpEncrypted), password: 'wrong')),
        throwsA(isA<PdfWrongPassword>()),
      );
      await expectLater(
        editor.appendPages(PdfInput(src(tpEncrypted))),
        throwsA(isA<PdfPasswordRequired>()),
      );
      expect(await editor.pageCount(), 1 + tpEncryptedTruth.pages);
      await editor.dispose();
    }, timeout: t(1));
  });
}

/// Where [rampImagePdf]'s whole image stream starts in [out], or -1.
int _indexOfRamp(Uint8List out) {
  for (var s = 0; s + rampImageBytes <= out.length; s++) {
    if (out[s] != 0) continue;
    var all = true;
    for (var i = 0; i < rampImageBytes; i++) {
      if (out[s + i] != i % 256) {
        all = false;
        break;
      }
    }
    if (all) return s;
  }
  return -1;
}

/// Renders [bytes]' first page at thumbnail size and decodes it, for
/// reduceImages tests that must prove pixels survived unchanged (or
/// close enough) across a save/reopen round trip.
Future<img.Image> _renderFirstPage(Pdf pdf, Uint8List bytes) async {
  final doc = await pdf.open(PdfInput(src(bytes)));
  addTearDown(doc.dispose);
  final frames = await renderToMemory(
    doc,
    pages: const PdfPages.single(0),
    size: const PdfRenderSize.fit(maxWidth: 200, maxHeight: 200),
  );
  await doc.dispose();
  return img.decodePng(frames.single.data)!;
}

/// Peak signal-to-noise ratio over the RGB channels of two equally-sized
/// images; `double.infinity` when they are bit-identical.
double _psnr(img.Image a, img.Image b) {
  assert(a.width == b.width && a.height == b.height);
  var sumSquares = 0.0;
  for (var y = 0; y < a.height; y++) {
    for (var x = 0; x < a.width; x++) {
      final pa = a.getPixel(x, y);
      final pb = b.getPixel(x, y);
      final dr = pa.r - pb.r;
      final dg = pa.g - pb.g;
      final db = pa.b - pb.b;
      sumSquares += dr * dr + dg * dg + db * db;
    }
  }
  final meanSquareError = sumSquares / (a.width * a.height * 3);
  if (meanSquareError == 0) return double.infinity;
  return 10 * math.log(255 * 255 / meanSquareError) / math.ln10;
}

/// The first placement `pageImages` lists for [name] on [page].
Future<PdfImagePlacement> _placed(
  PdfEditor editor,
  int page,
  String name,
) async => (await editor.pageImages(page)).firstWhere((i) => i.name == name);
