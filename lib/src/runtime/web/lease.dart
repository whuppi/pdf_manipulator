// WebExecutor and WebLease — the web lease adapter: the verbs of Lease over
// postMessage.
//
// One WebExecutor = one Web Worker running executor_worker.js (the executor
// body) with one WASM EngineState inside; one WebLease = one lease on it. The
// adapter translates Lease verbs into messages and serves the lane's I/O
// from the main isolate — every worker is an executor; no other worker
// kind exists.
//
// ## I/O modes (selected once by WebExecutorBooter, injected at init)
//
//   jspi    — worker's host_read_at returns a Promise; this side
//             answers with a readAtResult message.
//   asyncify — the same messages: the worker unwinds its wasm at
//             host_read_at and rewinds it after the answer.
//   atomics — per-job SharedArrayBuffers; this side fills data and
//             Atomics.store + notify (allowed on main — only wait
//             is forbidden here).
//   opfs    — sources pre-copied to OPFS via the worker (only
//             workers may open SyncAccessHandles); reads are local
//             to the worker afterwards.
//
// ## Cancellation
//
//   queued  — removed from the queue and completed cancelled at once;
//             never reaches the worker.
//   running — the job's NEXT I/O is answered with the cancelled
//             status (and a parked Atomics wait / outstanding JSPI
//             read is answered immediately); the engine unwinds at
//             that boundary, mirroring native exactly. The job also carries
//             a cancel channel the engine's CPU loops poll, so it stops
//             within one page even when it makes no I/O call: a cancel
//             word where the page has SharedArrayBuffer, otherwise a blob
//             URL the worker polls with a throttled sync XHR and this side
//             revokes.
//   drain   — the lane ends: queued jobs complete cancelled at once, the
//             running one is cancelled as above and its caller is
//             answered at once, but the worker stays busy until the job
//             posts. Only then is the lane drained, and the pool resets
//             the worker for its next lease. //   terminate — only for a dead worker or a pool that is going away:
//             worker.terminate() frees the worker and its WASM heap;
//             every pending job completes cancelled. The worker's OPFS
//             directory is reclaimed by the host once the worker's
//             liveness lock confirms it is gone.
//
// ## Lease
//
// The lane holds one lease on its worker: a number from the worker's own
// counter, taken when the pool hands the worker over. Every message the
// lane posts carries it, and the lane drops any message from the worker
// that does not echo it, so an answer meant for an earlier lease never
// resolves a job of this one. A `result` or `error` also has to name the
// job that is running.
//
// ## Sequencing
//
// A lane runs ONE job at a time (same as the native mailbox); the
// queue lives here because a Worker cannot peek its own message
// queue. Queue order is submission order.
//
// INTERNAL — constructed by WebExecutorBooter, driven by the pool.
//
// Split: this library spans two files. The lane (job lifecycle,
// 3 I/O modes) lives here; WebExecutorBooter (worker boot handshake, OPFS
// session reclaim) and the executor live in host.dart.

import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:math' as math;
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:web/web.dart' as web;

import 'package:pdf_manipulator/src/bridge/protocol/binary_codec.dart'
    show WireErrorKind;
import 'package:pdf_manipulator/src/io/blob_source.dart';
import 'package:pdf_manipulator/src/runtime/lane.dart';
import 'package:pdf_manipulator/src/runtime/stop_signal.dart';
import 'package:pdf_manipulator/src/runtime/web/protocol.dart';
import 'package:pdf_manipulator/src/runtime/wire_peek.dart';
import 'package:pdf_manipulator/src/setup_command.dart';
import 'package:pdf_manipulator/src/types/data_source.dart';
import 'package:pdf_manipulator/src/types/errors.dart';
import 'package:pdf_manipulator/src/types/host_failure.dart';
import 'package:pdf_manipulator/src/types/pdf_config.dart';
import 'package:pdf_manipulator/src/types/pdf_enums.dart';
import 'package:pdf_manipulator/src/version.dart';

part 'host.dart';
part 'wasm_loader.dart';

/// Creates the web [ExecutorBooter]. The platform conditional import selects this
/// where dart:js_interop exists. [config] supplies the lane-worker URL and an
/// optional I/O-mode override.
ExecutorBooter createBooter({PdfConfig? config}) => WebExecutorBooter(
  laneWorkerUrl: config?.webWorkerUrl,
  forceMode: config?.webIoMode,
);

// ── JS interop: SAB + Atomics (main thread: store/notify only) ─────

@JS('SharedArrayBuffer')
extension type _Sab._(JSObject _) implements JSObject {
  external factory _Sab(int byteLength);
}

@JS('Int32Array')
extension type _I32._(JSObject _) implements JSObject {
  external factory _I32(JSObject buffer, int byteOffset, int length);
}

@JS('Uint8Array')
extension type _U8._(JSObject _) implements JSObject {
  external factory _U8(JSObject buffer, int byteOffset);
  external void set(JSUint8Array source, int offset);
}

@JS('Atomics.store')
external int _atomicsStore(JSObject typedArray, int index, int value);

@JS('Atomics.load')
external int _atomicsLoad(JSObject typedArray, int index);

@JS('Atomics.notify')
external int _atomicsNotify(JSObject typedArray, int index);

@JS('WebAssembly.compileStreaming')
external JSPromise<JSObject> _wasmCompileStreaming(JSAny source);

void _sabSignal(JSObject sab, int status) {
  final view = _I32(sab, 0, 1);
  _atomicsStore(view, 0, status);
  _atomicsNotify(view, 0);
}

// ── Counts for a failure's report ───────────────────────────────────

/// What a test prints when the engine fails in a way the browser says nothing
/// about, as a bare `unreachable` trap or a worker that does not start.
/// Nothing decides on any of them.
abstract final class WebCensus {
  /// Workers whose engine trapped, or that failed outside a job.
  static int traps = 0;

  /// Workers that did not start.
  static int failedStarts = 0;

  /// The bytes of the shared buffers made for jobs so far.
  static int sharedBytesMade = 0;

  /// Of those, the bytes of the jobs that have not ended.
  static int sharedBytesHeld = 0;

  static final Set<WebExecutor> _workers = {};

  /// The workers that are running.
  static int get workers => _workers.length;

  /// The linear memory of the running workers' modules, as of each one's last
  /// answer.
  static int get moduleBytes =>
      _workers.fold(0, (sum, worker) => sum + worker.memBytes);
}

// ── One in-flight or queued job's full state ───────────────────────

class _WebJob {
  _WebJob(this.job);

  final Job job;
  final completer = Completer<JobResult>();
  bool cancelled = false;

  /// True once the exec message is on its way to the worker: from then on
  /// only the worker can end the job.
  bool posted = false;

  /// The bytes this job's sinks have taken.
  int sinkBytes = 0;

  /// The first error a source or sink of the job threw.
  HostFailure? hostFailure;

  void failedBy(Object error, StackTrace stack) =>
      hostFailure ??= (error: error, stack: stack);

  /// Wakes a job parked on host I/O outside the worker — the OPFS
  /// pre-copy awaits the caller's DataSource, which a cancel cannot
  /// reach any other way (same instant-wake contract as the native
  /// channel registry).
  final cancelWake = StopSignal();

  void wake() => cancelWake.stop();

  /// Sequencer for sink writes — see the chunk handler.
  Future<void> sinkChain = Future.value();

  /// Atomics-mode SABs (created per job at dispatch).
  JSObject? sab;
  JSObject? writeSab;

  /// The per-job cancel word, where the page has SharedArrayBuffer.
  JSObject? cancelSab;

  int probeReads = 0;
  String probeLast = 'none';

  /// The bytes of the shared buffers above, while the job has not ended.
  int sharedBytes = 0;

  /// A shared buffer of [bytes] for this job, counted.
  _Sab shared(int bytes) {
    sharedBytes += bytes;
    WebCensus.sharedBytesMade += bytes;
    WebCensus.sharedBytesHeld += bytes;
    return _Sab(bytes);
  }

  /// The job has ended: its buffers are no longer counted as held.
  void releaseShared() {
    WebCensus.sharedBytesHeld -= sharedBytes;
    sharedBytes = 0;
  }

  /// Where the page has none: the per-job blob URL the worker polls.
  /// Revoking it is the cancel; null once revoked.
  String? cancelUrl;

  /// Index-aligned with the job's sources: the Blob the worker reads in
  /// place, or null.
  List<web.Blob?> blobs = const [];

  /// Index-aligned with the job's sources: the whole bytes of a source copied
  /// to travel with the job, or null. A fresh buffer, never the caller's.
  List<Uint8List?> copies = const [];

  /// The sizes of [copies], read before the buffers are transferred, which
  /// leaves them empty here.
  List<int> copySizes = const [];

  /// OPFS filenames pre-copied for this job's sources (index-aligned;
  /// null where no pre-copy happened). Pure exec-message data — the
  /// WORKER owns the files themselves and their deletion.
  List<String?> opfsFiles = const [];
}

// ── Lease ────────────────────────────────────────────────────────────

/// One lease on a [WebExecutor]. Decision-free.
class WebLease implements Lease, LanePhase {
  WebLease._(this._exec, this._lease);

  final WebExecutor _exec;

  /// This lane's lease on its worker; every message it posts carries it.
  final int _lease;

  PdfIoMode get _mode => _exec._mode;

  /// Whether the worker waits for each read and write in the middle of a
  /// call: JSPI suspends the wasm, Asyncify unwinds it.
  bool get _suspends => _mode == PdfIoMode.jspi || _mode == PdfIoMode.asyncify;

  final List<_WebJob> _queue = [];
  _WebJob? _running;

  /// True once [drain] ran: nothing more is accepted, and the lane is done
  /// when the running job has posted.
  bool _ending = false;

  /// True once the executor was terminated: nothing more is served.
  bool _abandoned = false;

  final Completer<bool> _drained = Completer<bool>();

  /// Stops when the lane ends ([drain] or termination): a success waiting
  /// on its sink writes stops waiting, since nobody wants the output.
  final _ended = StopSignal();

  /// True once the worker trapped: the lane serves nothing more. Queued and
  /// later jobs complete with the lane-dead error; the pool terminates the
  /// worker.
  bool _dead = false;
  static int _opfsCounter = 0;

  /// Outstanding read for the running job in a mode that suspends (JSPI,
  /// Asyncify): the worker is waiting for readAtResult.
  bool _awaitingRead = false;

  /// Outstanding write for the running job in a mode that suspends: the
  /// worker is waiting for chunkAck.
  bool _awaitingWrite = false;

  /// Outstanding OPFS pre-copy ack, and the write it answers.
  Completer<String?>? _opfsAck;
  ({int jobId, int offset})? _opfsAwaiting;

  /// Every pre-copy write posted and not yet answered, by the write, with
  /// its file: a cancelled job stops waiting for its write, the worker's
  /// call behind it may still be out.
  final Map<({int jobId, int offset}), String> _unanswered = {};

  /// The spool read in flight, and the read it answers.
  Completer<JSObject>? _spoolAck;
  ({int jobId, int sinkIndex, int offset})? _spoolAwaiting;

  /// The reset in flight; its answer is `resetDone` or an `error` that
  /// names no job.
  Completer<int?>? _reset;

  /// The lease every message of this lane carries. Internal: tests replay
  /// messages under it.
  int get lease => _lease;

  /// The worker this lane leases. Internal: tests read its directory.
  WebExecutor get executor => _exec;

  /// Held group (the handle's creating jobId) → the DataSources its
  /// jobs kept, in the order they were kept. On JSPI/Atomics a held
  /// reader's bytes still live here in Dart, so ops on the handle
  /// (which carry no sources of their own) must serve reads from the
  /// group's sources. Mount order mirrors the worker's reader map:
  /// held first, own sources after.
  /// A reader the worker backs itself (a Blob or a copy) holds a null: the
  /// list stays aligned with the worker's reader map.
  final Map<int, List<DataSource?>> _heldSources = {};

  /// Held group → the bytes of the source copies it holds in the worker. Their
  /// sum is what the transfer budget has used.
  final Map<int, int> _heldCopies = {};

  @override
  String get phase {
    final running = _running;
    if (running != null) {
      return 'lease $_lease awaiting the post of job ${running.job.jobId}';
    }
    if (_reset != null) {
      for (final MapEntry(key: write, value: file) in _unanswered.entries) {
        final call = write.offset == 0 ? 'createSyncAccessHandle' : 'write';
        return 'lease $_lease awaiting resetDone, behind the unanswered '
            'opfsWrite of $file ($call)';
      }
      return 'lease $_lease awaiting resetDone';
    }
    return 'lease $_lease awaiting nothing';
  }

  // ── Lease verbs ──

  @override
  Future<JobResult> submit(Job job) {
    if (_ending || _abandoned) {
      return Future.value(JobResult(buildCancelledResponse(), const {}));
    }
    if (_dead) return Future.value(_deadResult());
    final entry = _WebJob(job);
    _queue.add(entry);
    _pump();
    return entry.completer.future;
  }

  @override
  void cancelJob(int jobId) {
    if (_abandoned) return;

    final queued = _queue.indexWhere((entry) => entry.job.jobId == jobId);
    if (queued >= 0) {
      final entry = _queue.removeAt(queued);
      entry.cancelled = true;
      entry.completer.complete(JobResult(buildCancelledResponse(), const {}));
      return;
    }

    final running = _running;
    if (running == null || running.job.jobId != jobId) return;
    _cancelRunning(running);
  }

  void _cancelRunning(_WebJob running) {
    int word(JSObject? sab) => sab == null ? -9 : _atomicsLoad(_I32(sab, 0, 1), 0);
    final said = 'CANCEL job ${running.job.jobId} posted ${running.posted}: '
        'read status ${word(running.sab)}, write status ${word(running.writeSab)}, '
        'cancel word ${word(running.cancelSab)}, ${running.probeReads} reads asked, '
        'last ${running.probeLast}, ${running.sinkBytes} bytes out';
    running.job.zone.run(() => print(said));
    running.cancelled = true;

    // The engine's CPU loops poll this word between pages, so the job
    // stops within one page even while the worker never touches I/O.
    final cancelSab = running.cancelSab;
    if (cancelSab != null) _atomicsStore(_I32(cancelSab, 0, 1), 0, 1);
    _revokeCancelUrl(running);

    // Wake anything parked RIGHT NOW — same instant-wake contract as
    // the native channel registry.
    running.wake();
    if (running.sab != null) _sabSignal(running.sab!, SabStatus.cancelled);
    if (running.writeSab != null) {
      _sabSignal(running.writeSab!, SabStatus.cancelled);
    }
    if (_awaitingRead) {
      _awaitingRead = false;
      _post({LaneMsgFields.type: LaneMsg.readAtResult, 'cancelled': true});
    }
    if (_awaitingWrite) {
      _awaitingWrite = false;
      _post({LaneMsgFields.type: LaneMsg.chunkAck, 'cancelled': true});
    }
  }

  @override
  void releaseHold(Object token) {
    if (_ending || _abandoned) return;
    final holdGroupId = token as int;
    _heldSources.remove(holdGroupId);
    _heldCopies.remove(holdGroupId);
    // The worker drops the group's held readers AND deletes their OPFS
    // files — it owns them (same agent as the open handles: no race).
    // Every token of a handle names the same group, so a repeat is a no-op.
    _post({
      LaneMsgFields.type: LaneMsg.releaseHold,
      'holdGroupId': holdGroupId,
    });
  }

  @override
  Future<int?> reset() async {
    if (_abandoned) throw const LeaseProtocolError('the lane was abandoned');
    if (_dead) throw const LeaseProtocolError(engineDeadMessage);
    // Refused here, not in the worker: a queued job or an OPFS pre-copy
    // has not reached the worker yet, and a reset would pull the files
    // from under it.
    if (_running != null || _queue.isNotEmpty || _reset != null) {
      throw const LeaseProtocolError(executorBusyMessage);
    }
    final answer = _reset = Completer<int?>();
    try {
      _post({LaneMsgFields.type: LaneMsg.reset});
      final mem = await answer.future;
      _heldSources.clear();
      _heldCopies.clear();
      return mem;
    } finally {
      _reset = null;
    }
  }

  @override
  Future<bool> drain() {
    if (!_ending && !_abandoned) {
      _ending = true;
      _ended.stop();
      final running = _running;
      if (running != null) {
        // The same cancel as the caller's: the engine unwinds at its next
        // I/O or cancel poll, and the worker is busy until it posts.
        _cancelRunning(running);
        if (!running.completer.isCompleted) {
          running.completer.complete(
            JobResult(buildCancelledResponse(), const {}),
          );
        }
      }
      final cancelled = JobResult(buildCancelledResponse(), const {});
      for (final entry in _queue) {
        entry.cancelled = true;
        if (!entry.completer.isCompleted) entry.completer.complete(cancelled);
      }
      _queue.clear();
    }
    _settle();
    return _drained.future;
  }

  /// Settles [drain] once no job is running: the worker then holds nothing
  /// of this lane, and says whether its engine is intact.
  void _settle() {
    if (!_ending || _running != null || _drained.isCompleted) return;
    _drained.complete(!_dead);
  }

  /// The executor was terminated: every pending job completes cancelled
  /// now and nothing more is served.
  void _abandon() {
    if (_abandoned) return;
    _abandoned = true;
    _ended.stop();
    final cancelled = JobResult(buildCancelledResponse(), const {});
    final running = _running;
    _running = null;
    if (running != null) {
      _revokeCancelUrl(running);
      running.releaseShared();
      running.wake();
      if (!running.completer.isCompleted) running.completer.complete(cancelled);
    }
    for (final entry in _queue) {
      if (!entry.completer.isCompleted) entry.completer.complete(cancelled);
    }
    _opfsAck?.complete(null); // loop head re-checks _abandoned and exits
    _opfsAck = null;
    _opfsAwaiting = null;
    _spoolAck = null;
    _spoolAwaiting = null;
    _unanswered.clear();
    final resetting = _reset;
    _reset = null;
    if (resetting != null && !resetting.isCompleted) {
      resetting.completeError(
        const LeaseProtocolError('the lane was abandoned'),
      );
    }
    _queue.clear();
    _heldSources.clear();
    _heldCopies.clear();
    if (!_drained.isCompleted) _drained.complete(false);
  }

  // ── Dispatch loop: one job at a time, queue order ──

  void _pump() {
    if (_ending || _abandoned || _running != null || _queue.isEmpty) return;
    if (_dead) {
      for (final entry in _queue) {
        entry.completer.complete(_deadResult());
      }
      _queue.clear();
      return;
    }
    final entry = _queue.removeAt(0);
    _running = entry;
    unawaited(_runJob(entry));
  }

  /// Whether [entry]'s job was to write a document and its sinks got nothing.
  bool _wroteNoDocument(_WebJob entry) {
    return entry.job.writesDocument &&
        entry.job.sinks.isNotEmpty &&
        entry.sinkBytes == 0;
  }

  Future<void> _runJob(_WebJob entry) async {
    try {
      if (_abandoned || entry.cancelled) {
        _finish(entry, JobResult(buildCancelledResponse(), const {}));
        return;
      }

      // A source the worker can back itself travels with the job; the rest
      // take the mode's path.
      await _backSources(entry);
      if (_abandoned || entry.cancelled) {
        _finish(entry, JobResult(buildCancelledResponse(), const {}));
        return;
      }

      // OPFS mode: the other sources must exist on disk before exec (workers
      // read them via SyncAccessHandle).
      if (_mode == PdfIoMode.opfs) {
        entry.opfsFiles = await _preCopySources(entry);
        if (_abandoned || entry.cancelled) {
          _finish(entry, JobResult(buildCancelledResponse(), const {}));
          return;
        }
      }

      final job = entry.job;
      final requestJs = Uint8List.fromList(job.request).buffer.toJS;
      final msg = JSObject()
        ..[LaneMsgFields.type] = LaneMsg.exec.toJS
        ..[LaneMsgFields.lease] = _lease.toJS
        ..[LaneMsgFields.jobId] = job.jobId.toJS
        ..['requestBytes'] = requestJs
        ..['sourceLengths'] = [for (final s in job.sources) s.length.toJS].toJS
        ..['sinkCount'] = job.sinks.length.toJS
        ..['keepSources'] = [for (final i in job.keepSources) i.toJS].toJS;
      if (job.holdGroupId != null) {
        msg['holdGroupId'] = job.holdGroupId!.toJS;
      }
      final transfer = <JSObject>[requestJs];
      if (entry.blobs.any((b) => b != null)) {
        msg['blobs'] = <JSAny?>[for (final b in entry.blobs) b].toJS;
      }
      if (entry.copies.any((c) => c != null)) {
        final buffers = [for (final c in entry.copies) c?.buffer.toJS];
        msg['buffers'] = buffers.toJS;
        transfer.addAll(buffers.nonNulls);
      }
      if (entry.opfsFiles.any((f) => f != null)) {
        msg['opfsFiles'] = [for (final f in entry.opfsFiles) f?.toJS].toJS;
      }
      if (globalContext.hasProperty('SharedArrayBuffer'.toJS).toDart) {
        entry.cancelSab = entry.shared(SabLayout.cancelSabBytes);
        msg['cancelSab'] = entry.cancelSab;
      } else {
        entry.cancelUrl = web.URL.createObjectURL(web.Blob(<JSAny>[].toJS));
        msg['cancelUrl'] = entry.cancelUrl!.toJS;
      }
      if (_mode == PdfIoMode.atomics) {
        // One buffer serves the sources the page answers, one read at a time:
        // it holds the largest window any of them is read in.
        var window = SabLayout.maxChunk;
        for (var i = 0; i < job.sources.length; i++) {
          if (entry.copies[i] != null || entry.blobs[i] != null) continue;
          window = math.max(
            window,
            SabLayout.windowFor(job.sources[i].length, job.sources.length),
          );
        }
        entry.sab = entry.shared(SabLayout.readSabBytesFor(window));
        entry.writeSab = entry.shared(SabLayout.writeSabBytes);
        msg['sab'] = entry.sab;
        msg['writeSab'] = entry.writeSab;
      }

      entry.posted = true;
      _exec.js.postMessage(msg, transfer.toJS);
      // Completion arrives via _onMessage (result | error).
    } on PdfIoFailed catch (e, stack) {
      entry.failedBy(e, stack);
      _finish(
        entry,
        JobResult(
          buildErrorResponse(e.message, kind: WireErrorKind.io),
          const {},
        ),
      );
    } catch (e) {
      _finish(entry, JobResult(buildErrorResponse(e.toString()), const {}));
    }
  }

  void _finish(_WebJob entry, JobResult result) {
    _revokeCancelUrl(entry);
    entry.releaseShared();
    // Every completion path lands here — success, engine error,
    // transport error, cancel. One verb closes the job's disk story:
    // the WORKER deletes any pre-copy files the job still owns (same
    // agent as the open handles — no race exists). Files promoted to
    // held readers survive until releaseHold; a dead worker's whole
    // directory is reclaimed by the host via its liveness lock.
    if (_mode == PdfIoMode.opfs && !_abandoned) {
      _post({LaneMsgFields.type: LaneMsg.opfsDrop, 'jobId': entry.job.jobId});
    }
    if (_running == entry) {
      _running = null;
      _awaitingRead = false;
      _awaitingWrite = false;
    }
    if (!entry.completer.isCompleted) {
      entry.completer.complete(
        entry.hostFailure == null
            ? result
            : JobResult(
                result.bytes,
                result.holds,
                executorDied: result.executorDied,
                readerGone: result.readerGone,
                hostFailure: entry.hostFailure,
              ),
      );
    }
    _settle();
    _pump();
  }

  /// Revoking the URL is the cancel; once, and never reused.
  void _revokeCancelUrl(_WebJob entry) {
    final url = entry.cancelUrl;
    if (url == null) return;
    entry.cancelUrl = null;
    web.URL.revokeObjectURL(url);
  }

  JobResult _deadResult() => JobResult(
    buildErrorResponse(engineDeadMessage),
    const {},
    executorDied: true,
  );

  /// The worker trapped: the pool terminates it, never reuses it, and
  /// everything the lane held is gone with it.
  void _bury() {
    WebCensus.traps++;
    _dead = true;
    _exec._dead = true;
    _heldSources.clear();
    _heldCopies.clear();
  }

  /// The worker failed outside a job: the running job and every queued one
  /// are answered engine-dead, and a reset in flight fails.
  void workerFailed() {
    if (_abandoned || _dead) return;
    _bury();
    final resetting = _reset;
    if (resetting != null && !resetting.isCompleted) {
      resetting.completeError(const LeaseProtocolError(engineDeadMessage));
    }
    final running = _running;
    if (running != null) {
      _finish(running, _deadResult());
    } else {
      _pump();
    }
  }

  // ── Inbound messages ──

  /// Handles one message from the worker. Internal: the listener calls it,
  /// and tests call it to replay a captured message.
  void deliver(JSObject? obj) {
    if (obj == null) return;
    // A message of another lease never acts here, whatever it says.
    if (_int(obj, LaneMsgFields.lease) != _lease) return;
    final type = _str(obj, LaneMsgFields.type);
    final entry = _running;
    // A `result` or `error` belongs to the job it names: one about any other
    // job (the refusal of a second exec) never ends the running one.
    final answered =
        entry != null && _int(obj, LaneMsgFields.jobId) == entry.job.jobId;
    // The engine's heap peak ranks the worker for reuse and retires it past
    // the keep line.
    final held = _int(obj, LaneMsgFields.heldBytes);
    if (held != null) _exec._heldBytes = held;
    // A spool create retried during the job rides on its result or error.
    if ((type == LaneMsg.result || type == LaneMsg.error) &&
        obj[LaneMsgFields.retriedCreate] != null) {
      _exec._retriedCreate();
    }
    final peak = _int(obj, LaneMsgFields.peakBytes);
    if (peak != null) _exec._heapBytes = peak;
    final mem = _int(obj, LaneMsgFields.memBytes);
    if (mem != null) _exec._memBytes = mem;

    switch (type) {
      case LaneMsg.readAt:
        if (entry != null) unawaited(_serveReadAt(obj, entry));

      case LaneMsg.chunk:
        if (_suspends) _awaitingWrite = true;
        // Chained, never parallel: chunk N+1's sink.write may not
        // start before chunk N's completes (ordering is the sink
        // contract).
        if (entry != null) {
          entry.sinkChain = entry.sinkChain.then(
            (_) => _serveChunk(obj, entry),
          );
        }

      case LaneMsg.opfsWriteAck:
        _unanswered.remove((
          jobId: _int(obj, LaneMsgFields.jobId) ?? -1,
          offset: _int(obj, LaneMsgFields.writeOffset) ?? -1,
        ));
        if (obj[LaneMsgFields.retriedCreate] != null) _exec._retriedCreate();
        // Only the ack of the write being waited for completes it; a late
        // one of a cancelled job's write names another job or offset.
        final waiting = _opfsAwaiting;
        if (waiting != null &&
            _int(obj, LaneMsgFields.jobId) == waiting.jobId &&
            _int(obj, LaneMsgFields.writeOffset) == waiting.offset) {
          _opfsAck?.complete(_str(obj, 'error'));
        }

      case LaneMsg.spoolChunk:
        final waiting = _spoolAwaiting;
        if (waiting != null &&
            _int(obj, LaneMsgFields.jobId) == waiting.jobId &&
            _int(obj, 'sinkIndex') == waiting.sinkIndex &&
            _int(obj, LaneMsgFields.writeOffset) == waiting.offset) {
          _spoolAck?.complete(obj);
        }

      case LaneMsg.resetDone:
        WebExecutorBooter._noteSetAsides(
          '${_exec.opfsDir ?? _exec.lockName}'
          '${_exec.provoked ? ' (provoked by the test)' : ''}',
          [
            for (final line
                in (obj[LaneMsgFields.setAsideNotes] as JSArray<JSString>?)
                        ?.toDart ??
                    const <JSString>[])
              line.toDart,
          ],
        );
        _exec._setAsideNow([
          for (final name
              in (obj[LaneMsgFields.abandonedFiles] as JSArray<JSString>?)
                      ?.toDart ??
                  const <JSString>[])
            name.toDart,
        ]);
        _reset?.complete(mem);

      case LaneMsg.result:
        if (entry != null && answered) {
          final bytes = _bytes(obj, 'data');
          final succeeded = bytes.isNotEmpty && bytes[0] == 1;
          if (entry.cancelled && !succeeded) {
            // The op stopped: a sink write still in flight must not hold
            // the answer back.
            _finish(entry, _buildResult(entry, bytes));
            return;
          }
          final spooled = obj[LaneMsgFields.spooled] as JSArray<JSNumber>?;
          if (spooled != null && succeeded) {
            unawaited(
              _finishAfterSpool(entry, bytes, [
                for (final n in spooled.toDart) n.toDartInt,
              ]),
            );
          } else {
            unawaited(_finishAfterWrites(entry, bytes));
          }
        }

      case LaneMsg.error:
        final resetting = _reset;
        if (_int(obj, LaneMsgFields.jobId) == null) {
          // No job named: the failure of a reset.
          if (resetting != null && !resetting.isCompleted) {
            resetting.completeError(
              LeaseProtocolError(
                _str(obj, 'message') ?? 'web lane reset failed',
              ),
            );
          }
        } else if (entry != null && answered && obj['trap'] != null) {
          // A wasm trap is a Rust panic: the engine's state is gone, so
          // the lane ends here, exactly as a panic ends a native lane.
          _dead = true;
          final trapSaid = _str(obj, 'message');
          entry.job.zone.run(() => print('TRAP: $trapSaid'));
          _finish(
            entry,
            JobResult(
              buildErrorResponse(
                'internal error: engine operation panicked',
                detail: _str(obj, 'message'),
              ),
              const {},
              executorDied: true,
            ),
          );
          _bury();
        } else if (entry != null && answered) {
          final message = _str(obj, 'message') ?? 'web lane error';
          if (message.contains(' | said: ')) {
            entry.job.zone.run(() => print('ERROR: $message'));
          }
          final bytes = entry.cancelled
              ? buildCancelledResponse()
              : buildErrorResponse(
                  message,
                  kind: obj['io'] != null
                      ? WireErrorKind.io
                      : WireErrorKind.engine,
                );
          _finish(entry, JobResult(bytes, const {}));
        }
    }
  }

  /// A success ends after its last sink write, cancelled or not: the caller
  /// must not be told "saved" while a chunk is still being written. Only the end of the lane ends the
  /// wait: its caller was answered cancelled, and a sink that never returns
  /// would otherwise keep the worker busy for good.
  Future<void> _finishAfterWrites(_WebJob entry, Uint8List bytes) async {
    final written = await _ended.until(
      entry.sinkChain.then((_) => true),
      () => false,
    );
    _finish(
      entry,
      written
          ? _buildResult(entry, bytes)
          : JobResult(buildCancelledResponse(), const {}),
    );
  }

  /// An OPFS success ends after its output reached the sinks. The worker
  /// wrote each sink's output to a spool file; this reads it back one chunk at
  /// a time and awaits the sink at each, so a slow sink holds one chunk here
  /// and a failing one fails the job. The engine has finished, so a task's
  /// cancel does not stop the delivery (the cancel outcome contract: the
  /// result stands). Only the end of the lane does; the job is then cancelled.
  /// (An op that has a sink never creates a handle, so no success is lost.)
  Future<void> _finishAfterSpool(
    _WebJob entry,
    Uint8List bytes,
    List<int> sizes,
  ) async {
    JobResult result;
    try {
      final delivered = await _deliverSpool(entry, sizes);
      result = delivered ? _buildResult(entry, bytes) : _cancelledResult();
    } on PdfIoFailed catch (e, stack) {
      entry.failedBy(e, stack);
      result = JobResult(
        buildErrorResponse(e.message, kind: WireErrorKind.io),
        const {},
      );
    } catch (e, stack) {
      entry.failedBy(e, stack);
      result = JobResult(
        buildErrorResponse(e.toString(), kind: WireErrorKind.io),
        const {},
      );
    }
    _finish(entry, result);
  }

  JobResult _cancelledResult() => JobResult(buildCancelledResponse(), const {});

  /// Whether every byte was delivered; false when the end of the lane stopped
  /// it. A sink's error, or a failed read, is thrown.
  Future<bool> _deliverSpool(_WebJob entry, List<int> sizes) async {
    for (var sink = 0; sink < sizes.length; sink++) {
      for (var offset = 0; offset < sizes[sink];) {
        if (_abandoned || _ending) return false;
        final count = math.min(_spoolChunkBytes, sizes[sink] - offset);
        final chunk = await _readSpool(entry, sink, offset, count);
        if (chunk == null || _abandoned || _ending) return false;
        // The end of the lane stops the wait: a sink that never returns
        // must not keep the worker busy for good.
        final write = entry.job.zone.run(
          () => Future<void>.sync(() => entry.job.sinks[sink].write(chunk)),
        );
        final wrote = await _ended.until(write.then((_) => true), () => false);
        if (!wrote) return false;
        entry.sinkBytes += chunk.length;
        offset += count;
      }
    }
    return !(_abandoned || _ending);
  }

  /// One span of a spool file, or null when the lane ended while it was
  /// awaited.
  Future<Uint8List?> _readSpool(
    _WebJob entry,
    int sinkIndex,
    int offset,
    int count,
  ) async {
    final ack = _spoolAck = Completer<JSObject>();
    _spoolAwaiting = (
      jobId: entry.job.jobId,
      sinkIndex: sinkIndex,
      offset: offset,
    );
    _post({
      LaneMsgFields.type: LaneMsg.spoolRead,
      'jobId': entry.job.jobId,
      'sinkIndex': sinkIndex,
      'offset': offset,
      'count': count,
    });
    try {
      final answer = await _ended.until<JSObject?>(ack.future, () => null);
      if (answer == null) return null;
      final error = _str(answer, 'error');
      if (error != null) throw PdfIoFailed('OPFS output read failed: $error');
      return _bytes(answer, 'data');
    } finally {
      _spoolAck = null;
      _spoolAwaiting = null;
    }
  }

  static const _spoolChunkBytes = 256 * 1024;

  JobResult _buildResult(_WebJob entry, Uint8List bytes) {
    // Cancelled mid-op: the engine's I/O error reads as the typed
    // status, identical to native's run_job. A success is never
    // rewritten: it may have created a handle only the Router can name
    // and dispose.
    final succeeded = bytes.isNotEmpty && bytes[0] == 1;
    if (entry.cancelled && !succeeded) {
      return JobResult(buildCancelledResponse(), const {});
    }
    if (succeeded && _wroteNoDocument(entry)) {
      return JobResult(
        buildErrorResponse(
          WebExecutorBooter._noDocumentMessage(_exec._assetsAt),
          kind: WireErrorKind.unsupported,
        ),
        const {},
      );
    }

    final holds = <int, Object>{};
    if (entry.job.keepSources.isNotEmpty && bytes.isNotEmpty && bytes[0] == 1) {
      // Token = the handle's group id (its creating job) — the same id
      // the worker used to mark its promoted readers (holdGroupId).
      // Ascending index order matches the worker's reader-creation
      // order, and a later job's sources append after the group's
      // earlier ones: that is what held-read serving relies on.
      final group = entry.job.holdGroupId ?? entry.job.jobId;
      final kept = entry.job.keepSources.toList()..sort();
      for (final i in kept) {
        holds[i] = group;
      }
      (_heldSources[group] ??= []).addAll([
        for (final i in kept)
          if (i < entry.job.sources.length)
            entry.blobs[i] != null || entry.copies[i] != null
                ? null
                : entry.job.sources[i],
      ]);
      final copied = [
        for (final i in kept)
          if (i < entry.copySizes.length) entry.copySizes[i],
      ].fold(0, (a, b) => a + b);
      if (copied > 0) _heldCopies[group] = (_heldCopies[group] ?? 0) + copied;
    }

    return JobResult(bytes, holds);
  }

  // ── I/O serving ──

  Future<void> _serveReadAt(JSObject obj, _WebJob entry) async {
    final sourceIndex = _int(obj, 'sourceIndex') ?? 0;
    final offset = _int(obj, 'offset') ?? 0;
    final count = _int(obj, 'count') ?? 0;
    final isAtomics = _mode == PdfIoMode.atomics;
    if (!isAtomics) _awaitingRead = true;

    // The worker mounts a handle's held readers FIRST (they sit
    // inside the document at the indices the engine knew them by),
    // then this job's own sources. Mirror that order exactly: a
    // held-reader index resolves to the CREATING job's kept sources;
    // anything past them is this job's own.
    final holdGroupId = entry.job.holdGroupId;
    final heldSources = holdGroupId == null
        ? const <DataSource?>[]
        : _heldSources[holdGroupId] ?? const <DataSource?>[];

    Uint8List? bytes;
    String? error;
    try {
      final DataSource? source;
      if (sourceIndex < heldSources.length) {
        source = heldSources[sourceIndex];
      } else {
        final own = sourceIndex - heldSources.length;
        source = own < entry.job.sources.length ? entry.job.sources[own] : null;
      }
      if (source == null) {
        error = 'no source[$sourceIndex]';
      } else {
        entry.probeReads++;
      entry.probeLast = 'source $sourceIndex at $offset+$count';
      // A cancelled job asks nothing of the caller's source: the answer
        // below is "cancelled" either way, and a draining worker may still
        // ask after its Pdf was disposed.
        if (!entry.cancelled) {
          final asked = source;
          bytes = await entry.job.zone.run(
            () => readExactly(asked, offset, count),
          );
        }
      }
    } catch (e, stack) {
      entry.failedBy(e, stack);
      error = e.toString();
    }

    // Answer-time check: a cancel that landed during the read wins.
    // (A terminated worker never reaches here.)
    if (_abandoned || _running != entry) return;
    final cancelled = entry.cancelled;

    if (isAtomics) {
      final sab = entry.sab;
      if (sab == null) return;
      if (cancelled) {
        _sabSignal(sab, SabStatus.cancelled);
      } else if (error != null || bytes == null) {
        _sabSignal(sab, SabStatus.error);
      } else {
        _U8(sab, SabLayout.headerBytes).set(bytes.toJS, 0);
        _atomicsStore(_I32(sab, SabLayout.lengthOffset, 1), 0, bytes.length);
        _sabSignal(sab, SabStatus.ready);
      }
    } else {
      if (!_awaitingRead) return;
      _awaitingRead = false;
      if (cancelled) {
        _post({LaneMsgFields.type: LaneMsg.readAtResult, 'cancelled': true});
      } else if (error != null || bytes == null) {
        _post({
          LaneMsgFields.type: LaneMsg.readAtResult,
          'error': error ?? 'read failed',
        });
      } else {
        final js = Uint8List.fromList(bytes).buffer.toJS;
        _postRaw(
          {LaneMsgFields.type: LaneMsg.readAtResult.toJS, 'bytes': js},
          [js],
        );
      }
    }
  }

  Future<void> _serveChunk(JSObject obj, _WebJob entry) async {
    final sinkIndex = _int(obj, 'sinkIndex') ?? 0;
    final data = _bytes(obj, 'data');

    String? error;
    try {
      if (_ending || entry.cancelled) {
        // The lane ended, or the answer below is "cancelled" so the engine
        // cannot finish this job: such a chunk is never written to a sink
        // whose Pdf was disposed, and a sink that never returns holds no
        // chain behind it.
      } else if (sinkIndex < entry.job.sinks.length) {
        await entry.job.zone.run(
          () => Future<void>.sync(() => entry.job.sinks[sinkIndex].write(data)),
        );
        entry.sinkBytes += data.length;
      } else {
        error = 'no sink[$sinkIndex]';
      }
    } catch (e, stack) {
      entry.failedBy(e, stack);
      error = e.toString();
    }

    if (_abandoned || _running != entry) return;
    final cancelled = entry.cancelled;

    if (_mode == PdfIoMode.atomics) {
      final sab = entry.writeSab;
      if (sab == null) return;
      _sabSignal(
        sab,
        cancelled
            ? SabStatus.cancelled
            : (error != null ? SabStatus.error : SabStatus.ready),
      );
    } else if (_suspends) {
      // A cancel already answered this write.
      if (!_awaitingWrite) return;
      _awaitingWrite = false;
      _post({
        LaneMsgFields.type: LaneMsg.chunkAck,
        if (cancelled) 'cancelled': true,
        if (error != null) 'error': error,
      });
    }
  }

  // ── Backings: what the worker reads without asking the page ──

  /// Gives each source of the job the backing the worker reads it by: its Blob,
  /// or a copy of its bytes while they fit in what is left of the lane's
  /// transfer budget. A source with neither is read by the mode's own path.
  /// The sources are read in the engine's own bites, so no read is larger than
  /// a [DataSource] promises to serve.
  Future<void> _backSources(_WebJob entry) async {
    final sources = entry.job.sources;
    entry.blobs = List<web.Blob?>.filled(sources.length, null);
    entry.copies = List<Uint8List?>.filled(sources.length, null);
    entry.copySizes = List<int>.filled(sources.length, 0);
    var left =
        math.min(WebExecutorBooter.transferBudget, kTransferBytes) -
        _heldCopies.values.fold(0, (a, b) => a + b);
    for (var i = 0; i < sources.length; i++) {
      final source = sources[i];
      if (source is BlobSource) {
        entry.blobs[i] = source.blob;
        continue;
      }
      final length = source.length;
      if (length <= 0 || length > left) continue;
      final copy = await _readWhole(source, entry);
      if (copy == null) return;
      entry.copies[i] = copy;
      entry.copySizes[i] = length;
      left -= length;
    }
  }

  /// The whole of [source] in a fresh buffer, or null when the job was
  /// cancelled meanwhile. A read that comes back short fails the job.
  Future<Uint8List?> _readWhole(DataSource source, _WebJob entry) async {
    final length = source.length;
    final whole = Uint8List(length);
    final bite = SabLayout.windowFor(length, 1);
    for (var offset = 0; offset < length; offset += bite) {
      if (_abandoned || entry.cancelled) return null;
      final count = math.min(bite, length - offset);
      // Cut short by the cancel: a parked DataSource must never make a
      // cancelled job unkillable.
      final chunk = await entry.cancelWake.until<Uint8List?>(
        entry.job.zone.run(() => readExactly(source, offset, count)),
        () => null,
      );
      if (_abandoned || entry.cancelled) return null;
      if (chunk == null) return null;
      whole.setRange(offset, offset + count, chunk);
    }
    return whole;
  }

  // ── OPFS pre-copy (through the worker — SyncAccessHandle is
  //    worker-only) ──

  Future<List<String?>> _preCopySources(_WebJob entry) async {
    // Bookkeeping-free by design: the worker registers each file
    // before its first byte hits disk, so whatever exists is always
    // accounted for — by its owner.
    final names = List<String?>.filled(entry.job.sources.length, null);
    for (var i = 0; i < entry.job.sources.length; i++) {
      final source = entry.job.sources[i];
      if (source.length <= 0) continue;
      if (entry.copies[i] != null) continue;
      if (entry.blobs[i] != null) {
        // The worker copies a Blob into its file itself, from the Blob.
        names[i] = 'pdf_executor_${entry.job.jobId}_${i}_${_opfsCounter++}';
        continue;
      }
      final name = 'pdf_executor_${entry.job.jobId}_${i}_${_opfsCounter++}';
      names[i] = name;

      var offset = 0;
      final bite = SabLayout.windowFor(source.length, 1);
      while (offset < source.length) {
        if (_abandoned || entry.cancelled) return names;
        final count = (offset + bite > source.length)
            ? source.length - offset
            : bite;
        // Cut short by the cancel: a parked DataSource must never make a
        // cancelled job unkillable.
        final chunk = await entry.cancelWake.until(
          entry.job.zone.run(() => readExactly(source, offset, count)),
          () => Uint8List(0),
        );
        if (_abandoned || entry.cancelled) return names;

        final ack = Completer<String?>();
        _opfsAck = ack;
        _opfsAwaiting = (jobId: entry.job.jobId, offset: offset);
        _unanswered[_opfsAwaiting!] = name;
        final owned = Uint8List.fromList(chunk);
        final js = owned.buffer.toJS;
        _postRaw(
          {
            LaneMsgFields.type: LaneMsg.opfsWrite.toJS,
            'jobId': entry.job.jobId.toJS,
            'filename': name.toJS,
            'chunk': js,
            'offset': offset.toJS,
            'last': (offset + count >= source.length).toJS,
          },
          [js],
        );
        // Cut short like the read above: a worker that never answers (or a
        // drain that cancels mid-write) must not leave the job running.
        final String? ackError;
        try {
          ackError = await entry.cancelWake.until<String?>(
            ack.future,
            () => 'cancelled',
          );
        } finally {
          _opfsAck = null;
          _opfsAwaiting = null;
        }
        if (ackError != null && ackError != 'cancelled') {
          throw PdfIoFailed('OPFS pre-copy failed: $ackError');
        }
        offset += count;
      }
    }
    return names;
  }

  // ── Outbound + interop helpers ──

  void _post(Map<String, Object?> fields) {
    final obj = JSObject();
    // jsify: canonical Dart->JS conversion, identical on dart2js and dart2wasm.
    // Already-JS values (buffers, ports) go through _postRaw, not here.
    fields.forEach((k, v) => obj[k] = v.jsify());
    obj[LaneMsgFields.lease] = _lease.toJS;
    if (!_abandoned) _exec.js.postMessage(obj);
  }

  void _postRaw(Map<String, JSAny?> fields, [List<JSObject>? transfer]) {
    final obj = JSObject();
    fields.forEach((k, v) => obj[k] = v);
    obj[LaneMsgFields.lease] = _lease.toJS;
    if (_abandoned) return;
    if (transfer != null) {
      _exec.js.postMessage(obj, transfer.toJS);
    } else {
      _exec.js.postMessage(obj);
    }
  }

  static String? _str(JSObject obj, String key) {
    final v = obj[key];
    return v == null ? null : (v as JSString).toDart;
  }

  static int? _int(JSObject obj, String key) {
    final v = obj[key];
    return v == null ? null : (v as JSNumber).toDartInt;
  }

  static Uint8List _bytes(JSObject obj, String key) {
    final v = obj[key];
    if (v == null) return Uint8List(0);
    if (v.isA<JSArrayBuffer>()) {
      return Uint8List.fromList((v as JSArrayBuffer).toDart.asUint8List());
    }
    if (v.isA<JSUint8Array>()) {
      return Uint8List.fromList((v as JSUint8Array).toDart);
    }
    return Uint8List(0);
  }
}
