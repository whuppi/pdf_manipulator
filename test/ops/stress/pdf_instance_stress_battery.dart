// CHARTER — scale only: the instance survives rapid open/dispose
// churn, parallel load across instances, and dispose-under-load.
// Dispose SEMANTICS live in the core instance battery.

import 'package:pdf_manipulator/pdf_manipulator.dart';
import 'package:test/test.dart';

import '../../fixtures/handwritten.dart';
import '../../harness/test_source_sink.dart';
import '../../harness/stress.dart';
import '../../harness/timeouts.dart';

void registerInstanceStressTests(Pdf Function() createPdf) {
  // The wall's own proof, on every row: an op that opens and extracts a tiny
  // PDF reads each of its bytes once, so it passes the counts of one such
  // run; the same op twice reads twice as much, and the wall fails it.
  group('stress harness', tags: 'stress', () {
    const once = TransportCounts(reads: 1, bytesRead: 329);

    Future<void> openAndExtract(Pdf pdf) async {
      final doc = await pdf.open(PdfInput(src(minimalPdf)));
      addTearDown(doc.dispose);
      await doc.extractText(MemorySink());
      await doc.dispose();
    }

    test(
      'an op that reads its source once passes the counts of once',
      () async {
        final pdf = createPdf();
        try {
          await expectTransport(
            'open and extract once',
            () => openAndExtract(pdf),
            transport: once,
          );
        } finally {
          await pdf.dispose();
        }
      },
      timeout: t(60),
    );

    test(
      'an op that reads its source twice fails the counts of once',
      () async {
        final pdf = createPdf();
        try {
          await expectLater(
            expectTransport('open and extract twice', () async {
              await openAndExtract(pdf);
              await openAndExtract(pdf);
            }, transport: once),
            throwsA(
              isA<TestFailure>().having(
                (e) => e.message,
                'message',
                contains('exactly as stated'),
              ),
            ),
          );
        } finally {
          await pdf.dispose();
        }
      },
      timeout: t(60),
    );
  });

  group('instance stress', tags: 'stress', () {
    stressTest(
      '100x rapid open/dispose cycles',
      web: const TransportCounts(reads: 100, bytesRead: 32900),
      native: const TransportCounts(reads: 100, bytesRead: 32900),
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

    stressTest(
      '100x rapid editor open/dispose cycles',
      web: const TransportCounts(reads: 100, bytesRead: 32900),
      native: const TransportCounts(reads: 100, bytesRead: 32900),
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

    stressTest(
      '10 rounds of parallel opens across 5 instances',
      web: const TransportCounts(reads: 50, bytesRead: 16450),
      native: const TransportCounts(reads: 50, bytesRead: 16450),
      // Five instances lease five executors at once; once the warm-up run has
      // booted them, a run finds them idle and boots none.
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

    stressTest(
      'interleaved doc+editor+sugar on same instance',
      web: const TransportCounts(
        reads: 80,
        bytesRead: 26320,
        writes: 40,
        bytesWritten: 19567,
      ),
      native: const TransportCounts(
        reads: 80,
        bytesRead: 26320,
        writes: 40,
        bytesWritten: 19567,
      ),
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

    stressTest(
      'dispose under load — open 10 docs then kill',
      web: const TransportCounts(reads: 10, bytesRead: 3290),
      native: const TransportCounts(reads: 10, bytesRead: 3290),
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
