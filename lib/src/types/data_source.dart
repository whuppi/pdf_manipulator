import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:pdf_manipulator/src/types/errors.dart';
import 'package:pdf_manipulator/src/types/host_failure.dart';

/// Random-access bytes: a file, a buffer, an HTTP range reader, a Blob.
///
/// The engine reads any offset in any order (the cross-reference table at
/// the end, objects everywhere), so a stream that only reads forward cannot
/// be a source: put it in memory or a file first. The engine never holds
/// the whole source; only the backing store does.
///
/// A source stays readable while a handle opened from it is live, and
/// [length] does not change in that time. Whoever obtained a source closes
/// it; the library never closes one it was passed.
///
/// On web a source of up to 16 MiB per lane is copied once into the worker
/// when the job starts, and that copy is what the job reads.
abstract interface class DataSource {
  /// Total size in bytes. What it throws fails the call with [PdfIoFailed],
  /// as what [readAt] throws does.
  int get length;

  /// Answers the bytes from [offset] to `offset + count`, or to the end
  /// when fewer than [count] remain.
  ///
  /// - The answer holds exactly those bytes: `min(count, length - offset)`
  ///   of them, and none when [offset] is at or past the end. A shorter or a
  ///   longer answer fails the operation with [PdfIoFailed]. A store that
  ///   reads in parts (a socket, a range request cut short) reads again
  ///   until it has them all.
  /// - [count] is the engine's choice and may change in any release: at most
  ///   1 MiB in this one, and less for a small source or a job with many.
  ///   Allocate what is asked for; size nothing by a constant.
  /// - A call may arrive before an earlier one has answered: two operations
  ///   on one source, or one source given twice. A store with one cursor (a
  ///   `RandomAccessFile`) queues its reads, as `FileSource` does.
  /// - The source does not write to the answered list again: the library
  ///   may pass it to a sink without copying it. A view of the store's own
  ///   bytes is a fine answer.
  /// - What it throws fails the operation with [PdfIoFailed], which carries
  ///   it as its `cause`.
  /// - From inside it, call no document of the same `Pdf`; use another
  ///   `Pdf`. Such a call can wait for the operation that is waiting for this
  ///   read, so that neither ends. One the library sees would wait throws a
  ///   [StateError], awaited or not, but it cannot see every one.
  FutureOr<Uint8List> readAt(int offset, int count);

  /// Releases whatever the source holds (a file handle, a connection).
  /// Idempotent. A source that holds nothing implements it as a no-op. What
  /// it throws when the library calls it, on a source an owning input made,
  /// fails the call with [PdfIoFailed] too.
  FutureOr<void> close();
}

/// One read of [source] that holds exactly the bytes its contract names for
/// [offset] and [count]. Anything else, and anything the source throws, is
/// the source failing: [PdfIoFailed]. Every read the library makes of a
/// source goes through here.
Future<Uint8List> readExactly(DataSource source, int offset, int count) async {
  final Uint8List bytes;
  try {
    bytes = await source.readAt(offset, count);
  } on PdfError {
    rethrow;
  } catch (e) {
    throw PdfIoFailed(
      'the source failed a read at offset $offset: $e',
      cause: e,
    );
  }
  final length = sourceLength(source);
  final expected = max(0, min(count, length - offset));
  if (bytes.length != expected) {
    throw PdfIoFailed(
      'source returned ${bytes.length} bytes for $count at offset $offset '
      'of $length',
    );
  }
  return bytes;
}

/// Read the entire DataSource into bytes, in reads of at most 1 MiB, the
/// most a source is asked for. Used internally for the inputs the engine needs
/// whole (a font file).
Future<Uint8List> readAllBytes(DataSource source) async {
  const bite = 1024 * 1024;
  final length = sourceLength(source);
  final whole = Uint8List(length);
  for (var offset = 0; offset < length; offset += bite) {
    final count = length - offset < bite ? length - offset : bite;
    final chunk = await readExactly(source, offset, count);
    whole.setRange(offset, offset + count, chunk);
  }
  return whole;
}
