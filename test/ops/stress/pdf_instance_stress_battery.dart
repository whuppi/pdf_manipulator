// CHARTER — scale only: the instance survives rapid open/dispose
// churn, parallel load across instances, and dispose-under-load.
// Dispose SEMANTICS live in the core instance battery.

import 'package:pdf_manipulator/pdf_manipulator.dart';
import 'package:test/test.dart';

import '../../fixtures/handwritten.dart';
import '../../harness/test_source_sink.dart';
import '../../harness/perf.dart';
import '../../harness/timeouts.dart';

void registerInstanceStressTests(Pdf Function() createPdf) {
  // The wall's own proof, on every row: an op that IS the calibration work,
  // k times over, measures about k. Under the budget it passes; well over
  // it the wall fails. A harness that picked the wrong sample, or divided
  // the wrong way, breaks one of the two.
  group('perf harness', tags: 'stress', () {
    test('an op equal to the calibration passes a budget of 3', () async {
      final pdf = createPdf();
      try {
        await expectWithinBudget(
          'calibration x1',
          () => calibrationWorkload(pdf),
          pdf: pdf,
          ratio: 3,
        );
      } finally {
        await pdf.dispose();
      }
    }, timeout: t(60));

    test('an op of eight calibrations fails a budget of 3', () async {
      final pdf = createPdf();
      try {
        await expectLater(
          expectWithinBudget(
            'calibration x8',
            () async {
              for (var i = 0; i < 8; i++) {
                await calibrationWorkload(pdf);
              }
            },
            pdf: pdf,
            ratio: 3,
          ),
          throwsA(
            isA<TestFailure>().having(
              (e) => e.message,
              'message',
              contains('over the 3'),
            ),
          ),
        );
      } finally {
        await pdf.dispose();
      }
    }, timeout: t(120));
  });

  group('instance stress', tags: 'stress', () {
    // Worst ratio over 10 CI runs on every row: 5.96 (Web (macos-arm64) [P] Atomics). Budget: twice that.
    stressTest(
      '100x rapid open/dispose cycles',
      createPdf,
      ratio: 12,
      ownsPdf: true,
      () async {
        final pdf = createPdf();
        for (var i = 0; i < 100; i++) {
          final doc = await pdf.open(PdfInput(src(minimalPdf)));
          addTearDown(doc.dispose);
          expect(doc.pageCount, 1);
          await doc.dispose();
        }
        await pdf.dispose();
      },
    );

    // Worst ratio over 10 CI runs on every row: 6.74 (Web (macos-arm64) [P] Atomics). Budget: twice that.
    stressTest(
      '100x rapid editor open/dispose cycles',
      createPdf,
      ratio: 13.5,
      ownsPdf: true,
      () async {
        final pdf = createPdf();
        for (var i = 0; i < 100; i++) {
          final ed = await pdf.edit(PdfInput(src(minimalPdf)));
          addTearDown(ed.dispose);
          expect(await ed.pageCount(), 1);
          await ed.dispose();
        }
        await pdf.dispose();
      },
    );

    // Worst ratio over 10 CI runs on every row: 2.73 (macOS (macos-arm64)). Budget: twice that.
    stressTest(
      '10 rounds of parallel opens across 5 instances',
      createPdf,
      ratio: 5.5,
      ownsPdf: true,
      // Five instances lease five executors at once; the pool keeps at most
      // kMaxIdleExecutors (4) idle, so the fifth boots on every run.
      boots: 1,
      () async {
        final instances = List.generate(5, (_) => createPdf());
        for (var round = 0; round < 10; round++) {
          final docs = await Future.wait(
            instances.map((pdf) => pdf.open(PdfInput(src(minimalPdf)))),
          );
          for (final doc in docs) {
            expect(doc.pageCount, 1);
            await doc.dispose();
          }
        }
        for (final pdf in instances) {
          await pdf.dispose();
        }
      },
    );

    // Worst ratio over 10 CI runs on every row: 6.77 (macOS (macos-arm64)). Budget: twice that.
    stressTest(
      'interleaved doc+editor+sugar on same instance',
      createPdf,
      ratio: 13.6,
      ownsPdf: true,
      () async {
        final pdf = createPdf();
        for (var i = 0; i < 20; i++) {
          final doc = await pdf.open(PdfInput(src(minimalPdf)));
          addTearDown(doc.dispose);
          expect(doc.pageCount, 1);
          await doc.dispose();

          final ed = await pdf.edit(PdfInput(src(minimalPdf)));
          addTearDown(ed.dispose);
          await ed.setMetadata(
            (await ed.metadata()).copyWith(title: 'round $i'),
          );
          final sink = TestSink();
          await ed.save(sink);
          await ed.dispose();

          final sink2 = TestSink();
          await pdf.merge([
            PdfInput(src(minimalPdf)),
            PdfInput(src(minimalPdf)),
          ], sink2);
        }
        await pdf.dispose();
      },
    );

    // Worst ratio over 10 CI runs on every row: 0.40 (Web (macos-arm64) [P] JSPI). Budget: twice that.
    stressTest(
      'dispose under load — open 10 docs then kill',
      createPdf,
      ratio: 0.8,
      ownsPdf: true,
      () async {
        final pdf = createPdf();
        final docs = <PdfDocument>[];
        for (var i = 0; i < 10; i++) {
          docs.add(await pdf.open(PdfInput(src(minimalPdf))));
        }
        await pdf.dispose();
      },
    );
  });
}
