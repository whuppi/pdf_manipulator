import 'dart:typed_data';

import 'package:pdf_manipulator/pdf_manipulator.dart';

import 'test_source_sink.dart';

/// Words per page of [buildTextPages] by default.
const _wordsPerPage = 360;

/// Words per page of [buildBulkyTextPages]: 200 pages of them are about
/// 7 MiB, more than the engine's blocks of a source can hold together (four
/// windows of 1 MiB), so an op that touches every page reads the source again
/// after the open.
const _bulkyWordsPerPage = 8000;

/// A page large enough that [_bulkyWordsPerPage] words stay on it.
final _bulkyPage = PdfPageSize.points(14400, 14400);

/// A document of [count] pages with text on every page: [label] and the page
/// number, then words that do not repeat, so the page's content stream does
/// not compress to a few bytes. It is several times the least read window of
/// 64 KiB; a source of it is read whole by one larger window, so a test that
/// needs an op to read the source again after the open builds
/// [buildBulkyTextPages].
Future<Uint8List> buildTextPages(
  Pdf pdf, {
  required int count,
  required String label,
}) => _build(
  pdf,
  count: count,
  label: label,
  words: _wordsPerPage,
  size: PdfPageSize.points(612, 792),
);

/// [buildTextPages] with pages of [_bulkyWordsPerPage] words: the document is
/// larger than the blocks the engine keeps of a source, whatever its window.
Future<Uint8List> buildBulkyTextPages(
  Pdf pdf, {
  required int count,
  required String label,
}) => _build(
  pdf,
  count: count,
  label: label,
  words: _bulkyWordsPerPage,
  size: _bulkyPage,
);

Future<Uint8List> _build(
  Pdf pdf, {
  required int count,
  required String label,
  required int words,
  required PdfPageSize size,
}) async {
  final builder = await pdf.build();
  for (var i = 0; i < count; i++) {
    final page = await builder.addPage(size);
    var state = ((i + 1) * 2654435761) & 0xFFFFFFFF;
    final text = <String>['$label page $i'];
    for (var w = 0; w < words; w++) {
      // A 32-bit generator: the product stays exact in a JavaScript number.
      state = (state * 1664525 + 1013904223) & 0xFFFFFFFF;
      text.add(state.toRadixString(36));
    }
    await page.paragraph(text.join(' '));
  }
  final sink = TestSink();
  await builder.save(sink);
  await builder.dispose();
  return sink.takeBytes();
}
