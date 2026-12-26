// Writes what tool/linux_unwind/unwind_check.c sends an engine: a PDF, the
// request that opens it and the one that panics the engine, in the package's own
// wire format.
//
//   dart run tool/linux_unwind/requests.dart <out dir>

import 'dart:io';

import 'package:pdf_manipulator/src/bridge/protocol/binary_codec.dart' as bin;

import '../../test/fixtures/handwritten.dart';

void main(List<String> args) {
  final out = args.single;
  File('$out/doc.pdf').writeAsBytesSync(minimalPdf);
  File('$out/open.bin').writeAsBytesSync(
    bin.encodeRequest('open', {
      'sourceLength': minimalPdf.length,
      'password': null,
    }),
  );
  // An op only an engine built with test-support holds.
  File(
    '$out/panic.bin',
  ).writeAsBytesSync(bin.encodeRequest('testPanic', const {}));
}
