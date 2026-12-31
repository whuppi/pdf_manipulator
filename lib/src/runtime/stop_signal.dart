// A signal that cuts waits short, for a lane's end and a job's cancel.
//
// INTERNAL — used by the web lease.

import 'dart:async';

/// Stops waits: once [stop] has run, every wait in progress and every later
/// one answers at once.
///
/// `Future.any` against a future that lives as long as a lane or a job keeps
/// every value it raced: each loser holds the listener, and the listener
/// holds the winner's value. Here a wait registers a completer of its own and
/// removes it when it is done, so nothing outlives the wait.
class StopSignal {
  final Set<void Function()> _waiting = {};

  /// Whether [stop] has run.
  bool get stopped => _stopped;
  bool _stopped = false;

  /// Ends every wait. Idempotent.
  void stop() {
    if (_stopped) return;
    _stopped = true;
    for (final wake in _waiting.toList()) {
      wake();
    }
    _waiting.clear();
  }

  /// [work]'s value or error, or [onStop]'s value when [stop] comes first.
  Future<T> until<T>(Future<T> work, T Function() onStop) {
    final answer = Completer<T>();
    void wake() {
      if (!answer.isCompleted) answer.complete(onStop());
    }

    unawaited(
      work.then(
        (value) {
          _waiting.remove(wake);
          if (!answer.isCompleted) answer.complete(value);
        },
        onError: (Object error, StackTrace stack) {
          _waiting.remove(wake);
          if (!answer.isCompleted) answer.completeError(error, stack);
        },
      ),
    );
    if (_stopped) {
      wake();
    } else {
      _waiting.add(wake);
    }
    return answer.future;
  }

  /// How many waits are in progress. Tests read it.
  int get waits => _waiting.length;
}
