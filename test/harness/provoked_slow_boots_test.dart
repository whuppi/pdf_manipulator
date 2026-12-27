import 'package:test/test.dart';

import 'provoked_slow_boots.dart';

/// Counters a test moves by hand, as a pool would.
class _Pool {
  int boots = 0;
  final slow = <String>[];

  late final tally = ProvokedSlowBoots(
    boots: () => boots,
    slow: () => slow.length,
    recent: () => slow,
  );

  Future<void> run({int started = 0, List<String> recorded = const []}) async {
    boots += started;
    slow.addAll(recorded);
  }
}

const _booting = 'booting after 10148 ms';

void main() {
  test('a slow boot the test started is set aside', () async {
    final pool = _Pool();
    await pool.tally.during(() => pool.run(started: 1, recorded: [_booting]));
    expect(pool.tally.count, 1);
    expect(pool.tally.unprovoked, 0);
  });

  test('a slow boot from before it stays counted', () async {
    final pool = _Pool()..slow.add(_booting);
    await pool.tally.during(() => pool.run(started: 1, recorded: [_booting]));
    expect(pool.tally.unprovoked, 1);
  });

  test('a slow drain or reset in the window stays counted', () async {
    final pool = _Pool();
    await pool.tally.during(
      () =>
          pool.run(started: 1, recorded: ['draining after 10001 ms', _booting]),
    );
    expect(pool.tally.count, 1);
    expect(pool.tally.unprovoked, 1);
  });

  test('more slow boots than the test started fail it, by name', () async {
    final pool = _Pool();
    await expectLater(
      pool.tally.during(
        () => pool.run(
          started: 1,
          recorded: ['booting after 12000 ms', _booting],
        ),
      ),
      throwsA(
        isA<TestFailure>().having(
          (e) => e.message,
          'message',
          allOf(contains('started 1'), contains('booting after 12000 ms')),
        ),
      ),
    );
    expect(pool.tally.count, 0);
  });
}
