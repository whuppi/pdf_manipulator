// CHARTER — scale only: read ops must survive a 1000-page foreign
// document within their time budgets. Content correctness lives in
// the core doc battery (no duplicate claims here).

import 'package:pdf_manipulator/pdf_manipulator.dart';
import 'package:test/test.dart';

import '../../fixtures/generated/fixtures.dart';
import '../../harness/extract_text.dart';
import '../../harness/render_pages.dart';
import '../../harness/test_source_sink.dart';
import '../../harness/perf.dart';

void registerDocStressTests(Pdf Function() createPdf) {
  group('stress doc', tags: 'stress', () {
    final largePdf = fThousandPage;

    // Worst ratio over 10 CI runs on every row: 0.17 (Linux (ubuntu-x64)). Budget: twice that.
    stressTest('open 1000-page PDF', createPdf, ratio: 0.4, () async {
      final doc = await createPdf().open(PdfInput(src(largePdf)));
      addTearDown(doc.dispose);
      expect(doc.pageCount, fThousandPageTruth.pages);
      await doc.dispose();
    });

    // Worst ratio over 10 CI runs on every row: 125.09 (Linux (ubuntu-x64)). Budget: twice that.
    stressTest(
      'extract text from 1000-page PDF',
      createPdf,
      ratio: 250.2,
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

    // Worst ratio over 10 CI runs on every row: 58.40 (Linux (ubuntu-x64)). Budget: twice that.
    stressTest(
      'extract single page from middle',
      createPdf,
      ratio: 116.8,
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

    // Worst ratio over 10 CI runs on every row: 126.25 (macOS (macos-arm64)). Budget: twice that.
    stressTest(
      'search across 1000-page PDF',
      createPdf,
      ratio: 252.5,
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

    // Worst ratio over 10 CI runs on every row: 1.70 (Linux (ubuntu-x64)). Budget: twice that.
    stressTest('render first page', createPdf, ratio: 3.4, () async {
      final doc = await createPdf().open(PdfInput(src(largePdf)));
      addTearDown(doc.dispose);
      final pages = await renderToMemory(doc, pages: const PdfPages.single(0));
      expect(pages, hasLength(1));
      expect(pages.single.width, greaterThan(0));
      await doc.dispose();
    });

    // Worst ratio over 10 CI runs on every row: 16.37 (Linux (ubuntu-x64)). Budget: twice that.
    stressTest('render pages 100-109', createPdf, ratio: 32.8, () async {
      final doc = await createPdf().open(PdfInput(src(largePdf)));
      addTearDown(doc.dispose);
      final pages = await renderToMemory(
        doc,
        pages: PdfPages.list(List.generate(10, (i) => 100 + i)),
      );
      expect(pages, hasLength(10));
      await doc.dispose();
    });

    // Worst ratio over 10 CI runs on every row: 188.85 (Linux (ubuntu-x64)). Budget: twice that.
    stressTest('convertToOffice DOCX', createPdf, ratio: 377.7, () async {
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
    });
  });
}
