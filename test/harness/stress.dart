import 'package:pdf_manipulator/src/runtime/pool.dart';
import 'package:test/test.dart';

import 'test_source_sink.dart';
import 'timeouts.dart';

/// Registers a stress test: [body] runs on a large document, and what crosses
/// the transport while it runs is stated exactly: by [web] in a browser (the
/// same in every I/O mode) and by [native] on the VM, where the engine reads
/// its source through a smaller cache and so reads more.
///
/// The test timeout is a hang guard only; nothing here is timed. A clock on a
/// shared runner moves by a factor of two or more between honest runs, so a
/// budget wide enough never to fail on noise cannot see a slowdown of less
/// than an order of magnitude. What this wall counts has no noise: the reads
/// the engine makes of its source and the writes it makes to its sink are a
/// function of the input alone. The engine's own work is counted by the cancel
/// fuel wall (`make test-fuel`) and its memory by the memory wall
/// (`make test-memory`); this counts what leaves and enters the engine.
///
/// [boots] is how many executors each run of [body] boots, exactly.
void stressTest(
  String name,
  Future<void> Function() body, {
  required TransportCounts web,
  required TransportCounts native,
  int boots = 0,
}) {
  test(
    name,
    () => expectTransport(
      name,
      body,
      transport: _inBrowser ? web : native,
      boots: boots,
    ),
    timeout: t(60 * (_samples + 1)),
  );
}

const _inBrowser = bool.fromEnvironment('dart.library.js_interop');

/// Runs of the op that are counted, after one that is not.
const _samples = 2;

/// Runs [op] once uncounted, then [_samples] times, and fails unless every
/// counted run crossed the transport exactly as [transport] says.
///
/// The first run takes the first-call costs (a lane's spin-up, a first open),
/// so each counted run starts from the same state. The pool's counters are
/// read across every counted run: an executor boot inside the op is structure,
/// so each run must boot exactly [boots], and a failed reset or a slow
/// transition is a defect, so those stay zero.
Future<void> expectTransport(
  String name,
  Future<void> Function() op, {
  required TransportCounts transport,
  int boots = 0,
}) async {
  await op();

  final seen = <TransportCounts>[];
  final booted = <int>[];
  var resetFailures = 0;
  var slowTransitions = 0;
  for (var i = 0; i < _samples; i++) {
    final bootsBefore = ExecutorPool.totalBoots;
    final resetsBefore = ExecutorPool.totalResetFailures;
    final slowBefore = ExecutorPool.totalSlowTransitions;
    Transport.reset();
    await op();
    seen.add(Transport.snapshot);
    booted.add(ExecutorPool.totalBoots - bootsBefore);
    resetFailures += ExecutorPool.totalResetFailures - resetsBefore;
    slowTransitions += ExecutorPool.totalSlowTransitions - slowBefore;
  }

  printOnFailure('STRESS $name boots=${booted.join('/')} seen=$seen');
  expect(
    seen,
    everyElement(transport),
    reason: '$name: every run must cross the transport exactly as stated',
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
}
