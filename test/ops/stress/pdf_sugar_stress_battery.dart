// CHARTER — scale only: one-shot sugar ops must conserve every page
// across 100/1000-page splits, merges, and deletes within their time
// budgets. Content correctness lives in the core sugar battery.

import 'package:pdf_manipulator/pdf_manipulator.dart';
import 'package:test/test.dart';

import '../../fixtures/generated/fixtures.dart';
import '../../harness/test_source_sink.dart';
import '../../harness/perf.dart';
import '../../harness/timeouts.dart';

void registerSugarStressTests(Pdf Function() createPdf) {
  group('stress sugar', tags: 'stress', () {
    final largePdf = fThousandPage;

    // Worst ratio over 10 CI runs on every row: 34.29 (Linux (ubuntu-x64)). Budget: twice that.
    stressTest('split every 100 pages', createPdf, ratio: 68.6, () async {
      final pdf = createPdf();
      final sinks = <TestSink>[];
      await pdf.split(PdfInput(src(largePdf)), (part) {
        final s = TestSink();
        sinks.add(s);
        return s;
      }, by: const PdfSplitRule.every(100));
      expect(sinks.length, 10);
      for (final s in sinks) {
        final bytes = s.takeBytes();
        expect(bytes.length, greaterThan(0));
        final doc = await pdf.open(PdfInput(src(bytes)));
        addTearDown(doc.dispose);
        expect(doc.pageCount, 100);
        await doc.dispose();
      }
    });

    // Worst ratio over 10 CI runs on every row: 12.71 (Linux (ubuntu-x64)). Budget: twice that.
    stressTest(
      'split by maxBytes generous limit',
      createPdf,
      ratio: 25.5,
      () async {
        final pdf = createPdf();
        final smallPdf = fHundredPage;
        final sinks = <TestSink>[];
        final parts = await pdf.split(PdfInput(src(smallPdf)), (part) {
          final s = TestSink();
          sinks.add(s);
          return s;
        }, by: PdfSplitRule.maxBytes(smallPdf.length ~/ 2));
        expect(parts.length, greaterThanOrEqualTo(2));
        var totalPages = 0;
        for (final s in sinks) {
          final doc = await pdf.open(PdfInput(src(s.takeBytes())));
          addTearDown(doc.dispose);
          totalPages += doc.pageCount;
          await doc.dispose();
        }
        expect(totalPages, fHundredPageTruth.pages);
      },
    );

    // Worst ratio over 10 CI runs on every row: 32.06 (macOS (macos-arm64)). Budget: twice that.
    stressTest(
      'split by maxBytes tight limit',
      createPdf,
      ratio: 64.2,
      () async {
        final pdf = createPdf();
        final smallPdf = fHundredPage;
        final sinks = <TestSink>[];
        final parts = await pdf.split(PdfInput(src(smallPdf)), (part) {
          final s = TestSink();
          sinks.add(s);
          return s;
        }, by: PdfSplitRule.maxBytes(smallPdf.length ~/ 10));
        expect(parts.length, greaterThanOrEqualTo(5));
        var totalPages = 0;
        for (final s in sinks) {
          final doc = await pdf.open(PdfInput(src(s.takeBytes())));
          addTearDown(doc.dispose);
          totalPages += doc.pageCount;
          await doc.dispose();
        }
        expect(
          totalPages,
          fHundredPageTruth.pages,
          reason:
              'a split that loses or duplicates pages is data '
              'corruption, however valid each chunk looks',
        );
      },
    );

    // Worst ratio over 10 CI runs on every row: 61.79 (Linux (ubuntu-x64)). Budget: twice that.
    stressTest(
      'split by maxBytes smaller than single page',
      createPdf,
      ratio: 123.6,
      () async {
        final pdf = createPdf();
        final smallPdf = fHundredPage;
        final sinks = <TestSink>[];
        final parts = await pdf.split(PdfInput(src(smallPdf)), (part) {
          final s = TestSink();
          sinks.add(s);
          return s;
        }, by: const PdfSplitRule.maxBytes(500));
        expect(parts.length, greaterThanOrEqualTo(50));
        var totalPages = 0;
        for (final s in sinks) {
          final bytes = s.takeBytes();
          expect(bytes.length, greaterThan(0));
          final doc = await pdf.open(PdfInput(src(bytes)));
          addTearDown(doc.dispose);
          totalPages += doc.pageCount;
          expect(doc.pageCount, greaterThanOrEqualTo(1));
          await doc.dispose();
        }
        expect(totalPages, fHundredPageTruth.pages);
      },
    );

    // Worst ratio over 10 CI runs on every row: 12.33 (Linux (ubuntu-x64)). Budget: twice that.
    stressTest(
      'split by maxBytes equal to full PDF → 1 chunk',
      createPdf,
      ratio: 24.7,
      () async {
        final pdf = createPdf();
        final smallPdf = fHundredPage;
        final sinks = <TestSink>[];
        await pdf.split(PdfInput(src(smallPdf)), (part) {
          final s = TestSink();
          sinks.add(s);
          return s;
        }, by: PdfSplitRule.maxBytes(smallPdf.length * 2));
        expect(sinks.length, 1);
        final doc = await pdf.open(PdfInput(src(sinks.first.takeBytes())));
        addTearDown(doc.dispose);
        expect(doc.pageCount, 100);
        await doc.dispose();
      },
    );

    // Worst ratio over 10 CI runs on every row: 16.35 (Linux (ubuntu-x64)). Budget: twice that.
    stressTest(
      'split by maxBytes keeps every part within the limit',
      createPdf,
      ratio: 32.7,
      () async {
        final pdf = createPdf();
        final smallPdf = fHundredPage;
        final limit = smallPdf.length ~/ 3;
        final sinks = <TestSink>[];
        final parts = await pdf.split(PdfInput(src(smallPdf)), (part) {
          final s = TestSink();
          sinks.add(s);
          return s;
        }, by: PdfSplitRule.maxBytes(limit));
        expect(parts.length, greaterThanOrEqualTo(2));
        for (var i = 0; i < parts.length; i++) {
          // The engine's own count of a part is the size of the file it
          // wrote: a part that holds more than one page fits the limit.
          final bytes = sinks[i].takeBytes().length;
          expect(bytes, greaterThan(0));
          if (parts[i].pageCount > 1) {
            expect(bytes, lessThanOrEqualTo(limit));
          }
        }
      },
    );

    // Worst ratio over 10 CI runs on every row: 4.56 (Linux (ubuntu-x64)). Budget: twice that.
    stressTest('delete 990 pages', createPdf, ratio: 9.2, () async {
      final pdf = createPdf();
      final sink = TestSink();
      await pdf
          .editOnce(PdfInput(src(largePdf)), sink)
          .removePages(PdfPages.list(List.generate(990, (i) => i)));
      final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
      addTearDown(doc.dispose);
      expect(doc.pageCount, 10);
      await doc.dispose();
    });

    // Worst ratio over 10 CI runs on every row: 57.67 (macOS (macos-arm64)). Budget: twice that.
    stressTest(
      'merge two 1000-page PDFs → 2000 pages',
      createPdf,
      ratio: 115.4,
      () async {
        final pdf = createPdf();
        final sink = TestSink();
        await pdf.merge([
          PdfInput(src(largePdf)),
          PdfInput(src(largePdf)),
        ], sink);
        final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
        addTearDown(doc.dispose);
        expect(doc.pageCount, 2000);
        await doc.dispose();
      },
    );

    // The engine walks the page dictionaries and the content streams of a merge
    // in turn: two ascending runs far apart in each source. A source of ten
    // 64 KiB blocks is asked for each block about once; 64 reads for both
    // sources leaves three times the blocks, where the reader that kept one
    // window asked more than four thousand times.
    test(
      'merge of two 1000-page PDFs reads each source in a few trips',
      () async {
        var reads = 0;
        final pdf = createPdf();
        await pdf.merge([
          PdfInput(TestSource(largePdf, onRead: (_, _) => reads++)),
          PdfInput(TestSource(largePdf, onRead: (_, _) => reads++)),
        ], TestSink());
        expect(reads, lessThanOrEqualTo(64));
      },
      timeout: t(120),
    );

    // Worst ratio over 10 CI runs on every row: 1.75 (Linux (ubuntu-x64)). Budget: twice that.
    stressTest(
      'split by maxBytes on varied-size pages',
      createPdf,
      ratio: 3.5,
      () async {
        final pdf = createPdf();
        final variedPdf = fMultisize;
        final sinks = <TestSink>[];
        await pdf.split(PdfInput(src(variedPdf)), (part) {
          final s = TestSink();
          sinks.add(s);
          return s;
        }, by: PdfSplitRule.maxBytes(variedPdf.length ~/ 5));
        var totalPages = 0;
        for (final s in sinks) {
          final doc = await pdf.open(PdfInput(src(s.takeBytes())));
          addTearDown(doc.dispose);
          totalPages += doc.pageCount;
          await doc.dispose();
        }
        expect(totalPages, fMultisizeTruth.pages);
      },
    );
  });
}
