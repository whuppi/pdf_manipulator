import 'package:pdf_manipulator/pdf_manipulator.dart';
import 'package:pdf_manipulator/src/runtime/pool.dart';
import 'package:test/test.dart';

import '../fixtures/handwritten.dart';
import 'test_source_sink.dart';
import 'timeouts.dart';

/// Registers a stress test with two separate checks.
///
/// The test timeout is a hang guard only. Speed is checked by
/// [expectWithinBudget], which compares [body] with a calibration run on
/// the same machine, interleaved with it.
///
/// What this wall can and cannot see: CI runners behind one label are
/// different CPUs, and a 1000-page op and the one-page calibration do not
/// scale alike across them, so a test's ratio moves up to about 2.5x between
/// honest runs. The budgets therefore catch an order-of-magnitude slowdown
/// and every change in structure (an executor booted, a reset failed), never
/// a 2x one. A 2x rise in the engine's work is caught by the cancel fuel wall
/// (`make test-fuel`), which counts the work itself and compares it with
/// tool/fuelprobe/totals.tsv.
///
/// [createPdf] supplies the calibration instance. Set [ownsPdf] when each
/// call returns a new instance, so the test disposes it afterwards. [boots]
/// is how many executors each run of [body] boots, exactly.
void stressTest(
  String name,
  Pdf Function() createPdf,
  Future<void> Function() body, {
  required double ratio,
  bool ownsPdf = false,
  int boots = 0,
}) {
  test(name, () async {
    final pdf = createPdf();
    try {
      await expectWithinBudget(
        name,
        body,
        pdf: pdf,
        ratio: ratio,
        boots: boots,
      );
    } finally {
      if (ownsPdf) await pdf.dispose();
    }
  }, timeout: t(60 * (_opSamples + 1)));
}

/// Timed runs of the op, after one untimed warm-up run.
const _opSamples = 5;

/// Runs [op] [_opSamples] times and fails when its fastest run took more than
/// [ratio] times the fastest calibration sample.
///
/// Noise only adds time to a fixed workload, so the minimum is the estimate,
/// on both sides alike: a stall of the machine or a GC lands in one sample
/// and is discarded. The op runs once untimed first, so first-call costs (a
/// lane's spin-up, a first open) never reach a timed sample. The calibration
/// is one fixed engine call through [pdf], open and extract `minimalPdf` 20
/// times, taken before every op sample, so a load that lasts slows both
/// sides alike. A fixed CPU loop is measured and printed: it tracks core
/// contention only, not engine-thread scheduling, so it does not divide.
///
/// The pool's counters are read across every timed op sample. An executor
/// boot inside the op is structure, not speed: each sample must boot exactly
/// [boots], so an op that starts booting every round fails on the count, which
/// has no noise. A failed reset or a slow transition is a defect, so those
/// stay zero.
Future<void> expectWithinBudget(
  String name,
  Future<void> Function() op, {
  required Pdf pdf,
  required double ratio,
  int boots = 0,
}) async {
  await op();

  final calSamples = <double>[];
  final opSamples = <double>[];
  final booted = <int>[];
  var cpuMs = 0.0;
  var resetFailures = 0;
  var slowTransitions = 0;
  for (var i = 0; i < _opSamples; i++) {
    final cal = await _calibrate(pdf);
    calSamples.addAll(cal.samples);
    if (cal.cpuMs > cpuMs) cpuMs = cal.cpuMs;

    final bootsBefore = ExecutorPool.totalBoots;
    final resetsBefore = ExecutorPool.totalResetFailures;
    final slowBefore = ExecutorPool.totalSlowTransitions;
    final sw = Stopwatch()..start();
    await op();
    sw.stop();
    opSamples.add(sw.elapsedMicroseconds / 1000);
    booted.add(ExecutorPool.totalBoots - bootsBefore);
    resetFailures += ExecutorPool.totalResetFailures - resetsBefore;
    slowTransitions += ExecutorPool.totalSlowTransitions - slowBefore;
  }
  final cal = await _calibrate(pdf);
  calSamples.addAll(cal.samples);

  double least(List<double> xs) => xs.reduce((a, b) => a < b ? a : b);
  String fmt(List<double> xs) => xs.map((s) => s.toStringAsFixed(1)).join('/');
  final opMs = least(opSamples);
  final calMs = least(calSamples);
  final observed = opMs / calMs;
  print(
    'PERF $name op=${opMs.toStringAsFixed(1)}ms '
    'cal=${calMs.toStringAsFixed(1)}ms '
    'ratio=${observed.toStringAsFixed(2)} budget=$ratio '
    'ops=${fmt(opSamples)} cals=${fmt(calSamples)} '
    'cpu=${cpuMs.toStringAsFixed(1)}ms boots=${booted.join('/')} '
    'resetFailures=$resetFailures slowTransitions=$slowTransitions',
  );
  expect(
    booted,
    everyElement(boots),
    reason: '$name: each run must boot exactly $boots executor(s)',
  );
  expect(
    resetFailures,
    0,
    reason: '$name: an executor reset failed during the op',
  );
  expect(
    slowTransitions,
    0,
    reason: '$name: an executor stayed booting or draining past coverFor',
  );
  expect(
    observed,
    lessThanOrEqualTo(ratio),
    reason:
        '$name: fastest op ${opMs.toStringAsFixed(1)} ms vs fastest '
        'calibration ${calMs.toStringAsFixed(1)} ms = '
        '${observed.toStringAsFixed(2)}x, over the $ratio x budget',
  );
}

class _Calibration {
  const _Calibration(this.samples, this.cpuMs);
  final List<double> samples;
  final double cpuMs;
}

Future<_Calibration> _calibrate(Pdf pdf) async {
  final cpu = Stopwatch()..start();
  var x = 0x2545F491;
  for (var i = 0; i < 2000000; i++) {
    x = (x * 1103515245 + 12345) & 0x7fffffff;
  }
  cpu.stop();
  // Reads the loop result so no compiler can drop the loop as dead code.
  if (x < 0) throw StateError('the loop masks x to a non-negative value');

  // The first run pays lane spin-up and first-open costs, so it is not timed.
  await _engineWorkload(pdf);
  final samples = <double>[];
  for (var i = 0; i < 3; i++) {
    final engine = Stopwatch()..start();
    await _engineWorkload(pdf);
    engine.stop();
    samples.add(engine.elapsedMicroseconds / 1000);
  }
  return _Calibration(samples, cpu.elapsedMicroseconds / 1000);
}

/// The calibration's fixed engine work, run once. Public for the harness's
/// own test, which times it against itself.
Future<void> calibrationWorkload(Pdf pdf) => _engineWorkload(pdf);

Future<void> _engineWorkload(Pdf pdf) async {
  for (var i = 0; i < 20; i++) {
    final doc = await pdf.open(PdfInput(src(minimalPdf)));
    addTearDown(doc.dispose);
    await doc.extractText(MemorySink());
    await doc.dispose();
  }
}
