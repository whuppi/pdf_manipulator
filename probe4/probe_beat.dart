import 'dart:async';

import 'package:flutter/scheduler.dart';

int _frames = 0;
bool _counting = false;
final _clock = Stopwatch();

/// One line in logcat, past the test's own zone, with what the scheduler holds.
void probeSay(String what) {
  final b = SchedulerBinding.instance;
  Zone.root.print('PROBE $what | scheduled=${b.hasScheduledFrame} '
      'phase=${b.schedulerPhase.name} framesEnabled=${b.framesEnabled} '
      'lifecycle=${b.lifecycleState?.name} frames=$_frames');
}

/// Runs [body] between BEGIN and END lines, with a line every 5 s from a timer
/// of the root zone: the lines stop only when the isolate itself is blocked.
Future<void> probed(String tag, Future<void> Function() body) async {
  if (!_counting) {
    _counting = true;
    SchedulerBinding.instance.addPersistentFrameCallback((_) {
      if (++_frames == 1) {
        probeSay('FIRST FRAME ${_clock.elapsedMilliseconds} ms after BEGIN');
      }
    });
  }
  var beats = 0;
  final timer = Zone.root.run(
    () => Timer.periodic(
      const Duration(seconds: 5),
      (_) => probeSay('$tag beat ${++beats}'),
    ),
  );
  _clock.start();
  probeSay('$tag BEGIN');
  try {
    await body();
    probeSay('$tag END');
  } finally {
    timer.cancel();
  }
}

int get probeFrames => _frames;
