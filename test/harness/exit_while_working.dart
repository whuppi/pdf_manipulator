// A program that ends while the engine works: isolate_exit_battery.dart runs it
// and expects it to exit 0 and say nothing.
//
//   dart exit_while_working.dart <exit|return> <pdf>
//
// `exit` calls exit(0) while a save reads and writes. `return` returns from
// main while other isolates keep the engine busy, after one of them has left
// by Isolate.exit with a save of its own still running.

// io-exempt: a subprocess payload; it reads a file and ends the process.
import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:pdf_manipulator/pdf_manipulator.dart';

/// Answers every read at once, so the engine is never waiting when the program
/// ends: it is reading, writing or posting.
class _Bytes implements DataSource {
  _Bytes(this._data);

  final Uint8List _data;

  @override
  int get length => _data.length;

  @override
  Uint8List readAt(int offset, int count) =>
      Uint8List.sublistView(_data, offset, min(offset + count, _data.length));

  @override
  void close() {}
}

class _Discard implements DataSink {
  @override
  FutureOr<void> write(Uint8List chunk) {}

  @override
  void abort(Object reason) {}

  @override
  void close() {}
}

/// Saves [bytes] again and again, never disposing anything.
Future<void> _saveForever(Pdf pdf, Uint8List bytes) async {
  while (true) {
    final editor = await pdf.edit(PdfInput(_Bytes(bytes)));
    await editor.save(_Discard());
    await editor.dispose();
  }
}

Future<void> _work((SendPort, Uint8List, bool) args) async {
  final (started, bytes, leaves) = args;
  final pdf = Pdf(config: const PdfConfig(concurrency: 4));
  for (var i = 0; i < 4; i++) {
    unawaited(_saveForever(pdf, bytes));
  }
  await Future<void>.delayed(const Duration(milliseconds: 20));
  if (leaves) Isolate.exit(started, null);
  started.send(null);
}

Future<void> main(List<String> args) async {
  final [mode, path] = args;
  final bytes = File(path).readAsBytesSync();
  if (mode == 'exit') {
    final pdf = Pdf();
    unawaited(_saveForever(pdf, bytes));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    exit(0);
  }
  final started = ReceivePort();
  for (var i = 0; i < 3; i++) {
    await Isolate.spawn(_work, (started.sendPort, bytes, i == 0));
  }
  await started.take(3).drain<void>();
  await Future<void>.delayed(Duration(milliseconds: Random().nextInt(30)));
}
