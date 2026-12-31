// Holds every executor thread of the process, then opens a document, and
// prints what the open came to. Run by isolate_executors_test.dart.
//
// io-exempt: a subprocess payload; it prints what it saw and ends the process.

import 'dart:io';

import 'package:pdf_manipulator/pdf_manipulator.dart';
import 'package:pdf_manipulator/src/runtime/native/bindings.dart' as bindings;

import '../fixtures/handwritten.dart';
import 'test_source_sink.dart';

Future<void> main() async {
  final held = [for (var i = 0; i < 128; i++) bindings.executorBoot()];
  final pdf = Pdf();
  try {
    await pdf.open(PdfInput(src(minimalPdf)));
    stdout.writeln('opened');
  } catch (error) {
    stdout.writeln('$error');
  }
  held.forEach(bindings.executorTerminate);
  await pdf.dispose();
}
