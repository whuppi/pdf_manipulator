// CHARTER — this battery alone proves: every read-only query answers
// correctly on foreign-produced PDFs (open, extract, search, render,
// images, signatures, validation, classification, outline plans, and
// encrypted-document refusal), and a rendered page shows letters, not
// blocks, for a standard font the file does not embed. Mutations live in
// editor/sugar; scale in stress.
//
// Diet: generated foreign fixtures (dart-pdf), the handwritten micro
// fixtures (a second independent producer), and the committed
// qpdf-encrypted fixture.

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:image/image.dart' as img;
import 'package:pdf_manipulator/pdf_manipulator.dart';
import 'package:test/test.dart';

import '../../fixtures/generated/fixtures.dart';
import '../../fixtures/handwritten.dart';
import '../../fixtures/third_party/tp_encrypted.dart';
import '../../fixtures/third_party/tp_encrypted_legacy.dart';
import '../../harness/extract_images.dart';
import '../../harness/extract_text.dart';
import '../../harness/forged_signature.dart';
import '../../harness/render_pages.dart';
import '../../harness/test_source_sink.dart';
import '../../harness/timeouts.dart';

void registerDocTests(Pdf Function() createPdf) {
  group('doc', () {
    // ── Open + page info ──────────────────────────────────────────

    test('open returns pageCount 1 for minimal PDF', () async {
      final doc = await createPdf().open(PdfInput(src(minimalPdf)));
      addTearDown(doc.dispose);
      expect(doc.pageCount, 1);
      await doc.dispose();
    }, timeout: t(1));

    test('open returns version containing dot', () async {
      final doc = await createPdf().open(PdfInput(src(minimalPdf)));
      addTearDown(doc.dispose);
      expect(doc.version, contains('.'));
      await doc.dispose();
    }, timeout: t(1));

    test('A4 dimensions are 595×842', () async {
      final doc = await createPdf().open(PdfInput(src(minimalPdf)));
      addTearDown(doc.dispose);
      final pages = await doc.pageInfo();
      expect(pages, hasLength(1));
      expect(pages[0].width, closeTo(595, 1));
      expect(pages[0].height, closeTo(842, 1));
      await doc.dispose();
    }, timeout: t(1));

    test('Letter dimensions are 612×792', () async {
      final doc = await createPdf().open(PdfInput(src(letterPdf)));
      addTearDown(doc.dispose);
      final pages = await doc.pageInfo();
      expect(pages[0].width, closeTo(612, 1));
      expect(pages[0].height, closeTo(792, 1));
      await doc.dispose();
    }, timeout: t(1));

    test('isEncrypted false for unencrypted PDF', () async {
      final doc = await createPdf().open(PdfInput(src(minimalPdf)));
      addTearDown(doc.dispose);
      expect(doc.encryption, isNull);
      await doc.dispose();
    }, timeout: t(1));

    test('multi-page PDF has correct page count', () async {
      final bytes = fTwoPageMarkers;
      final doc = await createPdf().open(PdfInput(src(bytes)));
      addTearDown(doc.dispose);
      expect(doc.pageCount, 2);
      await doc.dispose();
    }, timeout: t(1));

    // ── An object stream whose enciphered bytes look like Flate data ──────

    for (var n = 0; n < encryptedObjectStreamPdfs.length; n++) {
      final file = encryptedObjectStreamPdfs[n];
      const password = 'test-password';
      const words = ['REMOVE ME', 'HELLO-FROM-PAGE-ONE'];

      Future<List<String>> read(Pdf pdf, Uint8List bytes) async {
        final doc = await pdf.open(PdfInput(src(bytes), password: password));
        addTearDown(doc.dispose);
        expect(doc.pageCount, 2);
        return [
          for (var page = 0; page < 2; page++)
            (await doc.text(pages: PdfPages.single(page))).trim(),
        ];
      }

      test('encrypted file ${n + 1} with an object stream that looks '
          'damaged reads with its password', () async {
        expect(await read(createPdf(), file), words);
      }, timeout: t(2));

      test('encrypted file ${n + 1} with an object stream that looks '
          'damaged is saved whole', () async {
        final pdf = createPdf();
        final editor = await pdf.edit(PdfInput(src(file), password: password));
        addTearDown(editor.dispose);
        final sink = TestSink();
        await editor.save(sink);
        await editor.dispose();
        expect(await read(pdf, sink.takeBytes()), words);
      }, timeout: t(2));

      test('encrypted file ${n + 1} with an object stream that looks '
          'damaged is refused without its password', () async {
        final pdf = createPdf();
        await expectLater(
          pdf.open(PdfInput(src(file), password: 'not-it')),
          throwsA(isA<PdfWrongPassword>()),
        );
        await expectLater(
          pdf.open(PdfInput(src(file))),
          throwsA(isA<PdfPasswordRequired>()),
        );
      }, timeout: t(2));
    }

    // ── Open with password ────────────────────────────────────────

    test('open encrypted PDF with correct password succeeds', () async {
      final pdf = createPdf();
      final encSink = TestSink();
      await pdf.resave(
        PdfInput(src(minimalPdf)),
        encSink,
        save: const PdfSave.full(
          encryption: PdfEncryption.password(ownerPassword: 'testpw'),
        ),
      );
      final encBytes = encSink.takeBytes();

      final doc = await pdf.open(PdfInput(src(encBytes), password: 'testpw'));
      addTearDown(doc.dispose);
      expect(doc.encryption, isNotNull);
      expect(doc.pageCount, 1);
      await doc.dispose();
    }, timeout: t(1));

    test('permissions read back exactly as they were written', () async {
      final pdf = createPdf();
      const written = PdfPermissions(
        canPrint: true,
        canPrintHighQuality: false,
        canModify: false,
        canCopy: false,
        canAnnotate: true,
        canFillForms: true,
        canExtractForAccessibility: true,
        canAssemble: false,
      );
      final encSink = TestSink();
      await pdf.resave(
        PdfInput(src(minimalPdf)),
        encSink,
        save: const PdfSave.full(
          encryption: PdfEncryption.password(
            ownerPassword: 'owner-pw',
            userPassword: 'user-pw',
            permissions: written,
          ),
        ),
      );
      final doc = await pdf.open(
        PdfInput(src(encSink.takeBytes()), password: 'user-pw'),
      );
      addTearDown(doc.dispose);
      final read = doc.encryption!.permissions;
      await doc.dispose();
      expect(read.canPrint, isTrue);
      expect(read.canPrintHighQuality, isFalse);
      expect(read.canModify, isFalse);
      expect(read.canCopy, isFalse);
      expect(read.canAnnotate, isTrue);
      expect(read.canFillForms, isTrue);
      expect(read.canExtractForAccessibility, isTrue);
      expect(read.canAssemble, isFalse);
    }, timeout: t(1));

    test(
      'user-password PDF refuses a wrong password with typed error',
      () async {
        final pdf = createPdf();
        final encSink = TestSink();
        await pdf.resave(
          PdfInput(src(minimalPdf)),
          encSink,
          save: const PdfSave.full(
            encryption: PdfEncryption.password(
              ownerPassword: 'owner-pw',
              userPassword: 'user-pw',
            ),
          ),
        );
        final encBytes = encSink.takeBytes();

        await expectLater(
          pdf.open(PdfInput(src(encBytes), password: 'not-the-password')),
          throwsA(isA<PdfWrongPassword>()),
          reason:
              'a wrong password must refuse loudly — silently '
              'opening would defeat the encryption',
        );
      },
      timeout: t(1),
    );

    test('user-password PDF refuses opening with no password', () async {
      final pdf = createPdf();
      final encSink = TestSink();
      await pdf.resave(
        PdfInput(src(minimalPdf)),
        encSink,
        save: const PdfSave.full(
          encryption: PdfEncryption.password(
            ownerPassword: 'owner-pw',
            userPassword: 'user-pw',
          ),
        ),
      );
      final encBytes = encSink.takeBytes();

      await expectLater(
        pdf.open(PdfInput(src(encBytes))),
        throwsA(isA<PdfPasswordRequired>()),
      );
    }, timeout: t(1));

    test('owner-only encryption opens without a password (PDF spec)', () async {
      // PDF semantics: the USER password gates opening; the OWNER
      // password gates permissions. Owner-only encryption leaves the
      // user password empty, so any reader may open the file. This
      // pin exists so nobody "fixes" that into a lockout.
      final pdf = createPdf();
      final encSink = TestSink();
      await pdf.resave(
        PdfInput(src(minimalPdf)),
        encSink,
        save: const PdfSave.full(
          encryption: PdfEncryption.password(ownerPassword: 'testpw'),
        ),
      );
      final doc = await pdf.open(PdfInput(src(encSink.takeBytes())));
      addTearDown(doc.dispose);
      expect(doc.encryption, isNotNull);
      expect(doc.pageCount, 1);
      await doc.dispose();
    }, timeout: t(1));

    // ── Extract text ──────────────────────────────────────────────

    test(
      'extractText writes to the caller\'s sink and never closes it',
      () async {
        // The sink is the caller's: the library writes to it and leaves it
        // open, so the caller can write more or close it itself.
        final doc = await createPdf().open(PdfInput(src(fTwoPageMarkers)));
        addTearDown(doc.dispose);
        final sink = _KeepsBytes();
        await doc.extractText(sink);
        expect(sink.closes, 0, reason: 'the library never closes the sink');
        expect(sink.bytes, greaterThan(0));
        expect(
          utf8.decode(sink.written),
          contains(fTwoPageMarkersTruth.page0Marker),
          reason: 'the text reaches the sink as UTF-8',
        );
        await doc.dispose();
      },
      timeout: t(1),
    );

    test('extract from blank page returns empty', () async {
      final doc = await createPdf().open(PdfInput(src(minimalPdf)));
      addTearDown(doc.dispose);
      final text = await extractTextToString(
        doc,
        pages: const PdfPages.single(0),
      );
      expect(text.trim(), isEmpty);
      await doc.dispose();
    }, timeout: t(1));

    test('foreign blank page: empty extraction, declared dimensions', () async {
      // The handwritten blank above is OUR minimal skeleton; this one
      // is dart-pdf's idea of a blank page (it still carries fonts and
      // resources). Emptiness must hold for both producers.
      final doc = await createPdf().open(PdfInput(src(fBlankA4)));
      addTearDown(doc.dispose);
      expect(doc.pageCount, fBlankA4Truth.pages);
      final pages = await doc.pageInfo();
      expect(pages[0].width, closeTo(fBlankA4Truth.width, 1));
      expect(pages[0].height, closeTo(fBlankA4Truth.height, 1));
      final text = await extractTextToString(doc, pages: const PdfPages.all());
      expect(
        text.trim(),
        isEmpty,
        reason:
            'a producer-styled blank must still extract as '
            'emptiness, not as resource noise',
      );
      await doc.dispose();
    }, timeout: t(1));

    test('extract all pages returns text from both pages', () async {
      final bytes = fTwoPageMarkers;
      final doc = await createPdf().open(PdfInput(src(bytes)));
      addTearDown(doc.dispose);
      final text = await extractTextToString(doc, pages: const PdfPages.all());
      expect(text, contains(fTwoPageMarkersTruth.page0Marker));
      expect(text, contains(fTwoPageMarkersTruth.page1Marker));
      await doc.dispose();
    }, timeout: t(1));

    test('text returns the same string extractText writes to a sink', () async {
      final doc = await createPdf().open(PdfInput(src(fTwoPageMarkers)));
      addTearDown(doc.dispose);
      final viaSink = await extractTextToString(doc);
      final text = await doc.text();
      expect(text, viaSink);
      expect(text, contains(fTwoPageMarkersTruth.page0Marker));
      expect(text, contains(fTwoPageMarkersTruth.page1Marker));
      final first = await doc.text(pages: const PdfPages.single(0));
      expect(first, contains(fTwoPageMarkersTruth.page0Marker));
      expect(first, isNot(contains(fTwoPageMarkersTruth.page1Marker)));
      await doc.dispose();
    }, timeout: t(1));

    // All pages arrive as one frame per page; the joined result must be
    // exactly what the per-page ops give plus the page glue.
    for (final (format, glue) in [
      (PdfExtractionFormat.layout, '\n'),
      (PdfExtractionFormat.html, '\n'),
      (PdfExtractionFormat.markdown, '\n---\n\n'),
    ]) {
      test(
        'extract all ${format.name} equals the pages joined by the glue',
        () async {
          final doc = await createPdf().open(
            PdfInput(src(dashTextThreePagePdf)),
          );
          addTearDown(doc.dispose);
          final all = await extractTextToString(
            doc,
            pages: const PdfPages.all(),
            format: format,
          );
          final pages = [
            for (var i = 0; i < 3; i++)
              await extractTextToString(
                doc,
                pages: PdfPages.single(i),
                format: format,
              ),
          ];
          expect(all, pages.join(glue));
          expect(pages[0], contains('FIRSTPAGE'));
          expect(pages[1], contains('SECONDPAGE'));
          expect(pages[2], contains('THIRDPAGE'));
          await doc.dispose();
        },
        timeout: t(1),
      );
    }

    test('extract all markdown holds exactly two page separators', () async {
      final doc = await createPdf().open(PdfInput(src(dashTextThreePagePdf)));
      addTearDown(doc.dispose);
      final md = await extractTextToString(
        doc,
        pages: const PdfPages.all(),
        format: PdfExtractionFormat.markdown,
      );
      expect('\n---\n\n'.allMatches(md), hasLength(2));
      await doc.dispose();
    }, timeout: t(1));

    test('extract single page returns only that page text', () async {
      final bytes = fTwoPageMarkers;
      final doc = await createPdf().open(PdfInput(src(bytes)));
      addTearDown(doc.dispose);
      final page0 = await extractTextToString(
        doc,
        pages: const PdfPages.single(0),
      );
      final page1 = await extractTextToString(
        doc,
        pages: const PdfPages.single(1),
      );
      expect(page0, contains(fTwoPageMarkersTruth.page0Marker));
      expect(page0, isNot(contains(fTwoPageMarkersTruth.page1Marker)));
      expect(page1, contains(fTwoPageMarkersTruth.page1Marker));
      expect(page1, isNot(contains(fTwoPageMarkersTruth.page0Marker)));
      await doc.dispose();
    }, timeout: t(1));

    test('extract range returns subset', () async {
      final bytes = fTwoPageMarkers;
      final doc = await createPdf().open(PdfInput(src(bytes)));
      addTearDown(doc.dispose);
      final range = await extractTextToString(
        doc,
        pages: const PdfPages.range(0, 1),
      );
      expect(range, contains(fTwoPageMarkersTruth.page0Marker));
      expect(range, isNot(contains(fTwoPageMarkersTruth.page1Marker)));
      await doc.dispose();
    }, timeout: t(1));

    test('extract markdown format returns content', () async {
      final bytes = fFormFields;
      final doc = await createPdf().open(PdfInput(src(bytes)));
      addTearDown(doc.dispose);
      final md = await extractTextToString(
        doc,
        pages: const PdfPages.all(),
        format: PdfExtractionFormat.markdown,
      );
      expect(md, contains('Application'));
      await doc.dispose();
    }, timeout: t(1));

    // Words placed one text object each, in a Type0 font whose /W sits in
    // an indirect array: the space between them exists only as a gap.
    for (final format in PdfExtractionFormat.values) {
      test('a Type0 heading keeps its word spaces (${format.name})', () async {
        final doc = await createPdf().open(PdfInput(src(fType0Heading)));
        addTearDown(doc.dispose);
        final text = await extractTextToString(
          doc,
          pages: const PdfPages.all(),
          format: format,
        );
        expect(text, contains(fType0HeadingTruth.heading));
        expect(text, contains(fType0HeadingTruth.body));
        await doc.dispose();
      }, timeout: t(1));
    }

    test('a Type0 heading is a markdown heading', () async {
      final doc = await createPdf().open(PdfInput(src(fType0Heading)));
      addTearDown(doc.dispose);
      final md = await extractTextToString(
        doc,
        pages: const PdfPages.all(),
        format: PdfExtractionFormat.markdown,
      );
      expect(md, contains('# ${fType0HeadingTruth.heading}'));
      await doc.dispose();
    }, timeout: t(1));

    test('extract HTML format returns content', () async {
      final bytes = fFormFields;
      final doc = await createPdf().open(PdfInput(src(bytes)));
      addTearDown(doc.dispose);
      final html = await extractTextToString(
        doc,
        pages: const PdfPages.single(0),
        format: PdfExtractionFormat.html,
      );
      expect(html, isNotEmpty);
      await doc.dispose();
    }, timeout: t(1));

    // ── Search ────────────────────────────────────────────────────

    test('search finds text with page and bounds', () async {
      final bytes = fFormFields;
      final doc = await createPdf().open(PdfInput(src(bytes)));
      addTearDown(doc.dispose);
      final results = await doc.search(
        'Application',
        pages: const PdfPages.all(),
      );
      expect(results.hits, isNotEmpty);
      expect(results.isTruncated, isFalse);
      for (final r in results.hits) {
        expect(r.text, contains('Application'));
        expect(r.page, greaterThanOrEqualTo(0));
        expect(r.bounds.width, greaterThan(0));
      }
      await doc.dispose();
    }, timeout: t(1));

    test('search for nonexistent term returns empty', () async {
      final doc = await createPdf().open(PdfInput(src(minimalPdf)));
      addTearDown(doc.dispose);
      final results = await doc.search(
        'xyznonexistent',
        pages: const PdfPages.all(),
      );
      expect(results.hits, isEmpty);
      await doc.dispose();
    }, timeout: t(1));

    group('source read windows', () {
      Future<List<int>> readSizes(Uint8List bytes) async {
        final counts = <int>[];
        final pdf = createPdf();
        final doc = await pdf.open(
          PdfInput(
            TestSource(bytes, onRead: (offset, count) => counts.add(count)),
          ),
        );
        addTearDown(doc.dispose);
        await doc.dispose();
        return counts;
      }

      test('a document of 600 KB is read in windows past 64 KB', () async {
        final counts = await readSizes(fThousandPage);
        expect(counts, isNotEmpty);
        expect(
          counts.reduce(math.max),
          greaterThan(64 * 1024),
          reason: 'the window of a source is its length, up to 1 MiB',
        );
        expect(counts.reduce(math.max), lessThanOrEqualTo(maxReadChunk));
      }, timeout: t(1));

      test('a document under 64 KB is read in one small window', () async {
        final counts = await readSizes(minimalPdf);
        expect(counts, isNotEmpty);
        expect(counts.reduce(math.max), lessThanOrEqualTo(64 * 1024));
      }, timeout: t(1));
    });

    group('a literal whole word asks for an edge only at a word character', () {
      const cases = [
        (query: 'C++', text: 'we use C++ daily', found: true),
        (query: 'C++', text: 'we use xC++ daily', found: false),
        (query: r'$100', text: r'cost $100 total', found: true),
        (query: r'$100', text: r'cost $1000 total', found: false),
        (query: '3.5', text: 'v 3.5 out', found: true),
        (query: '3.5', text: 'v 3x5 out', found: false),
        (query: '3.5', text: 'v 13.5 out', found: false),
      ];
      late Pdf pdf;
      late PdfDocumentHandle doc;

      setUp(() async {
        pdf = createPdf();
        final out = TestSink();
        await pdf.buildTo(out, (builder) async {
          for (final c in cases) {
            final page = await builder.addPage();
            await page.paragraph(c.text);
          }
        });
        doc = await pdf.open(PdfInput(src(out.takeBytes())));
      });

      tearDown(() => doc.dispose());

      for (final (index, c) in cases.indexed) {
        final verb = c.found ? 'is found in' : 'is not found in';
        test('${c.query} $verb "${c.text}"', () async {
          final results = await doc.search(
            c.query,
            pages: PdfPages.single(index),
            wholeWord: true,
          );
          expect(
            results.hits,
            hasLength(c.found ? 1 : 0),
            reason: '${c.query} in "${c.text}"',
          );
        }, timeout: t(1));
      }
    });

    test('a word set in two pieces in a standard font without widths reads '
        'and searches as one word', () async {
      final doc = await createPdf().open(PdfInput(src(wordInTwoPiecesPdf)));
      addTearDown(doc.dispose);
      expect(await doc.text(), contains('Kto IBAN: 7'));
      expect((await doc.search('IBAN')).hits, hasLength(1));
      await doc.dispose();
    }, timeout: t(2));

    group('search modes', () {
      late Pdf pdf;
      late PdfDocumentHandle doc;

      setUp(() async {
        pdf = createPdf();
        final out = TestSink();
        await pdf.buildTo(out, (builder) async {
          final page = await builder.addPage();
          await page.paragraph('Release 3.5 and 3x5');
          await page.paragraph('The U.S. uses C++ for \$100 (maybe)');
          await page.paragraph('Cat category concat CAT cat.');
        });
        doc = await pdf.open(PdfInput(src(out.takeBytes())));
      });

      tearDown(() => doc.dispose());

      test('a query is plain text by default', () async {
        expect((await doc.search('3.5')).hits, hasLength(1));
        expect((await doc.search('U.S.')).hits, hasLength(1));
        expect((await doc.search('C++')).hits, hasLength(1));
        expect((await doc.search('\$100')).hits, hasLength(1));
        expect((await doc.search('(maybe)')).hits, hasLength(1));
        expect((await doc.search('(')).hits, hasLength(1));
      }, timeout: t(1));

      test('regex reads the query as a regular expression', () async {
        expect((await doc.search('3.5', regex: true)).hits, hasLength(2));
        expect((await doc.search(r'\d+x\d+', regex: true)).hits, hasLength(1));
      }, timeout: t(1));

      test('an invalid regular expression is a FormatException', () async {
        await expectLater(
          doc.search('(maybe', regex: true),
          throwsA(
            isA<FormatException>()
                .having((e) => e.source, 'source', '(maybe')
                .having((e) => e.message, 'message', contains('(maybe')),
          ),
        );
      }, timeout: t(1));

      test('a match of no characters is no hit', () async {
        expect((await doc.search('zzz*', regex: true)).hits, isEmpty);
        expect((await doc.search('z*', regex: true)).hits, isEmpty);
      }, timeout: t(1));

      test('wholeWord applies to both ends of an alternation', () async {
        expect(
          (await doc.search('mayb|zzz', regex: true, wholeWord: true)).hits,
          isEmpty,
        );
        expect(
          (await doc.search('zzz|aybe', regex: true, wholeWord: true)).hits,
          isEmpty,
        );
      }, timeout: t(1));

      test('case and whole word options', () async {
        expect((await doc.search('cat')).hits, hasLength(3));
        expect(
          (await doc.search('cat', caseSensitive: false)).hits,
          hasLength(5),
        );
        expect((await doc.search('cat', wholeWord: true)).hits, hasLength(1));
        expect((await doc.search('C++', wholeWord: true)).hits, hasLength(1));
      }, timeout: t(1));
    });

    test('a search hit is the match, in the frame redact takes', () async {
      final pdf = createPdf();
      final built = TestSink();
      await pdf.buildTo(built, (builder) async {
        final page = await builder.addPage();
        await page.paragraph('public SECRET public');
      });
      final bytes = built.takeBytes();
      for (final rotation in PdfRotation.values) {
        final turned = TestSink();
        final editor = await pdf.edit(PdfInput(src(bytes)));
        addTearDown(editor.dispose);
        await editor.setRotation(rotation);
        await editor.save(turned);
        await editor.dispose();

        final doc = await pdf.open(PdfInput(src(turned.takeBytes())));
        addTearDown(doc.dispose);
        final hit = (await doc.search('SECRET')).hits.single;
        final line = (await doc.search('public SECRET public')).hits.single;
        await doc.dispose();
        expect(hit.rects, [hit.bounds], reason: '$rotation');
        expect(
          hit.bounds.width,
          lessThan(line.bounds.width / 2),
          reason: '$rotation',
        );

        final redacted = TestSink();
        final again = await pdf.edit(PdfInput(src(bytes)));
        addTearDown(again.dispose);
        await again.setRotation(rotation);
        await again.redact(hit.page, hit.rects);
        await again.save(redacted);
        await again.dispose();
        final after = await pdf.open(PdfInput(src(redacted.takeBytes())));
        addTearDown(after.dispose);
        expect(
          (await after.search('SECRET')).hits,
          isEmpty,
          reason: '$rotation',
        );
        expect(
          (await after.search('public')).hits,
          hasLength(2),
          reason: '$rotation',
        );
        await after.dispose();
      }
    }, timeout: t(1));

    test('redacting a hit leaves the lines around it', () async {
      final pdf = createPdf();
      final built = TestSink();
      await pdf.buildTo(built, (builder) async {
        final page = await builder.addPage();
        await page.setFont('Helvetica', 12);
        for (final (line, text) in const [
          'above above above',
          'public SECRET public',
          'below below below',
        ].indexed) {
          await page.moveTo(PdfPoint(72, 700 - 14.4 * line));
          await page.text(text);
        }
      });
      final bytes = built.takeBytes();
      final doc = await pdf.open(PdfInput(src(bytes)));
      addTearDown(doc.dispose);
      final hit = (await doc.search('SECRET')).hits.single;
      await doc.dispose();

      final redacted = TestSink();
      final editor = await pdf.edit(PdfInput(src(bytes)));
      addTearDown(editor.dispose);
      await editor.redact(hit.page, hit.rects);
      await editor.save(redacted);
      await editor.dispose();
      final after = await pdf.open(PdfInput(src(redacted.takeBytes())));
      addTearDown(after.dispose);
      expect((await after.search('SECRET')).hits, isEmpty);
      expect((await after.search('above')).hits, hasLength(3));
      expect((await after.search('below')).hits, hasLength(3));
      expect((await after.search('public')).hits, hasLength(2));
    }, timeout: t(1));

    test('a search of some pages is one list in page order', () async {
      final doc = await createPdf().open(PdfInput(src(fThousandPage)));
      addTearDown(doc.dispose);
      final all = (await doc.search(
        'e',
        pages: const PdfPages.range(0, 3),
      )).hits;
      final singles = [
        for (var i = 0; i < 3; i++)
          ...(await doc.search('e', pages: PdfPages.single(i))).hits,
      ];
      expect(all, isNotEmpty);
      expect(all, singles);
      await expectLater(
        doc.search('e', pages: const PdfPages.single(5000)),
        throwsA(isA<PdfPageOutOfRange>()),
      );
    }, timeout: t(2));

    test('a search gives at most its limit, and says when it cut', () async {
      final doc = await createPdf().open(PdfInput(src(fThousandPage)));
      addTearDown(doc.dispose);
      final all = await doc.search('e', limit: null);
      final total = all.hits.length;
      expect(all.isTruncated, isFalse);
      expect(total, greaterThan(10000));

      final byDefault = await doc.search('e');
      expect(byDefault.hits, all.hits.sublist(0, 10000));
      expect(byDefault.isTruncated, isTrue);

      final exact = await doc.search('e', limit: total);
      expect(exact.hits, hasLength(total));
      expect(exact.isTruncated, isFalse);
      final short = await doc.search('e', limit: total - 1);
      expect(short.hits, hasLength(total - 1));
      expect(short.isTruncated, isTrue);

      expect(() => doc.search('e', limit: 0), throwsArgumentError);
      expect(() => doc.search('e', limit: -1), throwsArgumentError);
    }, timeout: t(3));

    // This test catches the search page-filtering bug:
    // if pages param is ignored, both searches return the same count.
    test('search respects page scope', () async {
      final bytes = fTwoPageMarkers;
      final doc = await createPdf().open(PdfInput(src(bytes)));
      addTearDown(doc.dispose);
      final allHits = await doc.search('ALPHA', pages: const PdfPages.all());
      final page0Hits = await doc.search(
        'ALPHA',
        pages: const PdfPages.single(0),
      );
      final page1Hits = await doc.search(
        'ALPHA',
        pages: const PdfPages.single(1),
      );

      expect(
        allHits.hits,
        isNotEmpty,
        reason: 'ALPHA should be found in all-page search',
      );
      expect(page0Hits.hits, isNotEmpty, reason: 'ALPHA should be on page 0');
      expect(page1Hits.hits, isEmpty, reason: 'ALPHA should NOT be on page 1');
      await doc.dispose();
    }, timeout: t(1));

    // ── Render ────────────────────────────────────────────────────

    test('render single page yields one image with dimensions', () async {
      final doc = await createPdf().open(PdfInput(src(minimalPdf)));
      addTearDown(doc.dispose);
      final pages = await renderToMemory(doc, pages: const PdfPages.single(0));
      expect(pages, hasLength(1));
      expect(pages[0].width, greaterThan(0));
      expect(pages[0].height, greaterThan(0));
      expect(pages[0].data.length, greaterThan(0));
      await doc.dispose();
    }, timeout: t(1));

    test('render all pages of 2-page PDF yields 2 results', () async {
      final pdf = createPdf();
      final bytes = fTwoPageMarkers;
      final doc = await pdf.open(PdfInput(src(bytes)));
      addTearDown(doc.dispose);
      final pages = await renderToMemory(doc, pages: const PdfPages.all());
      expect(pages, hasLength(2));
      await doc.dispose();
    }, timeout: t(1));

    test('a standard font the file does not embed draws letters, not blocks, '
        'on an upright and a turned page', () async {
      final pdf = createPdf();
      final turned = TestSink();
      await pdf
          .editOnce(PdfInput(src(standard14TextPdf)), turned)
          .rotatePages(by: PdfRotation.r90, pages: const PdfPages.all());

      for (final (bytes, quarterTurn) in [
        (standard14TextPdf, false),
        (turned.takeBytes(), true),
      ]) {
        final doc = await pdf.open(PdfInput(src(bytes)));
        addTearDown(doc.dispose);
        final bitmap = await doc.bitmap(0, size: const PdfRenderSize.dpi(144));
        final page = img.decodePng(bitmap.bytes)!;
        // A quarter turn clockwise puts the upright pixel (x, y) at
        // (width - 1 - y, x).
        bool dark(int x, int y) =>
            (quarterTurn
                    ? page.getPixel(page.width - 1 - y, x)
                    : page.getPixel(x, y))
                .luminance <
            128;

        // Every line starts with FACE in 14 pt type at x = 40 pt. At two
        // pixels a point this box covers its first four letters in all
        // twelve faces. A solid block also passes an ink check, so the
        // share of dark pixels is bounded from both sides.
        for (var line = 1; line <= 12; line++) {
          final baseline = (842 - (800 - 40 * line)) * 2;
          var ink = 0;
          for (var y = baseline - 22; y < baseline; y++) {
            for (var x = 80; x < 144; x++) {
              if (dark(x, y)) ink++;
            }
          }
          expect(
            ink / (64 * 22),
            inInclusiveRange(0.06, 0.55),
            reason: 'FACE on line $line, turned: $quarterTurn',
          );
        }
        await doc.dispose();
      }
    }, timeout: t(2));

    test('a ToUnicode CMap is read whatever its line breaks and ranges per '
        'line', () async {
      final doc = await createPdf().open(PdfInput(src(splitRangeCmapsPdf)));
      addTearDown(doc.dispose);
      final text = await extractTextToString(doc, pages: const PdfPages.all());
      final lines = text
          .split('\n')
          .map((line) => line.trim())
          .where((line) => line.isNotEmpty)
          .toList();
      expect(lines, ['HI', 'HIJ', 'HIJ']);
      // Line 3 yields nothing at all: no U+FFFD and no control character.
      expect(
        text.runes.where((r) => r == 0xFFFD || (r < 0x20 && r != 0x0A)),
        isEmpty,
      );
      await doc.dispose();
    }, timeout: t(1));

    // ── Extract images ────────────────────────────────────────────

    test('extractImages from blank PDF returns empty', () async {
      final doc = await createPdf().open(PdfInput(src(minimalPdf)));
      addTearDown(doc.dispose);
      expect(await extractToMemory(doc, pages: const PdfPages.all()), isEmpty);
      await doc.dispose();
    }, timeout: t(1));

    test('extractImages finds every foreign-embedded XObject image', () async {
      final doc = await createPdf().open(PdfInput(src(fImages)));
      addTearDown(doc.dispose);
      final images = await extractToMemory(doc, pages: const PdfPages.all());
      expect(
        images,
        hasLength(fImagesTruth.imageCount),
        reason: 'one embedded image per page — declared truth',
      );
      for (final (:image, :data) in images) {
        expect(image.width, fImagesTruth.imageWidth);
        expect(image.height, fImagesTruth.imageHeight);
        expect(image.encoding, PdfImageEncoding.raw);
        // A stored-losslessly image arrives as a PNG file of its own size.
        expect(data.sublist(0, 8), _pngSignature);
        final header = ByteData.sublistView(data, 16, 24);
        expect(header.getUint32(0), fImagesTruth.imageWidth);
        expect(header.getUint32(4), fImagesTruth.imageHeight);
      }
      expect(
        [for (final i in images) (i.image.page, i.image.index)],
        [(0, 0), (1, 0), (2, 0)],
        reason: 'page by page, in the order found',
      );
      await doc.dispose();
    }, timeout: t(1));

    test(
      'extractImages passes a JPEG through byte for byte, never decoded',
      () async {
        final doc = await createPdf().open(PdfInput(src(fImagesJpeg)));
        addTearDown(doc.dispose);
        final images = await extractToMemory(doc, pages: const PdfPages.all());
        expect(images, isNotEmpty);
        for (final (:image, :data) in images) {
          expect(image.encoding, PdfImageEncoding.jpeg);
          expect(data.sublist(0, 2), [0xFF, 0xD8]);
          expect(
            _indexOfBytes(fImagesJpeg, data),
            isNonNegative,
            reason:
                'the extracted bytes are a run of the source file: a '
                'decode and re-encode would not be',
          );
        }
        await doc.dispose();
      },
      timeout: t(1),
    );

    test('extractImages closes every sink it opened, on every path', () async {
      final doc = await createPdf().open(PdfInput(src(fImages)));
      addTearDown(doc.dispose);
      final sinks = <_ClosesCounted>[];
      _ClosesCounted open(PdfImageInfo image) {
        final sink = _ClosesCounted();
        sinks.add(sink);
        return sink;
      }

      await doc.extractImages(open, pages: const PdfPages.all());
      expect(sinks, hasLength(3));
      expect(sinks.map((s) => s.closes), everyElement(1));
      expect(sinks.map((s) => s.bytes), everyElement(greaterThan(0)));

      // A factory that throws on the second image: the first image is
      // delivered and closed, and the error is the caller's own.
      sinks.clear();
      await expectLater(
        doc.extractImages((image) {
          if (image.page == 1) throw StateError('no sink for this image');
          return open(image);
        }, pages: const PdfPages.all()),
        throwsA(failedBy(isStateError)),
      );
      expect(sinks, hasLength(1));
      expect(sinks.single.closes, 1);

      // A sink that throws on its first write closes too.
      final failing = _FailingOnWrite();
      await expectLater(
        doc.extractImages((image) => failing, pages: const PdfPages.all()),
        throwsA(failedBy(isStateError)),
      );
      expect(failing.closes, greaterThanOrEqualTo(1));
      await doc.dispose();
    }, timeout: t(1));

    test(
      'extractImages cancelled keeps the images already delivered',
      () async {
        final doc = await createPdf().open(PdfInput(src(fImages)));
        addTearDown(doc.dispose);
        final sinks = <_ClosesCounted>[];
        late final PdfTask<List<PdfImageInfo>> task;
        task = doc.extractImages((image) {
          final sink = _ClosesCounted();
          sinks.add(sink);
          if (sinks.length == 2) task.cancel();
          return sink;
        }, pages: const PdfPages.all());
        await expectLater(task, throwsA(isA<PdfCancelled>()));
        expect(sinks, hasLength(2), reason: 'the third image is never opened');
        expect(sinks.first.closes, 1);
        expect(sinks.first.bytes, greaterThan(0));
        expect(sinks.last.closes, 1, reason: 'the image in flight is closed');
        await doc.dispose();
      },
      timeout: t(1),
    );

    test(
      'pdf.readOnce(source).extractImages works once and only once',
      () async {
        final pdf = createPdf();
        final reads = pdf.readOnce(PdfInput(src(fImages)));
        final images = await reads.extractImages(
          (image) => MemorySink(),
          pages: const PdfPages.all(),
        );
        expect(images, hasLength(fImagesTruth.imageCount));
        expect(
          () => reads.extractImages(
            (image) => MemorySink(),
            pages: const PdfPages.all(),
          ),
          throwsA(isA<StateError>()),
        );
      },
      timeout: t(1),
    );

    // ── Validate ──────────────────────────────────────────────────

    test('validatePdfA on minimal returns non-compliant with errors', () async {
      final doc = await createPdf().open(PdfInput(src(minimalPdf)));
      addTearDown(doc.dispose);
      final result = await doc.validatePdfA();
      expect(result.isCompliant, isFalse);
      expect(result.errorCount, greaterThan(0));
      await doc.dispose();
    }, timeout: t(1));

    Future<int> pdfAErrors(
      Uint8List bytes, [
      PdfALevel level = PdfALevel.a2,
    ]) async {
      final doc = await createPdf().open(PdfInput(src(bytes)));
      addTearDown(doc.dispose);
      final count = (await doc.validatePdfA(level: level)).errorCount;
      await doc.dispose();
      return count;
    }

    test('validatePdfA counts a missing /ID', () async {
      expect(await pdfAErrors(minimalPdf), await pdfAErrors(fileIdPdf) + 1);
    }, timeout: t(1));

    test('validatePdfA counts a font program of the wrong kind', () async {
      expect(
        await pdfAErrors(type1WithTrueTypeProgramPdf),
        await pdfAErrors(trueTypeWithTrueTypeProgramPdf) + 1,
      );
    }, timeout: t(1));

    test('validatePdfA counts an annotation with no appearance', () async {
      expect(
        await pdfAErrors(formPdfdocNamePdf),
        await pdfAErrors(widgetWithAppearancePdf) + 1,
      );
    }, timeout: t(1));

    Future<Uint8List> savedA1(
      Pdf pdf,
      Uint8List bytes, {
      bool convert = true,
      PdfSave save = const PdfSave.full(),
    }) async {
      final editor = await pdf.edit(PdfInput(src(bytes)));
      addTearDown(editor.dispose);
      if (convert) await editor.convertToPdfA(level: PdfALevel.a1);
      final sink = TestSink();
      await editor.save(sink, save: save);
      await editor.dispose();
      return sink.takeBytes();
    }

    test('validatePdfA passes a file converted at a1, at a1 only', () async {
      final pdf = createPdf();
      final doc = await pdf.open(
        PdfInput(src(await savedA1(pdf, fType0Heading))),
      );
      addTearDown(doc.dispose);
      expect((await doc.validatePdfA(level: PdfALevel.a1)).isCompliant, isTrue);
      expect((await doc.validatePdfA()).isCompliant, isFalse);
      await doc.dispose();
    }, timeout: t(1));

    test('validatePdfA at a1 counts a cross-reference stream', () async {
      final pdf = createPdf();
      final plain = await savedA1(pdf, fType0Heading);
      expect(await pdfAErrors(plain, PdfALevel.a1), 0);
      // The same file saved again as PDF 1.5, with a cross-reference stream.
      final packed = await savedA1(
        pdf,
        plain,
        convert: false,
        save: const PdfSave.full(
          useObjectStreams: true,
          deflate: PdfDeflate.none,
        ),
      );
      expect(await pdfAErrors(packed, PdfALevel.a1), 1);
    }, timeout: t(1));

    test('validatePdfA at a1 counts a JPEG 2000 image', () async {
      expect(
        await pdfAErrors(jpxSeparationImagePdf, PdfALevel.a1),
        await pdfAErrors(dctSeparationImagePdf, PdfALevel.a1) + 1,
      );
    }, timeout: t(1));

    test('validatePdfUa on minimal returns non-compliant', () async {
      final doc = await createPdf().open(PdfInput(src(minimalPdf)));
      addTearDown(doc.dispose);
      final result = await doc.validatePdfUa();
      expect(result.isCompliant, isFalse);
      await doc.dispose();
    }, timeout: t(1));

    Future<PdfValidationReport> pdfUaReport(Uint8List bytes) async {
      final doc = await createPdf().open(PdfInput(src(bytes)));
      addTearDown(doc.dispose);
      final report = await doc.validatePdfUa();
      await doc.dispose();
      return report;
    }

    test('validatePdfUa takes a title that only the XMP holds', () async {
      final report = await pdfUaReport(uaConformingPdf);
      expect(report.errorCount, 0);
      expect(report.isCompliant, isTrue);
    }, timeout: t(1));

    test('validatePdfUa counts a missing title', () async {
      final report = await pdfUaReport(uaUntitledPdf);
      expect(report.errorCount, 1);
      expect(report.isCompliant, isFalse);
    }, timeout: t(1));

    test(
      'validatePdfA counts an XMP property no extension schema describes',
      () async {
        expect(
          await pdfAErrors(pdfaUndeclaredUaPdf),
          await pdfAErrors(pdfaDeclaredUaPdf) + 1,
        );
      },
      timeout: t(1),
    );

    test(
      'validatePdfA takes a schema by its namespace, not its prefix',
      () async {
        expect(
          await pdfAErrors(pdfaXapPrefixPdf),
          await pdfAErrors(pdfaXmpPrefixPdf),
        );
      },
      timeout: t(1),
    );

    test('validatePdfA counts a prefix bound to another namespace', () async {
      expect(
        await pdfAErrors(pdfaForeignDcPdf),
        await pdfAErrors(pdfaDublinCorePdf) + 1,
      );
    }, timeout: t(1));

    test(
      'validatePdfA counts an undescribed property written as an attribute',
      () async {
        expect(
          await pdfAErrors(pdfaForeignAttributePdf),
          await pdfAErrors(pdfaAttributePdf) + 1,
        );
      },
      timeout: t(1),
    );

    test(
      'validatePdfA reads the identification written as attributes',
      () async {
        expect(
          await pdfAErrors(pdfaAttributeIdentifiedPdf),
          await pdfAErrors(pdfaIdentifiedPdf),
        );
      },
      timeout: t(1),
    );

    test(
      'validatePdfA takes the namespace a value type names as described',
      () async {
        expect(
          await pdfAErrors(pdfaValueTypeNamespacePdf),
          await pdfAErrors(pdfaIdentifiedPdf),
        );
        expect(
          await pdfAErrors(pdfaUndescribedValueTypePdf),
          greaterThan(await pdfAErrors(pdfaIdentifiedPdf)),
        );
      },
      timeout: t(1),
    );

    test(
      'validatePdfA takes a device colour a Default colour space covers',
      () async {
        final base = await pdfAErrors(pdfaIdentifiedPdf);
        expect(await pdfAErrors(pdfaDefaultColourPdf), base);
        expect(await pdfAErrors(pdfaDeviceColourPdf), base + 1);
        expect(await pdfAErrors(pdfaOtherDefaultColourPdf), base + 1);
        // the colour a fill has when none was set is DeviceGray
        expect(await pdfAErrors(pdfaUncolouredPdf), base + 1);
      },
      timeout: t(1),
    );

    test(
      'validatePdfA takes a property for the type its schema defines',
      () async {
        final base = await pdfAErrors(pdfaIdentifiedPdf);
        expect(await pdfAErrors(pdfaLangTitlePdf), base);
        expect(await pdfAErrors(pdfaPlainTitlePdf), base + 1);
        expect(
          await pdfAErrors(pdfaBadDatePdf),
          await pdfAErrors(pdfaXmpPrefixPdf) + 1,
        );
        expect(await pdfAErrors(pdfaUndefinedPropertyPdf), base + 1);
      },
      timeout: t(1),
    );

    test(
      'validatePdfA takes a property for the type an extension schema defines',
      () async {
        final base = await pdfAErrors(pdfaIdentifiedPdf);
        expect(await pdfAErrors(pdfaCustomSchemaPdf), base);
        expect(await pdfAErrors(pdfaCustomBadValuePdf), base + 1);
      },
      timeout: t(1),
    );

    test(
      'validatePdfA takes an extension schema written as the standard says',
      () async {
        final base = await pdfAErrors(pdfaIdentifiedPdf);
        expect(await pdfAErrors(pdfaCustomBadCategoryPdf), base + 1);
        expect(await pdfAErrors(pdfaCustomNoPrefixPdf), base + 1);
        // the schema, namespaceURI, prefix and property fields each carry it
        expect(await pdfAErrors(pdfaCustomOtherPrefixPdf), base + 4);
      },
      timeout: t(1),
    );

    test(
      'validatePdfA counts the header attributes of the XMP packet',
      () async {
        final base = await pdfAErrors(pdfaIdentifiedPdf);
        expect(await pdfAErrors(pdfaHeaderBytesPdf), base + 1);
        expect(await pdfAErrors(pdfaHeaderEncodingPdf), base + 1);
      },
      timeout: t(1),
    );

    test('validatePdfA counts a wrong PDF/A identification', () async {
      final base = await pdfAErrors(pdfaIdentifiedPdf);
      expect(await pdfAErrors(pdfaWrongPartPdf), base + 1);
      expect(await pdfAErrors(pdfaWrongConformancePdf), base + 1);
      expect(await pdfAErrors(pdfaOtherIdentificationPrefixPdf), base + 2);
    }, timeout: t(1));

    test(
      'convertToPdfA refuses a file whose property it cannot fix, and leaves its metadata whole',
      () async {
        final pdf = createPdf();
        final editor = await pdf.edit(PdfInput(src(pdfaUnmarkedBadDatePdf)));
        addTearDown(editor.dispose);
        await expectLater(
          editor.convertToPdfA(),
          throwsA(isA<PdfAConversionRefused>()),
        );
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
        final text = latin1.decode(sink.takeBytes());
        expect(text, contains('<xmp:CreateDate>yesterday</xmp:CreateDate>'));
        expect(text, isNot(contains('pdfaid:part')));
      },
      timeout: t(1),
    );

    test(
      'convertToPdfA keeps an identification written as attributes, once',
      () async {
        final pdf = createPdf();
        final editor = await pdf.edit(
          PdfInput(src(pdfaAttributeIdentifiedPdf)),
        );
        addTearDown(editor.dispose);
        await editor.convertToPdfA();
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
        final bytes = sink.takeBytes();
        expect('pdfaid:part'.allMatches(latin1.decode(bytes)), hasLength(1));
        final doc = await pdf.open(PdfInput(src(bytes)));
        addTearDown(doc.dispose);
        expect((await doc.validatePdfA()).isCompliant, isTrue);
        await doc.dispose();
      },
      timeout: t(1),
    );

    Future<Uint8List> convertedToA2(
      Uint8List source, [
      PdfALevel level = PdfALevel.a2,
    ]) async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(source)));
      addTearDown(editor.dispose);
      await editor.convertToPdfA(level: level);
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
      return sink.takeBytes();
    }

    /// The saved bytes of a file the conversion refused: the editor stands
    /// as it was, so they hold none of its fixes, and the refusal lists what
    /// it could not fix.
    Future<Uint8List> refusedAtA2(
      Uint8List source, [
      PdfALevel level = PdfALevel.a2,
    ]) async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(source)));
      addTearDown(editor.dispose);
      await expectLater(
        editor.convertToPdfA(level: level),
        throwsA(
          isA<PdfAConversionRefused>().having(
            (e) => e.issues,
            'issues',
            isNotEmpty,
          ),
        ),
      );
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
      return sink.takeBytes();
    }

    Future<bool> compliantA2(
      Uint8List bytes, [
      PdfALevel level = PdfALevel.a2,
    ]) async {
      final doc = await createPdf().open(PdfInput(src(bytes)));
      addTearDown(doc.dispose);
      final compliant = (await doc.validatePdfA(level: level)).isCompliant;
      await doc.dispose();
      return compliant;
    }

    test(
      'convertToPdfA rewrites the identification of another level, once',
      () async {
        for (final source in [
          pdfaOldAttributeIdentificationPdf,
          pdfaOldElementIdentificationPdf,
        ]) {
          expect(await pdfAErrors(source), greaterThan(0));
          final bytes = await convertedToA2(source);
          final text = latin1.decode(bytes);
          // an attribute, or the start tag of an element, not its end tag
          expect(
            RegExp('(?:^|[^/])pdfaid:part[=>]').allMatches(text),
            hasLength(1),
          );
          expect(
            RegExp('(?:^|[^/])pdfaid:conformance[=>]').allMatches(text),
            hasLength(1),
          );
          expect(text, isNot(contains('pdfaid:amd')));
          expect(
            text,
            anyOf(contains('pdfaid:part="2"'), contains('>2</pdfaid:part>')),
          );
          expect(await compliantA2(bytes), isTrue);
        }
      },
      timeout: t(1),
    );

    test(
      'convertToPdfA refuses a marked file with a bad property, and leaves it as it is',
      () async {
        final bytes = await refusedAtA2(pdfaBadDatePdf);
        final text = latin1.decode(bytes);
        expect(text, contains('<xmp:CreateDate>yesterday</xmp:CreateDate>'));
        expect(
          RegExp('(?:^|[^/])pdfaid:part[=>]').allMatches(text),
          hasLength(1),
        );
        expect(text, isNot(contains('OutputIntents')));
        expect(await compliantA2(bytes), isFalse);
      },
      timeout: t(1),
    );

    test('validatePdfA counts the annotations PDF/A forbids', () async {
      final base = await pdfAErrors(pdfaIdentifiedPdf);
      expect(await pdfAErrors(pdfaAnnotatedPdf), base);
      expect(await pdfAErrors(pdfaNoFlagsAnnotationPdf), base + 1);
      expect(await pdfAErrors(pdfaHiddenAnnotationPdf), base + 1);
      expect(await pdfAErrors(pdfaScreenAnnotationPdf), base + 1);
      expect(await pdfAErrors(pdfaExtraAppearancePdf), base + 1);
      expect(await pdfAErrors(pdfaWidgetActionPdf), base + 1);
    }, timeout: t(1));

    test('validatePdfA counts the actions and forms PDF/A forbids', () async {
      final base = await pdfAErrors(pdfaIdentifiedPdf);
      expect(await pdfAErrors(pdfaGoToOpenActionPdf), base);
      for (final source in [
        pdfaLaunchOpenActionPdf,
        pdfaNamedOpenActionPdf,
        pdfaCatalogActionsPdf,
        pdfaOutlineLaunchPdf,
        pdfaNeedAppearancesPdf,
        pdfaXfaPdf,
      ]) {
        expect(await pdfAErrors(source), base + 1);
      }
    }, timeout: t(1));

    test(
      'convertToPdfA fixes the annotations, actions and forms it can, and refuses the others',
      () async {
        for (final source in [
          pdfaNoFlagsAnnotationPdf,
          pdfaExtraAppearancePdf,
          pdfaWidgetActionPdf,
          pdfaLaunchOpenActionPdf,
          pdfaNamedOpenActionPdf,
          pdfaCatalogActionsPdf,
          pdfaOutlineLaunchPdf,
          pdfaNeedAppearancesPdf,
        ]) {
          expect(await compliantA2(await convertedToA2(source)), isTrue);
        }
        for (final source in [
          pdfaHiddenAnnotationPdf,
          pdfaScreenAnnotationPdf,
          pdfaXfaPdf,
        ]) {
          expect(await compliantA2(await refusedAtA2(source)), isFalse);
        }
      },
      timeout: t(1),
    );

    test('validatePdfA counts the graphics rules a page breaks', () async {
      final base = await pdfAErrors(pdfaIdentifiedPdf);
      expect(await pdfAErrors(pdfaPlainGraphicsStatePdf), base);
      expect(await pdfAErrors(pdfaFormWithResourcesPdf), base);
      for (final source in [
        pdfaTransferFunctionPdf,
        pdfaCustomIntentPdf,
        pdfaUndefinedOperatorPdf,
        pdfaDeviceColourPdf,
        pdfaDeviceCmykPdf,
        pdfaInheritedResourcesPdf,
        pdfaInheritedXObjectPdf,
        pdfaFormWithoutResourcesPdf,
      ]) {
        expect(await pdfAErrors(source), base + 1);
      }
    }, timeout: t(1));

    test(
      'convertToPdfA fixes the graphics it can, and refuses the others',
      () async {
        for (final source in [
          pdfaTransferFunctionPdf,
          pdfaCustomIntentPdf,
          pdfaDeviceColourPdf,
          pdfaInheritedResourcesPdf,
          pdfaInheritedXObjectPdf,
        ]) {
          expect(await compliantA2(await convertedToA2(source)), isTrue);
        }
        for (final source in [
          pdfaUndefinedOperatorPdf,
          pdfaDeviceCmykPdf,
          pdfaFormWithoutResourcesPdf,
        ]) {
          final bytes = await refusedAtA2(source);
          expect(await compliantA2(bytes), isFalse);
          expect(latin1.decode(bytes), isNot(contains('OutputIntents')));
        }
        // A save writes the name's bytes as they were, raw or escaped, so
        // the refused file still holds the name that is no UTF-8 and stays
        // unmarked.
        for (final source in [pdfaColorantNamePdf, pdfaColorantRawNamePdf]) {
          expect(
            latin1.decode(await refusedAtA2(source)),
            isNot(contains('OutputIntents')),
          );
        }
      },
      timeout: t(1),
    );

    test('convertToPdfA fixes an annotation written inside the page', () async {
      for (final source in [
        pdfaDirectNoFlagsAnnotationPdf,
        pdfaDirectLaunchAnnotationPdf,
        pdfaDirectNoAppearancePdf,
        pdfaDirectWidgetPdf,
      ]) {
        expect(await pdfAErrors(source), greaterThan(0));
        final bytes = await convertedToA2(source);
        expect(await compliantA2(bytes), isTrue);
      }
    }, timeout: t(1));

    test('validatePdfA counts the glyphs and widths a font breaks', () async {
      final base = await pdfAErrors(pdfaTrueTypeFontPdf);
      expect(await pdfAErrors(pdfaWrongWidthPdf), base + 1);
      expect(await pdfAErrors(pdfaMissingGlyphPdf), greaterThan(base));
      final type3 = await pdfAErrors(pdfaType3WidthPdf);
      expect(await pdfAErrors(pdfaType3WrongWidthPdf), type3 + 1);
    }, timeout: t(1));

    test('validatePdfA counts the encodings a TrueType font breaks', () async {
      final base = await pdfAErrors(pdfaTrueTypeFontPdf);
      expect(await pdfAErrors(pdfaTrueTypeNoEncodingPdf), base + 1);
      expect(await pdfAErrors(pdfaSymbolicEncodingPdf), base + 1);
    }, timeout: t(1));

    test('validatePdfA counts the rules of CID fonts and CMaps', () async {
      final base = await pdfAErrors(pdfaCidFontPdf);
      expect(await pdfAErrors(pdfaEmbeddedCMapPdf), base);
      for (final source in [
        pdfaNoCidMapPdf,
        pdfaBadCidMapPdf,
        pdfaShortCidSetPdf,
        pdfaUnknownCMapPdf,
        pdfaCMapModePdf,
        pdfaCMapOrderingPdf,
      ]) {
        expect(await pdfAErrors(source), base + 1);
      }
    }, timeout: t(1));

    test(
      'convertToPdfA fixes the font keys it can, and refuses the others',
      () async {
        for (final source in [pdfaNoCidMapPdf, pdfaShortCidSetPdf]) {
          expect(await compliantA2(await convertedToA2(source)), isTrue);
        }
        for (final source in [
          pdfaBadCidMapPdf,
          pdfaUnknownCMapPdf,
          pdfaCMapModePdf,
          pdfaCMapOrderingPdf,
          pdfaWrongWidthPdf,
          pdfaMissingGlyphPdf,
          pdfaTrueTypeNoEncodingPdf,
          pdfaSymbolicEncodingPdf,
          pdfaType3WrongWidthPdf,
        ]) {
          final bytes = await refusedAtA2(source);
          expect(await compliantA2(bytes), isFalse);
          expect(latin1.decode(bytes), isNot(contains('OutputIntents')));
        }
      },
      timeout: t(1),
    );

    test('validatePdfA counts the rules of embedded files at a3', () async {
      final base = await pdfAErrors(pdfaEmbeddedFilePdf, PdfALevel.a3);
      for (final source in [
        pdfaUnassociatedFilePdf,
        pdfaNoUfFilePdf,
        pdfaNoRelationshipFilePdf,
        pdfaNoMimeFilePdf,
      ]) {
        expect(await pdfAErrors(source, PdfALevel.a3), base + 1);
      }
    }, timeout: t(1));

    test('convertToPdfA completes an embedded file at a3', () async {
      for (final source in [
        pdfaEmbeddedFilePdf,
        pdfaUnassociatedFilePdf,
        pdfaNoUfFilePdf,
        pdfaNoRelationshipFilePdf,
        pdfaNoMimeFilePdf,
      ]) {
        final bytes = await convertedToA2(source, PdfALevel.a3);
        expect(await compliantA2(bytes, PdfALevel.a3), isTrue);
      }
    }, timeout: t(1));

    final rewriteFixed = [
      pdfaHeaderVersionPdf,
      pdfaHeaderCommentPdf,
      pdfaObjectSpacingPdf,
      pdfaObjectNoEolPdf,
      pdfaEndobjNoEolPdf,
      pdfaEndobjSpacePdf,
      pdfaStreamCrPdf,
      pdfaEndstreamNoEolPdf,
      pdfaStreamLengthPdf,
      pdfaXrefSpacePdf,
      pdfaXrefBlankPdf,
      pdfaHexOddObjectPdf,
    ];
    final valueFaults = [
      pdfaHeaderPdf2Pdf,
      pdfaHexOddContentPdf,
      pdfaHexBadContentPdf,
      pdfaBigIntegerPdf,
      pdfaBigIntegerContentPdf,
      pdfaLongStringPdf,
      pdfaLongNamePdf,
      pdfaTinyBoxPdf,
      pdfaStreamFilePdf,
    ];
    final pageFaults = [
      pdfaLzwInlineImagePdf,
      pdfaColorantNamePdf,
      pdfaColorantRawNamePdf,
    ];

    test('validatePdfA counts the rules of the file as bytes', () async {
      final base = await pdfAErrors(pdfaRawPdf);
      final sources = [...rewriteFixed, ...valueFaults];
      for (var i = 0; i < sources.length; i++) {
        expect(await pdfAErrors(sources[i]), base + 1, reason: 'source $i');
      }
      final plain = await pdfAErrors(pdfaIdentifiedPdf);
      for (final source in [...pageFaults, pdfaPermissionsPdf]) {
        expect(await pdfAErrors(source), plain + 1);
      }
      // A colorant name is judged by its bytes, raw or escaped alike.
      expect(await pdfAErrors(pdfaColorantUtf8NamePdf), plain);
    }, timeout: t(1));

    test(
      'convertToPdfA leaves the bytes of a file to a full rewrite, and refuses the values it cannot change',
      () async {
        for (final source in [...rewriteFixed, pdfaPermissionsPdf]) {
          expect(await compliantA2(await convertedToA2(source)), isTrue);
        }
        final unfixable = [...valueFaults, pdfaLzwInlineImagePdf];
        for (var i = 0; i < unfixable.length; i++) {
          final bytes = await refusedAtA2(unfixable[i]);
          expect(await compliantA2(bytes), isFalse, reason: 'source $i');
          expect(latin1.decode(bytes), isNot(contains('OutputIntents')));
        }
      },
      timeout: t(1),
    );

    test(
      'convertToPdfA makes an incremental save refuse a file whose bytes break a rule',
      () async {
        for (final (source, refused) in [
          (pdfaStreamLengthPdf, true),
          (pdfaRawPdf, false),
        ]) {
          final pdf = createPdf();
          final editor = await pdf.edit(PdfInput(src(source)));
          addTearDown(editor.dispose);
          await editor.convertToPdfA();
          final save = editor.save(
            TestSink(),
            save: const PdfSave.incremental(),
          );
          if (refused) {
            await expectLater(save, throwsA(isA<PdfIncrementalRefused>()));
          } else {
            await save;
          }
          await editor.dispose();
        }
      },
      timeout: t(1),
    );

    test(
      'convertToPdfA describes the PDF/UA identification it keeps',
      () async {
        final pdf = createPdf();
        final editor = await pdf.edit(PdfInput(src(uaConformingPdf)));
        addTearDown(editor.dispose);
        await editor.convertToPdfA();
        final sink = TestSink();
        await editor.save(sink);
        await editor.dispose();
        final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
        addTearDown(doc.dispose);
        expect((await doc.validatePdfA()).isCompliant, isTrue);
        await doc.dispose();
      },
      timeout: t(1),
    );

    test('validate on a damaged file never reports it compliant', () async {
      final doc = await createPdf().open(PdfInput(src(brokenObjectPdf)));
      addTearDown(doc.dispose);
      final a = await doc.validatePdfA();
      expect(a.isCompliant, isFalse);
      expect(
        a.errorCount,
        greaterThan(0),
        reason: 'a real error count, not -1',
      );
      expect((await doc.validatePdfUa()).isCompliant, isFalse);
      await doc.dispose();
    }, timeout: t(1));

    // ── Classify ──────────────────────────────────────────────────

    test('classifyPages names what every page holds', () async {
      final doc = await createPdf().open(PdfInput(src(minimalPdf)));
      addTearDown(doc.dispose);
      final result = await doc.classifyPages();
      expect(result, hasLength(1));
      expect(result.first.page, 0);
      expect(result.first.kind, PdfPageKind.empty);
      await doc.dispose();
    }, timeout: t(1));

    test('classifyDocument names what the document holds', () async {
      final doc = await createPdf().open(PdfInput(src(minimalPdf)));
      addTearDown(doc.dispose);
      final result = await doc.classifyDocument();
      expect(result, isA<PdfDocumentKind>());
      await doc.dispose();
    }, timeout: t(1));

    test('a page tree 300 levels deep opens, extracts and merges', () async {
      final pdf = createPdf();
      final deep = _chainOfPages(300);
      final doc = await pdf.open(PdfInput(src(deep)));
      addTearDown(doc.dispose);
      expect(doc.pageCount, 300);
      final last = await extractTextToString(doc, pages: PdfPages.single(299));
      expect(last.trim(), 'leaf 299');
      await doc.dispose();

      final sink = TestSink();
      await pdf.merge([PdfInput(src(deep)), PdfInput(src(minimalPdf))], sink);
      final merged = await pdf.open(PdfInput(src(sink.takeBytes())));
      addTearDown(merged.dispose);
      expect(merged.pageCount, 301);
      final kept = await extractTextToString(
        merged,
        pages: PdfPages.single(299),
      );
      expect(kept.trim(), 'leaf 299');
      await merged.dispose();
    }, timeout: t(3));

    // ── Limits of the engine ──────────────────────────────────────

    for (final (name, limit, bytes, run)
        in <
          (
            String,
            String,
            Uint8List Function(),
            Future<void> Function(Pdf, DataSource),
          )
        >[
          (
            'a row past the expansion limit',
            '1024 MiB',
            () => _onePage(
              contentDict:
                  '/Filter /FlateDecode '
                  '/DecodeParms << /Predictor 12 /Columns 2000000000 >>',
              content: 'xx',
            ),
            _renderFirst,
          ),
          (
            'a JBIG2 page past its limit',
            'JBIG2',
            () => _imagePdf(
              '/Width 100000 /Height 100000 /ColorSpace /DeviceGray /BitsPerComponent 1 /Filter /JBIG2Decode',
              'x',
            ),
            _extractImages,
          ),
          (
            'objects nested 300 deep',
            '256',
            () => _onePage(catalog: '/Junk ${'[' * 300}${']' * 300}'),
            _openOnly,
          ),
          (
            'q nested past the limit',
            'q nests deeper',
            () => _onePage(content: 'q ' * 70000),
            _renderFirst,
          ),
          (
            'forms drawn past the draw limit',
            'draws more than',
            () => _formsDrawn(100001),
            _renderFirst,
          ),
        ]) {
      test('$name is PdfUnsupported naming the limit', () async {
        final pdf = createPdf();
        await expectLater(
          run(pdf, src(bytes())),
          throwsA(
            isA<PdfUnsupported>().having(
              (e) => e.message,
              'message',
              contains(limit),
            ),
          ),
        );
      }, timeout: t(10));
    }

    test('a page tagged 300 elements deep extracts and validates', () async {
      final doc = await createPdf().open(PdfInput(src(_taggedDeep(300))));
      addTearDown(doc.dispose);
      final text = await extractTextToString(doc, pages: PdfPages.single(0));
      expect(text.trim(), 'the paragraph');
      final report = await doc.validatePdfA();
      expect(report.errorCount, greaterThan(0));
      await doc.dispose();
    }, timeout: t(3));

    // ── A freed object read beside an object stream ───────────────

    // The engine looks up a freed object while it holds nothing it could wait
    // on: each of these calls once never returned. The test's bound is what
    // fails one that waits again.
    for (final (place, trailer, page, resources) in const [
      ('the info entry', '/Info 9 0 R', '/Contents 4 0 R', '<< >>'),
      ('the content', '', '/Contents [4 0 R 9 0 R]', '<< >>'),
      ('a form', '', '/Contents 4 0 R', '<< /XObject << /X 9 0 R >> >>'),
      ('a font', '', '/Contents 4 0 R', '<< /Font << /F1 9 0 R >> >>'),
      ('the annotations', '', '/Contents 4 0 R /Annots [9 0 R]', '<< >>'),
      ('the catalog', '', '/Contents 4 0 R', '<< >>'),
    ]) {
      for (final MapEntry(key: call, value: run) in _calls.entries) {
        test('$call answers when $place names a freed object', () async {
          final bytes = _freedObject(
            catalog: place == 'the catalog' ? '/Gone 9 0 R' : '',
            trailer: trailer,
            page: page,
            resources: resources,
          );
          await run(createPdf(), () => src(bytes));
        }, timeout: t(5));
      }
    }

    // ── A reference to an object the file holds none of ───────────

    // Null by ISO 32000-1 7.3.10, whether the table leaves the number out or
    // lists it at offset 0.
    for (final (place, catalog, page, resources) in const [
      ('the annotations', '', '/Contents 4 0 R /Annots [9 0 R]', '<< >>'),
      ('the content', '', '/Contents [4 0 R 9 0 R]', '<< >>'),
      ('the only content', '', '/Contents 9 0 R', '<< >>'),
      ('the resources', '', '/Contents 4 0 R', '9 0 R'),
      ('a form', '', '/Contents 4 0 R', '<< /XObject << /X 9 0 R >> >>'),
      ('a font', '', '/Contents 4 0 R', '<< /Font << /F1 9 0 R >> >>'),
      ('an outline item', '/Outlines 6 0 R', '/Contents 4 0 R', '<< >>'),
      (
        'a form field',
        '/AcroForm << /Fields [7 0 R] >>',
        '/Contents 4 0 R /Annots [7 0 R]',
        '<< >>',
      ),
    ]) {
      for (final listed in [false, true]) {
        for (final MapEntry(key: call, value: run) in _readingCalls.entries) {
          test('$call answers when $place names a missing object'
              '${listed ? ' listed at offset 0' : ''}', () async {
            final bytes = _missingObject(
              catalog: catalog,
              page: page,
              resources: resources,
              listed: listed,
            );
            await run(createPdf(), () => src(bytes));
          }, timeout: t(5));
        }
      }
    }

    test(
      'content an update deleted is not read, drawn or written back',
      () async {
        final pdf = createPdf();
        final kept = _deletedByUpdate();
        Matcher gone() => isNot(
          anyOf(
            contains('DELETEDSECRET'),
            contains('DELETEDNOTE'),
            contains('DELETEDVALUE'),
          ),
        );

        final doc = await pdf.open(PdfInput(src(kept)));
        addTearDown(doc.dispose);
        expect(await doc.text(), allOf(gone(), contains('KEPTTEXT')));
        expect((await doc.annotations(0)).map((a) => a.contents), isEmpty);
        expect(
          (await doc.formFields()).map((f) => '${f.value}').join(),
          gone(),
        );
        final drawn = await doc.bitmap(0, size: const PdfRenderSize.dpi(72));
        final pixels = img.decodePng(drawn.bytes)!;
        expect(
          pixels.every((p) => p.r == 255 && p.g == 255 && p.b == 255),
          isTrue,
          reason: 'a blank page',
        );
        await doc.dispose();

        Future<void> writesNone(
          String call,
          Future<void> Function(TestSink sink) write,
        ) async {
          final sink = TestSink();
          await write(sink);
          final saved = sink.takeBytes();
          expect(_allText(saved), gone(), reason: call);
          expect(_allText(saved), contains('KEPTTEXT'), reason: call);
        }

        await writesNone(
          'resave',
          (sink) => pdf.resave(PdfInput(src(kept)), sink),
        );
        await writesNone(
          'merge as the first input',
          (sink) =>
              pdf.merge([PdfInput(src(kept)), PdfInput(src(minimalPdf))], sink),
        );
        await writesNone(
          'merge as a later input',
          (sink) =>
              pdf.merge([PdfInput(src(minimalPdf)), PdfInput(src(kept))], sink),
        );
        await writesNone('a save after an edit', (sink) async {
          final editor = await pdf.edit(PdfInput(src(kept)));
          addTearDown(editor.dispose);
          await editor.rotatePages(by: PdfRotation.r90);
          await editor.save(sink);
          await editor.dispose();
        });
        for (final area in const [
          PdfRect(x: 120, y: 80, width: 30, height: 10),
          PdfRect(x: 5, y: 45, width: 190, height: 18),
        ]) {
          await writesNone(
            'redact $area',
            (sink) => pdf.editOnce(PdfInput(src(kept)), sink).redact(0, [area]),
          );
        }

        // An incremental save keeps the old bytes, and its table says free.
        final sink = TestSink();
        final editor = await pdf.edit(PdfInput(src(kept)));
        addTearDown(editor.dispose);
        await editor.rotatePages(by: PdfRotation.r90);
        await editor.save(sink, save: const PdfSave.incremental());
        await editor.dispose();
        final updated = await pdf.open(PdfInput(src(sink.takeBytes())));
        addTearDown(updated.dispose);
        expect(await updated.text(), allOf(gone(), contains('KEPTTEXT')));
        expect(await updated.annotations(0), isEmpty);
        await updated.dispose();
      },
      timeout: t(10),
    );

    for (final (name, eol, pages) in const [
      ('a page the table marks free is no page', ' \n', ['First']),
      // PDFium, qpdf and Poppler reject a table of 21-byte entries.
      (
        'a free mark in a table of long entries is not believed',
        ' \r\n',
        ['First', 'Second'],
      ),
    ]) {
      test(name, () async {
        final pdf = createPdf();
        final bytes = _freedPage(eol);
        Future<void> holds(Uint8List data) async {
          final doc = await pdf.open(PdfInput(src(data)));
          addTearDown(doc.dispose);
          expect((await pdf.info(PdfInput(src(data)))).pageCount, pages.length);
          final text = await doc.text();
          expect(text.split(RegExp(r'\s+')).where((w) => w.isNotEmpty), pages);
          await doc.dispose();
        }

        await holds(bytes);
        final saved = TestSink();
        await pdf.resave(PdfInput(src(bytes)), saved);
        final resaved = saved.takeBytes();
        await holds(resaved);
        if (pages.length == 1) {
          expect(_allText(resaved), isNot(contains('Second')));
        }

        final merged = TestSink();
        await pdf.merge([PdfInput(src(bytes)), PdfInput(src(bytes))], merged);
        final both = PdfInput(src(merged.takeBytes()));
        expect((await pdf.info(both)).pageCount, pages.length * 2);
      }, timeout: t(5));
    }

    test(
      'two object streams that hold one note answer with the last',
      () async {
        final pdf = createPdf();
        final doc = await pdf.open(
          PdfInput(
            src(_rebuilt([_noteStream(5, 'old'), _noteStream(6, 'new')])),
          ),
        );
        addTearDown(doc.dispose);
        expect((await doc.annotations(0)).map((a) => a.contents), ['new']);
        await doc.dispose();
      },
      timeout: t(5),
    );

    test('a note the table names is not replaced by one in a stream', () async {
      final pdf = createPdf();
      // The page names a note the file lacks first, which starts the search.
      final bytes = _rebuilt([
        _noteStream(5, 'stale'),
        '8 0 obj\n<< /Type /Annot /Subtype /Text /Rect [1 1 2 2] /Contents (live) >>\nendobj\n',
      ], annots: '[15 0 R 8 0 R]');
      final doc = await pdf.open(PdfInput(src(bytes)));
      addTearDown(doc.dispose);
      expect(
        (await doc.annotations(0)).map((a) => a.contents),
        contains('live'),
      );
      expect(
        (await doc.annotations(0)).map((a) => a.contents),
        isNot(contains('stale')),
      );
      await doc.dispose();
    }, timeout: t(5));

    test(
      'a page tree that counts too few keeps every page on a save',
      () async {
        final pdf = createPdf();
        const names = ['First', 'Second', 'Third'];
        final bytes = _fileOf([
          '<< /Type /Catalog /Pages 2 0 R >>',
          '<< /Type /Pages /Kids [3 0 R 4 0 R 5 0 R] /Count 1 >>',
          for (var i = 0; i < 3; i++) _textPage(contents: 6 + i, font: 9),
          for (final name in names)
            _stream('', 'BT /F1 12 Tf 10 10 Td ($name) Tj ET'),
          '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
        ]);
        final sink = TestSink();
        await pdf.resave(PdfInput(src(bytes)), sink);
        final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
        addTearDown(doc.dispose);
        expect((await doc.text()).split(RegExp(r'\s+')), containsAll(names));
        await doc.dispose();
      },
      timeout: t(5),
    );

    test('a ToUnicode map holding a byte that is no hex digit is read', () async {
      const map =
          'begincmap\n1 begincodespacerange <00> <FF> endcodespacerange\n'
          '1 beginbfchar <01> <004100\u00e942> endbfchar\nendcmap\n';
      final bytes = _onePage(
        content: 'BT /F1 12 Tf 10 10 Td <01> Tj ET',
        resources: '<< /Font << /F1 5 0 R >> >>',
        more: [
          '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /ToUnicode 6 0 R >>',
          _stream('', map),
        ],
      );
      final doc = await createPdf().open(PdfInput(src(bytes)));
      addTearDown(doc.dispose);
      await extractTextToString(doc, pages: PdfPages.single(0));
      await doc.dispose();
    }, timeout: t(3));

    test(
      'an XFA form and an XMP packet after a stray closing tag are read',
      () async {
        final pdf = createPdf();
        final sink = TestSink();
        await pdf.convertXfaToAcroForm(
          PdfInput(src(_xfaAndXmp(before: '</xfa:config>'))),
          sink,
        );
        final converted = await pdf.open(PdfInput(src(sink.takeBytes())));
        addTearDown(converted.dispose);
        expect(await converted.formFields(), isNotEmpty);
        await converted.dispose();

        Future<int> errors(String before) async {
          final doc = await pdf.open(PdfInput(src(_xfaAndXmp(before: before))));
          addTearDown(doc.dispose);
          final report = await doc.validatePdfA();
          await doc.dispose();
          return report.errorCount;
        }

        expect(await errors('</x:xmpmeta>\n'), await errors(''));
      },
      timeout: t(5),
    );

    // ── Signatures ────────────────────────────────────────────────

    test('signatures empty for unsigned PDF', () async {
      final doc = await createPdf().open(PdfInput(src(minimalPdf)));
      addTearDown(doc.dispose);
      expect(await doc.signatures(), isEmpty);
      await doc.dispose();
    }, timeout: t(1));

    test('verifySignatures is null for unsigned PDF', () async {
      final doc = await createPdf().open(PdfInput(src(minimalPdf)));
      addTearDown(doc.dispose);
      expect(await doc.verifySignatures(), isNull);
      await doc.dispose();
    }, timeout: t(1));

    // ── Bookmarks ─────────────────────────────────────────────────

    test('bookmarkRanges reads a handwritten outline', () async {
      final doc = await createPdf().open(PdfInput(src(bookmarkedPdf)));
      addTearDown(doc.dispose);
      final splits = await doc.bookmarkRanges();
      expect(splits.length, 2);
      expect(splits[0].title, contains('Chapter 1'));
      expect(splits[1].title, contains('Chapter 2'));
      expect(splits[0].start, greaterThanOrEqualTo(0));
      await doc.dispose();
    }, timeout: t(1));

    test('bookmarkRanges reads a foreign outline tree', () async {
      // Same op, different producer — dart-pdf builds its outline
      // through anchors + a real /Outlines tree.
      final doc = await createPdf().open(PdfInput(src(fOutlineChapters)));
      addTearDown(doc.dispose);
      final splits = await doc.bookmarkRanges();
      expect(splits, hasLength(fOutlineChaptersTruth.chapters.length));
      for (var i = 0; i < splits.length; i++) {
        expect(splits[i].title, fOutlineChaptersTruth.chapters[i]);
        expect(splits[i].start, fOutlineChaptersTruth.startPages[i]);
      }
      await doc.dispose();
    }, timeout: t(1));

    test(
      'encrypted fixture (qpdf): right password opens, wrong refuses',
      () async {
        // Third-party AES-256 encryption — neither producer in the
        // generated catalog can make this; see the fixture's provenance.
        final pdf = createPdf();
        final doc = await pdf.open(
          PdfInput(src(tpEncrypted), password: tpEncryptedTruth.userPassword),
        );
        addTearDown(doc.dispose);
        expect(doc.encryption, isNotNull);
        expect(doc.pageCount, tpEncryptedTruth.pages);
        final text = await extractTextToString(
          doc,
          pages: const PdfPages.all(),
        );
        expect(text, contains(tpEncryptedTruth.marker));
        await doc.dispose();

        await expectLater(
          pdf.open(PdfInput(src(tpEncrypted), password: 'wrong')),
          throwsA(isA<PdfWrongPassword>()),
        );
        await expectLater(
          pdf.open(PdfInput(src(tpEncrypted))),
          throwsA(isA<PdfPasswordRequired>()),
        );
      },
      timeout: t(1),
    );

    for (final legacy in tpEncryptedLegacy) {
      test('legacy-encrypted fixture (qpdf): ${legacy.name} opens without a '
          'password', () async {
        final doc = await createPdf().open(PdfInput(src(legacy.bytes)));
        addTearDown(doc.dispose);
        expect(doc.encryption, isNotNull);
        expect(doc.pageCount, tpEncryptedLegacyTruth.pages);
        final text = await extractTextToString(
          doc,
          pages: const PdfPages.all(),
        );
        expect(text, contains(tpEncryptedLegacyTruth.marker));
        await doc.dispose();
      }, timeout: t(1));
    }

    test('unicode text survives extraction intact', () async {
      final doc = await createPdf().open(PdfInput(src(fUnicode)));
      addTearDown(doc.dispose);
      final text = await extractTextToString(doc, pages: const PdfPages.all());
      expect(
        text,
        contains(fUnicodeTruth.marker),
        reason:
            'diacritics and symbols must round-trip — a reader '
            'that mangles encoding passes every ASCII test',
      );
      await doc.dispose();
    }, timeout: t(1));

    // ── XFA ──

    test('xfa reports the packet\'s field count and types', () async {
      final doc = await createPdf().open(PdfInput(src(xfaFormPdf)));
      addTearDown(doc.dispose);
      final xfa = await doc.xfa();
      await doc.dispose();
      expect(xfa, isNotNull);
      expect(xfa!.fieldCount, 2);
      expect(xfa.pageCount, 1);
      expect(xfa.fieldTypes, ['Checkbox', 'Text']);
    }, timeout: t(1));

    test('xfa is null on a document with no XFA', () async {
      final doc = await createPdf().open(PdfInput(src(minimalPdf)));
      addTearDown(doc.dispose);
      expect(await doc.xfa(), isNull);
      await doc.dispose();
    }, timeout: t(1));

    // ── Attachments ──

    test('attachments lists the embedded file with its metadata', () async {
      final doc = await createPdf().open(PdfInput(src(attachmentPdf)));
      addTearDown(doc.dispose);
      final files = await doc.attachments();
      await doc.dispose();
      expect(files, hasLength(1));
      expect(files.single.name, 'notes.txt');
      expect(files.single.description, 'Meeting notes');
      expect(files.single.mimeType, 'text/plain');
      expect(files.single.sizeBytes, 11);
    }, timeout: t(1));

    test('attachments is empty on a document with no embedded files', () async {
      final doc = await createPdf().open(PdfInput(src(minimalPdf)));
      addTearDown(doc.dispose);
      expect(await doc.attachments(), isEmpty);
      await doc.dispose();
    }, timeout: t(1));

    // ── Annotations ──

    test('annotations lists nothing on a page with no /Annots', () async {
      final doc = await createPdf().open(PdfInput(src(minimalPdf)));
      addTearDown(doc.dispose);
      expect(await doc.annotations(0), isEmpty);
      await doc.dispose();
    }, timeout: t(1));

    test('annotations past the end throws PdfPageOutOfRange', () async {
      final doc = await createPdf().open(PdfInput(src(minimalPdf)));
      addTearDown(doc.dispose);
      await expectLater(
        doc.annotations(1),
        throwsA(
          isA<PdfPageOutOfRange>()
              .having((e) => e.page, 'page', 1)
              .having((e) => e.pageCount, 'pageCount', 1),
        ),
      );
      await doc.dispose();
    }, timeout: t(1));

    // Page 1 of a one-page document: every PdfDocument method that takes a
    // page answers PdfPageOutOfRange, never the engine's own error.
    final docPageOps = <String, Future<Object?> Function(PdfDocument doc)>{
      'extractText': (d) =>
          extractTextToString(d, pages: const PdfPages.single(1)),
      'extractText list': (d) =>
          extractTextToString(d, pages: PdfPages.list([0, 1])),
      'search': (d) => d.search('x', pages: const PdfPages.single(1)),
      'classifyPages': (d) => d.classifyPages(pages: const PdfPages.single(1)),
      'pageInfo': (d) => d.pageInfo(pages: const PdfPages.single(1)),
      'annotations': (d) => d.annotations(1),
      'render': (d) => renderToMemory(d, pages: const PdfPages.single(1)),
      'render list': (d) => renderToMemory(d, pages: PdfPages.list([1])),
      'extractImages': (d) =>
          extractToMemory(d, pages: const PdfPages.single(1)),
    };
    for (final entry in docPageOps.entries) {
      test('${entry.key} past the end throws PdfPageOutOfRange', () async {
        final doc = await createPdf().open(PdfInput(src(minimalPdf)));
        addTearDown(doc.dispose);
        await expectLater(
          entry.value(doc),
          throwsA(
            isA<PdfPageOutOfRange>()
                .having((e) => e.page, 'page', 1)
                .having((e) => e.pageCount, 'pageCount', 1),
          ),
          reason: entry.key,
        );
        await doc.dispose();
      }, timeout: t(1));
    }

    // Page 1 of a one-page document, for every PdfEditor method that
    // takes a page index.
    const box = PdfRect(x: 0, y: 0, width: 10, height: 10);
    final editorPageOps = <String, Future<Object?> Function(PdfEditor e)>{
      'rotatePages': (e) =>
          e.rotatePages(by: PdfRotation.r90, pages: PdfPages.single(1)),
      'pageInfo': (e) => e.pageInfo(pages: PdfPages.single(1)),
      'setMediaBox': (e) => e.setMediaBox(box, pages: PdfPages.single(1)),
      'setCropBox': (e) => e.setCropBox(box, pages: PdfPages.single(1)),
      'setRotation': (e) =>
          e.setRotation(PdfRotation.r90, pages: PdfPages.single(1)),
      'removePages': (e) => e.removePages(PdfPages.single(1)),
      'movePage from': (e) => e.movePage(from: 1, to: 0),
      'movePage to': (e) => e.movePage(from: 0, to: 1),
      'keepPages': (e) => e.keepPages(PdfPages.single(1)),
      'redact': (e) =>
          e.redact(1, [box], overlay: const PdfRedactionOverlay.none()),
      'flattenForms': (e) => e.flattenForms(pages: PdfPages.single(1)),
      'flattenAnnotations': (e) =>
          e.flattenAnnotations(pages: PdfPages.single(1)),
      'pageImages': (e) => e.pageImages(1),
      'setImageBounds': (e) => e.setImageBounds(
        1,
        const PdfImagePlacement(
          name: 'Im0',
          bounds: box,
          transform: PdfMatrix(a: 10, b: 0, c: 0, d: 10, e: 0, f: 0),
        ),
        box,
      ),
      'markRedaction': (e) => e.markRedaction(1, [box]),
      'redactionCount': (e) => e.redactionCount(1),
      'addWatermark': (e) => e.addWatermark('W', pages: PdfPages.single(1)),
      'addStamp': (e) =>
          e.addStamp(PdfStamp.draft, bounds: box, pages: PdfPages.single(1)),
      'addImageStamp': (e) => e.addImageStamp(
        src(minimalPng),
        bounds: box,
        pages: PdfPages.single(1),
      ),
    };
    for (final entry in editorPageOps.entries) {
      test(
        'editor ${entry.key} past the end throws PdfPageOutOfRange',
        () async {
          final editor = await createPdf().edit(PdfInput(src(minimalPdf)));
          addTearDown(editor.dispose);
          await expectLater(
            entry.value(editor),
            throwsA(
              isA<PdfPageOutOfRange>()
                  .having((e) => e.page, 'page', 1)
                  .having((e) => e.pageCount, 'pageCount', 1),
            ),
            reason: entry.key,
          );
          await editor.dispose();
        },
        timeout: t(1),
      );
    }

    test('annotations lists every form widget with its field name', () async {
      final doc = await createPdf().open(PdfInput(src(fFormFields)));
      addTearDown(doc.dispose);
      final rows = await doc.annotations(0);
      await doc.dispose();
      expect(rows, isNotEmpty);
      for (final row in rows) {
        expect(row.subtype, PdfAnnotationSubtype.widget);
        expect(
          row.author,
          isNull,
          reason: "a widget's /T is its field name, not an author",
        );
      }
      expect(
        rows.map((r) => r.fieldName).whereType<String>().toSet(),
        fFormFieldsTruth.fieldNames.toSet(),
      );
    }, timeout: t(1));

    test(
      'formFields resolve /FT, /Ff and /V inherited from ancestors',
      () async {
        final doc = await createPdf().open(
          PdfInput(src(inheritedFieldAttrsForm)),
        );
        addTearDown(doc.dispose);
        final fields = {for (final f in await doc.formFields()) f.name: f};
        await doc.dispose();
        // Neither the nameless grandparent (it carries /FT) nor the two
        // widgets without /T is a field of its own.
        expect(fields.keys.toSet(), {'choice', 'group', 'group.kid'});
        final radio = fields['choice']!;
        expect(radio.kind, PdfFormFieldKind.radioGroup);
        expect(radio.value, isA<PdfChoiceValue>());
        expect((radio.value as PdfChoiceValue).choice, 'B');
        final kid = fields['group.kid']!;
        expect(kid.kind, PdfFormFieldKind.textField);
        expect(kid.value, isA<PdfTextValue>());
        expect((kid.value as PdfTextValue).text, 'shared');
      },
      timeout: t(1),
    );

    test('formFields ends a /Kids cycle and lists each field once', () async {
      final doc = await createPdf().open(PdfInput(src(kidsCycleForm)));
      addTearDown(doc.dispose);
      final names = [for (final f in await doc.formFields()) f.name];
      await doc.dispose();
      expect(names, unorderedEquals(['a', 'a.b']));
    }, timeout: t(1));

    test('extractAttachment round-trips the embedded bytes', () async {
      final doc = await createPdf().open(PdfInput(src(attachmentPdf)));
      addTearDown(doc.dispose);
      final sink = TestSink();
      await doc.extractAttachment('notes.txt', sink);
      await doc.dispose();
      expect(sink.takeBytes(), utf8.encode('hello notes'));
    }, timeout: t(1));

    test('extractAttachment on an unknown name errors', () async {
      final doc = await createPdf().open(PdfInput(src(attachmentPdf)));
      addTearDown(doc.dispose);
      await expectLater(
        doc.extractAttachment('absent.txt', TestSink()),
        throwsA(
          isA<PdfNotFound>()
              .having((e) => e.kind, 'kind', 'attachment')
              .having((e) => e.name, 'name', 'absent.txt'),
        ),
      );
      await doc.dispose();
    }, timeout: t(1));

    test('pre-rotated pages report their foreign-set rotation', () async {
      final doc = await createPdf().open(PdfInput(src(fRotated)));
      addTearDown(doc.dispose);
      expect(doc.pageCount, fRotatedTruth.pages);
      final pages = await doc.pageInfo();
      for (var i = 0; i < fRotatedTruth.pages; i++) {
        expect(
          pages[i].rotation.wire,
          'r${fRotatedTruth.rotations[i]}',
          reason: 'page $i carries /Rotate from the producer',
        );
      }
      await doc.dispose();
    }, timeout: t(1));
  });

  // Documents opened one after another, each awaited, sit on one executor and
  // share its font caches, on native and on web.
  group('a font never takes from another one', () {
    Future<PdfDocumentHandle> opened(Pdf pdf, Uint8List file) async {
      final doc = await pdf.open(PdfInput(src(file)));
      addTearDown(doc.dispose);
      return doc;
    }

    Future<(String, String, int)> read(PdfDocumentHandle doc) async => (
      await doc.text(),
      await doc.text(format: PdfExtractionFormat.markdown),
      (await doc.search('7')).hits.length,
    );

    Future<void> drawnThenRead(int width, {int padding = 0}) async {
      final pdf = createPdf();
      final plain = await opened(
        pdf,
        borrowedMapPdf('7', width: width, padding: padding),
      );
      final alone = await read(plain);
      expect(alone.$1, contains('7'));
      expect(alone.$2, contains('7'));
      expect(alone.$3, 1);
      final drawn = await opened(
        pdf,
        borrowedMapPdf('7', width: width + 1, padding: padding),
      );
      await drawn.render((_) => TestSink());
      expect(await read(drawn), alone);
    }

    test('a page reads the same after it was drawn', () async {
      await drawnThenRead(610);
    }, timeout: t(2));

    test('a page with a large font read alone reads whole', () async {
      final doc = await opened(
        createPdf(),
        borrowedMapPdf('7', width: 620, padding: 600000),
      );
      expect(await doc.text(), contains('7'));
    }, timeout: t(2));

    for (final (order, shifts, width) in [
      ('g first', [23, 24], 630),
      ('h first', [24, 23], 640),
    ]) {
      test(
        'two documents open in one Pdf keep their letters, $order',
        () async {
          final pdf = createPdf();
          final docs = [
            for (final shift in shifts)
              await opened(pdf, listedProgramPdf(shift, width: width)),
          ];
          for (var i = 0; i < 2; i++) {
            expect(
              (await docs[i].text()).trim(),
              shifts[i] == 23 ? 'gg' : 'hh',
            );
          }
        },
        timeout: t(2),
      );
    }

    for (final (order, advances) in [
      ('narrow first', [200, 900]),
      ('wide first', [910, 210]),
    ]) {
      test('two documents open in one Pdf keep their widths, $order', () async {
        final pdf = createPdf();
        final docs = [
          for (final advance in advances)
            await opened(pdf, referencedWidthsPdf(advance)),
        ];
        for (var i = 0; i < 2; i++) {
          final hits = (await docs[i].search('A')).hits;
          expect(hits, hasLength(2));
          expect(
            hits[1].bounds.left - hits[0].bounds.left,
            closeTo(24 * advances[i] / 1000, 0.01),
          );
        }
      }, timeout: t(2));
    }
  });

  group('verifySignatures', () {
    Future<Uint8List> signWith(
      Pdf pdf,
      PdfSigningCredentials credentials,
    ) async {
      final sink = TestSink();
      await pdf.sign(PdfInput(src(minimalPdf)), sink, credentials: credentials);
      return sink.takeBytes();
    }

    test('signed pkcs12 verifies and covers the whole document', () async {
      final pdf = createPdf();
      final signed = await signWith(
        pdf,
        PdfSigningCredentials.pkcs12(src(testPkcs12), 'changeit'),
      );
      final doc = await pdf.open(PdfInput(src(signed)));
      addTearDown(doc.dispose);
      expect(await doc.verifySignatures(), PdfDocumentSignatureStatus.valid);
      final sigs = await doc.signatures();
      expect(sigs, hasLength(1));
      expect(sigs.single.status, PdfSignatureStatus.valid);
      expect(sigs.single.digest, PdfSignatureDigest.sha256);
      expect(sigs.single.signerName, isNotEmpty);
      expect(sigs.single.coversWholeDocument, isTrue);
      await doc.dispose();
    }, timeout: t(1));

    test('changing one header digit breaks the signature', () async {
      final pdf = createPdf();
      final signed = await signWith(
        pdf,
        PdfSigningCredentials.pkcs12(src(testPkcs12), 'changeit'),
      );
      // The header literal comes from the fixture itself: its version
      // has changed across producers and only the tamper target matters.
      final header = minimalPdf.sublist(0, 8);
      var at = -1;
      for (var i = 0; i + header.length <= signed.length; i++) {
        if (signed[i] == header[0] && _matches(signed, i, header)) {
          at = i;
          break;
        }
      }
      expect(at, 0, reason: 'the header sits at byte 0');
      final tampered = Uint8List.fromList(signed);
      tampered[at + 7] = 0x35; // '4' -> '5'
      final doc = await pdf.open(PdfInput(src(tampered)));
      addTearDown(doc.dispose);
      expect(await doc.verifySignatures(), PdfDocumentSignatureStatus.invalid);
      final signature = (await doc.signatures()).single;
      expect(signature.status, PdfSignatureStatus.invalid);
      expect(signature.signerName, isNull);
      await doc.dispose();
    }, timeout: t(1));

    test('an unsigned document has no verdict', () async {
      final pdf = createPdf();
      final doc = await pdf.open(PdfInput(src(minimalPdf)));
      addTearDown(doc.dispose);
      expect(await doc.verifySignatures(), isNull);
      expect(await doc.signatures(), isEmpty);
      await doc.dispose();
    }, timeout: t(1));

    test('an incremental save after signing is reported as a change', () async {
      final pdf = createPdf();
      final signed = await signWith(
        pdf,
        PdfSigningCredentials.pkcs12(src(testPkcs12), 'changeit'),
      );
      final editor = await pdf.edit(PdfInput(src(signed)));
      addTearDown(editor.dispose);
      await editor.setMetadata((await editor.metadata()).copyWith(title: 'x'));
      final sink = TestSink();
      await editor.save(sink, save: const PdfSave.incremental());
      await editor.dispose();

      final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
      addTearDown(doc.dispose);
      expect(
        await doc.verifySignatures(),
        PdfDocumentSignatureStatus.changedAfterSigning,
      );
      final signature = (await doc.signatures()).single;
      expect(signature.status, PdfSignatureStatus.valid);
      expect(signature.coversWholeDocument, isFalse);
      await doc.dispose();
    }, timeout: t(1));

    test('a full rewrite after signing breaks the signature', () async {
      final pdf = createPdf();
      final signed = await signWith(
        pdf,
        PdfSigningCredentials.pkcs12(src(testPkcs12), 'changeit'),
      );
      final editor = await pdf.edit(PdfInput(src(signed)));
      addTearDown(editor.dispose);
      await editor.setMetadata((await editor.metadata()).copyWith(title: 'x'));
      final sink = TestSink();
      await editor.save(sink, save: const PdfSave.full());
      await editor.dispose();

      final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
      addTearDown(doc.dispose);
      expect(await doc.verifySignatures(), PdfDocumentSignatureStatus.invalid);
      await doc.dispose();
    }, timeout: t(1));

    test('signed pem verifies', () async {
      final pdf = createPdf();
      final signed = await signWith(
        pdf,
        const PdfSigningCredentials.pem(testCertPem, testKeyPem),
      );
      final doc = await pdf.open(PdfInput(src(signed)));
      addTearDown(doc.dispose);
      expect(await doc.verifySignatures(), PdfDocumentSignatureStatus.valid);
      await doc.dispose();
    }, timeout: t(1));

    Future<Uint8List> signedOnce(Pdf pdf) =>
        signWith(pdf, const PdfSigningCredentials.pem(testCertPem, testKeyPem));

    /// The first signature's account of what followed it, and the document's.
    Future<(PdfUpdatesAfterSigning, PdfDocumentSignatureStatus?)> after(
      Pdf pdf,
      Uint8List file,
    ) async {
      final doc = await pdf.open(PdfInput(src(file)));
      addTearDown(doc.dispose);
      final first = (await doc.signatures()).first;
      final status = await doc.verifySignatures();
      await doc.dispose();
      return (first.updatesAfterSigning, status);
    }

    Future<Uint8List> signAgain(Pdf pdf, Uint8List file) async {
      final sink = TestSink();
      await pdf.sign(
        PdfInput(src(file)),
        sink,
        credentials: const PdfSigningCredentials.pem(testCertPem, testKeyPem),
      );
      return sink.takeBytes();
    }

    Future<Uint8List> appended(
      Pdf pdf,
      Uint8List file,
      Future<void> Function(PdfEditor editor) edit,
    ) async {
      final editor = await pdf.edit(PdfInput(src(file)));
      addTearDown(editor.dispose);
      await edit(editor);
      final sink = TestSink();
      await editor.save(sink, save: const PdfSave.incremental());
      await editor.dispose();
      return sink.takeBytes();
    }

    test('a fresh signature has nothing after it', () async {
      final pdf = createPdf();
      final signed = await signedOnce(pdf);
      final doc = await pdf.open(PdfInput(src(signed)));
      addTearDown(doc.dispose);
      final signature = (await doc.signatures()).single;
      expect(signature.updatesAfterSigning, PdfUpdatesAfterSigning.none);
      expect(signature.coversWholeDocument, isTrue);
      expect(signature.signedSizeBytes, signed.length);
      expect(signature.permittedUpdates, isNull);
      await doc.dispose();
    }, timeout: t(1));

    test('a validation store appended is validation data', () async {
      final pdf = createPdf();
      final signed = await signedOnce(pdf);
      final catalog = catalogNumber(signed);
      final body = objectBody(signed, catalog);
      final updated = appendUpdate(signed, {
        catalog: '${body.substring(0, body.lastIndexOf('>>'))} /DSS << >> >>',
      });
      expect(await after(pdf, updated), (
        PdfUpdatesAfterSigning.validationData,
        PdfDocumentSignatureStatus.valid,
      ));
    }, timeout: t(1));

    test('a second signature is a signature, drawn or not', () async {
      final pdf = createPdf();
      final twice = await signAgain(pdf, await signedOnce(pdf));
      expect(await after(pdf, twice), (
        PdfUpdatesAfterSigning.signatures,
        PdfDocumentSignatureStatus.valid,
      ));
      // Draws the second widget's box. Its own signature no longer holds,
      // and the first one's account of the update is the same.
      final text = latin1.decode(twice);
      final at = text.lastIndexOf('/Rect [0 0 0 0]');
      final drawn = Uint8List.fromList(twice)
        ..setRange(at, at + 15, latin1.encode('/Rect [0 0 9 9]'));
      final (updates, status) = await after(pdf, drawn);
      expect(updates, PdfUpdatesAfterSigning.signatures);
      expect(status, PdfDocumentSignatureStatus.invalid);
    }, timeout: t(1));

    test('a form filled after signing is not recognized', () async {
      final pdf = createPdf();
      final signed = await signAgain(pdf, fFormFields);
      final filled = await appended(
        pdf,
        signed,
        (editor) => editor
            .field('fullname')
            .setValue(const PdfFormFieldValue.text('Ada')),
      );
      expect(await after(pdf, filled), (
        PdfUpdatesAfterSigning.other,
        PdfDocumentSignatureStatus.changedAfterSigning,
      ));
    }, timeout: t(1));

    test('an annotation added after signing is not recognized', () async {
      final pdf = createPdf();
      final signed = await signedOnce(pdf);
      final page = pageNumber(signed);
      final body = objectBody(signed, page);
      final annotated = appendUpdate(signed, {
        page: body.replaceFirst('/Annots [', '/Annots [90 0 R '),
        90: '<< /Type /Annot /Subtype /Text /Rect [10 10 30 30] >>',
      });
      expect(await after(pdf, annotated), (
        PdfUpdatesAfterSigning.other,
        PdfDocumentSignatureStatus.changedAfterSigning,
      ));
    }, timeout: t(1));

    test('a page replaced and then signed again is a change', () async {
      final pdf = createPdf();
      final signed = await signedOnce(pdf);
      final replaced = appendUpdate(signed, {
        pageNumber(signed):
            '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 10 10] >>',
      });
      expect(await after(pdf, await signAgain(pdf, replaced)), (
        PdfUpdatesAfterSigning.other,
        PdfDocumentSignatureStatus.changedAfterSigning,
      ));
    }, timeout: t(1));

    test('words changed after signing are not shown as signed', () async {
      final pdf = createPdf();
      final signed = await signedOnce(pdf);
      final (id, body) = signatureObject(signed);
      final forged = appendUpdate(signed, {
        id: body.replaceFirst('/ByteRange', '/Reason (other) /ByteRange'),
      });
      final doc = await pdf.open(PdfInput(src(forged)));
      addTearDown(doc.dispose);
      expect(await doc.verifySignatures(), PdfDocumentSignatureStatus.invalid);
      final signature = (await doc.signatures()).single;
      expect(signature.status, PdfSignatureStatus.invalid);
      expect(signature.reason, isNot('other'));
      await doc.dispose();
    }, timeout: t(1));

    test('a change then signed over is not an untouched file', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(await signedOnce(pdf))));
      addTearDown(editor.dispose);
      await editor.setMetadata((await editor.metadata()).copyWith(title: 'x'));
      final changed = TestSink();
      await editor.save(changed, save: const PdfSave.incremental());
      await editor.dispose();
      final twice = TestSink();
      await pdf.sign(
        PdfInput(src(changed.takeBytes())),
        twice,
        credentials: const PdfSigningCredentials.pem(testCertPem, testKeyPem),
      );

      final doc = await pdf.open(PdfInput(src(twice.takeBytes())));
      addTearDown(doc.dispose);
      expect(
        await doc.verifySignatures(),
        PdfDocumentSignatureStatus.changedAfterSigning,
      );
      await doc.dispose();
    }, timeout: t(1));

    test('a file whose table is rebuilt is not checked', () async {
      final pdf = createPdf();
      final signed = await signedOnce(pdf);
      final broken = Uint8List.fromList([
        ...signed,
        ...'startxref\n999999999\n%%EOF\n'.codeUnits,
      ]);
      final doc = await pdf.open(PdfInput(src(broken)));
      addTearDown(doc.dispose);
      expect(
        await doc.verifySignatures(),
        PdfDocumentSignatureStatus.notChecked,
      );
      final signature = (await doc.signatures()).single;
      expect(signature.status, PdfSignatureStatus.notChecked);
      await doc.dispose();
    }, timeout: t(1));

    test('a signature the form no longer lists is still listed', () async {
      final pdf = createPdf();
      final signed = await signedOnce(pdf);
      final unlisted = appendUpdate(signed, {
        catalogNumber(signed):
            '<< /Type /Catalog /Pages 2 0 R /AcroForm << /Fields [] >> >>',
      });
      final doc = await pdf.open(PdfInput(src(unlisted)));
      addTearDown(doc.dispose);
      expect(await doc.signatures(), hasLength(1));
      expect(
        await doc.verifySignatures(),
        PdfDocumentSignatureStatus.changedAfterSigning,
      );
      await doc.dispose();
    }, timeout: t(1));

    test('a forgery whose signed bytes still match is invalid', () async {
      final pdf = createPdf();
      final signed = await signWith(
        pdf,
        const PdfSigningCredentials.pem(testCertPem, testKeyPem),
      );
      final forgeries = {
        'the gap holds more than /Contents': forgeSignature(signed),
        'the gap starts after its <': forgeSignature(signed, moved: 3),
        'the gap starts before its <': forgeSignature(signed, moved: -3),
        'the gap holds no /Contents': forgeSignature(
          signed,
          keepContents: false,
        ),
        'the first range starts past byte 0': forgeSignature(
          signed,
          prefix: true,
        ),
      };
      for (final MapEntry(key: name, value: forged) in forgeries.entries) {
        final doc = await pdf.open(PdfInput(src(forged)));
        addTearDown(doc.dispose);
        expect(
          await extractTextToString(doc),
          contains(forgedText),
          reason: '$name: the file must open and show the forged page',
        );
        expect(
          await doc.verifySignatures(),
          PdfDocumentSignatureStatus.invalid,
          reason: name,
        );
        final signature = (await doc.signatures()).single;
        expect(signature.status, PdfSignatureStatus.invalid, reason: name);
        expect(signature.coversWholeDocument, isFalse, reason: name);
        await doc.dispose();
      }
    }, timeout: t(1));
  });
}

/// The eight bytes every PNG file starts with.
const _pngSignature = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];

/// The first place [needle] occurs in [haystack], or -1.
int _indexOfBytes(Uint8List haystack, Uint8List needle) {
  for (var at = 0; at + needle.length <= haystack.length; at++) {
    if (_matches(haystack, at, needle)) return at;
  }
  return -1;
}

/// A sink that counts what it was given and how often it was closed.
class _ClosesCounted implements DataSink {
  int closes = 0;
  int bytes = 0;

  @override
  void abort(Object reason) => bytes = 0;

  @override
  void close() => closes++;

  @override
  Future<void> write(Uint8List chunk) async {
    bytes += chunk.length;
  }
}

/// A sink that keeps what it was given and counts its closes.
class _KeepsBytes extends _ClosesCounted {
  final _written = BytesBuilder(copy: false);

  @override
  Future<void> write(Uint8List chunk) async {
    await super.write(chunk);
    _written.add(chunk);
  }

  @override
  void abort(Object reason) {
    super.abort(reason);
    _written.clear();
  }

  /// The bytes written so far.
  Uint8List get written => _written.toBytes();
}

/// A sink whose first write fails.
class _FailingOnWrite extends _ClosesCounted {
  @override
  Future<void> write(Uint8List chunk) async =>
      throw StateError('the sink refused the bytes');
}

/// A file whose page tree is a chain of [levels] `/Pages` nodes, each holding
/// one page and the next node, as a tool that appends by wrapping the old root
/// writes it. The box and the font are on the root alone.
Uint8List _chainOfPages(int levels) {
  final objects = <int, String>{
    1: '<< /Type /Catalog /Pages 10 0 R >>',
    2: '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
  };
  for (var level = 0; level < levels; level++) {
    final id = 10 + level * 3;
    final below = level + 1 < levels ? ' ${id + 3} 0 R' : '';
    final up = level == 0
        ? '/MediaBox [0 0 200 200] /Resources << /Font << /F1 2 0 R >> >>'
        : '/Parent ${id - 3} 0 R';
    final content = 'BT /F1 12 Tf 10 100 Td (leaf $level) Tj ET';
    objects[id] =
        '<< /Type /Pages /Kids [${id + 1} 0 R$below] '
        '/Count ${levels - level} $up >>';
    objects[id + 1] =
        '<< /Type /Page /Parent $id 0 R /Contents ${id + 2} 0 R >>';
    objects[id + 2] =
        '<< /Length ${content.length} >>\nstream\n$content\nendstream';
  }
  final out = StringBuffer('%PDF-1.7\n');
  final offsets = <int, int>{};
  for (final MapEntry(key: id, value: body) in objects.entries) {
    offsets[id] = out.length;
    out.write('$id 0 obj\n$body\nendobj\n');
  }
  final table = out.length;
  out.write('xref\n0 3\n0000000000 65535 f \n');
  for (var id = 1; id <= 2; id++) {
    out.write('${'${offsets[id]}'.padLeft(10, '0')} 00000 n \n');
  }
  out.write('10 ${levels * 3}\n');
  for (var id = 10; id < 10 + levels * 3; id++) {
    out.write('${'${offsets[id]}'.padLeft(10, '0')} 00000 n \n');
  }
  out.write(
    'trailer\n<< /Size ${10 + levels * 3} /Root 1 0 R >>\n'
    'startxref\n$table\n%%EOF\n',
  );
  return latin1.encode(out.toString());
}

/// A page whose one paragraph sits [levels] `/Div` elements deep in the
/// structure tree.
Uint8List _taggedDeep(int levels) {
  const content =
      '/P << /MCID 0 >> BDC BT /F1 12 Tf 10 50 Td (the paragraph) Tj ET EMC';
  final elements = [
    for (var i = 0; i < levels; i++)
      '<< /Type /StructElem /S /Div /P ${i == 0 ? 6 : 6 + i} 0 R /K ${8 + i} 0 R >>',
  ];
  return _fileOf([
    '<< /Type /Catalog /Pages 2 0 R /MarkInfo << /Marked true >> /StructTreeRoot 6 0 R >>',
    '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] /Resources << /Font << /F1 5 0 R >> >> /Contents 4 0 R >>',
    _stream('', content),
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
    '<< /Type /StructTreeRoot /K 7 0 R >>',
    ...elements,
    '<< /Type /StructElem /S /P /P ${6 + levels} 0 R /Pg 3 0 R /K 0 >>',
  ]);
}

/// The calls of a document that read its objects, each on a fresh open.
final _calls = <String, Future<void> Function(Pdf, DataSource Function())>{
  'open': (pdf, source) => _openOnly(pdf, source()),
  'extractText': (pdf, source) => _onDoc(pdf, source(), (doc) async {
    await extractTextToString(doc, pages: const PdfPages.all());
  }),
  'render': (pdf, source) => _onDoc(pdf, source(), (doc) async {
    await doc.bitmap(0, size: const PdfRenderSize.dpi(36));
  }),
  'search': (pdf, source) => _onDoc(pdf, source(), (doc) async {
    await doc.search('Hidden');
  }),
  'validatePdfA': (pdf, source) => _onDoc(pdf, source(), (doc) async {
    await doc.validatePdfA();
  }),
  'resave': (pdf, source) => pdf.resave(PdfInput(source()), TestSink()),
  'merge as the first input': (pdf, source) =>
      pdf.merge([PdfInput(source()), PdfInput(src(minimalPdf))], TestSink()),
  'merge as a later input': (pdf, source) =>
      pdf.merge([PdfInput(src(minimalPdf)), PdfInput(source())], TestSink()),
};

/// [_calls], and the reads of the outline and the form.
final _readingCalls = <String, Future<void> Function(Pdf, DataSource Function())>{
  ..._calls,
  'bookmarkRanges': (pdf, source) => _onDoc(pdf, source(), (doc) async {
    try {
      await doc.bookmarkRanges();
    } on PdfEngineFailed catch (e) {
      // These files have no outline to split at, which the call says by failing.
      if (!e.message.contains('bookmark')) rethrow;
    }
  }),
  'annotations': (pdf, source) => _onDoc(pdf, source(), (doc) async {
    await doc.annotations(0);
  }),
  'formFields': (pdf, source) => _onDoc(pdf, source(), (doc) async {
    await doc.formFields();
  }),
};

/// A one-page file that names object 9, which it holds nowhere: the table
/// leaves the number out, or lists it at offset 0 when [listed].
Uint8List _missingObject({
  required String catalog,
  required String page,
  required String resources,
  required bool listed,
}) {
  const content = 'BT /F1 12 Tf 10 10 Td (Hidden) Tj ET';
  final objects = <String>[
    '<< /Type /Catalog /Pages 2 0 R $catalog >>',
    '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] $page /Resources $resources >>',
    _stream('', content),
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
    '<< /Type /Outlines /First 9 0 R /Last 9 0 R /Count 1 >>',
    '<< /FT /Tx /T (n) /Type /Annot /Subtype /Widget /Rect [0 0 1 1] /Kids [9 0 R] >>',
  ];
  final out = StringBuffer('%PDF-1.7\n');
  final offsets = <int>[];
  for (var i = 0; i < objects.length; i++) {
    offsets.add(out.length);
    out.write('${i + 1} 0 obj\n${objects[i]}\nendobj\n');
  }
  final table = out.length;
  out.write('xref\n0 8\n0000000000 65535 f \n');
  for (final offset in offsets) {
    out.write('${'$offset'.padLeft(10, '0')} 00000 n \n');
  }
  if (listed) out.write('9 1\n0000000000 00000 n \n');
  out.write('trailer\n<< /Size 10 /Root 1 0 R >>\nstartxref\n$table\n%%EOF\n');
  return latin1.encode(out.toString());
}

Future<void> _onDoc(
  Pdf pdf,
  DataSource source,
  Future<void> Function(PdfDocument) run,
) async {
  final doc = await pdf.open(PdfInput(source));
  addTearDown(doc.dispose);
  try {
    await run(doc);
  } finally {
    await doc.dispose();
  }
}

/// A one-page file with an object stream, object 9 marked free and named from
/// where the arguments put it.
Uint8List _freedObject({
  required String catalog,
  required String trailer,
  required String page,
  required String resources,
}) {
  const content = 'BT /F1 12 Tf 10 10 Td (Hidden) Tj ET';
  const members = '8 0 << /Kept true >>';
  final objects = <String>[
    '<< /Type /Catalog /Pages 2 0 R $catalog >>',
    '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] $page /Resources $resources >>',
    _stream('', content),
    '<< /Type /ObjStm /N 1 /First 4 /Length 6 0 R >>\nstream\n$members\nendstream',
    '${members.length}',
  ];
  final out = StringBuffer('%PDF-1.7\n');
  final offsets = <int>[];
  for (var i = 0; i < objects.length; i++) {
    offsets.add(out.length);
    out.write('${i + 1} 0 obj\n${objects[i]}\nendobj\n');
  }
  final table = out.length;
  out.write('xref\n0 10\n0000000000 65535 f \n');
  for (var number = 1; number < 10; number++) {
    out.write(
      number <= offsets.length
          ? '${'${offsets[number - 1]}'.padLeft(10, '0')} 00000 n \n'
          : '0000000000 00000 f \n',
    );
  }
  out.write(
    'trailer\n<< /Size 10 /Root 1 0 R $trailer >>\nstartxref\n$table\n%%EOF\n',
  );
  return latin1.encode(out.toString());
}

/// A file with one XFA template field and an XMP packet, each after [before].
Uint8List _xfaAndXmp({required String before}) {
  const template =
      '<template xmlns="http://www.xfa.org/schema/xfa-template/3.3/">'
      '<subform name="form1"><field name="given"><ui><textEdit/></ui></field>'
      '</subform></template>';
  const packet =
      '<x:xmpmeta xmlns:x="adobe:ns:meta/">'
      '<rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">'
      '<rdf:Description rdf:about="" xmlns:pdfaid="http://www.aiim.org/pdfa/ns/id/">'
      '<pdfaid:part>2</pdfaid:part><pdfaid:conformance>B</pdfaid:conformance>'
      '</rdf:Description></rdf:RDF></x:xmpmeta>';
  return _fileOf([
    '<< /Type /Catalog /Pages 2 0 R /AcroForm << /Fields [] /XFA 4 0 R >> /Metadata 5 0 R >>',
    '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] >>',
    _stream('', '$before$template'),
    _stream('/Type /Metadata /Subtype /XML', '$before$packet'),
  ]);
}

/// [bytes] as text, with every stream that inflates beside it.
String _allText(Uint8List bytes) {
  final raw = latin1.decode(bytes);
  final out = StringBuffer(raw);
  for (final match in RegExp(r'stream\r?\n').allMatches(raw)) {
    final end = raw.indexOf('endstream', match.end);
    if (end < 0 || !raw.startsWith('x', match.end)) continue;
    out.write(
      latin1.decode(
        const ZLibDecoder().decodeBytes(
          Uint8List.sublistView(bytes, match.end, end),
        ),
      ),
    );
  }
  return out.toString();
}

/// Two pages, whose first page's content, note and field widget a second
/// section of the table marks free, their bodies still in the file and the
/// page and field still naming them.
Uint8List _deletedByUpdate() {
  String line(String text) => 'BT /F1 12 Tf 10 50 Td ($text) Tj ET';
  const fonts = '/Resources << /Font << /F1 5 0 R >> >>';
  final objects = <String>[
    '<< /Type /Catalog /Pages 2 0 R /AcroForm 6 0 R >>',
    '<< /Type /Pages /Kids [3 0 R 10 0 R] /Count 2 >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 100] $fonts /Contents 4 0 R /Annots [7 0 R 9 0 R] >>',
    _stream('', line('DELETEDSECRET')),
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
    '<< /Fields [8 0 R] >>',
    '<< /Type /Annot /Subtype /Text /Rect [10 10 30 30] /Contents (DELETEDNOTE) >>',
    '<< /FT /Tx /T (f) /Kids [9 0 R] >>',
    '<< /Type /Annot /Subtype /Widget /Parent 8 0 R /Rect [40 10 90 30] /P 3 0 R /V (DELETEDVALUE) >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 100] $fonts /Contents 11 0 R >>',
    _stream('', line('KEPTTEXT')),
  ];
  final base = _fileOf(objects);
  final out = StringBuffer(latin1.decode(base));
  final before = latin1.decode(base).lastIndexOf('\nxref\n') + 1;
  final update = out.length;
  out.write('xref\n');
  for (final number in [4, 7, 9]) {
    out.write('$number 1\n0000000000 00001 f \n');
  }
  out.write(
    'trailer\n<< /Size ${objects.length + 1} /Root 1 0 R /Prev $before >>\n'
    'startxref\n$update\n%%EOF\n',
  );
  return latin1.encode(out.toString());
}

/// Object [id]: an object stream that holds the note 8, saying [text].
String _noteStream(int id, String text) {
  final member =
      '<< /Type /Annot /Subtype /Text /Rect [1 1 2 2] /Contents ($text) >>';
  const first = '8 0 ';
  return '$id 0 obj\n'
      '${_stream('/Type /ObjStm /N 1 /First ${first.length}', '$first$member')}'
      '\nendobj\n';
}

/// One page naming [annots], and [bodies], in a file with no usable
/// `startxref`, so its table is rebuilt.
Uint8List _rebuilt(
  List<String> bodies, {
  String annots = '[8 0 R]',
}) => latin1.encode(
  '%PDF-1.7\n'
  '1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n'
  '2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n'
  '3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] /Annots $annots >>\nendobj\n'
  '${bodies.join()}'
  'trailer\n<< /Size 20 /Root 1 0 R >>\nstartxref\n999999\n%%EOF\n',
);

/// A page of the tree at object 2 that draws [contents] with the font [font].
String _textPage({required int contents, required int font}) =>
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] '
    '/Resources << /Font << /F1 $font 0 R >> >> /Contents $contents 0 R >>';

/// Two pages, the second marked free by the table and still in the file, its
/// entries ending in [eol].
Uint8List _freedPage(String eol) {
  final objects = <String>[
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 >>',
    _textPage(contents: 5, font: 7),
    _textPage(contents: 6, font: 7),
    _stream('', 'BT /F1 12 Tf 10 10 Td (First) Tj ET'),
    _stream('', 'BT /F1 12 Tf 10 10 Td (Second) Tj ET'),
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
  ];
  final out = StringBuffer('%PDF-1.7\n');
  final offsets = <int>[];
  for (var i = 0; i < objects.length; i++) {
    offsets.add(out.length);
    out.write('${i + 1} 0 obj\n${objects[i]}\nendobj\n');
  }
  final table = out.length;
  out.write('xref\n0 ${objects.length + 1}\n0000000000 65535 f$eol');
  for (var i = 0; i < offsets.length; i++) {
    out.write(
      '${'${offsets[i]}'.padLeft(10, '0')} 00000 ${i == 3 ? 'f' : 'n'}$eol',
    );
  }
  out.write(
    'trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\n'
    'startxref\n$table\n%%EOF\n',
  );
  return latin1.encode(out.toString());
}

Future<void> _openOnly(Pdf pdf, DataSource source) async {
  final doc = await pdf.open(PdfInput(source));
  addTearDown(doc.dispose);
  await doc.dispose();
}

Future<void> _renderFirst(Pdf pdf, DataSource source) async {
  final doc = await pdf.open(PdfInput(source));
  addTearDown(doc.dispose);
  try {
    await doc.bitmap(0, size: const PdfRenderSize.dpi(36));
  } finally {
    await doc.dispose();
  }
}

Future<void> _extractImages(Pdf pdf, DataSource source) async {
  final doc = await pdf.open(PdfInput(source));
  addTearDown(doc.dispose);
  try {
    await extractedImages(doc, pages: const PdfPages.all());
  } finally {
    await doc.dispose();
  }
}

/// The file of [objects], numbered from 1, the catalog first.
Uint8List _fileOf(List<String> objects) {
  final out = StringBuffer('%PDF-1.7\n');
  final offsets = <int>[];
  for (var i = 0; i < objects.length; i++) {
    offsets.add(out.length);
    out.write('${i + 1} 0 obj\n${objects[i]}\nendobj\n');
  }
  final table = out.length;
  out.write('xref\n0 ${objects.length + 1}\n0000000000 65535 f \n');
  for (final offset in offsets) {
    out.write('${'$offset'.padLeft(10, '0')} 00000 n \n');
  }
  out.write(
    'trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\n'
    'startxref\n$table\n%%EOF\n',
  );
  return latin1.encode(out.toString());
}

String _stream(String dict, String data) =>
    '<< $dict /Length ${data.length} >>\nstream\n$data\nendstream';

Uint8List _onePage({
  String catalog = '',
  String content = '',
  String contentDict = '',
  String resources = '<< >>',
  List<String> more = const [],
}) => _fileOf([
  '<< /Type /Catalog /Pages 2 0 R $catalog >>',
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] /Resources $resources /Contents 4 0 R >>',
  _stream(contentDict, content),
  ...more,
]);

Uint8List _imagePdf(String image, String data) => _onePage(
  content: '/Im0 Do',
  resources: '<< /XObject << /Im0 5 0 R >> >>',
  more: [_stream('/Type /XObject /Subtype /Image $image', data)],
);

/// A form that draws an empty form [times] times.
Uint8List _formsDrawn(int times) => _onePage(
  content: '/A Do',
  resources: '<< /XObject << /A 5 0 R >> >>',
  more: [
    _stream(
      '/Type /XObject /Subtype /Form /BBox [0 0 9 9] /Resources << /XObject << /B 6 0 R >> >>',
      '/B Do ' * times,
    ),
    _stream(
      '/Type /XObject /Subtype /Form /BBox [0 0 9 9] /Resources << >>',
      '',
    ),
  ],
);

/// Finds [needle] in [haystack] at `at`.
bool _matches(Uint8List haystack, int at, Uint8List needle) {
  for (var i = 0; i < needle.length; i++) {
    if (haystack[at + i] != needle[i]) return false;
  }
  return true;
}
