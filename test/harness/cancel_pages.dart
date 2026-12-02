import 'dart:typed_data';

import 'package:pdf_manipulator/pdf_manipulator.dart';

import 'test_source_sink.dart';

/// Words per page of [buildTextPages].
const _wordsPerPage = 360;

/// A document of [count] pages with text on every page: [label] and the page
/// number, then words that do not repeat, so the page's content stream does
/// not compress to a few bytes. Its size is several times the engine's 64 KiB
/// read buffer, so an op that touches every page reads the source again after
/// the open.
Future<Uint8List> buildTextPages(
  Pdf pdf, {
  required int count,
  required String label,
}) async {
  final builder = await pdf.build();
  for (var i = 0; i < count; i++) {
    final page = await builder.addPage(PdfPageSize.points(612, 792));
    var state = ((i + 1) * 2654435761) & 0xFFFFFFFF;
    final words = <String>['$label page $i'];
    for (var w = 0; w < _wordsPerPage; w++) {
      // A 32-bit generator: the product stays exact in a JavaScript number.
      state = (state * 1664525 + 1013904223) & 0xFFFFFFFF;
      words.add(state.toRadixString(36));
    }
    await page.paragraph(words.join(' '));
  }
  final sink = TestSink();
  await builder.save(sink);
  await builder.dispose();
  return sink.takeBytes();
}
