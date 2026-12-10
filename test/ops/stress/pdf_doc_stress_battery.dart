// CHARTER — scale only: read ops must survive a 1000-page foreign
// document within their time budgets. Content correctness lives in
// the core doc battery (no duplicate claims here).

import 'package:pdf_manipulator/pdf_manipulator.dart';
import 'package:test/test.dart';

import '../../fixtures/generated/fixtures.dart';
import '../../harness/extract_text.dart';
import '../../harness/render_pages.dart';
import '../../harness/test_source_sink.dart';
import '../../harness/stress.dart';

void registerDocStressTests(Pdf Function() createPdf) {
  group('stress doc', tags: 'stress', () {
    final largePdf = fThousandPage;

    stressTest(
      'open 1000-page PDF',
      web: const TransportCounts(reads: 10, bytesRead: 611965),
      native: const TransportCounts(reads: 4, bytesRead: 262144),
      () async {
        final doc = await createPdf().open(PdfInput(src(largePdf)));
        addTearDown(doc.dispose);
        expect(doc.pageCount, fThousandPageTruth.pages);
        await doc.dispose();
      },
    );

    stressTest(
      'extract text from 1000-page PDF',
      web: const TransportCounts(reads: 10, bytesRead: 611965),
      native: const TransportCounts(reads: 183, bytesRead: 11736385),
      () async {
        final doc = await createPdf().open(PdfInput(src(largePdf)));
        addTearDown(doc.dispose);
        final text = await extractTextToString(
          doc,
          pages: const PdfPages.all(),
        );
        expect(text.length, greaterThan(1000));
        expect(text, contains('Lorem ipsum'));
        await doc.dispose();
      },
    );

    stressTest(
      'extract single page from middle',
      web: const TransportCounts(reads: 10, bytesRead: 611965),
      native: const TransportCounts(reads: 44, bytesRead: 2838102),
      () async {
        final doc = await createPdf().open(PdfInput(src(largePdf)));
        addTearDown(doc.dispose);
        final text = await extractTextToString(
          doc,
          pages: const PdfPages.single(100),
        );
        expect(
          text,
          contains('${fThousandPageTruth.markerPrefix}100'),
          reason:
              'every page carries its own marker — the wrong '
              'page (or garbage) cannot fake this',
        );
        expect(
          text,
          isNot(contains('${fThousandPageTruth.markerPrefix}99\n')),
          reason: 'a neighboring page bleeding in is a paging bug',
        );
        expect(text, contains('Lorem ipsum'));
        await doc.dispose();
      },
    );

    stressTest(
      'search across 1000-page PDF',
      web: const TransportCounts(reads: 10, bytesRead: 611965),
      native: const TransportCounts(reads: 183, bytesRead: 11736385),
      () async {
        final doc = await createPdf().open(PdfInput(src(largePdf)));
        addTearDown(doc.dispose);
        final results = await doc.search('Lorem', pages: const PdfPages.all());
        expect(results.length, greaterThanOrEqualTo(1000));
        for (final r in results) {
          expect(
            r.text,
            contains('Lorem'),
            reason: 'a hit that does not contain the query is not a hit',
          );
          expect(r.page, inInclusiveRange(0, 999));
        }
        await doc.dispose();
      },
    );

    stressTest(
      'render first page',
      web: const TransportCounts(reads: 10, bytesRead: 611965),
      native: const TransportCounts(reads: 6, bytesRead: 393216),
      () async {
        final doc = await createPdf().open(PdfInput(src(largePdf)));
        addTearDown(doc.dispose);
        final pages = await renderToMemory(
          doc,
          pages: const PdfPages.single(0),
        );
        expect(pages, hasLength(1));
        expect(pages.single.width, greaterThan(0));
        await doc.dispose();
      },
    );

    stressTest(
      'render pages 100-109',
      web: const TransportCounts(reads: 10, bytesRead: 611965),
      native: const TransportCounts(reads: 23, bytesRead: 1507328),
      () async {
        final doc = await createPdf().open(PdfInput(src(largePdf)));
        addTearDown(doc.dispose);
        final pages = await renderToMemory(
          doc,
          pages: PdfPages.list(List.generate(10, (i) => 100 + i)),
        );
        expect(pages, hasLength(10));
        await doc.dispose();
      },
    );

    stressTest(
      'convertToOffice DOCX',
      web: const TransportCounts(
        reads: 10,
        bytesRead: 611965,
        writes: 1,
        bytesWritten: 10675,
      ),
      native: const TransportCounts(
        reads: 197,
        bytesRead: 12608407,
        writes: 1,
        bytesWritten: 10675,
      ),
      () async {
        final pdf = createPdf();
        final sink = TestSink();
        await pdf.convertToOffice(
          PdfInput(src(largePdf)),
          sink,
          format: PdfOfficeFormat.docx,
        );
        final docx = sink.takeBytes();
        expect(
          docx.sublist(0, 2),
          [0x50, 0x4B],
          reason:
              'DOCX is a ZIP — wrong magic means the converter '
              'wrote something else',
        );
      },
    );
  });
}
