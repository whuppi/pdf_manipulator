// CHARTER — scale only: standalone ops must handle a 1000-page
// foreign document within their time budgets. Correctness lives in
// the core standalone battery.

import 'package:pdf_manipulator/pdf_manipulator.dart';
import 'package:test/test.dart';

import '../../fixtures/generated/fixtures.dart';
import '../../harness/test_source_sink.dart';
import '../../harness/stress.dart';

void registerStandaloneStressTests(Pdf Function() createPdf) {
  group('stress standalone', tags: 'stress', () {
    final largePdf = fThousandPage;

    stressTest(
      'keepPages first 10 from 1000-page',
      web: const TransportCounts(
        reads: 11,
        bytesRead: 617604,
        writes: 1,
        bytesWritten: 5639,
      ),
      native: const TransportCounts(
        reads: 11,
        bytesRead: 660999,
        writes: 1,
        bytesWritten: 5639,
      ),
      () async {
        final pdf = createPdf();
        final sink = TestSink();
        await pdf
            .editOnce(PdfInput(src(largePdf)), sink)
            .keepPages(PdfPages.range(0, 10));
        final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
        addTearDown(doc.dispose);
        expect(doc.pageCount, 10);
        await doc.dispose();
      },
    );
  });
}
