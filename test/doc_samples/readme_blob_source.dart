// dart format off
// #region blob_source
import 'package:pdf_manipulator/web.dart';

// #endregion
// dart format on
import 'package:pdf_manipulator/pdf_manipulator.dart';
import 'package:web/web.dart' as web;

Future<PdfDocumentHandle> openBlob(Pdf pdf, web.File file) async {
  // dart format off
  // #region blob_source
  final doc = await pdf.open(PdfInput(BlobSource(file))); // file is a web.File
  // #endregion
  // dart format on
  return doc;
}
