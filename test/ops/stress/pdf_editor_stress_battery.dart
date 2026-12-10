// CHARTER — scale only: mutations must survive a 1000-page foreign
// document within their time budgets. Mutation correctness lives in
// the core editor/sugar batteries (no duplicate claims here).

import 'package:pdf_manipulator/pdf_manipulator.dart';
import 'package:test/test.dart';

import '../../fixtures/generated/fixtures.dart';
import '../../harness/extract_text.dart';
import '../../harness/test_source_sink.dart';
import '../../harness/perf.dart';
import '../../harness/timeouts.dart';

void registerEditorStressTests(Pdf Function() createPdf) {
  group('stress editor', tags: 'stress', () {
    final largePdf = fThousandPage;

    // Worst ratio over 10 CI runs on every row: 8.68 (Linux (ubuntu-x64)). Budget: twice that.
    stressTest(
      'pageImages across the first 100 pages of a 1000-page PDF',
      createPdf,
      ratio: 17.4,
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

    // Worst ratio over 10 CI runs on every row: 573.73 (Linux (ubuntu-x64)). Budget: twice that.
    stressTest('watermark 1000 pages', createPdf, ratio: 1147.5, () async {
      final pdf = createPdf();
      final sink = TestSink();
      // Background layer draws into page content, so extraction can
      // prove the text landed — output size alone proves nothing.
      await pdf
          .editOnce(PdfInput(src(largePdf)), sink)
          .addWatermark('CONFIDENTIAL', layer: PdfWatermarkLayer.background);
      final out = sink.takeBytes();
      expect(out.length, greaterThan(largePdf.length));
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
    });

    // A watermark rewrites the content of every page, and the engine walks the
    // streams of the source from its last page to its first. The source is ten
    // 64 KiB blocks: 40 reads leaves four times that, where the reader that
    // kept one window asked more than a thousand times.
    test('watermark of 1000 pages reads the source in a few trips', () async {
      var reads = 0;
      final pdf = createPdf();
      await pdf
          .editOnce(
            PdfInput(TestSource(largePdf, onRead: (_, _) => reads++)),
            TestSink(),
          )
          .addWatermark('CONFIDENTIAL', layer: PdfWatermarkLayer.background);
      expect(reads, lessThanOrEqualTo(40));
    }, timeout: t(120));

    // Worst ratio over 10 CI runs on every row: 35.67 (Linux (ubuntu-x64)). Budget: twice that.
    stressTest(
      'encrypt then decrypt 1000-page PDF',
      createPdf,
      ratio: 71.4,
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

    // Worst ratio over 10 CI runs on every row: 90.09 (macOS (macos-arm64)). Budget: twice that.
    stressTest(
      'editor watermark first 10 pages',
      createPdf,
      ratio: 180.2,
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

    // Worst ratio over 10 CI runs on every row: 24.63 (macOS (macos-arm64)). Budget: twice that.
    stressTest(
      'reduceImages over a 1000-page PDF completes and keeps placement',
      createPdf,
      ratio: 49.3,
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

    // Worst ratio over 10 CI runs on every row: 47.20 (Linux (ubuntu-x64)). Budget: twice that.
    stressTest('compress 1000-page PDF', createPdf, ratio: 94.4, () async {
      final pdf = createPdf();
      final sink = TestSink();
      await pdf.compress(PdfInput(src(largePdf)), sink);
      final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
      addTearDown(doc.dispose);
      expect(doc.pageCount, 1000, reason: 'compression must never cost a page');
      await doc.dispose();
    });

    // Worst ratio over 10 CI runs on every row: 0.36 (Linux (ubuntu-x64)). Budget: twice that.
    stressTest('flattenForms on form PDF', createPdf, ratio: 0.8, () async {
      final pdf = createPdf();
      final formPdf = fFormFields;
      final sink = TestSink();
      await pdf.editOnce(PdfInput(src(formPdf)), sink).flattenForms();
      final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
      addTearDown(doc.dispose);
      expect(doc.pageCount, 1);
      await doc.dispose();
    });
  });
}
