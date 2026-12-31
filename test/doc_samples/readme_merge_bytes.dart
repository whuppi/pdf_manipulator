import 'dart:typed_data';

// dart format off
// #region merge_bytes
import 'package:pdf_manipulator/pdf_manipulator.dart';

// #endregion
// dart format on

Future<Uint8List> mergeBytes(
  Uint8List idScanBytes,
  Uint8List addressProofBytes,
) async {
  // dart format off
  // #region merge_bytes
  // one Pdf instance, reused everywhere
  final pdf = Pdf();

  // the ID scan and the proof of address, as inputs
  final idScan = PdfInput(MemorySource(idScanBytes));
  final addressProof = PdfInput(MemorySource(addressProofBytes));

  // where the merged PDF lands
  final output = MemorySink();

  // combine the two into the output
  await pdf.merge([idScan, addressProof], output);

  // take the pack's bytes, then dispose it
  final pack = output.takeBytes();
  await pdf.dispose();
  // #endregion
  // dart format on
  return pack;
}
