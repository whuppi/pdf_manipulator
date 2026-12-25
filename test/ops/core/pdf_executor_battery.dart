// CHARTER — this battery alone proves what an executor carries from one
// owner to the next: the keep line retires an executor whose engine peaked
// past it and a fresh one boots, the engine heap an idle executor reports
// does not grow with use, and the fonts one instance was configured with do
// not reach the instance that gets the same executor after it. It drives the
// real executors of the platform under test through a pool and a Router.

import 'dart:async';
import 'dart:typed_data';

import 'package:pdf_manipulator/pdf_manipulator.dart';
import 'package:pdf_manipulator/src/bridge/protocol/binary_codec.dart' as bin;
import 'package:pdf_manipulator/src/bridge/protocol/font_codec.dart';
import 'package:pdf_manipulator/src/runtime/host.dart';
import 'package:pdf_manipulator/src/runtime/lane.dart';
import 'package:pdf_manipulator/src/runtime/pool.dart';
import 'package:pdf_manipulator/src/runtime/router.dart';
import 'package:pdf_manipulator/src/runtime/wire_peek.dart';
import 'package:test/test.dart';

import '../../fixtures/handwritten.dart';
import '../../fixtures/subset_fallback_font.dart';
import '../../harness/extract_text.dart';
import '../../harness/test_source_sink.dart';
import '../../harness/timeouts.dart';

/// A host that keeps the real executors it boots, so the test reads their
/// heap.
class _TrackingHost implements ExecutorBooter {
  _TrackingHost(this._inner);

  final ExecutorBooter _inner;
  final executors = <Executor>[];

  @override
  Future<PdfIoMode> resolveMode() => _inner.resolveMode();

  @override
  int get defaultConcurrency => _inner.defaultConcurrency;

  @override
  String get poolKey => _inner.poolKey;

  @override
  bool get warmsAtCreation => _inner.warmsAtCreation;

  @override
  Future<Executor> boot() async {
    final executor = await _inner.boot();
    executors.add(executor);
    return executor;
  }
}

Uint8List _open(int length) =>
    bin.encodeRequest('open', {'sourceLength': length, 'password': null});

Uint8List _info(int handle) =>
    bin.encodeRequest('pageInfo', {'handleId': handle, 'pageIndices': <int>[]});

Uint8List _dispose(int handle) =>
    bin.encodeRequest('docDispose', {'handleId': handle});

/// The field name of the form the flatten proof fills.
const _fieldName = 'Prüfstraße und Hausnr';

/// A figure read twice must agree within this many bytes.
const _flatBytes = 64 * 1024;

void registerExecutorTests(
  Pdf Function({PdfFonts fonts}) createPdf, {
  PdfConfig? Function()? config,

  /// The worker's WASM linear memory, on the platform that has one.
  int? Function(Executor executor)? memBytes,
}) {
  group('executors', () {
    late _TrackingHost host;
    late ExecutorPool pool;
    late Router router;

    void make({int? keepBytes}) {
      host = _TrackingHost(createBooter(config: config?.call()));
      pool = keepBytes == null
          ? ExecutorPool(host: host)
          : ExecutorPool(host: host, keepBytes: keepBytes);
      router = Router(pool: pool, maxLanes: 1);
    }

    /// Every executor the pool holds is idle: the lane that used the last
    /// one has been reset or retired.
    Future<void> settle() async {
      final deadline = DateTime.now().add(const Duration(seconds: 10));
      while (pool.liveCount != pool.idleCount) {
        if (DateTime.now().isAfter(deadline)) {
          fail('the pool never took its executors back');
        }
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    }

    Future<void> booted() async {
      pool.prewarm();
      while (pool.idleCount == 0) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    }

    /// One small op on one fixture: open it, read it, dispose it. Returns
    /// the heap the executor reports while the document is open.
    Future<int> cycle() async {
      final source = src(minimalPdf);
      final opened = await router.execute(
        _open(source.length),
        sources: [source],
        keepSources: {0},
      );
      bin.decodeResponse(opened.bytes);
      final handle = peekResponseHandleId(opened.bytes)!;
      await router.execute(_info(handle));
      final open = host.executors.last.heapBytes;
      await router.execute(_dispose(handle));
      for (final resource in opened.resourceIds.values) {
        await router.releaseSource(resource);
      }
      return open;
    }

    tearDown(() async {
      await router.dispose();
      pool.dispose();
    });

    test('an executor whose engine peaked past the keep line is retired and '
        'a fresh one boots', () async {
      make(keepBytes: 1);
      await booted();
      final boots = ExecutorPool.totalBoots;

      final open = await cycle();
      expect(open, greaterThan(0), reason: 'an op that allocates reports it');
      await settle();
      expect(pool.liveCount, 0, reason: 'the executor was kept');
      expect(ExecutorPool.totalBoots, boots, reason: 'no one asked yet');

      await cycle();
      await settle();
      expect(
        ExecutorPool.totalBoots - boots,
        1,
        reason: 'the next op did not boot a fresh executor',
      );
    }, timeout: t(10));

    test('an instance with fonts gives back a lane that peaked past the keep '
        'line', () async {
      host = _TrackingHost(createBooter(config: config?.call()));
      pool = ExecutorPool(host: host, keepBytes: 1);
      router = Router(
        pool: pool,
        maxLanes: 1,
        fontsPrelude: () => encodeFonts(
          PdfFonts(fallbacks: [PdfFont(src(subsetCjkFallbackFont))]),
        ),
      );
      for (var call = 0; call < 2; call++) {
        await cycle();
        await settle();
        expect(pool.liveCount, 0, reason: 'call $call: the lane was kept');
      }
    }, timeout: t(20));

    test('an executor under the keep line serves the next op', () async {
      make();
      await booted();
      final boots = ExecutorPool.totalBoots;

      await cycle();
      await settle();
      await cycle();
      await settle();
      expect(ExecutorPool.totalBoots, boots);
      expect(pool.liveCount, 1);
    }, timeout: t(10));

    test('a drain plus reset takes a tenth of the cover at most', () async {
      // kCoverFor is set from this measurement: its doc comment carries the
      // slowest figure seen on each runner.
      make();
      await booted();
      final finished = <int>[];
      final inFlight = <int>[];
      for (var i = 0; i < 30; i++) {
        for (final midFlight in [false, true]) {
          final lease = await pool.acquire().lease;
          final source = src(minimalPdf);
          final job = lease.lane.submit(
            Job(
              jobId: 1,
              request: _open(source.length),
              sources: [source],
              sinks: const [],
              keepSources: const {},
            ),
          );
          if (!midFlight) await job;
          final clock = Stopwatch()..start();
          await pool.release(lease);
          (midFlight ? inFlight : finished).add(clock.elapsedMilliseconds);
          await job;
        }
      }
      final slowest = [
        ...finished,
        ...inFlight,
      ].reduce((a, b) => a > b ? a : b);
      printOnFailure('drain+reset ms, job finished: $finished');
      printOnFailure('drain+reset ms, job in flight: $inFlight');
      printOnFailure('slowest: $slowest ms');
      expect(
        slowest,
        lessThan(kCoverFor.inMilliseconds ~/ 10),
        reason: 'a drain plus reset came within a tenth of the cover',
      );
      expect(ExecutorPool.totalSlowTransitions, 0);
    }, timeout: t(60));

    test('the heap an idle executor reports does not grow over fifty cycles '
        'with a dispose every ten', () async {
      make();
      final idle = <int>[];
      final mem = <int?>[];
      for (var i = 1; i <= 50; i++) {
        await cycle();
        await settle();
        final executor = host.executors.single;
        idle.add(executor.heapBytes);
        mem.add(memBytes?.call(executor));
        if (i % 10 == 0 && i < 50) {
          await router.dispose();
          router = Router(pool: pool, maxLanes: 1);
        }
      }
      printOnFailure('idle heap by cycle: $idle');
      printOnFailure('mem by cycle: $mem');
      expect(host.executors, hasLength(1), reason: 'the executor was replaced');
      final settled = idle[10];
      for (var i = 10; i < 50; i++) {
        expect(
          (idle[i] - settled).abs(),
          lessThanOrEqualTo(_flatBytes),
          reason: 'cycle ${i + 1} reports ${idle[i]}, cycle 11 $settled',
        );
      }
      if (mem[9] != null) {
        expect(mem[49], mem[9], reason: 'the worker grew after cycle 10');
      }
    }, timeout: t(30));
  });

  group('executors across instances', () {
    /// Fills the form with a CJK value, flattens it and reads the result.
    Future<String> flattened(Pdf pdf) async {
      final editor = await pdf.edit(PdfInput(src(formUtf16NamePdf)));
      addTearDown(editor.dispose);
      await editor
          .field(_fieldName)
          .setValue(PdfFormFieldValue.text('東京都渋谷区 123'));
      await editor.flattenForms();
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
      final doc = await pdf.open(PdfInput(src(sink.takeBytes())));
      addTearDown(doc.dispose);
      final text = await extractTextToString(doc, pages: const PdfPages.all());
      await doc.dispose();
      return text;
    }

    test('the fonts one instance was configured with do not reach the next '
        'instance', () async {
      final a = createPdf(
        fonts: PdfFonts(fallbacks: [PdfFont(src(subsetCjkFallbackFont))]),
      );
      expect(
        await flattened(a),
        contains('東京都渋谷区'),
        reason: 'the fonts did not reach their own instance',
      );
      await a.dispose();

      // No font of its own draws the value, so its flatten refuses it.
      // Registered before the editor's teardown, so it runs after it.
      final b = createPdf();
      addTearDown(b.dispose);
      await expectLater(flattened(b), throwsA(isA<PdfFontMissing>()));
    }, timeout: t(10));

    test(
      'two live instances with different fonts each bake their own',
      () async {
        final a = createPdf(
          fonts: PdfFonts(fallbacks: [PdfFont(src(subsetCjkFallbackFont))]),
        );
        final b = createPdf();
        addTearDown(a.dispose);
        addTearDown(b.dispose);
        // Interleaved while both are alive, so an env shared by the process
        // shows in whichever instance asks second.
        for (var i = 0; i < 2; i++) {
          final fromA = await flattened(a);
          await expectLater(
            flattened(b),
            throwsA(isA<PdfFontMissing>()),
            reason:
                'round $i: b drew with the font of a live instance beside it',
          );
          expect(
            fromA,
            contains('東京都渋谷区'),
            reason: 'round $i: a lost its font',
          );
        }
      },
      timeout: t(20),
    );
  });
}
