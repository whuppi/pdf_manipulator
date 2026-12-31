// dart format off
// #region url_source
import 'package:http/http.dart' as http;

// #endregion
// dart format on
import 'dart:typed_data';

import 'package:pdf_manipulator/pdf_manipulator.dart';

// dart format off
// #region url_source
class UrlSource implements DataSource {
  // length from a HEAD request
  UrlSource(this.uri, this.length);
  final Uri uri;
  @override
  final int length;

  @override
  Future<Uint8List> readAt(int offset, int count) async {
    final res = await http.get(
      uri,
      headers: {'range': 'bytes=$offset-${offset + count - 1}'},
    );
    return res.bodyBytes;
  }

  @override
  // nothing to let go of
  void close() {}
}

// #endregion
// dart format on

Future<PdfDocumentHandle> openFromUrl(
  Pdf pdf,
  Uri uri,
  int contentLength,
) async {
  // dart format off
  // #region url_source
  // then use it exactly like any other source
  final doc = await pdf.open(PdfInput(UrlSource(uri, contentLength)));
  // #endregion
  // dart format on
  return doc;
}
