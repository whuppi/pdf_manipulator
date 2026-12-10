import 'dart:typed_data';

import 'package:pdf_manipulator/pdf_manipulator.dart';
import 'package:test/test.dart';

import '../fixtures/handwritten.dart';
import 'extract_text.dart';
import 'plain_bytes.dart';
import 'test_source_sink.dart';

/// Proves that [out], made from [pagePrunePdf], holds the pages in [kept]
/// (in that order) and nothing of the others (#261).
///
/// A dropped page's content stream, field value and alias name are absent from the raw
/// bytes: the save copies an `ASCIIHexDecode` stream and a string byte for
/// byte, so their absence means the objects were not written. Each kept page
/// still shows its text and the media box it inherited from an inner
/// `/Pages` node, and its field is the only one left.
Future<void> expectOnlyPrunedPages(
  Pdf pdf,
  Uint8List out,
  List<int> kept,
) async {
  // bytegrep-exempt: a leak negative, the claim is about written bytes.
  final raw = String.fromCharCodes(
    await plainBytes(pdf, out),
  ); // bytegrep-exempt
  final truth = pagePruneTruth;
  for (var i = 0; i < truth.pageCount; i++) {
    final keep = kept.contains(i);
    expect(
      raw.contains(truth.contentHex(i)),
      keep,
      reason:
          'page $i content stream ${keep ? 'kept' : 'written though dropped'}',
    );
    expect(
      raw.contains(truth.value(i)),
      keep,
      reason: 'page $i field ${keep ? 'kept' : 'written though dropped'}',
    );
    expect(
      raw.contains('(${truth.alias(i)})'),
      keep,
      reason: 'page $i alias ${keep ? 'kept' : 'left naming a removed name'}',
    );
  }

  final doc = await pdf.open(PdfInput(src(out)));
  addTearDown(doc.dispose);
  expect(doc.pageCount, kept.length);
  expect(
    [for (final page in await doc.pageInfo()) page.label],
    [for (final i in kept) truth.label(i)],
    reason: 'each kept page keeps its label',
  );
  for (var p = 0; p < kept.length; p++) {
    final text = await extractTextToString(doc, pages: PdfPages.single(p));
    expect(text, contains(truth.marker(kept[p])));
  }
  final fields = (await doc.formFields()).map((f) => f.name).toSet();
  expect(fields, {for (final i in kept) 'field_$i'});
  await doc.dispose();

  final editor = await pdf.edit(PdfInput(src(out)));
  addTearDown(editor.dispose);
  for (var p = 0; p < kept.length; p++) {
    final box = (await editor.pageInfo(
      pages: PdfPages.single(p),
    )).single.mediaBox;
    expect(
      (box.width, box.height),
      truth.mediaBox,
      reason: 'page $p lost the media box it inherited',
    );
  }
  await editor.dispose();
}
