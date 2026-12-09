import 'dart:async';
import 'dart:typed_data';

import 'package:pdf_manipulator/src/types/errors.dart';

/// Random-access byte source — any file, any backing store.
///
/// The engine reads arbitrary offsets on demand (xref at end of file,
/// objects scattered throughout). This is NOT a forward-only stream —
/// the engine seeks backward and forward. A one-shot socket or pipe
/// that can only read sequentially cannot be a DataSource. Buffer the
/// full content first, or use a backing store with random access.
///
/// Memory is O(1) per read: [readAt] is asked for at most 1 MiB a call, and
/// for no more than 64 KiB when the source is that small or a job has many
/// sources. The full file is never buffered by the engine — only the backing
/// store holds it. Do not assume a read is 64 KiB.
///
/// Implement with your backing store: file (pread), memory
/// (sublistView), HTTP (Range header), IndexedDB, web Blob.slice.
///
/// A source must stay readable while a handle opened from it is live: a
/// document or an editor reads it again for as long as it is open. On web a
/// source of up to 16 MiB per lane is copied once into the worker when the job
/// starts, and that copy is what the job reads.
///
/// Whoever obtained a source closes it. The library never closes a source
/// it was passed.
abstract interface class DataSource {
  /// Total size in bytes.
  int get length;

  /// Read [count] bytes starting at [offset].
  FutureOr<Uint8List> readAt(int offset, int count);

  /// Releases whatever the source holds (a file handle, a connection).
  /// Idempotent. A source that holds nothing implements it as a no-op.
  FutureOr<void> close();
}

/// Read the entire DataSource into bytes, in reads of at most 1 MiB, the
/// most a source is asked for. Used internally for the inputs the engine needs
/// whole (a font file).
Future<Uint8List> readAllBytes(DataSource source) async {
  const bite = 1024 * 1024;
  final length = source.length;
  final whole = Uint8List(length);
  for (var offset = 0; offset < length; offset += bite) {
    final count = length - offset < bite ? length - offset : bite;
    final chunk = await source.readAt(offset, count);
    if (chunk.length != count) {
      throw PdfIoFailed(
        'source returned ${chunk.length} bytes for $count at offset $offset '
        'of $length',
      );
    }
    whole.setRange(offset, offset + count, chunk);
  }
  return whole;
}
