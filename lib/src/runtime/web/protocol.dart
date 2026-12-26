// Lease protocol — the single source of truth for every constant the
// web executor script and the Dart side must agree on.
//
// The numeric codes are INJECTED into executor_worker.js at init (the
// worker declares no constants of its own — it echoes what it was
// handed, so a change here reaches the worker with no second edit).
// Message type strings appear literally in executor_worker.js for
// readability; the wire_sync parity test asserts they match this file.
//
// Every message after the boot handshake (init, booted, ready, bootfailed)
// carries the lease id in `LaneMsgFields.lease`, a number from a counter per
// worker, never reused. The adapter
// drops an inbound message whose lease is not its own; the worker drops one
// that is neither the lease it serves nor a newer one while idle.
//
// Rust mirrors:
//   hostIo* ↔ host/constants.rs HOST_IO_*
//   (SAB codes are JS↔JS only — produced by WebLease, consumed by the
//    worker's Atomics waits.)
//
// INTERNAL — used by the Router, WebLease, and the parity test.

/// Host I/O return codes (host_read_at / host_write_chunk → WASM).
/// Must match `HOST_IO_ERROR` / `HOST_IO_CANCELLED` in constants.rs.
abstract final class HostIo {
  /// Host-side I/O failure.
  static const error = -1;

  /// Host-side cancellation — maps to the non-retryable cancelled
  /// error inside WASM, never to a plain failure.
  static const cancelled = -2;
}

/// Status words for the per-job SharedArrayBuffers (Atomics mode).
/// WebLease stores these + notifies; the worker's Atomics.wait reads.
abstract final class SabStatus {
  /// Request posted, host has not answered yet (the wait value).
  static const pending = 0;

  /// Host filled the data section (reads) / acknowledged (writes).
  static const ready = 1;

  /// Host failed.
  static const error = 2;

  /// Host cancelled the job.
  static const cancelled = 3;
}

/// Layout of the per-job read SAB: [status i32][len i32][data...].
abstract final class SabLayout {
  /// Byte offset where chunk data begins.
  static const headerBytes = 8;

  /// Byte offset of the response-length i32.
  static const lengthOffset = 4;

  /// The least read window — the engine's `READ_BUF_CAPACITY`: what a small
  /// source is asked for, and the bite the worker copies a Blob to a file in.
  static const maxChunk = 65536;

  /// The most bytes of one read of a source: the engine's `READ_WINDOW_MAX`.
  static const readWindowMax = 1024 * 1024;

  /// The bytes the readers of one job may hold in read windows together: the
  /// engine's `READ_WINDOW_BUDGET`.
  static const readWindowBudget = 4 * 1024 * 1024;

  /// The window of one source's reads, a source of [length] bytes among
  /// [sources] in its job: the engine's `source_window`. The page asks the
  /// source for at most this many bytes a read, and the worker's read buffer
  /// holds this many.
  static int windowFor(int length, int sources) {
    final share = (readWindowBudget ~/ (sources < 1 ? 1 : sources)).clamp(
      maxChunk,
      readWindowMax,
    );
    final wanted = length > readWindowMax
        ? readWindowMax
        : length <= maxChunk
        ? maxChunk
        : _nextPowerOfTwo(length);
    return wanted < share ? wanted : share;
  }

  static int _nextPowerOfTwo(int n) {
    var p = 1;
    while (p < n) {
      p <<= 1;
    }
    return p;
  }

  /// Total read-SAB size for a payload of [window] bytes.
  static int readSabBytesFor(int window) => headerBytes + window;

  /// Write-ack SAB is a single i32 status word.
  static const writeSabBytes = 4;

  /// Cancel SAB is a single i32: 0 until the job is cancelled, then 1.
  /// The worker reads it from inside the engine's CPU loops, so a
  /// cancel lands within one page without any I/O call.
  static const cancelSabBytes = 4;
}

/// Message type tags between WebLease (Dart) and executor_worker.js.
/// The worker uses these literally; the parity test pins them here.
abstract final class LaneMsg {
  /// Dart → worker: bootstrap (protocol, mode, wasm module).
  static const init = 'init';

  /// Dart → worker: run one job.
  static const exec = 'exec';

  /// Dart → worker: answer to a JSPI readAt.
  static const readAtResult = 'readAtResult';

  /// Dart → worker: JSPI write acknowledgement.
  static const chunkAck = 'chunkAck';

  /// Dart → worker: drop a handle's held readers.
  static const releaseHold = 'releaseHold';

  /// Dart → worker: replace the engine state with a fresh one (same wasm
  /// instance), clear the reader and job-file maps and delete the worker's
  /// own OPFS files. Refused with a typed protocol error while an exec or
  /// another reset runs.
  static const reset = 'reset';

  /// Dart → worker: OPFS pre-copy chunk.
  static const opfsWrite = 'opfsWrite';

  /// Dart → worker: a job is over — delete any pre-copy files still
  /// owned by it. The worker owns its OPFS files (it creates them,
  /// holds their handles, and is their only consumer), so deletion is
  /// same-agent and race-free. Files promoted to held readers survive
  /// until [releaseHold]; a dead worker's directory is reclaimed by
  /// the host via its liveness lock.
  static const opfsDrop = 'opfsDrop';

  /// Dart → worker: read a span of a sink's spool file (OPFS mode). The
  /// worker answers with [spoolChunk].
  static const spoolRead = 'spoolRead';

  /// Worker → Dart: script evaluated and message handler attached.
  /// Dart must not post `init` before this — a message posted to a
  /// worker with no handler yet is silently dropped.
  static const booted = 'booted';

  /// Bootstrap → Dart: the blob bootstrap's dynamic import of
  /// executor_worker.js failed (unreachable URL, bad script). Posted by
  /// the BOOTSTRAP, not executor_worker.js — a rejected import is an
  /// unhandled rejection in the worker, invisible to the Worker
  /// error event, so the bootstrap must report it itself.
  static const bootFailed = 'bootfailed';

  /// Worker → Dart: bootstrap complete.
  static const ready = 'ready';

  /// Worker → Dart: the engine wants source bytes.
  static const readAt = 'readAt';

  /// Worker → Dart: the engine produced an output chunk.
  static const chunk = 'chunk';

  /// Worker → Dart: job finished with these response bytes.
  static const result = 'result';

  /// Worker → Dart: job (or init) failed at the transport layer.
  static const error = 'error';

  /// Worker → Dart: the reset finished; carries the worker's wasm memory
  /// size in [LaneMsgFields.memBytes] and its heap peak in
  /// [LaneMsgFields.peakBytes].
  static const resetDone = 'resetDone';

  /// Worker → Dart: the bytes of a [spoolRead], or its `error`.
  static const spoolChunk = 'spoolChunk';

  /// Worker → Dart: OPFS pre-copy chunk written.
  static const opfsWriteAck = 'opfsWriteAck';
}

/// Envelope field names on every lane message (both directions).
abstract final class LaneMsgFields {
  /// On `ready`: the engine gives a job its own sources alone.
  static const heldApart = 'heldApart';

  /// On `booted`: the worker's `ready` carries [heldApart]. An older worker
  /// sends neither.
  static const tellsHeld = 'tellsHeld';

  /// On `init`: the page has no SharedArrayBuffer, so a job hears a cancel by
  /// asking a blob URL.
  static const cancelByUrl = 'cancelByUrl';

  /// On `ready`: requests for blob URLs fail, so no job could hear a cancel.
  static const cancelBlind = 'cancelBlind';

  /// The discriminator field on every message.
  static const type = 'type';

  /// The lease id on every message after the boot handshake.
  static const lease = 'lease';

  /// The job a `result` or `error` answers.
  static const jobId = 'jobId';

  /// Worker → Dart, on an `error` the worker raised against the protocol
  /// itself: an exec or reset refused because the worker was busy. The
  /// refused message never started.
  static const protocolError = 'protocol';

  /// Worker → Dart, on `opfsWriteAck`: the `offset` of the `opfsWrite` it
  /// answers, beside the [jobId] it echoes. The lane completes a write only
  /// with the ack that names it.
  static const writeOffset = 'offset';

  /// Worker → Dart, on `result`, `error` and `resetDone`: the worker's
  /// committed WASM linear memory in bytes. Linear memory never shrinks, so
  /// it is the worker's lifetime peak, a diagnostic and no keep decision.
  static const memBytes = 'mem';

  /// Worker → Dart, on `result`, `error` and `resetDone`: the most bytes the
  /// engine's heap held since the last reset, the figure an executor is kept
  /// or retired by.
  static const peakBytes = 'peak';

  /// Worker → Dart, on `result` and `resetDone`: the bytes of the readers that
  /// are backed by a copy of their source in the worker. A diagnostic: the
  /// lane counts the budget itself.
  static const heldBytes = 'held';

  /// Worker → Dart, on `resetDone`: the files whose handle creation passed
  /// [kCreateHandleWait] unanswered and was still pending when the reset had
  /// waited for it. Only the end of the worker ends such a call, so a
  /// non-empty list makes the executor not reusable.
  static const abandonedFiles = 'abandoned';

  /// Worker → Dart, on `resetDone`: one line per file set aside since the
  /// last reset: why (a create past [kCreateHandleWait], a job dropped or a
  /// reset while its create was in flight), and whether its call has settled.
  /// A diagnostic: tests print it; nothing decides on it.
  static const setAsideNotes = 'setAsideNotes';

  /// Worker → Dart, on an OPFS `result`: the byte size of each sink's spool
  /// file, in sink order. Absent when the job had no sink.
  static const spooled = 'spool';

  /// Worker → Dart, on `opfsWriteAck`, and on an OPFS `result` or `error`
  /// for the job's spool files: present when a handle had to be created a
  /// second time because the first call passed [kCreateHandleWait]
  /// unanswered.
  static const retriedCreate = 'retried';
}

/// How long `createSyncAccessHandle` may stay unanswered before the worker
/// sets its file aside and creates the handle on a fresh file once more.
/// The slowest create in the OPFS runner, with `stress-ng --cpu 2` running,
/// measured 40.8 ms over 12330 creates on a desktop CPU. The bound only has
/// to tell "never answers" (a Chrome fault) from slow, and a slow phone with
/// busy storage must never fail a healthy job, so it is about a hundred times
/// that: a job the fault hits fails after twice this, never hangs.
const kCreateHandleWait = Duration(seconds: 5);

/// Bytes the Asyncify mode saves an unwound wasm stack in: whole wasm pages,
/// taken from fresh linear memory outside the engine's heap. The pass writes
/// the stack without a bound, so the worker compares the fill with this after
/// each unwind and fails the job on an overflow.
const kAsyncifyStackBytes = 4 * 1024 * 1024;

/// The most source bytes one lane may hold as copies in its worker, its own
/// sources and its held ones together: a source whose bytes fit in what is
/// left is read whole on the main thread and transferred with its job. Half of
/// the pool's keep line, so the copies never decide that a worker is retired.
const kTransferBytes = 16 * 1024 * 1024;

/// The protocol object injected into the worker's init message.
/// Keys are stable API for executor_worker.js.
Map<String, int> laneProtocolCodes() => {
  'hostIoError': HostIo.error,
  'hostIoCancelled': HostIo.cancelled,
  'sabPending': SabStatus.pending,
  'sabReady': SabStatus.ready,
  'sabError': SabStatus.error,
  'sabCancelled': SabStatus.cancelled,
  'sabHeaderBytes': SabLayout.headerBytes,
  'sabLengthOffset': SabLayout.lengthOffset,
  'sabMaxChunk': SabLayout.maxChunk,
  'readWindowMax': SabLayout.readWindowMax,
  'createHandleWaitMs': kCreateHandleWait.inMilliseconds,
  'asyncifyStackBytes': kAsyncifyStackBytes,
};
