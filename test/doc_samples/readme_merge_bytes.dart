import 'dart:typed_data';

// dart format off
// #region merge_bytes
import 'package:pdf_manipulator/pdf_manipulator.dart';

// #endregion
// dart format on

Future<Uint8List> mergeBytes(
  Uint8List firstPdfBytes,
  Uint8List secondPdfBytes,
) async {
  // dart format off
  // #region merge_bytes
  // one Pdf instance, reused everywhere
  final pdf = Pdf();

  // your two PDFs, as inputs
  final firstPdf = PdfInput(MemorySource(firstPdfBytes));
  final secondPdf = PdfInput(MemorySource(secondPdfBytes));

  // where the merged PDF lands
  final output = MemorySink();

  // combine the two into the output
  await pdf.merge([firstPdf, secondPdf], output);

  // take the merged bytes, then dispose it
  final merged = output.takeBytes();
  await pdf.dispose();
  // #endregion
  // dart format on
  return merged;
}
