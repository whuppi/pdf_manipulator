// The slow boots a test provokes on purpose, set apart from the pool's count so
// that the check "no boot or drain outlasted its cover" judges the others.
// Nothing is reset: a slow transition from before or after stays counted.

import 'package:pdf_manipulator/src/runtime/pool.dart';
import 'package:test/test.dart';

/// Tallies the `booting` transitions that outlasted their cover while a test
/// ran the boots it provoked. The readers are the pool's counters.
class ProvokedSlowBoots {
  ProvokedSlowBoots({
    int Function()? boots,
    int Function()? slow,
    List<String> Function()? recent,
  }) : _boots = boots ?? (() => ExecutorPool.totalBoots),
       _slow = slow ?? (() => ExecutorPool.totalSlowTransitions),
       _recent =
           recent ??
           (() => [for (final t in ExecutorPool.recentSlowTransitions) '$t']);

  final int Function() _boots;
  final int Function() _slow;
  final List<String> Function() _recent;

  /// The slow boots set aside so far.
  int count = 0;

  /// The slow transitions no test provoked.
  int get unprovoked => _slow() - count;

  /// Runs [body], which makes its own boots slow on purpose, and sets aside
  /// the slow `booting` transitions it added: at most one for each boot it
  /// started. More fails the test here, since some of them are not its own.
  Future<void> during(Future<void> Function() body) async {
    final boots = _boots();
    final slow = _slow();
    await body();
    final added = _slow() - slow;
    final recent = _recent();
    if (added > recent.length) {
      fail('$added slow transitions in one test, too many to tell apart');
    }
    final booting = [
      for (final t in recent.sublist(recent.length - added))
        if (t.startsWith('booting')) t,
    ];
    final started = _boots() - boots;
    if (booting.length > started) {
      fail(
        'slow boots this test did not start: it started $started and these '
        'outlasted their cover: ${booting.join(', ')}',
      );
    }
    count += booting.length;
  }
}

/// The tally of the page's tests.
final provokedSlowBoots = ProvokedSlowBoots();
