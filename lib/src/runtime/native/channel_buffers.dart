// Mirrors the shared channel-buffer layout from Rust shared_buffer.rs.
//
// Both sides (Dart + Rust) agree on byte offsets. Any change here MUST
// be reflected in the Rust side and vice versa.
//
// Every channel carries u32 words, each with ONE writer:
//
//   request word  — written only by Rust: a number bumped on every
//                   request the channel carries.
//   response word — written only by Rust, inside the answer call a
//                   listener makes (`respond`). Low nibble: the kind of
//                   the response (ready / error / ack); upper bits: the
//                   request number being answered, echoed. Rust takes a
//                   response only when it echoes the request it waits
//                   on. Before answering, a listener reads the request
//                   word again after its await and drops its answer
//                   when the request has moved on or the buffer is freed.
//                   Never store the word from here: the engine could see
//                   it before the payload written ahead of it.
//   cancel word   — written only by Rust. FLAG_CANCELLED is STICKY; a
//                   held channel collaterally flagged by a finished
//                   job's cancel is revived by Rust when the next job
//                   adopts it. Dart only reads it.
//   reader gone   — read channels only, written only by Rust before a
//                   job's post, when the engine dropped the reader of a
//                   channel the job was to keep. A failed job's channel is
//                   then released at once.
//
// INTERNAL — used by the native lane only.

import 'dart:ffi' as ffi;
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:pdf_manipulator/src/runtime/native/bindings.dart' as bindings;

// ── Flag bits (must match Rust FLAG_* constants) ────────────────────

/// Indicates a response/chunk is ready.
const flagReady = 1 << 0;

/// Indicates an error occurred.
const flagError = 1 << 1;

/// Cancel-word bit: the operation was cancelled. Sticky — see header.
const flagCancelled = 1 << 2;

/// Indicates the consumer acknowledged the chunk.
const flagAck = 1 << 3;

// ── Read channel offsets ────────────────────────────────────────────

const _readRequestOffset = 0;
const _readRequestCount = 8;
const _readResponseLength = 16;
const _readCancel = 28;
const _readRequestSeq = 40;
const _readReaderGone = 44;
const _readCapacity = 48;
const _readData = 160;

/// The least payload of a read channel: the window of a small source.
const readWindowLeast = 64 * 1024;

/// Offset of the Rust-written request-number word of a read channel.
const readRequestSeqOffset = _readRequestSeq;

/// Offset of the Rust-written cancel word of a read channel.
const readCancelOffset = _readCancel;

/// Offset of the Rust-written reader-gone word of a read channel.
const readReaderGoneOffset = _readReaderGone;

/// Total allocation size for a read channel buffer whose payload holds
/// [capacity] bytes.
int readBufferSizeFor(int capacity) => _readData + capacity;

// ── Write channel offsets ───────────────────────────────────────────

const _writeChunkLength = 0;
const _writeCancel = 12;
const _writeRequestSeq = 24;
const _writeData = 144;
const _writeDataCapacity = 256 * 1024;

/// Offset of the Rust-written request-number word of a write channel.
const writeRequestSeqOffset = _writeRequestSeq;

/// Offset of the Rust-written cancel word of a write channel.
const writeCancelOffset = _writeCancel;

/// Total allocation size for a write channel buffer.
const writeBufferSize = _writeData + _writeDataCapacity;

// ── Pointer helpers ─────────────────────────────────────────────────

extension _PtrOps on ffi.Pointer<ffi.Uint8> {
  int readI64At(int offset) => (this + offset).cast<ffi.Int64>().value;

  void writeI64At(int offset, int value) =>
      (this + offset).cast<ffi.Int64>().value = value;

  int readU32At(int offset) => (this + offset).cast<ffi.Uint32>().value;

  ffi.Pointer<ffi.Uint8> dataAt(int offset) => this + offset;
}

// ── ReadChannelBuffer ───────────────────────────────────────────────

/// Dart-side view of a read channel buffer (engine pulls source bytes).
class ReadChannelBuffer {
  /// Allocates a read channel buffer whose payload holds [capacity] bytes (the
  /// engine's `channel_read_window` of its source) and tells the engine so.
  ReadChannelBuffer(this.capacity)
    : ptr = calloc<ffi.Uint8>(readBufferSizeFor(capacity)) {
    ptr.writeU32At(_readCapacity, capacity);
  }

  /// Raw pointer to the allocated buffer.
  final ffi.Pointer<ffi.Uint8> ptr;

  /// The most bytes one read request carries.
  final int capacity;

  /// Byte offset requested by the engine.
  int get requestOffset => ptr.readI64At(_readRequestOffset);

  /// Byte count requested by the engine.
  int get requestCount => ptr.readI64At(_readRequestCount);

  /// Sets the response length before answering.
  set responseLength(int value) => ptr.writeI64At(_readResponseLength, value);

  /// Copies [bytes] into the data section of the buffer.
  void writeResponseData(Uint8List bytes) {
    ptr.dataAt(_readData).asTypedList(bytes.length).setAll(0, bytes);
  }

  /// The number of the request the engine posted last.
  int get requestSeq => ptr.readU32At(_readRequestSeq);

  /// Answers request number [request] with [kind] (ready or error) and
  /// wakes the engine. Write the payload and its length first.
  void respond(int request, int kind) =>
      bindings.channelAnswerRead(ptr, request, kind);

  /// Whether Rust has flagged this channel cancelled.
  bool get cancelled => ptr.readU32At(_readCancel) & flagCancelled != 0;

  /// Whether the engine dropped its reader of this channel, set when a job
  /// that failed kept nothing of it. Read after the job's post.
  bool get readerGone => ptr.readU32At(_readReaderGone) != 0;

  /// True once [free] ran. A read the source was still serving when its
  /// channel was freed (an abandoned or cancelled job) must not touch
  /// the buffer when it finally resolves.
  bool get freed => _freed;
  bool _freed = false;

  /// Frees the buffer memory. Caller guarantees the engine can no
  /// longer touch it (its job posted, or the channel was released).
  void free() {
    _freed = true;
    calloc.free(ptr);
  }
}

// ── WriteChannelBuffer ──────────────────────────────────────────────

/// Dart-side view of a write channel buffer (engine pushes output).
class WriteChannelBuffer {
  /// Allocates a new write channel buffer.
  WriteChannelBuffer() : ptr = calloc<ffi.Uint8>(writeBufferSize);

  /// Raw pointer to the allocated buffer.
  final ffi.Pointer<ffi.Uint8> ptr;

  /// Length of the chunk written by the engine.
  int get chunkLength => ptr.readI64At(_writeChunkLength);

  /// Reads [length] bytes of chunk data from the buffer.
  Uint8List readChunkData(int length) =>
      Uint8List.fromList(ptr.dataAt(_writeData).asTypedList(length));

  /// The number of the request the engine posted last.
  int get requestSeq => ptr.readU32At(_writeRequestSeq);

  /// Answers request number [request] with [kind] (ack or error) and wakes
  /// the engine, which may then overwrite the chunk.
  void respond(int request, int kind) =>
      bindings.channelAnswerWrite(ptr, request, kind);

  /// Whether Rust has flagged this channel cancelled.
  bool get cancelled => ptr.readU32At(_writeCancel) & flagCancelled != 0;

  /// Sink writes that resolved after the buffer was freed and so touched
  /// nothing. A guard check for tests; never read in production.
  static int writesAfterFree = 0;

  /// True once [free] ran. A write the sink was still serving when its
  /// channel was freed (a cancelled job whose sink had not finished) must
  /// not touch the buffer when it finally resolves.
  bool get freed => _freed;
  bool _freed = false;

  /// Frees the buffer memory. Caller guarantees the engine can no
  /// longer touch it (its job posted).
  void free() {
    _freed = true;
    calloc.free(ptr);
  }
}
