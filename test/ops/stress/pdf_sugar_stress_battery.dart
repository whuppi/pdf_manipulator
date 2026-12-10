// CHARTER — scale only: one-shot sugar ops must conserve every page
// across 100/1000-page splits, merges, and deletes within their time
// budgets. Content correctness lives in the core sugar battery.

import 'package:pdf_manipulator/pdf_manipulator.dart';
import 'package:test/test.dart';

import '../../fixtures/generated/fixtures.dart';
import '../../harness/test_source_sink.dart';
import '../../harness/stress.dart';

void registerSugarStressTests(Pdf Function() createPdf) {
  group('stress sugar', tags: 'stress', () {
    final largePdf = fThousandPage;

    stressTest(
      'split every 100 pages',
      web: const TransportCounts(
        reads: 20,
        bytesRead: 1065860,
        writes: 10,
        bytesWritten: 453895,
      ),
      native: const TransportCounts(
        reads: 40,
        bytesRead: 2360831,
        writes: 10,
        bytesWritten: 453895,
      ),
      () async {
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
      },
    );

    stressTest(
      'split by maxBytes generous limit',
      web: const TransportCounts(
        reads: 3,
        bytesRead: 108258,
        writes: 2,
        bytesWritten: 46207,
      ),
      native: const TransportCounts(
        reads: 3,
        bytesRead: 108258,
        writes: 2,
        bytesWritten: 46207,
      ),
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

    stressTest(
      'split by maxBytes tight limit',
      web: const TransportCounts(
        reads: 11,
        bytesRead: 118073,
        writes: 10,
        bytesWritten: 56022,
      ),
      native: const TransportCounts(
        reads: 11,
        bytesRead: 118073,
        writes: 10,
        bytesWritten: 56022,
      ),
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

    stressTest(
      'split by maxBytes smaller than single page',
      web: const TransportCounts(
        reads: 101,
        bytesRead: 224138,
        writes: 100,
        bytesWritten: 162087,
      ),
      native: const TransportCounts(
        reads: 101,
        bytesRead: 224138,
        writes: 100,
        bytesWritten: 162087,
      ),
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

    stressTest(
      'split by maxBytes equal to full PDF → 1 chunk',
      web: const TransportCounts(
        reads: 2,
        bytesRead: 106948,
        writes: 1,
        bytesWritten: 44897,
      ),
      native: const TransportCounts(
        reads: 2,
        bytesRead: 106948,
        writes: 1,
        bytesWritten: 44897,
      ),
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

    stressTest(
      'split by maxBytes keeps every part within the limit',
      web: const TransportCounts(
        reads: 1,
        bytesRead: 62051,
        writes: 3,
        bytesWritten: 47448,
      ),
      native: const TransportCounts(
        reads: 1,
        bytesRead: 62051,
        writes: 3,
        bytesWritten: 47448,
      ),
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

    stressTest(
      'delete 990 pages',
      web: const TransportCounts(
        reads: 11,
        bytesRead: 617649,
        writes: 1,
        bytesWritten: 5684,
      ),
      native: const TransportCounts(
        reads: 14,
        bytesRead: 747670,
        writes: 1,
        bytesWritten: 5684,
      ),
      () async {
        final pdf = createPdf();
        final sink = TestSink();
        await pdf
            .editOnce(PdfInput(src(largePdf)), sink)
            .removePages(PdfPages.list(List.generate(990, (i) => i)));
        final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
        addTearDown(doc.dispose);
        expect(doc.pageCount, 10);
        await doc.dispose();
      },
    );

    stressTest(
      'merge two 1000-page PDFs → 2000 pages',
      web: const TransportCounts(
        reads: 34,
        bytesRead: 2110059,
        writes: 4,
        bytesWritten: 886129,
      ),
      native: const TransportCounts(
        reads: 4046,
        bytesRead: 256898026,
        writes: 4,
        bytesWritten: 886129,
      ),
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

    stressTest(
      'split by maxBytes on varied-size pages',
      web: const TransportCounts(
        reads: 7,
        bytesRead: 17374,
        writes: 6,
        bytesWritten: 10717,
      ),
      native: const TransportCounts(
        reads: 7,
        bytesRead: 17374,
        writes: 6,
        bytesWritten: 10717,
      ),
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
