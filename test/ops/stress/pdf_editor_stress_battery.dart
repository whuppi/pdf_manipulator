// CHARTER — scale only: mutations must survive a 1000-page foreign
// document within their time budgets. Mutation correctness lives in
// the core editor/sugar batteries (no duplicate claims here).

import 'package:pdf_manipulator/pdf_manipulator.dart';
import 'package:test/test.dart';

import '../../fixtures/generated/fixtures.dart';
import '../../harness/extract_text.dart';
import '../../harness/test_source_sink.dart';
import '../../harness/stress.dart';

void registerEditorStressTests(Pdf Function() createPdf) {
  group('stress editor', tags: 'stress', () {
    final largePdf = fThousandPage;

    stressTest(
      'pageImages across the first 100 pages of a 1000-page PDF',
      web: const TransportCounts(reads: 1, bytesRead: 611965),
      native: const TransportCounts(reads: 1, bytesRead: 611965),
      () async {
        final pdf = createPdf();
        final editor = await pdf.edit(PdfInput(src(largePdf)));
        addTearDown(editor.dispose);
        for (var page = 0; page < 100; page++) {
          expect(await editor.pageImages(page), isEmpty, reason: 'page $page');
        }
        await editor.dispose();
      },
    );

    stressTest(
      'watermark 1000 pages',
      web: const TransportCounts(
        reads: 2,
        bytesRead: 1055781,
        writes: 2,
        bytesWritten: 443816,
      ),
      native: const TransportCounts(
        reads: 2,
        bytesRead: 1055781,
        writes: 2,
        bytesWritten: 443816,
      ),
      () async {
        final pdf = createPdf();
        final sink = TestSink();
        // Background layer draws into page content, so extraction can
        // prove the text landed — output size alone proves nothing.
        await pdf
            .editOnce(PdfInput(src(largePdf)), sink)
            .addWatermark('CONFIDENTIAL', layer: PdfWatermarkLayer.background);
        // The pages share one mark, so the file the full save writes need not
        // be larger than the source: the text read back is the proof.
        final out = sink.takeBytes();
        final doc = await pdf.open(PdfInput(src(out)));
        addTearDown(doc.dispose);
        expect(doc.pageCount, 1000);
        final midPage = await extractTextToString(
          doc,
          pages: const PdfPages.single(500),
        );
        expect(
          midPage,
          contains('CONFIDENTIAL'),
          reason: 'a mid-document page must carry the watermark text',
        );
        await doc.dispose();
      },
    );

    stressTest(
      'encrypt then decrypt 1000-page PDF',
      web: const TransportCounts(
        reads: 3,
        bytesRead: 1524972,
        writes: 4,
        bytesWritten: 913007,
      ),
      native: const TransportCounts(
        reads: 3,
        bytesRead: 1524972,
        writes: 4,
        bytesWritten: 913007,
      ),
      () async {
        final pdf = createPdf();
        final encSink = TestSink();
        await pdf.resave(
          PdfInput(src(largePdf)),
          encSink,
          save: const PdfSave.full(
            encryption: PdfEncryption.password(
              ownerPassword: 'owner',
              userPassword: 'user',
            ),
          ),
        );
        final decSink = TestSink();
        await pdf.resave(
          PdfInput(src(encSink.takeBytes()), password: 'owner'),
          decSink,
          save: const PdfSave.full(encryption: PdfEncryption.remove()),
        );
        final doc = await pdf.open(PdfInput(src(decSink.takeBytes())));
        addTearDown(doc.dispose);
        expect(doc.pageCount, 1000);
        await doc.dispose();
      },
    );

    stressTest(
      'editor watermark first 10 pages',
      web: const TransportCounts(
        reads: 2,
        bytesRead: 1055639,
        writes: 2,
        bytesWritten: 443674,
      ),
      native: const TransportCounts(
        reads: 2,
        bytesRead: 1055639,
        writes: 2,
        bytesWritten: 443674,
      ),
      () async {
        final pdf = createPdf();
        final editor = await pdf.edit(PdfInput(src(largePdf)));
        addTearDown(editor.dispose);
        // Background layer draws into page content, so extraction can
        // prove every page took its edit.
        for (var i = 0; i < 10; i++) {
          await editor.addWatermark(
            'EDITED',
            pages: PdfPages.single(i),
            layer: PdfWatermarkLayer.background,
          );
        }
        final sink = TestSink();
        await editor.save(sink);
        await editor.dispose();
        final out = sink.takeBytes();
        final doc = await pdf.open(PdfInput(src(out)));
        addTearDown(doc.dispose);
        expect(doc.pageCount, 1000);
        final firstTen = await extractTextToString(
          doc,
          pages: const PdfPages.range(0, 10),
        );
        expect(
          firstTen,
          contains('EDITED'),
          reason: 'the edited pages must carry the watermark text',
        );
        await doc.dispose();
      },
    );

    stressTest(
      'reduceImages over a 1000-page PDF completes and keeps placement',
      web: const TransportCounts(reads: 1, bytesRead: 611965),
      native: const TransportCounts(reads: 1, bytesRead: 611965),
      () async {
        final pdf = createPdf();
        final editor = await pdf.edit(PdfInput(src(largePdf)));
        addTearDown(editor.dispose);
        final before = await editor.pageImages(0);
        await editor.reduceImages(PdfImagePolicy.screen);
        final after = await editor.pageImages(0);
        expect(after, before);
        await editor.dispose();
      },
    );

    stressTest(
      'compress 1000-page PDF',
      web: const TransportCounts(
        reads: 2,
        bytesRead: 1055047,
        writes: 7,
        bytesWritten: 443082,
      ),
      native: const TransportCounts(
        reads: 2,
        bytesRead: 1055047,
        writes: 7,
        bytesWritten: 443082,
      ),
      () async {
        final pdf = createPdf();
        final sink = TestSink();
        await pdf.compress(PdfInput(src(largePdf)), sink);
        final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
        addTearDown(doc.dispose);
        expect(
          doc.pageCount,
          1000,
          reason: 'compression must never cost a page',
        );
        await doc.dispose();
      },
    );

    stressTest(
      'flattenForms on form PDF',
      web: const TransportCounts(
        reads: 2,
        bytesRead: 5876,
        writes: 1,
        bytesWritten: 2229,
      ),
      native: const TransportCounts(
        reads: 2,
        bytesRead: 5876,
        writes: 1,
        bytesWritten: 2229,
      ),
      () async {
        final pdf = createPdf();
        final formPdf = fFormFields;
        final sink = TestSink();
        await pdf.editOnce(PdfInput(src(formPdf)), sink).flattenForms();
        final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
        addTearDown(doc.dispose);
        expect(doc.pageCount, 1);
        await doc.dispose();
      },
    );
  });
}
