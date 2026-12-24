// Channel buffers — condvar layout, flag bits, capacity constants.
// Mirrors vendor/pdf_oxide/src/host/native/shared_buffer.rs.
//
// Verifies the Dart-side constants match the Rust-side layout.
// If these fail, Dart and Rust disagree on byte offsets → silent corruption.

@TestOn('!browser')
library;

// io-exempt: reads shared_buffer.rs from disk to pin the layout both sides hardcode.
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:pdf_manipulator/src/runtime/native/bindings.dart' as bindings;
import 'package:pdf_manipulator/src/runtime/native/channel_buffers.dart';
import 'package:test/test.dart';

void main() {
  group('shared buffer layout', () {
    test('flag bits are distinct powers of two', () {
      expect(flagReady, 1);
      expect(flagError, 2);
      expect(flagCancelled, 4);
      expect(flagAck, 8);
      // No overlaps
      expect(flagReady & flagError, 0);
      expect(flagReady & flagCancelled, 0);
      expect(flagReady & flagAck, 0);
      expect(flagError & flagCancelled, 0);
    });

    test('the least read buffer holds 64KB', () {
      expect(readWindowLeast, 64 * 1024);
      expect(readBufferSizeFor(readWindowLeast), greaterThan(64 * 1024));
    });

    test('write buffer capacity is 256KB', () {
      expect(writeBufferSize, greaterThan(256 * 1024));
    });

    test('read buffer size includes header + data', () {
      // Header is at least 160 bytes (offsets up to _readData = 160)
      // Data is whatever the engine's window for the source says
      expect(readBufferSizeFor(64 * 1024), 160 + 64 * 1024);
      expect(readBufferSizeFor(1 << 20), 160 + (1 << 20));
    });

    test('a read buffer carries its capacity for the engine to read', () {
      final read = ReadChannelBuffer(1 << 20);
      bindings.channelInitRead(read.ptr, read.capacity);
      addTearDown(() {
        bindings.channelDestroyRead(read.ptr);
        read.free();
      });
      expect(read.capacity, 1 << 20);
      expect(read.ptr.cast<ffi.Uint32>()[12], 1 << 20, reason: 'word at 48');
    });

    test('write buffer size includes header + data', () {
      // Header is at least 144 bytes (offsets up to _writeData = 144)
      // Data is 256KB
      expect(writeBufferSize, 144 + 256 * 1024);
    });
  });

  group('single-writer words', () {
    // The offsets are parsed from the Rust source, so the two sides cannot
    // drift. Every word is written by Rust: the response word inside the
    // answer call a listener makes.
    final rust = File(
      'vendor/pdf_oxide/src/host/native/shared_buffer.rs',
    ).readAsStringSync();

    int rustOffset(String module, String name) {
      final body = RegExp(
        'pub mod $module \\{(.*?)\\n\\}',
        dotAll: true,
      ).firstMatch(rust)!.group(1)!;
      final match = RegExp('pub const $name: usize = (\\d+);').firstMatch(body);
      if (match == null) fail('$module::$name not found in shared_buffer.rs');
      return int.parse(match.group(1)!);
    }

    test('read channel: cancel and request words where Rust has them', () {
      expect(readCancelOffset, rustOffset('read_channel', 'OFFSET_CANCEL'));
      expect(
        readRequestSeqOffset,
        rustOffset('read_channel', 'OFFSET_REQUEST_SEQ'),
      );
      expect(
        readReaderGoneOffset,
        rustOffset('read_channel', 'OFFSET_READER_GONE'),
      );
    });

    test('write channel: cancel and request words where Rust has them', () {
      expect(writeCancelOffset, rustOffset('write_channel', 'OFFSET_CANCEL'));
      expect(
        writeRequestSeqOffset,
        rustOffset('write_channel', 'OFFSET_REQUEST_SEQ'),
      );
    });

    test('an answer echoes its request and touches no other word', () {
      final read = ReadChannelBuffer(readWindowLeast);
      final write = WriteChannelBuffer();
      bindings.channelInitRead(read.ptr, read.capacity);
      bindings.channelInitWrite(write.ptr);
      addTearDown(() {
        bindings.channelDestroyRead(read.ptr);
        bindings.channelDestroyWrite(write.ptr);
        read.free();
        write.free();
      });
      int word(ffi.Pointer<ffi.Uint8> buffer, int offset) =>
          (buffer + offset).cast<ffi.Uint32>().value;
      final readResponse = rustOffset('read_channel', 'OFFSET_RESPONSE');
      final writeResponse = rustOffset('write_channel', 'OFFSET_RESPONSE');

      expect(read.cancelled, isFalse);
      expect(read.requestSeq, 0);
      read.respond(7, flagReady);
      expect(word(read.ptr, readResponse), (7 << 4) | flagReady);
      read.respond(8, flagError);
      expect(word(read.ptr, readResponse), (8 << 4) | flagError);
      expect(read.cancelled, isFalse);
      expect(read.requestSeq, 0, reason: 'an answer is not a request');
      write.respond(3, flagAck);
      expect(word(write.ptr, writeResponse), (3 << 4) | flagAck);
      expect(write.cancelled, isFalse);
      expect(write.requestSeq, 0);
    });
  });
}
