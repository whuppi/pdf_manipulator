// io-exempt: the sample merges files on disk, as the README shows.
// dart format off
// #region merge_files
import 'dart:io';

import 'package:pdf_manipulator/pdf_manipulator.dart';
import 'package:pdf_manipulator/io.dart'; // adds PdfFile / FileSource / FileSink

// #endregion
// dart format on

Future<void> mergeFiles() async {
  // dart format off
  // #region merge_files
  final pdf = Pdf();

  // read the two PDFs straight from disk; PdfFile opens and closes each file
  final firstPdf = PdfFile(File('first.pdf'));
  final secondPdf = PdfFile(File('second.pdf'));

  // write the result straight to a file
  final output = await FileSink.open(File('merged.pdf'));

  // the merge call is identical
  await pdf.merge([firstPdf, secondPdf], output);

  // flush the file, then dispose it
  await output.close();
  await pdf.dispose();
  // #endregion
  // dart format on
}
