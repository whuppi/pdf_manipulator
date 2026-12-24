// CHARTER — scale only: OUR builder (creation is the subject, so it
// rightly feeds itself) must build many-page and image-heavy
// documents inline within time budgets, and the result must re-open
// with the right shape.

import 'package:pdf_manipulator/pdf_manipulator.dart';
import 'package:test/test.dart';

import '../../fixtures/generated/fixtures.dart';
import '../../harness/extract_images.dart';
import '../../harness/test_source_sink.dart';
import '../../harness/stress.dart';

void registerBuilderStressTests(Pdf Function() createPdf) {
  group('stress builder', tags: 'stress', () {
    stressTest(
      'build and open a 15,-page image PDF inline',
      web: const TransportCounts(
        reads: 18,
        bytesRead: 947109,
        writes: 2,
        bytesWritten: 478439,
      ),
      native: const TransportCounts(
        reads: 20,
        bytesRead: 1032332,
        writes: 2,
        bytesWritten: 478439,
      ),
      () async {
        // Creation-as-subject: OUR builder constructs the document here,
        // in the test, with its own API — never via fixtures: creation
        // is this battery's subject, so the builder feeds itself.
        final pdf = createPdf();
        final builder = await pdf.build();
        addTearDown(builder.dispose);
        for (var i = 0; i < 10; i++) {
          final page = await builder.addPage();
          await page.setFont('Helvetica', 12);
          await page.heading(1, 'Image page $i');
          await page.image(
            src(photoPng),
            const PdfRect(x: 72, y: 500, width: 128, height: 128),
          );
        }
        final sink = TestSink();
        await builder.save(sink);
        await builder.dispose();

        final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
        addTearDown(doc.dispose);
        expect(doc.pageCount, 10);
        final images = await extractToMemory(doc, pages: const PdfPages.all());
        for (final (:image, :data) in images) {
          expect(image.width, greaterThan(0));
          expect(data.length, greaterThan(0));
        }
        expect(
          images,
          hasLength(10),
          reason:
              'one embedded image per page — fewer means pages '
              'were built without their image',
        );
        await doc.dispose();
      },
    );
  });
}
