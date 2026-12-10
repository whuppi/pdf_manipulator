// CHARTER — scale only: standalone ops must handle a 1000-page
// foreign document within their time budgets. Correctness lives in
// the core standalone battery.

import 'package:pdf_manipulator/pdf_manipulator.dart';
import 'package:test/test.dart';

import '../../fixtures/generated/fixtures.dart';
import '../../harness/test_source_sink.dart';
import '../../harness/perf.dart';

void registerStandaloneStressTests(Pdf Function() createPdf) {
  group('stress standalone', tags: 'stress', () {
    final largePdf = fThousandPage;

    // Worst ratio over 10 CI runs on every row: 4.66 (Linux (ubuntu-x64)). Budget: twice that.
    stressTest(
      'keepPages first 10 from 1000-page',
      createPdf,
      ratio: 9.4,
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
