// io-exempt: the sample merges files on disk, as the README shows.
// dart format off
// #region merge_files
import 'dart:io';

import 'package:pdf_manipulator/pdf_manipulator.dart';
// adds PdfFile / FileSource / FileSink
import 'package:pdf_manipulator/io.dart';

// #endregion
// dart format on

Future<void> mergeFiles() async {
  // dart format off
  // #region merge_files
  final pdf = Pdf();

  // read the two PDFs straight from disk; PdfFile opens and closes each file
  final idScan = PdfFile(File('passport.pdf'));
  final addressProof = PdfFile(File('utility-bill.pdf'));

  // write the result straight to a file
  final output = await FileSink.open(File('application-pack.pdf'));

  // the merge call is the same
  await pdf.merge([idScan, addressProof], output);

  // flush the file, then dispose it
  await output.close();
  await pdf.dispose();
  // #endregion
  // dart format on
}
