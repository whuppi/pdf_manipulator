// A StopSignal cuts a wait short and keeps nothing of the values it saw.

@TestOn('vm')
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:pdf_manipulator/src/runtime/stop_signal.dart';
import 'package:test/test.dart';

/// Allocates until the collector has run over the earlier values.
Future<void> _collect() async {
  for (var i = 0; i < 40; i++) {
    final garbage = List.generate(16, (_) => Uint8List(1 << 20));
    expect(garbage, hasLength(16));
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  test('1000 waits leave none of their values reachable', () async {
    final signal = StopSignal();
    final values = <WeakReference<Uint8List>>[];
    Future<void> waitOnce() async {
      final value = await signal.until<Uint8List?>(
        Future(() => Uint8List(1 << 20)),
        () => null,
      );
      values.add(WeakReference(value!));
    }

    for (var i = 0; i < 1000; i++) {
      await waitOnce();
    }
    await _collect();
    expect(values, hasLength(1000));
    // The collector is free to keep the last few, never a share that grows
    // with the number of waits.
    expect(values.where((w) => w.target != null).length, lessThan(5));
    expect(signal.waits, 0);
  });

  test('stop ends a wait in progress and every later one', () async {
    final signal = StopSignal();
    final never = Completer<int>();
    final waiting = signal.until(never.future, () => -1);
    signal.stop();
    signal.stop();
    expect(await waiting, -1);
    expect(await signal.until(never.future, () => -2), -2);
    expect(signal.waits, 0);
  });

  test('the value or the error of the work wins before a stop', () async {
    final signal = StopSignal();
    expect(await signal.until(Future.value(3), () => -1), 3);
    await expectLater(
      signal.until<int>(Future.error(StateError('x')), () => -1),
      throwsStateError,
    );
    expect(signal.waits, 0);
  });

  test('a work that fails after a stop raises nothing', () async {
    final signal = StopSignal();
    final work = Completer<int>();
    final waiting = signal.until(work.future, () => -1);
    signal.stop();
    expect(await waiting, -1);
    work.completeError(StateError('late'));
    await Future<void>.delayed(Duration.zero);
  });
}
