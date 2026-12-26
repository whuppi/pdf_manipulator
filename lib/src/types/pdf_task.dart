// PdfTask — a cancellable engine operation.
//
// Every engine method returns a PdfTask instead of a bare Future.
// It IS a Future (awaitable, then-able, zero migration pain) plus
// one verb: cancel().
//
// Unhandled-error rules (load-bearing):
//   - A cancelled outcome (PdfCancelled) is a normal lifecycle event
//     — task.cancel(), pdf.dispose() mid-flight. It must NEVER
//     surface as an unhandled zone error when the caller
//     fired-and-forgot the task.
//   - A real failure on a fire-and-forgotten task must STAY loud:
//     it is re-raised into the zone so it is never silently lost.
//   - An awaited task behaves exactly like a Future: the awaiter
//     receives every error, the zone receives none.

import 'dart:async';

import 'package:meta/meta.dart';

import 'package:pdf_manipulator/src/types/cancel_hook.dart';
import 'package:pdf_manipulator/src/types/errors.dart';

// Multi-step composers (sugar ops) reach CancelHook through this
// file so they never import the runtime layer directly.
export 'package:pdf_manipulator/src/types/cancel_hook.dart' show CancelHook;

/// A running engine operation: awaitable like a [Future], cancellable
/// with [cancel].
///
/// ```dart
/// final task = pdf.read(source, (doc) => doc.extractText(sink));
/// task.cancel();          // soft-cancel — idempotent
/// await task;             // → throws PdfCancelled
/// ```
///
/// Cancelling after completion is a no-op. A task the cancel stopped
/// resolves with [PdfCancelled], never with a partial result; a task that
/// finished before the cancel landed resolves with its result.
class PdfTask<T> implements Future<T> {
  /// INTERNAL — built by the bridge around a tracked operation
  /// future and its cancel hook. Not for consumer construction.
  @internal
  PdfTask.internal(this._inner, this._hook) {
    unawaited(
      _inner.then<void>(
        (_) {},
        onError: (Object e, StackTrace st) {
          if (e is PdfCancelled) return; // normal lifecycle — silent
          // Real failure: stay loud for fire-and-forget callers. The
          // microtask gives a same-turn awaiter time to attach first;
          // once anything listens, the listener owns the error.
          scheduleMicrotask(() {
            if (!_listened) Error.throwWithStackTrace(e, st);
          });
        },
      ),
    );
  }

  /// INTERNAL — wraps a multi-step flow in one cancellable task.
  ///
  /// [body] receives the task's hook; it runs each engine step with
  /// `hook.guard(step)` so cancel() always lands on every step in
  /// flight (a finished step unregisters itself; a cancelled hook
  /// cancels the next step on sight).
  @internal
  static PdfTask<T> group<T>(Future<T> Function(CancelHook hook) body) {
    final hook = CancelHook();
    return PdfTask.internal(body(hook), hook);
  }

  final Future<T> _inner;
  final CancelHook _hook;
  bool _listened = false;

  /// Requests cancellation of this operation. Idempotent; a no-op
  /// once the task has completed.
  ///
  /// If the engine had not finished when the cancel landed, the task
  /// resolves with [PdfCancelled]. If it finished first, the task resolves
  /// with its result, as if cancel had not been called, and so may one that
  /// was almost finished on a web page that has to poll for the cancel
  /// (below). One exception: an operation that opens a document, editor or
  /// builder and finished first is closed by the library, and the task
  /// resolves with [PdfCancelled].
  ///
  /// A stopped operation changed nothing: an edit that [PdfCancelled] ends
  /// leaves its editor exactly as it was, and a sink it was handed is
  /// aborted (`DataSink.abort`), so it holds no partial output. A combinator
  /// (`read`, `rewrite`, `buildTo`, `readOnce`, `editOnce` and the one-call
  /// operations such as `merge`) resolves with [PdfCancelled] whenever
  /// cancel was called before it finished, and aborts its output sink even
  /// when the save into it had finished.
  ///
  /// A running op stops within one page (one image for image reduction, one
  /// rule batch for validation), on native and on the web, in every I/O mode.
  /// On the web every running op carries a cancel flag the engine reads: a
  /// word of a `SharedArrayBuffer` where the page has one (a page has it only
  /// when it is cross-origin isolated), and otherwise a blob URL that cancel
  /// revokes and the worker polls about every 100 ms, so a running op there
  /// usually stops within a quarter of a second. A source read or sink
  /// write the op is waiting on is answered as cancelled at once, and so is
  /// an OPFS pre-copy waiting on the source. `Pdf.dispose` is not needed to
  /// stop an op.
  void cancel() => _hook.cancel();

  /// Whether [cancel] has been requested (the task may still be
  /// settling).
  bool get isCancelled => _hook.isCancelled;

  /// INTERNAL — maps the result while preserving the cancel hook,
  /// so decoded/typed layers stay cancellable.
  @internal
  PdfTask<R> map<R>(FutureOr<R> Function(T value) convert) {
    _listened = true; // the child task takes over error reporting
    return PdfTask.internal(_inner.then(convert), _hook);
  }

  @override
  Future<R> then<R>(
    FutureOr<R> Function(T value) onValue, {
    Function? onError,
  }) {
    _listened = true;
    return _inner.then(onValue, onError: onError);
  }

  @override
  Future<T> catchError(Function onError, {bool Function(Object error)? test}) {
    _listened = true;
    return _inner.catchError(onError, test: test);
  }

  @override
  Future<T> whenComplete(FutureOr<void> Function() action) {
    _listened = true;
    return _inner.whenComplete(action);
  }

  @override
  Stream<T> asStream() {
    _listened = true;
    return _inner.asStream();
  }

  @override
  Future<T> timeout(Duration timeLimit, {FutureOr<T> Function()? onTimeout}) {
    _listened = true;
    return _inner.timeout(timeLimit, onTimeout: onTimeout);
  }
}

/// INTERNAL — step composition for multi-step flows (see
/// [PdfTask.group]).
extension CancelHookGuard on CancelHook {
  /// Runs one step under this hook: cancel() on the group cancels every
  /// step still in flight; a finished step is unregistered.
  @internal
  Future<T> guard<T>(PdfTask<T> task) {
    final unregister = register(task.cancel);
    return task.whenComplete(unregister);
  }
}
