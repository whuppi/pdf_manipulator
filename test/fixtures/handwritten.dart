// Hand-authored micro fixtures — a THIRD independent producer (after
// dart-pdf and qpdf): every byte below was written by a human against
// the PDF spec. Includes deliberately broken inputs (garbage, empty,
// truncated) and the uncompressed leak probe that only handwriting
// can provide.

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'latin_subset_font.dart';
import 'subset_fallback_font.dart';

const testCertPem = '''
-----BEGIN CERTIFICATE-----
MIIDSTCCAjGgAwIBAgIUexfMwJDl5Rlv9CCPzlG2ZMWIrigwDQYJKoZIhvcNAQEL
BQAwNDEWMBQGA1UEAwwNcGRmb3hpZGUtdGVzdDENMAsGA1UECgwEVGVzdDELMAkG
A1UEBhMCVVMwHhcNMjYwNDI0MDg1NDA1WhcNMzYwNDIxMDg1NDA1WjA0MRYwFAYD
VQQDDA1wZGZveGlkZS10ZXN0MQ0wCwYDVQQKDARUZXN0MQswCQYDVQQGEwJVUzCC
ASIwDQYJKoZIhvcNAQEBBQADggEPADCCAQoCggEBAMvG5TAigvrKPPkWY4CAoye5
SXu32oTJZkzXZWMWETPosyhUxzu1UAezQpgosBV3oH1tTq7BjWEol1dI1eYplXWF
4Rpry3meJIGkiAbBLTn64UbP886sxQvplpAYcGLeWbT6LTdCvI1BOk55w9eC1RjF
Vx/ib/YYsgHyBFXIWSpz3d+eZOFnS5PwdkUaj0zk/KTHIFIXE7GoeaAGtDkKLmfP
ZOh0HMXTRslPF8n/ls42OGPiB9nB5f6Gd4mptU6kLxmh8KTsfSTWxiqmisX2u5kO
HL4t+7Ld9Y5vJAHfAN6QMWhmI3ESzZPp9i6+MuLGOhjmnGV2Si0i/uaS6vvURPsC
AwEAAaNTMFEwHQYDVR0OBBYEFGGx/fXllkuIQcEuZQPTJV7qJ43dMB8GA1UdIwQY
MBaAFGGx/fXllkuIQcEuZQPTJV7qJ43dMA8GA1UdEwEB/wQFMAMBAf8wDQYJKoZI
hvcNAQELBQADggEBAHavjpwAV1Dq3XBEMz/+X9bGfZ8i5zfMjeywhhUUAnGSzl24
c3tKigiknq45lJ2ITZDxuLXqdG8oU549hnrGw3Ja0RdKvHSBCvOTBs0APnNX07V4
aoq9gdNQnXKynVlOeFiccvtYeu9o9OGFTttfQbpB0Dpe568YH7NhV3DxEdtsKoK+
rTUImAGg+mebrEe6ts9FV/lEwnMOJnCdvH9c215yuIWK+fCn3qcPmzWWv08oEr4w
8Xy/7D8D6MtVlWFXT3YgogusJECJUXioAai4XUI3bAoNwSTw4vwGnnA9+82Nv5qU
2YWiHsI5E2QSTEFR4Njsmjjrj0FkQtyKdDBOQKs=
-----END CERTIFICATE-----''';

const testKeyPem = '''
-----BEGIN PRIVATE KEY-----
MIIEvQIBADANBgkqhkiG9w0BAQEFAASCBKcwggSjAgEAAoIBAQDLxuUwIoL6yjz5
FmOAgKMnuUl7t9qEyWZM12VjFhEz6LMoVMc7tVAHs0KYKLAVd6B9bU6uwY1hKJdX
SNXmKZV1heEaa8t5niSBpIgGwS05+uFGz/POrMUL6ZaQGHBi3lm0+i03QryNQTpO
ecPXgtUYxVcf4m/2GLIB8gRVyFkqc93fnmThZ0uT8HZFGo9M5PykxyBSFxOxqHmg
BrQ5Ci5nz2TodBzF00bJTxfJ/5bONjhj4gfZweX+hneJqbVOpC8ZofCk7H0k1sYq
porF9ruZDhy+Lfuy3fWObyQB3wDekDFoZiNxEs2T6fYuvjLixjoY5pxldkotIv7m
kur71ET7AgMBAAECggEABgy78Hzlzz+X0Hv7V5ekwGDThKpwVgbgqaFaGjdP1W8F
ep9httfALipX7MqFx8K1xLjXtX/Q4bSMdwPrjcS9nNqXqerPWfykRXu2qh9WvLpC
W+bVQdUxQxRGlbU+s5YPAGd5ANios7eJsptngWDEpifzA+L7bfP3vO+2yeaDzIB3
JQ+wYST0SWm3x3FGM7SCwA9wpNBA38igTJmlppdZIoifzTsb/Q34NmWUEqijVTB8
DbofDAVW2c9qW/78VABLvDGSOcQUqclDPInBvVjQ8nzv1BaagkyXeKIwRSR3t6Py
WVJge9fEirgv8nnqKbpLqfPrYTJPit3revUHeheHgQKBgQD9yDujq4Ty3VQq3ajd
/GoV0NCaABaCeKfmIiiFo7NJRpCS8lrxMvDRfnsl6fCBFPfK8YU4HUxh6s0Rmxx6
UvDlD/7w3DFeUj/h+2/N3Nj+rYCFTJNens7lvvZS2ftt56d0DBk1JLTxQh+N/OX5
t82ZMRS/R4f/ibuWFvyJAAGFQQKBgQDNjsodPy6aXVCR82NxEJ3XLuZWCwJoFC7s
XMMWpjmXCLduBxVIJdCd21L74zX892o1uBLwsuQZZPVUd0zCmCXhonxkhpit3I4S
qAs86zxmZE9QsoBDk6ECDZ6t5OiBMA6AwdMH4e8GOkZDLcizfc2CINipb8+U0qqC
tBCwmvvPOwKBgCM2FfhGgwLDbLsp2BU8wWdXeqnzWywtG3aVxLOOHAENtl99Gtse
a0VV3DZNeB4gz6Sr0AUSI5fuYReRQulB+sR9bKz0kDD7DnwHS+LvQnhLkGpuToAx
XpmH3ltufTEplBVI3HKALk7PEtu7fBkixHb91VgYz6jH7mwLsmw7wPpBAoGAEvNp
Gs0qZLzZorsHnfLkOmRug9w7+pBxywS6T6o/gPciwhgRFDe4RfVkbyiBX7MHrbAs
vtgfQ2AVZhYhk4cnZufuA+6MwOqmhn3Lm3Asf1wcG9p5DMHdhCzxRiLmdJKTo7c6
120y9iYFOEhOSo38llSk5OoT/yp04dvr9fwz3uUCgYEA59f1MW3cQ/p1+w/k44e+
s16ZGDxNc06rhp4oTpM+Ey5RtGgkWh0R10EbeXQEEpmfy4tf3OoKb9UCgSLYvGxP
jIPhvqZJe3pGRdwJG55rJLtS466z5MKG/WKmqFecLejDcVg9qblh9AW5PSvyzcQW
gT7yGRIIu9uNETw/d7mV+7Y=
-----END PRIVATE KEY-----''';

/// Minimal valid PDF — one blank A4 page (595×842 points).
final Uint8List minimalPdf = _offsetPdf([
  // 1: catalog
  '<< /Type /Catalog /Pages 2 0 R >>',
  // 2: page tree
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  // 3: page
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] >>',
]);

/// [minimalPdf] with a trailer file identifier (`/ID`) of two equal halves.
final Uint8List fileIdPdf = _offsetPdf(
  [
    // 1: catalog
    '<< /Type /Catalog /Pages 2 0 R >>',
    // 2: page tree
    '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
    // 3: page
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] >>',
  ],
  trailerExtra:
      '/ID [<00112233445566778899AABBCCDDEEFF> <00112233445566778899AABBCCDDEEFF>]',
);

/// Three pages that each say which they are: the page at `i` shows the text
/// `PAGE-` and the letter at `i`, is `200 + 10 * i + base` high, has a text
/// annotation `NOTE-` letter with an appearance, a text field named after its
/// letter, and draws an image `i + 2` pixels wide. With [turned] it is also
/// shown `90 * i` degrees turned.
Uint8List distinctPagesPdf({
  String letters = 'ABC',
  int base = 0,
  bool turned = false,
}) {
  // Objects: 1 catalog, 2 page tree, 3 font, then six per page.
  final kids = [for (var i = 0; i < letters.length; i++) '${4 + 6 * i} 0 R'];
  final fields = [for (var i = 0; i < letters.length; i++) '${8 + 6 * i} 0 R'];
  final objects = [
    '<< /Type /Catalog /Pages 2 0 R /AcroForm << /Fields [${fields.join(' ')}] /DA (/Helv 0 Tf 0 g) /DR << /Font << /Helv 3 0 R >> >> >> >>',
    '<< /Type /Pages /Kids [${kids.join(' ')}] /Count ${letters.length} >>',
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
  ];
  for (var i = 0; i < letters.length; i++) {
    final letter = letters[i];
    final at = 4 + 6 * i;
    final content =
        'BT /F1 12 Tf 20 100 Td (PAGE-$letter) Tj ET q 20 0 0 10 10 20 cm /Im0 Do Q';
    final pixels = 'a' * (i + 2);
    final page =
        '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 ${200 + 10 * i + base}] '
        '/Resources << /Font << /F1 3 0 R >> /XObject << /Im0 ${at + 2} 0 R >> >> '
        '${turned ? '/Rotate ${90 * i} ' : ''}'
        '/Contents ${at + 1} 0 R /Annots [${at + 3} 0 R ${at + 4} 0 R] >>';
    final image =
        '<< /Type /XObject /Subtype /Image /Width ${i + 2} /Height 1 '
        '/ColorSpace /DeviceGray /BitsPerComponent 8 /Length ${pixels.length} >>\n'
        'stream\n$pixels\nendstream';
    final note =
        '<< /Type /Annot /Subtype /Text /Rect [150 150 170 170] /Contents (NOTE-$letter) '
        '/AP << /N ${at + 5} 0 R >> >>';
    objects.addAll([
      page,
      '<< /Length ${content.length} >>\nstream\n$content\nendstream',
      image,
      note,
      '<< /Type /Annot /Subtype /Widget /FT /Tx /T (field$letter) /Rect [20 40 90 60] /P $at 0 R >>',
      '<< /Type /XObject /Subtype /Form /BBox [0 0 20 20] /Length 14 >>\nstream\n0 0 20 20 re f\nendstream',
    ]);
  }
  return _offsetPdf(objects);
}

/// The text each line of [standard14TextPdf] shows after its face number.
const standard14TextMarker = 'Hamburgefonstiv 0123';

/// One page with twelve lines of text, one in each of the standard Helvetica,
/// Times and Courier faces, none of them embedded and none with an
/// `/Encoding`. Line n reads `FACE n` and [standard14TextMarker].
final Uint8List standard14TextPdf = () {
  const faces = [
    'Helvetica',
    'Helvetica-Bold',
    'Helvetica-Oblique',
    'Helvetica-BoldOblique',
    'Times-Roman',
    'Times-Bold',
    'Times-Italic',
    'Times-BoldItalic',
    'Courier',
    'Courier-Bold',
    'Courier-Oblique',
    'Courier-BoldOblique',
  ];
  final fonts = [
    for (var i = 0; i < faces.length; i++) '/F${i + 1} ${i + 5} 0 R',
  ].join(' ');
  final content = [
    for (var n = 1; n <= faces.length; n++)
      'BT /F$n 14 Tf 40 ${800 - 40 * n} Td (FACE $n $standard14TextMarker) Tj ET',
  ].join('\n');
  return _offsetPdf([
    // 1: catalog
    '<< /Type /Catalog /Pages 2 0 R >>',
    // 2: page tree
    '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
    // 3: page
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Resources << /Font << $fonts >> >> /Contents 4 0 R >>',
    // 4: the twelve lines
    _streamBody('', content),
    // 5 to 16: the twelve fonts
    for (final face in faces)
      '<< /Type /Font /Subtype /Type1 /BaseFont /$face >>',
  ]);
}();

/// The word [standardEncodingQuotesPdf] shows before its quote characters.
const standardEncodingQuotesMarker = 'QUOTES';

/// One page in non-embedded Helvetica with no `/Encoding`, so StandardEncoding
/// applies: code 0x27 is a right quote, 0x60 a left quote, 0xA9 a straight
/// quote and 0xAE the fi ligature. Shows [standardEncodingQuotesMarker] and
/// those four codes.
final Uint8List standardEncodingQuotesPdf = _offsetPdf([
  // 1: catalog
  '<< /Type /Catalog /Pages 2 0 R >>',
  // 2: page tree
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  // 3: page
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Resources << /Font << /F1 5 0 R >> >> /Contents 4 0 R >>',
  // 4: the text
  _streamBody('', r'BT /F1 18 Tf 72 720 Td (QUOTES \047 \140 \251 \256) Tj ET'),
  // 5: Helvetica, no /Encoding
  '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
]);

/// The word [differencesPdf] shows before its three redefined codes.
const differencesMarker = 'DIFF';

/// One page in non-embedded Helvetica whose `/Encoding` is WinAnsi with a
/// `/Differences` array that gives codes 65, 66 and 67 the glyphs Euro,
/// Aacute and bullet. Shows [differencesMarker] and those three codes.
final Uint8List differencesPdf = _offsetPdf([
  // 1: catalog
  '<< /Type /Catalog /Pages 2 0 R >>',
  // 2: page tree
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  // 3: page
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Resources << /Font << /F1 5 0 R >> >> /Contents 4 0 R >>',
  // 4: the text
  _streamBody('', 'BT /F1 18 Tf 72 720 Td (DIFF ABC) Tj ET'),
  // 5: Helvetica with a /Differences encoding
  '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding << /Type /Encoding /BaseEncoding /WinAnsiEncoding /Differences [65 /Euro /Aacute /bullet] >> >>',
]);

/// The line [copiedWinAnsiCodesPdf] shows: WinAnsi's curly marks and dash.
const winAnsiMarksLine = 'It\u2019s \u201cso\u201d 1\u20132';

/// One page showing [winAnsiMarksLine] in the codes of WinAnsiEncoding, in a
/// font whose /ToUnicode maps every code to itself, as some writers do: read
/// as written, its marks are C1 control codes.
final Uint8List copiedWinAnsiCodesPdf = _offsetPdf([
  '<< /Type /Catalog /Pages 2 0 R >>',
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Resources << /Font << /F1 5 0 R >> >> /Contents 4 0 R >>',
  _streamBody(
    '',
    'BT /F1 18 Tf 72 720 Td <4974927320 93736F9420 319632> Tj ET',
  ),
  '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding /ToUnicode 6 0 R >>',
  _streamBody(
    '',
    '/CIDInit /ProcSet findresource begin 12 dict begin begincmap '
        '/CMapName /X def /CMapType 2 def '
        '1 begincodespacerange <00> <FF> endcodespacerange '
        '1 beginbfrange <00> <FF> <0000> endbfrange endcmap end end',
  ),
]);

/// The word [symbolFontPdf] shows in Helvetica.
const symbolFontMarker = 'SYMBOL';

/// One page with a line in non-embedded Helvetica ([symbolFontMarker]) and a
/// line in non-embedded Symbol, a face no substitute exists for.
final Uint8List symbolFontPdf = _offsetPdf([
  // 1: catalog
  '<< /Type /Catalog /Pages 2 0 R >>',
  // 2: page tree
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  // 3: page
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Resources << /Font << /F1 5 0 R /F2 6 0 R >> >> /Contents 4 0 R >>',
  // 4: the text
  _streamBody(
    '',
    'BT /F1 18 Tf 72 720 Td ($symbolFontMarker) Tj ET\n'
        'BT /F2 18 Tf 72 680 Td (abc) Tj ET',
  ),
  // 5: Helvetica
  '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
  // 6: Symbol
  '<< /Type /Font /Subtype /Type1 /BaseFont /Symbol >>',
]);

/// A Type 1 font whose descriptor holds a TrueType program (`/FontFile2`), a
/// program of another kind than the font. The stream is four bytes, never
/// parsed.
final Uint8List type1WithTrueTypeProgramPdf = _offsetPdf([
  // 1: catalog
  '<< /Type /Catalog /Pages 2 0 R >>',
  // 2: page tree
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  // 3: page
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Resources << /Font << /F1 5 0 R >> >> >>',
  // 4: the program
  _streamBody('', 'abcd'),
  // 5: a Type 1 font
  '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /FontDescriptor 6 0 R >>',
  // 6: the descriptor
  '<< /Type /FontDescriptor /FontName /Helvetica /Flags 32 /FontBBox [0 0 1000 1000] /ItalicAngle 0 /Ascent 900 /Descent -200 /CapHeight 700 /StemV 80 /FontFile2 4 0 R >>',
]);

/// [type1WithTrueTypeProgramPdf] with a TrueType font, the kind that takes a
/// `/FontFile2` program.
final Uint8List trueTypeWithTrueTypeProgramPdf = _offsetPdf([
  // 1: catalog
  '<< /Type /Catalog /Pages 2 0 R >>',
  // 2: page tree
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  // 3: page
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Resources << /Font << /F1 5 0 R >> >> >>',
  // 4: the program
  _streamBody('', 'abcd'),
  // 5: a TrueType font
  '<< /Type /Font /Subtype /TrueType /BaseFont /Helvetica /Encoding /WinAnsiEncoding /FontDescriptor 6 0 R >>',
  // 6: the descriptor
  '<< /Type /FontDescriptor /FontName /Helvetica /Flags 32 /FontBBox [0 0 1000 1000] /ItalicAngle 0 /Ascent 900 /Descent -200 /CapHeight 700 /StemV 80 /FontFile2 4 0 R >>',
]);

/// [minimalPdf] with a document information dictionary (object 4) that
/// names a title, an author and a creator.
final Uint8List infoPdf = _offsetPdf([
  // 1: catalog
  '<< /Type /Catalog /Pages 2 0 R >>',
  // 2: page tree
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  // 3: page
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] >>',
  // 4: document information
  '<< /Title (Source Title) /Author (Source Author) /Creator (Source Creator) >>',
], info: 4);

/// Hand-written single-page PDF whose content stream is UNCOMPRESSED
/// and contains the visible marker text below. Exists for exactly one
/// purpose: proving that encryption removes plaintext from the raw
/// bytes — a claim only checkable when the input provably HAS the
/// plaintext in its bytes (compressed fixtures never do).
final Uint8List leakProbePdf = _offsetPdf([
  // 1: catalog
  '<< /Type /Catalog /Pages 2 0 R >>',
  // 2: page tree
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  // 3: page
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Resources << /Font << /F1 5 0 R >> >> /Contents 4 0 R >>',
  // 4: the uncompressed content stream [leakProbeMarker] lives in
  _streamBody('', 'BT /F1 18 Tf 72 720 Td ($leakProbeMarker) Tj ET'),
  // 5: Helvetica font
  '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
]);

/// Three pages of uncompressed text; the middle page's own text holds a
/// `---` run, so a separator count cannot be fooled by page content.
final Uint8List dashTextThreePagePdf = _offsetPdf([
  // 1: catalog
  '<< /Type /Catalog /Pages 2 0 R >>',
  // 2: page tree
  '<< /Type /Pages /Kids [3 0 R 5 0 R 7 0 R] /Count 3 >>',
  // 3, 5, 7: pages
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Resources << /Font << /F1 9 0 R >> >> /Contents 4 0 R >>',
  _streamBody('', 'BT /F1 18 Tf 72 720 Td (FIRSTPAGE alpha) Tj ET'),
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Resources << /Font << /F1 9 0 R >> >> /Contents 6 0 R >>',
  _streamBody('', 'BT /F1 18 Tf 72 720 Td (SECONDPAGE --- beta) Tj ET'),
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Resources << /Font << /F1 9 0 R >> >> /Contents 8 0 R >>',
  _streamBody('', 'BT /F1 18 Tf 72 720 Td (THIRDPAGE gamma) Tj ET'),
  // 9: Helvetica font
  '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
]);

/// The marker drawn (uncompressed) inside [leakProbePdf].
const leakProbeMarker = 'LEAKMARK SECRET CONTENT HERE';

/// One blank page and one unfiltered stream of [length] pseudo-random bytes.
/// Random bytes do not deflate, so a rewrite keeps the stream as it is.
Uint8List randomStreamPdf(int length) {
  final random = Random(7);
  final data = String.fromCharCodes(
    List.generate(length, (_) => random.nextInt(256)),
  );
  return _offsetPdf([
    '<< /Type /Catalog /Pages 2 0 R /Extra 4 0 R >>',
    '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] >>',
    _streamBody('', data),
  ]);
}

/// One blank page and one unfiltered stream of repeated text, [lines] lines
/// long: a rewrite deflates it to a small part of its size.
Uint8List repeatedStreamPdf(int lines) {
  final data = List.generate(
    lines,
    (i) => 'line ${i % 7} of the repeated stream\n',
  ).join();
  return _offsetPdf([
    '<< /Type /Catalog /Pages 2 0 R /Extra 4 0 R >>',
    '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] >>',
    _streamBody('', data),
  ]);
}

/// The text drawn on the page of [imageAndFontPdf].
const imageAndFontMarker = 'IMAGEFONT PAGE';

/// One page with text, a 128×128 gray image of pseudo-random bytes (they do
/// not deflate) and an embedded TrueType font program. Merged with itself,
/// every merged page carries its own copy of the image and the font file.
final Uint8List imageAndFontPdf = _imageAndFontPdf();

Uint8List _imageAndFontPdf() {
  final random = Random(11);
  final pixels = String.fromCharCodes(
    List.generate(128 * 128, (_) => random.nextInt(256)),
  );
  final font = String.fromCharCodes(subsetCjkFallbackFont);
  return _offsetPdf([
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Resources << /Font << /F1 5 0 R /F2 6 0 R >> /XObject << /Im1 8 0 R >> >> /Contents 4 0 R >>',
    _streamBody(
      '',
      'BT /F1 18 Tf 72 780 Td ($imageAndFontMarker) Tj ET q 200 0 0 200 72 500 cm /Im1 Do Q',
    ),
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
    '<< /Type /Font /Subtype /TrueType /BaseFont /SubsetFace /FontDescriptor 7 0 R >>',
    '<< /Type /FontDescriptor /FontName /SubsetFace /Flags 4 /FontBBox [0 0 1000 1000] /ItalicAngle 0 /Ascent 800 /Descent -200 /CapHeight 700 /StemV 80 /FontFile2 9 0 R >>',
    _streamBody(
      '/Type /XObject /Subtype /Image /Width 128 /Height 128 /ColorSpace /DeviceGray /BitsPerComponent 8',
      pixels,
    ),
    _streamBody('/Length1 ${font.length}', font),
  ]);
}

/// Advance widths of code 32..126, per 1000 em, from the subset's hmtx.
const _latinSubsetWidths =
    '318 401 460 838 636 950 780 275 390 390 500 838 318 361 318 337 636 '
    '636 636 636 636 636 636 636 636 636 337 337 838 838 838 531 1000 684 '
    '686 698 770 632 575 775 752 295 295 656 557 863 748 787 603 787 695 '
    '635 611 732 684 989 685 611 685 390 337 390 838 500 500 613 635 550 '
    '635 615 352 635 634 278 278 579 278 974 634 612 635 635 411 521 392 '
    '634 592 818 592 592 525 636 337 636 838';

/// A one-page tagged PDF that conforms to PDF/UA-1 (ISO 14289-1): marked
/// content, a structure tree with a heading and a paragraph, a document
/// language and title, and an embedded TrueType font with widths and a
/// `/ToUnicode` map. The font is the DejaVu Sans subset of
/// `latin_subset_font.dart` (licence vendored with the engine).
final Uint8List uaConformingPdf = _uaTaggedPdf();

/// [uaConformingPdf] with no title in its XMP metadata, and no `/Info`.
final Uint8List uaUntitledPdf = _uaTaggedPdf(title: false);

/// [uaConformingPdf] whose XMP metadata also carries the PDF/A-2b
/// identification, with no extension schema describing the `pdfuaid`
/// properties.
final Uint8List pdfaUndeclaredUaPdf = _uaTaggedPdf(pdfaId: true);

/// [pdfaUndeclaredUaPdf] with the extension schema that describes `pdfuaid`.
final Uint8List pdfaDeclaredUaPdf = _uaTaggedPdf(pdfaId: true, declared: true);

Uint8List _uaTaggedPdf({
  bool title = true,
  bool pdfaId = false,
  bool declared = false,
}) {
  final font = String.fromCharCodes(latinSubsetFont);
  const widths = _latinSubsetWidths;
  final xmp =
      '<?xpacket begin="\u00EF\u00BB\u00BF" id="W5M0MpCehiHzreSzNTczkc9d"?>\n'
      '<x:xmpmeta xmlns:x="adobe:ns:meta/">\n'
      '<rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">\n'
      '<rdf:Description rdf:about="" '
      'xmlns:dc="http://purl.org/dc/elements/1.1/" '
      'xmlns:pdfuaid="http://www.aiim.org/pdfua/ns/id/">\n'
      '${title ? '<dc:title><rdf:Alt><rdf:li xml:lang="x-default">Accessible '
                'document</rdf:li></rdf:Alt></dc:title>\n' : ''}'
      '<pdfuaid:part>1</pdfuaid:part>\n'
      '</rdf:Description>\n'
      '${pdfaId ? '<rdf:Description rdf:about="" '
                'xmlns:pdfaid="http://www.aiim.org/pdfa/ns/id/">\n'
                '<pdfaid:part>2</pdfaid:part>\n'
                '<pdfaid:conformance>B</pdfaid:conformance>\n'
                '</rdf:Description>\n' : ''}'
      '${declared ? '<rdf:Description rdf:about="" '
                'xmlns:pdfaExtension="http://www.aiim.org/pdfa/ns/extension/" '
                'xmlns:pdfaSchema="http://www.aiim.org/pdfa/ns/schema#" '
                'xmlns:pdfaProperty="http://www.aiim.org/pdfa/ns/property#">\n'
                '<pdfaExtension:schemas><rdf:Bag>'
                '<rdf:li rdf:parseType="Resource">\n'
                '<pdfaSchema:schema>PDF/UA identification schema'
                '</pdfaSchema:schema>\n'
                '<pdfaSchema:namespaceURI>http://www.aiim.org/pdfua/ns/id/'
                '</pdfaSchema:namespaceURI>\n'
                '<pdfaSchema:prefix>pdfuaid</pdfaSchema:prefix>\n'
                '<pdfaSchema:property><rdf:Seq>'
                '<rdf:li rdf:parseType="Resource">\n'
                '<pdfaProperty:name>part</pdfaProperty:name>\n'
                '<pdfaProperty:valueType>Integer</pdfaProperty:valueType>\n'
                '<pdfaProperty:category>internal</pdfaProperty:category>\n'
                '<pdfaProperty:description>The part of ISO 14289 followed'
                '</pdfaProperty:description>\n'
                '</rdf:li></rdf:Seq></pdfaSchema:property>\n'
                '</rdf:li></rdf:Bag></pdfaExtension:schemas>\n'
                '</rdf:Description>\n' : ''}'
      '</rdf:RDF>\n'
      '</x:xmpmeta>\n'
      '<?xpacket end="w"?>';
  return _offsetPdf([
    ('<< /Type /Catalog /Pages 2 0 R /MarkInfo << /Marked true >> '
        '/Lang (en) /ViewerPreferences << /DisplayDocTitle true >> '
        '/StructTreeRoot 6 0 R /Metadata 14 0 R >>'),
    '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
    ('<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] '
        '/Resources << /Font << /F1 10 0 R >> >> /Contents 4 0 R '
        '/StructParents 0 /Tabs /S >>'),
    _streamBody(
      '',
      '/Artifact BMC q 0.5 g 72 720 451 1 re f Q EMC\n'
          '/H1 << /MCID 0 >> BDC BT /F1 24 Tf 72 740 Td (Hello PDF) Tj ET '
          'EMC\n'
          '/P << /MCID 1 >> BDC BT /F1 12 Tf 72 690 Td (Accessible text) '
          'Tj ET EMC',
    ),
    '<< /Type /StructElem /S /Document /P 6 0 R /K [7 0 R 8 0 R] >>',
    ('<< /Type /StructTreeRoot /K 5 0 R /ParentTree 9 0 R '
        '/ParentTreeNextKey 1 >>'),
    '<< /Type /StructElem /S /H1 /P 5 0 R /Pg 3 0 R /K 0 >>',
    '<< /Type /StructElem /S /P /P 5 0 R /Pg 3 0 R /K 1 >>',
    '<< /Nums [0 [7 0 R 8 0 R]] >>',
    ('<< /Type /Font /Subtype /TrueType /BaseFont /DejaVuSans '
        '/FirstChar 32 /LastChar 126 /Widths [$widths] '
        '/Encoding /WinAnsiEncoding /FontDescriptor 11 0 R '
        '/ToUnicode 13 0 R >>'),
    ('<< /Type /FontDescriptor /FontName /DejaVuSans /Flags 32 '
        '/FontBBox [-1020 -463 1793 1232] /ItalicAngle 0 /Ascent 928 '
        '/Descent -236 /CapHeight 729 /StemV 80 /FontFile2 12 0 R >>'),
    _streamBody('/Length1 ${font.length}', font),
    _streamBody(
      '',
      '/CIDInit /ProcSet findresource begin 12 dict begin begincmap\n'
          '/CMapName /Adobe-Identity-UCS def /CMapType 2 def\n'
          '1 begincodespacerange <20> <7E> endcodespacerange\n'
          '1 beginbfrange <20> <7E> <0020> endbfrange\n'
          'endcmap CMapName currentdict /CMap defineresource pop end end',
    ),
    _streamBody('/Type /Metadata /Subtype /XML', xmp),
  ]);
}

/// A one-page file marked PDF/A-2b in its XMP metadata, with [descriptions]
/// (`rdf:Description` elements) after the identification. The proofs of the
/// XMP schema check differ only in these. The identification is written as
/// two elements, or as two attributes of its `rdf:Description` when
/// [attributeIdentification] is set. The page draws [content] with the
/// resource dictionary [resources] (`/Resources` and its value, or nothing).
/// [identification] replaces the identification's `rdf:Description`, and
/// [header] adds attributes to the `xpacket` header. [catalog] and [page] add
/// entries to the catalog and the page, and [objects] are objects 6 and up.
Uint8List _pdfaXmpPdf(
  String descriptions, {
  bool attributeIdentification = false,
  String? identification,
  String header = '',
  String content = '',
  String resources = '',
  String catalog = '',
  String page = '',
  String pages = '',
  List<String> objects = const [],
}) {
  final identificationBlock =
      identification ??
      (attributeIdentification
          ? '<rdf:Description rdf:about="" '
                'xmlns:pdfaid="http://www.aiim.org/pdfa/ns/id/" '
                'pdfaid:part="2" pdfaid:conformance="B"/>\n'
          : '<rdf:Description rdf:about="" '
                'xmlns:pdfaid="http://www.aiim.org/pdfa/ns/id/">\n'
                '<pdfaid:part>2</pdfaid:part>\n'
                '<pdfaid:conformance>B</pdfaid:conformance>\n'
                '</rdf:Description>\n');
  final xmp =
      '<?xpacket begin="\u00EF\u00BB\u00BF" id="W5M0MpCehiHzreSzNTczkc9d"$header?>\n'
      '<x:xmpmeta xmlns:x="adobe:ns:meta/">\n'
      '<rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">\n'
      '$identificationBlock'
      '$descriptions'
      '</rdf:RDF>\n'
      '</x:xmpmeta>\n'
      '<?xpacket end="w"?>';
  return _offsetPdf([
    '<< /Type /Catalog /Pages 2 0 R /Metadata 5 0 R $catalog >>',
    '<< /Type /Pages /Kids [3 0 R] /Count 1 $pages >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] $resources $page /Contents 4 0 R >>',
    _streamBody('', content),
    _streamBody('/Type /Metadata /Subtype /XML', xmp),
    ...objects,
  ]);
}

/// [_pdfaXmpPdf] with nothing after the identification.
final Uint8List pdfaIdentifiedPdf = _pdfaXmpPdf('');

/// [pdfaIdentifiedPdf] with the identification written as attributes of its
/// `rdf:Description`, which is how most producers write it.
final Uint8List pdfaAttributeIdentifiedPdf = _pdfaXmpPdf(
  '',
  attributeIdentification: true,
);

/// [_pdfaXmpPdf] with a property `cs:CustomNumber` whose value is a structure
/// of the type `ArticleNumber`, and an extension schema that describes the
/// schema `cs` and the type, the type naming the namespace `cp` of its
/// field. [describeType] drops the namespace of the type's field from the
/// schema.
Uint8List _pdfaValueTypePdf({required bool describeType}) => _pdfaXmpPdf(
  '<rdf:Description rdf:about="" '
  'xmlns:pdfaExtension="http://www.aiim.org/pdfa/ns/extension/" '
  'xmlns:pdfaSchema="http://www.aiim.org/pdfa/ns/schema#" '
  'xmlns:pdfaProperty="http://www.aiim.org/pdfa/ns/property#" '
  'xmlns:pdfaType="http://www.aiim.org/pdfa/ns/type#" '
  'xmlns:pdfaField="http://www.aiim.org/pdfa/ns/field#">\n'
  '<pdfaExtension:schemas><rdf:Bag><rdf:li rdf:parseType="Resource">\n'
  '<pdfaSchema:schema>Custom schema</pdfaSchema:schema>\n'
  '<pdfaSchema:namespaceURI>http://www.custom.com/ns/machines/2/'
  '</pdfaSchema:namespaceURI>\n'
  '<pdfaSchema:prefix>cs</pdfaSchema:prefix>\n'
  '<pdfaSchema:property><rdf:Seq><rdf:li rdf:parseType="Resource">\n'
  '<pdfaProperty:name>CustomNumber</pdfaProperty:name>\n'
  '<pdfaProperty:valueType>ArticleNumber</pdfaProperty:valueType>\n'
  '<pdfaProperty:category>external</pdfaProperty:category>\n'
  '<pdfaProperty:description>A number</pdfaProperty:description>\n'
  '</rdf:li></rdf:Seq></pdfaSchema:property>\n'
  '<pdfaSchema:valueType><rdf:Seq><rdf:li rdf:parseType="Resource">\n'
  '<pdfaType:type>ArticleNumber</pdfaType:type>\n'
  '${describeType ? '<pdfaType:namespaceURI>http://www.custom.com/ns/articlenumber/1/</pdfaType:namespaceURI>\n' : ''}'
  '<pdfaType:prefix>cp</pdfaType:prefix>\n'
  '<pdfaType:description>A number</pdfaType:description>\n'
  '<pdfaType:field><rdf:Seq><rdf:li rdf:parseType="Resource">\n'
  '<pdfaField:name>TextNumber</pdfaField:name>\n'
  '<pdfaField:valueType>Text</pdfaField:valueType>\n'
  '<pdfaField:description>The number</pdfaField:description>\n'
  '</rdf:li></rdf:Seq></pdfaType:field>\n'
  '</rdf:li></rdf:Seq></pdfaSchema:valueType>\n'
  '</rdf:li></rdf:Bag></pdfaExtension:schemas>\n'
  '</rdf:Description>\n'
  '<rdf:Description rdf:about="" '
  'xmlns:cs="http://www.custom.com/ns/machines/2/" '
  'xmlns:cp="http://www.custom.com/ns/articlenumber/1/">\n'
  '<cs:CustomNumber rdf:parseType="Resource">'
  '<cp:TextNumber>M17</cp:TextNumber></cs:CustomNumber>\n'
  '</rdf:Description>\n',
);

/// [_pdfaValueTypePdf] whose extension schema names the namespace of the
/// type's field.
final Uint8List pdfaValueTypeNamespacePdf = _pdfaValueTypePdf(
  describeType: true,
);

/// [_pdfaValueTypePdf] whose extension schema leaves the namespace of the
/// type's field unnamed.
final Uint8List pdfaUndescribedValueTypePdf = _pdfaValueTypePdf(
  describeType: false,
);

/// [_pdfaXmpPdf] whose page fills a rectangle with no colour operator, so
/// with the initial colour, DeviceGray.
final Uint8List pdfaUncolouredPdf = _pdfaXmpPdf(
  '',
  content: '0 0 100 100 re f',
);

/// [pdfaUncolouredPdf] with the fill colour set by a DeviceRGB operator, and
/// no output intent.
final Uint8List pdfaDeviceColourPdf = _pdfaXmpPdf(
  '',
  content: '1 0 0 rg 0 0 100 100 re f',
);

/// [pdfaDeviceColourPdf] whose page resources define `DefaultRGB`.
final Uint8List pdfaDefaultColourPdf = _pdfaXmpPdf(
  '',
  content: '1 0 0 rg 0 0 100 100 re f',
  resources:
      '/Resources << /ColorSpace << /DefaultRGB '
      '[/CalRGB << /WhitePoint [0.9505 1 1.089] >>] >> >>',
);

/// [pdfaDeviceColourPdf] whose page resources define `DefaultGray`, which
/// does not cover a DeviceRGB colour.
final Uint8List pdfaOtherDefaultColourPdf = _pdfaXmpPdf(
  '',
  content: '1 0 0 rg 0 0 100 100 re f',
  resources:
      '/Resources << /ColorSpace << /DefaultGray '
      '[/CalGray << /WhitePoint [0.9505 1 1.089] >>] >> >>',
);

/// [_pdfaXmpPdf] with a creation date under the XMP basic namespace, bound to
/// the prefix `xmp`.
final Uint8List pdfaXmpPrefixPdf = _pdfaXmpPdf(
  '<rdf:Description rdf:about="" '
  'xmlns:xmp="http://ns.adobe.com/xap/1.0/">\n'
  '<xmp:CreateDate>2024-01-01T00:00:00Z</xmp:CreateDate>\n'
  '</rdf:Description>\n',
);

/// [pdfaXmpPrefixPdf] with the same namespace bound to the older prefix
/// `xap`.
final Uint8List pdfaXapPrefixPdf = _pdfaXmpPdf(
  '<rdf:Description rdf:about="" '
  'xmlns:xap="http://ns.adobe.com/xap/1.0/">\n'
  '<xap:CreateDate>2024-01-01T00:00:00Z</xap:CreateDate>\n'
  '</rdf:Description>\n',
);

/// [_pdfaXmpPdf] with a title under the prefix `dc`, bound to the Dublin Core
/// namespace.
final Uint8List pdfaDublinCorePdf = _pdfaXmpPdf(
  '<rdf:Description rdf:about="" '
  'xmlns:dc="http://purl.org/dc/elements/1.1/">\n'
  '<dc:format>application/pdf</dc:format>\n'
  '</rdf:Description>\n',
);

/// [pdfaDublinCorePdf] with the prefix `dc` bound to a namespace of another
/// schema, no extension schema describing it.
final Uint8List pdfaForeignDcPdf = _pdfaXmpPdf(
  '<rdf:Description rdf:about="" '
  'xmlns:dc="http://example.com/ns/not-dublin-core/">\n'
  '<dc:format>application/pdf</dc:format>\n'
  '</rdf:Description>\n',
);

/// [_pdfaXmpPdf] with a property of the XMP basic schema written as an
/// attribute of its `rdf:Description`.
final Uint8List pdfaAttributePdf = _pdfaXmpPdf(
  '<rdf:Description rdf:about="" '
  'xmlns:xmp="http://ns.adobe.com/xap/1.0/" '
  'xmp:CreatorTool="Writer"/>\n',
);

/// [pdfaAttributePdf] with the property in a namespace no extension schema
/// describes.
final Uint8List pdfaForeignAttributePdf = _pdfaXmpPdf(
  '<rdf:Description rdf:about="" '
  'xmlns:foo="http://example.com/ns/foo/" '
  'foo:bar="Writer"/>\n',
);

/// [_pdfaXmpPdf] with a title that is a language alternative, which is what
/// the Dublin Core schema defines.
final Uint8List pdfaLangTitlePdf = _pdfaXmpPdf(
  '<rdf:Description rdf:about="" '
  'xmlns:dc="http://purl.org/dc/elements/1.1/">\n'
  '<dc:title><rdf:Alt><rdf:li xml:lang="x-default">Report</rdf:li></rdf:Alt>'
  '</dc:title>\n'
  '</rdf:Description>\n',
);

/// [pdfaLangTitlePdf] with the title written as a plain text.
final Uint8List pdfaPlainTitlePdf = _pdfaXmpPdf(
  '<rdf:Description rdf:about="" '
  'xmlns:dc="http://purl.org/dc/elements/1.1/">\n'
  '<dc:title>Report</dc:title>\n'
  '</rdf:Description>\n',
);

/// [pdfaXmpPrefixPdf] with a creation date that is no date.
final Uint8List pdfaBadDatePdf = _pdfaXmpPdf(
  '<rdf:Description rdf:about="" '
  'xmlns:xmp="http://ns.adobe.com/xap/1.0/">\n'
  '<xmp:CreateDate>yesterday</xmp:CreateDate>\n'
  '</rdf:Description>\n',
);

/// [_pdfaXmpPdf] with a property the XMP basic schema does not define.
final Uint8List pdfaUndefinedPropertyPdf = _pdfaXmpPdf(
  '<rdf:Description rdf:about="" '
  'xmlns:xmp="http://ns.adobe.com/xap/1.0/">\n'
  '<xmp:Nonesuch>1</xmp:Nonesuch>\n'
  '</rdf:Description>\n',
);

/// [_pdfaXmpPdf] with a property `cu:Count` of an extension schema that
/// defines it as an `Integer`. [count] is the value, [category] the category
/// of the property, [schemaPrefix] the prefix the schema's vocabulary is
/// written with, and [withPrefix] drops the `prefix` field of the schema.
Uint8List _pdfaCustomSchemaPdf({
  String count = '3',
  String category = 'external',
  String schemaPrefix = 'pdfaSchema',
  bool withPrefix = true,
}) => _pdfaXmpPdf(
  '<rdf:Description rdf:about="" '
  'xmlns:pdfaExtension="http://www.aiim.org/pdfa/ns/extension/" '
  'xmlns:$schemaPrefix="http://www.aiim.org/pdfa/ns/schema#" '
  'xmlns:pdfaProperty="http://www.aiim.org/pdfa/ns/property#">\n'
  '<pdfaExtension:schemas><rdf:Bag><rdf:li rdf:parseType="Resource">\n'
  '<$schemaPrefix:schema>Custom</$schemaPrefix:schema>\n'
  '<$schemaPrefix:namespaceURI>http://example.com/ns/custom/'
  '</$schemaPrefix:namespaceURI>\n'
  '${withPrefix ? '<$schemaPrefix:prefix>cu</$schemaPrefix:prefix>\n' : ''}'
  '<$schemaPrefix:property><rdf:Seq><rdf:li rdf:parseType="Resource">\n'
  '<pdfaProperty:name>Count</pdfaProperty:name>\n'
  '<pdfaProperty:valueType>Integer</pdfaProperty:valueType>\n'
  '<pdfaProperty:category>$category</pdfaProperty:category>\n'
  '<pdfaProperty:description>A count</pdfaProperty:description>\n'
  '</rdf:li></rdf:Seq></$schemaPrefix:property>\n'
  '</rdf:li></rdf:Bag></pdfaExtension:schemas>\n'
  '</rdf:Description>\n'
  '<rdf:Description rdf:about="" '
  'xmlns:cu="http://example.com/ns/custom/">\n'
  '<cu:Count>$count</cu:Count>\n'
  '</rdf:Description>\n',
);

/// An extension schema that defines `cu:Count` as an `Integer`, and its value.
final Uint8List pdfaCustomSchemaPdf = _pdfaCustomSchemaPdf();

/// [pdfaCustomSchemaPdf] with a value that is no integer.
final Uint8List pdfaCustomBadValuePdf = _pdfaCustomSchemaPdf(count: 'three');

/// [pdfaCustomSchemaPdf] whose property category is neither `internal` nor
/// `external`.
final Uint8List pdfaCustomBadCategoryPdf = _pdfaCustomSchemaPdf(
  category: 'sometimes',
);

/// [pdfaCustomSchemaPdf] whose schema has no `prefix` field.
final Uint8List pdfaCustomNoPrefixPdf = _pdfaCustomSchemaPdf(withPrefix: false);

/// [pdfaCustomSchemaPdf] with the schema vocabulary written under another
/// prefix than `pdfaSchema`.
final Uint8List pdfaCustomOtherPrefixPdf = _pdfaCustomSchemaPdf(
  schemaPrefix: 'sch',
);

/// [pdfaIdentifiedPdf] whose packet header has a `bytes` attribute.
final Uint8List pdfaHeaderBytesPdf = _pdfaXmpPdf('', header: ' bytes="1000"');

/// [pdfaIdentifiedPdf] whose packet header has an `encoding` attribute.
final Uint8List pdfaHeaderEncodingPdf = _pdfaXmpPdf(
  '',
  header: ' encoding="UTF-8"',
);

/// [pdfaIdentifiedPdf] that identifies part 3.
final Uint8List pdfaWrongPartPdf = _pdfaXmpPdf(
  '',
  identification:
      '<rdf:Description rdf:about="" '
      'xmlns:pdfaid="http://www.aiim.org/pdfa/ns/id/" '
      'pdfaid:part="3" pdfaid:conformance="B"/>\n',
);

/// [pdfaIdentifiedPdf] with the conformance level `C`.
final Uint8List pdfaWrongConformancePdf = _pdfaXmpPdf(
  '',
  identification:
      '<rdf:Description rdf:about="" '
      'xmlns:pdfaid="http://www.aiim.org/pdfa/ns/id/" '
      'pdfaid:part="2" pdfaid:conformance="C"/>\n',
);

/// [pdfaIdentifiedPdf] with the identification schema written under the
/// prefix `pid`.
final Uint8List pdfaOtherIdentificationPrefixPdf = _pdfaXmpPdf(
  '',
  identification:
      '<rdf:Description rdf:about="" '
      'xmlns:pid="http://www.aiim.org/pdfa/ns/id/" '
      'pid:part="2" pid:conformance="B"/>\n',
);

/// A file whose XMP packet has no PDF/A identification and a creation date
/// that is no date, for the conversion to leave unmarked.
final Uint8List pdfaUnmarkedBadDatePdf = _pdfaXmpPdf(
  '<rdf:Description rdf:about="" '
  'xmlns:xmp="http://ns.adobe.com/xap/1.0/">\n'
  '<xmp:CreateDate>yesterday</xmp:CreateDate>\n'
  '</rdf:Description>\n',
  identification: '',
);

/// [_pdfaXmpPdf] identifying PDF/A-1b, with an amendment, as an old PDF/A
/// file does; [attribute] writes the identification as attributes.
Uint8List _pdfaOldIdentificationPdf({required bool attribute}) => _pdfaXmpPdf(
  '',
  identification: attribute
      ? '<rdf:Description rdf:about="" '
            'xmlns:pdfaid="http://www.aiim.org/pdfa/ns/id/" '
            'pdfaid:part="1" pdfaid:conformance="A" pdfaid:amd="1"/>\n'
      : '<rdf:Description rdf:about="" '
            'xmlns:pdfaid="http://www.aiim.org/pdfa/ns/id/">\n'
            '<pdfaid:part>1</pdfaid:part>\n'
            '<pdfaid:conformance>A</pdfaid:conformance>\n'
            '<pdfaid:amd>1</pdfaid:amd>\n'
            '</rdf:Description>\n',
);

/// A file that identifies itself as PDF/A-1a with an amendment, the
/// identification written as attributes.
final Uint8List pdfaOldAttributeIdentificationPdf = _pdfaOldIdentificationPdf(
  attribute: true,
);

/// [pdfaOldAttributeIdentificationPdf] with the identification written as
/// elements.
final Uint8List pdfaOldElementIdentificationPdf = _pdfaOldIdentificationPdf(
  attribute: false,
);

/// A one-page file with the annotation `<< /Type /Annot [annotation] >>` on
/// its page; object 7 is a form that draws nothing. [catalog] adds entries to
/// the catalog and [objects] are objects 8 and up.
Uint8List _pdfaAnnotationPdf(
  String annotation, {
  String catalog = '',
  List<String> objects = const [],
}) => _pdfaXmpPdf(
  '',
  page: '/Annots [6 0 R]',
  catalog: catalog,
  objects: [
    '<< /Type /Annot $annotation >>',
    _streamBody('/Type /XObject /Subtype /Form /BBox [0 0 40 40]', ''),
    ...objects,
  ],
);

const _squareAnnotation = '/Subtype /Square /Rect [10 10 50 50]';

/// A square annotation with its flags and its normal appearance, as PDF/A
/// asks.
final Uint8List pdfaAnnotatedPdf = _pdfaAnnotationPdf(
  '$_squareAnnotation /F 4 /AP << /N 7 0 R >>',
);

/// [pdfaAnnotatedPdf] with no `F` key.
final Uint8List pdfaNoFlagsAnnotationPdf = _pdfaAnnotationPdf(
  '$_squareAnnotation /AP << /N 7 0 R >>',
);

/// [pdfaAnnotatedPdf] whose annotation is hidden.
final Uint8List pdfaHiddenAnnotationPdf = _pdfaAnnotationPdf(
  '$_squareAnnotation /F 6 /AP << /N 7 0 R >>',
);

/// An annotation of the Screen type, which PDF/A forbids.
final Uint8List pdfaScreenAnnotationPdf = _pdfaAnnotationPdf(
  '/Subtype /Screen /Rect [10 10 50 50] /F 4 /AP << /N 7 0 R >>',
);

/// [pdfaAnnotatedPdf] whose appearance dictionary also holds a down
/// appearance.
final Uint8List pdfaExtraAppearancePdf = _pdfaAnnotationPdf(
  '$_squareAnnotation /F 4 /AP << /N 7 0 R /D 7 0 R >>',
);

/// A text widget that holds an action.
final Uint8List pdfaWidgetActionPdf = _pdfaAnnotationPdf(
  '/Subtype /Widget /FT /Tx /T (field) /Rect [10 10 50 50] /F 4 '
  '/AP << /N 7 0 R >> /A << /S /URI /URI (http://example.com/) >>',
);

/// [pdfaAnnotatedPdf] with the annotation written inside the page's array
/// instead of as an object of its own, [annotation] being its entries after
/// the type; the normal appearance is object 6.
Uint8List _pdfaDirectAnnotationPdf(String annotation) => _pdfaXmpPdf(
  '',
  page: '/Annots [<< /Type /Annot $annotation /AP << /N 6 0 R >> >>]',
  objects: [_streamBody('/Type /XObject /Subtype /Form /BBox [0 0 40 40]', '')],
);

/// A direct annotation with no `F` key.
final Uint8List pdfaDirectNoFlagsAnnotationPdf = _pdfaDirectAnnotationPdf(
  _squareAnnotation,
);

/// A direct annotation with no appearance at all.
final Uint8List pdfaDirectNoAppearancePdf = _pdfaXmpPdf(
  '',
  page: '/Annots [<< /Type /Annot $_squareAnnotation /F 4 >>]',
);

/// A form widget written inside the page's array, with no appearance: no field
/// can own it, so it has nothing to draw.
final Uint8List pdfaDirectWidgetPdf = _pdfaXmpPdf(
  '',
  page:
      '/Annots [<< /Type /Annot /Subtype /Widget /FT /Tx /T (field) '
      '/Rect [10 10 50 50] /F 4 >>]',
);

/// A direct annotation that launches a program.
final Uint8List pdfaDirectLaunchAnnotationPdf = _pdfaDirectAnnotationPdf(
  '/Subtype /Link /Rect [10 10 50 50] /F 4 '
  '/A << /S /Launch /F (program.exe) >>',
);

/// A page that sets the graphics state `G0`, defined as `state`.
Uint8List _pdfaGraphicsStatePdf(String state) => _pdfaXmpPdf(
  '',
  content: '/G0 gs',
  resources: '/Resources << /ExtGState << /G0 $state >> >>',
);

/// A page whose graphics state holds the transfer function key `TR`.
final Uint8List pdfaTransferFunctionPdf = _pdfaGraphicsStatePdf(
  '<< /TR /Identity >>',
);

/// A page whose graphics state names a rendering intent that does not exist.
final Uint8List pdfaCustomIntentPdf = _pdfaGraphicsStatePdf(
  '<< /RI /Custom >>',
);

/// A page whose graphics state is as PDF/A asks.
final Uint8List pdfaPlainGraphicsStatePdf = _pdfaGraphicsStatePdf(
  '<< /RI /Perceptual /TR2 /Default >>',
);

/// A page whose content holds an operator that ISO 32000-1 does not define.
final Uint8List pdfaUndefinedOperatorPdf = _pdfaXmpPdf(
  '',
  content: '10 20 foo',
);

/// A page that fills a rectangle in DeviceCMYK, with no output intent.
final Uint8List pdfaDeviceCmykPdf = _pdfaXmpPdf(
  '',
  content: '0 0 0 1 k 10 10 100 100 re f',
);

/// A page that draws with `G0`, a graphics state its page tree holds and the
/// page does not.
final Uint8List pdfaInheritedResourcesPdf = _pdfaXmpPdf(
  '',
  content: '/G0 gs',
  pages: '/Resources << /ExtGState << /G0 << /CA 1 >> >> >>',
);

/// A page that draws the form `X0`, an XObject its page tree holds and the
/// page does not.
final Uint8List pdfaInheritedXObjectPdf = _pdfaXmpPdf(
  '',
  content: '/X0 Do',
  pages: '/Resources << /XObject << /X0 6 0 R >> >>',
  objects: [
    _streamBody(
      '/Type /XObject /Subtype /Form /BBox [0 0 100 100] /Resources << >>',
      '',
    ),
  ],
);

/// A page that draws a form with no resources of its own, and the form sets a
/// colour space only the page defines.
final Uint8List pdfaFormWithoutResourcesPdf = _pdfaXmpPdf(
  '',
  content: '/X0 Do',
  resources:
      '/Resources << /XObject << /X0 6 0 R >> '
      '/ColorSpace << /CS0 [/CalGray << /WhitePoint [0.9505 1 1.089] >>] >> >>',
  objects: [
    _streamBody(
      '/Type /XObject /Subtype /Form /BBox [0 0 100 100]',
      '/CS0 cs 0.5 sc 0 0 50 50 re f',
    ),
  ],
);

/// [pdfaFormWithoutResourcesPdf] whose form has the resources it draws with.
final Uint8List pdfaFormWithResourcesPdf = _pdfaXmpPdf(
  '',
  content: '/X0 Do',
  resources: '/Resources << /XObject << /X0 6 0 R >> >>',
  objects: [
    _streamBody(
      '/Type /XObject /Subtype /Form /BBox [0 0 100 100] '
          '/Resources << /ColorSpace << /CS0 '
          '[/CalGray << /WhitePoint [0.9505 1 1.089] >>] >> >>',
      '/CS0 cs 0.5 sc 0 0 50 50 re f',
    ),
  ],
);

/// A page that shows [content] with a simple TrueType font, the DejaVu Sans
/// subset of `latin_subset_font.dart`, as `F1`. [widths] replaces the
/// font's width list, [flags] its descriptor flags, and [encoding] its
/// encoding entry.
Uint8List _pdfaTrueTypeFontPdf({
  String content = 'BT /F1 12 Tf (Hello) Tj ET',
  String widths = _latinSubsetWidths,
  String flags = '32',
  String encoding = '/Encoding /WinAnsiEncoding',
}) {
  final font = String.fromCharCodes(latinSubsetFont);
  return _pdfaXmpPdf(
    '',
    content: content,
    resources: '/Resources << /Font << /F1 6 0 R >> >>',
    objects: [
      ('<< /Type /Font /Subtype /TrueType /BaseFont /ABCDEF+DejaVuSans '
          '$encoding /FirstChar 32 /LastChar 126 /Widths [$widths] '
          '/FontDescriptor 7 0 R >>'),
      ('<< /Type /FontDescriptor /FontName /ABCDEF+DejaVuSans /Flags $flags '
          '/FontBBox [-1021 -463 1793 1232] /ItalicAngle 0 /Ascent 928 '
          '/Descent -236 /CapHeight 729 /StemV 80 /FontFile2 8 0 R >>'),
      _streamBody('/Length1 ${font.length}', font),
    ],
  );
}

/// [_pdfaTrueTypeFontPdf] with the width of `H` changed.
final Uint8List pdfaWrongWidthPdf = _pdfaTrueTypeFontPdf(
  widths: (_latinSubsetWidths.split(' ')..[40] = '999').join(' '),
);

/// A file that shows `Hello` with an embedded non-symbolic TrueType font.
final Uint8List pdfaTrueTypeFontPdf = _pdfaTrueTypeFontPdf();

/// [pdfaTrueTypeFontPdf] showing the code 128 (the Euro sign), which the
/// subset has no glyph for.
final Uint8List pdfaMissingGlyphPdf = _pdfaTrueTypeFontPdf(
  content: r'BT /F1 12 Tf (\200) Tj ET',
);

/// [pdfaTrueTypeFontPdf] whose font has no encoding.
final Uint8List pdfaTrueTypeNoEncodingPdf = _pdfaTrueTypeFontPdf(encoding: '');

/// [pdfaTrueTypeFontPdf] whose font is symbolic and has an encoding.
final Uint8List pdfaSymbolicEncodingPdf = _pdfaTrueTypeFontPdf(flags: '4');

/// A page with a Type 3 font whose `Widths` give `width` for the glyph
/// `square`, which its procedure declares as 1000 wide.
Uint8List _pdfaType3Pdf(int width) => _pdfaXmpPdf(
  '',
  content: 'BT /F1 12 Tf (a) Tj ET',
  resources: '/Resources << /Font << /F1 6 0 R >> >>',
  objects: [
    ('<< /Type /Font /Subtype /Type3 /FontBBox [0 0 1000 1000] '
        '/FontMatrix [0.001 0 0 0.001 0 0] /CharProcs << /square 7 0 R >> '
        '/Encoding << /Type /Encoding /Differences [97 /square] >> '
        '/FirstChar 97 /LastChar 97 /Widths [$width] >>'),
    _streamBody('', '1000 0 d0 0 0 1000 1000 re f'),
  ],
);

/// A Type 3 font whose width agrees with its glyph procedure.
final Uint8List pdfaType3WidthPdf = _pdfaType3Pdf(1000);

/// A Type 3 font whose width does not agree with its glyph procedure.
final Uint8List pdfaType3WrongWidthPdf = _pdfaType3Pdf(700);

/// A page with a Type 0 font of the Identity-H kind unless [encoding] says
/// otherwise, whose CIDFont is a CIDFontType2 with the DejaVu Sans subset.
/// [cidMap] is its CIDToGIDMap entry, [descriptor] adds to the descriptor, and
/// [objects] are objects 10 and up.
Uint8List _pdfaCidFontPdf({
  String encoding = '/Identity-H',
  String cidMap = '/CIDToGIDMap /Identity',
  String name = 'DejaVuSans',
  String descriptor = '',
  List<String> objects = const [],
}) {
  final font = String.fromCharCodes(latinSubsetFont);
  return _pdfaXmpPdf(
    '',
    resources: '/Resources << /Font << /F1 6 0 R >> >>',
    objects: [
      ('<< /Type /Font /Subtype /Type0 /BaseFont /$name /Encoding $encoding '
          '/DescendantFonts [7 0 R] >>'),
      ('<< /Type /Font /Subtype /CIDFontType2 /BaseFont /$name '
          '/CIDSystemInfo << /Registry (Adobe) /Ordering (Identity) '
          '/Supplement 0 >> $cidMap /DW 1000 /FontDescriptor 8 0 R >>'),
      ('<< /Type /FontDescriptor /FontName /$name /Flags 4 '
          '/FontBBox [-1021 -463 1793 1232] /ItalicAngle 0 /Ascent 928 '
          '/Descent -236 /CapHeight 729 /StemV 80 /FontFile2 9 0 R '
          '$descriptor >>'),
      _streamBody('/Length1 ${font.length}', font),
      ...objects,
    ],
  );
}

/// A CID font as PDF/A asks.
final Uint8List pdfaCidFontPdf = _pdfaCidFontPdf();

/// [pdfaCidFontPdf] with no CIDToGIDMap entry, which means `Identity`.
final Uint8List pdfaNoCidMapPdf = _pdfaCidFontPdf(cidMap: '');

/// [pdfaCidFontPdf] whose CIDToGIDMap is a name that means nothing.
final Uint8List pdfaBadCidMapPdf = _pdfaCidFontPdf(
  cidMap: '/CIDToGIDMap /NoIdentity',
);

/// [pdfaCidFontPdf] with a subset name and a CIDSet that lists CID 0 only.
final Uint8List pdfaShortCidSetPdf = _pdfaCidFontPdf(
  name: 'ABCDEF+DejaVuSans',
  descriptor: '/CIDSet 10 0 R',
  objects: [_streamBody('', '\u0080')],
);

/// [pdfaCidFontPdf] whose font names a CMap that Table 118 does not list.
final Uint8List pdfaUnknownCMapPdf = _pdfaCidFontPdf(encoding: '/Custom-H');

/// A CID font whose encoding is the embedded CMap that is object 10; the
/// CMap's dictionary says `mode` and its CIDSystemInfo `ordering`.
Uint8List _pdfaEmbeddedCMapPdf({
  String mode = '0',
  String ordering = 'Identity',
}) => _pdfaCidFontPdf(
  encoding: '10 0 R',
  objects: [
    _streamBody(
      '/Type /CMap /CMapName /Custom /WMode $mode '
          '/CIDSystemInfo << /Registry (Adobe) /Ordering ($ordering) '
          '/Supplement 0 >>',
      '/CIDInit /ProcSet findresource begin begincmap /WMode 0 def endcmap',
    ),
  ],
);

/// A CID font with an embedded CMap as PDF/A asks.
final Uint8List pdfaEmbeddedCMapPdf = _pdfaEmbeddedCMapPdf();

/// [pdfaEmbeddedCMapPdf] whose dictionary says the CMap writes vertically
/// and whose stream says it does not.
final Uint8List pdfaCMapModePdf = _pdfaEmbeddedCMapPdf(mode: '1');

/// [pdfaEmbeddedCMapPdf] whose CMap has another ordering than its CIDFont.
final Uint8List pdfaCMapOrderingPdf = _pdfaEmbeddedCMapPdf(ordering: 'Japan1');

/// A PDF/A-3 file with the embedded file `a.txt`: `names` are the `F` and `UF`
/// keys of its file specification, `relationship` its `AFRelationship`,
/// `subtype` the MIME type of the stream, and `association` the catalog's `AF`
/// entry.
Uint8List _pdfaEmbeddedFilePdf({
  String names = '/F (a.txt) /UF (a.txt)',
  String relationship = '/AFRelationship /Data',
  String subtype = '/Subtype /text#2Fplain',
  String association = '/AF [6 0 R]',
}) => _pdfaXmpPdf(
  '',
  identification:
      '<rdf:Description rdf:about="" '
      'xmlns:pdfaid="http://www.aiim.org/pdfa/ns/id/" '
      'pdfaid:part="3" pdfaid:conformance="B"/>\n',
  catalog:
      '/Names << /EmbeddedFiles << /Names [(a.txt) 6 0 R] >> >> $association',
  objects: [
    '<< /Type /Filespec $names $relationship /EF << /F 7 0 R >> >>',
    _streamBody('/Type /EmbeddedFile $subtype', 'text'),
  ],
);

/// An embedded file as PDF/A-3 asks.
final Uint8List pdfaEmbeddedFilePdf = _pdfaEmbeddedFilePdf();

/// [pdfaEmbeddedFilePdf] that no `AF` array lists.
final Uint8List pdfaUnassociatedFilePdf = _pdfaEmbeddedFilePdf(association: '');

/// [pdfaEmbeddedFilePdf] with no `UF` key.
final Uint8List pdfaNoUfFilePdf = _pdfaEmbeddedFilePdf(names: '/F (a.txt)');

/// [pdfaEmbeddedFilePdf] with no `AFRelationship`.
final Uint8List pdfaNoRelationshipFilePdf = _pdfaEmbeddedFilePdf(
  relationship: '',
);

/// [pdfaEmbeddedFilePdf] whose file has no MIME type.
final Uint8List pdfaNoMimeFilePdf = _pdfaEmbeddedFilePdf(subtype: '');

/// A one-page file whose bytes are laid out as the arguments say, to break
/// the rules of ISO 19005-2, 6.1 one at a time. Objects 1 to 5 are the catalog,
/// the page tree, the page, its content and the XMP packet; `header` is what
/// comes first, `xref` the keyword and the first subsection header of the
/// table, `catalog` and `pageEntries` add to those two dictionaries, `content`
/// is the page's content, `streamKeyword`, `streamEnd` and `lengthDelta` shape
/// the content stream, `objectHead` is the head of object 1 and `catalogEnd`
/// what follows its dictionary.
Uint8List _pdfaRawPdf({
  String header = '%PDF-1.7\n%\u0080\u0081\u0082\u0083\n',
  String xref = 'xref\n0 6\n',
  String catalog = '',
  String pageEntries = '',
  String content = 'q Q',
  String contentEntries = '',
  String streamKeyword = 'stream\n',
  String streamEnd = '\nendstream\n',
  int lengthDelta = 0,
  String objectHead = '1 0 obj\n',
  String catalogEnd = '\nendobj\n',
}) {
  final xmp =
      '<?xpacket begin="\u00EF\u00BB\u00BF" id="W5M0MpCehiHzreSzNTczkc9d"?>\n'
      '<x:xmpmeta xmlns:x="adobe:ns:meta/">\n'
      '<rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">\n'
      '<rdf:Description rdf:about="" '
      'xmlns:pdfaid="http://www.aiim.org/pdfa/ns/id/">\n'
      '<pdfaid:part>2</pdfaid:part>\n'
      '<pdfaid:conformance>B</pdfaid:conformance>\n'
      '</rdf:Description>\n'
      '</rdf:RDF>\n'
      '</x:xmpmeta>\n'
      '<?xpacket end="w"?>';
  final objects = [
    ('$objectHead<< /Type /Catalog /Pages 2 0 R /Metadata 5 0 R $catalog >>'
        '$catalogEnd'),
    '2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n',
    ('3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] '
        '$pageEntries /Contents 4 0 R >>\nendobj\n'),
    ('4 0 obj\n<< /Length ${content.length + lengthDelta} $contentEntries >>\n'
        '$streamKeyword$content$streamEnd'
        'endobj\n'),
    ('5 0 obj\n<< /Type /Metadata /Subtype /XML /Length ${xmp.length} >>\n'
        'stream\n$xmp\nendstream\nendobj\n'),
  ];
  final b = StringBuffer(header);
  final offsets = <int>[];
  for (final object in objects) {
    offsets.add(b.length);
    b.write(object);
  }
  final at = b.length;
  b
    ..write(xref)
    ..write('0000000000 65535 f \n');
  for (final offset in offsets) {
    b.write('${offset.toString().padLeft(10, '0')} 00000 n \n');
  }
  b.write('trailer\n<< /Size 6 /Root 1 0 R >>\nstartxref\n$at\n%%EOF\n');
  return Uint8List.fromList(b.toString().codeUnits);
}

/// A file laid out as ISO 19005-2, 6.1 asks.
final Uint8List pdfaRawPdf = _pdfaRawPdf();

/// [pdfaRawPdf] under a header of a PDF version that does not exist.
final Uint8List pdfaHeaderVersionPdf = _pdfaRawPdf(
  header: '%PDF-1.9\n%\u0080\u0081\u0082\u0083\n',
);

/// [pdfaRawPdf] under a header of PDF 2.0.
final Uint8List pdfaHeaderPdf2Pdf = _pdfaRawPdf(
  header: '%PDF-2.0\n%\u0080\u0081\u0082\u0083\n',
);

/// [pdfaRawPdf] whose comment after the header is not four bytes above 127.
final Uint8List pdfaHeaderCommentPdf = _pdfaRawPdf(header: '%PDF-1.7\n%abcd\n');

/// [pdfaRawPdf] with two spaces between the number and the generation of
/// object 1.
final Uint8List pdfaObjectSpacingPdf = _pdfaRawPdf(objectHead: '1  0 obj\n');

/// [pdfaRawPdf] whose `obj` keyword is not followed by an end of line.
final Uint8List pdfaObjectNoEolPdf = _pdfaRawPdf(objectHead: '1 0 obj ');

/// [pdfaRawPdf] whose `endobj` of object 1 follows its dictionary directly.
final Uint8List pdfaEndobjNoEolPdf = _pdfaRawPdf(catalogEnd: 'endobj\n');

/// [pdfaRawPdf] whose `endobj` of object 1 has a space after it.
final Uint8List pdfaEndobjSpacePdf = _pdfaRawPdf(catalogEnd: '\nendobj \n');

/// [pdfaRawPdf] whose `stream` keyword is followed by CR alone.
final Uint8List pdfaStreamCrPdf = _pdfaRawPdf(streamKeyword: 'stream\r');

/// [pdfaRawPdf] whose `endstream` follows the data directly.
final Uint8List pdfaEndstreamNoEolPdf = _pdfaRawPdf(streamEnd: 'endstream\n');

/// [pdfaRawPdf] whose `/Length` is 2 too long.
final Uint8List pdfaStreamLengthPdf = _pdfaRawPdf(lengthDelta: 2);

/// [pdfaRawPdf] whose `xref` keyword has a space after it.
final Uint8List pdfaXrefSpacePdf = _pdfaRawPdf(xref: 'xref \n0 6\n');

/// [pdfaRawPdf] with an empty line between `xref` and the first subsection.
final Uint8List pdfaXrefBlankPdf = _pdfaRawPdf(xref: 'xref\n\n0 6\n');

/// [pdfaRawPdf] with a hex string of an odd number of digits in an object.
final Uint8List pdfaHexOddObjectPdf = _pdfaRawPdf(catalog: '/Probe <ABC>');

/// [pdfaRawPdf] with a hex string of an odd number of digits in its content.
final Uint8List pdfaHexOddContentPdf = _pdfaRawPdf(content: '/P <48455> DP');

/// [pdfaRawPdf] with a hex string holding a character that is no hex digit.
final Uint8List pdfaHexBadContentPdf = _pdfaRawPdf(content: '/P <484!> DP');

/// [pdfaRawPdf] with an integer above 2147483647 in an object.
final Uint8List pdfaBigIntegerPdf = _pdfaRawPdf(catalog: '/Probe 2157483648');

/// [pdfaRawPdf] with an integer above 2147483647 in its content.
final Uint8List pdfaBigIntegerContentPdf = _pdfaRawPdf(
  content: '2157483648 0 m',
);

/// [pdfaRawPdf] with a string of 32768 bytes in an object.
final Uint8List pdfaLongStringPdf = _pdfaRawPdf(
  catalog: '/Probe (${'a' * 32768})',
);

/// [pdfaRawPdf] with a name of 128 bytes in an object.
final Uint8List pdfaLongNamePdf = _pdfaRawPdf(catalog: '/Probe /${'n' * 128}');

/// [pdfaRawPdf] whose media box is 2 units high.
final Uint8List pdfaTinyBoxPdf = _pdfaRawPdf(
  pageEntries: '/CropBox [0 0 595 2]',
);

/// [pdfaRawPdf] whose content stream names an external file.
final Uint8List pdfaStreamFilePdf = _pdfaRawPdf(
  contentEntries: '/F (data.bin)',
);

/// A page that draws an inline image with the LZW filter.
final Uint8List pdfaLzwInlineImagePdf = _pdfaXmpPdf(
  '',
  content: 'BI /W 1 /H 1 /IM true /BPC 1 /F /LZW ID x EI',
);

/// A page whose resources hold a Separation colour space whose colorant name
/// is the byte 0xC3 alone, no valid UTF-8.
final Uint8List pdfaColorantNamePdf = _pdfaXmpPdf(
  '',
  resources:
      '/Resources << /ColorSpace << /CS0 [/Separation /Custom#c3 '
      '/DeviceGray << /FunctionType 2 /Domain [0 1] /C0 [0] /C1 [1] '
      '/N 1 >>] >> >>',
);

/// [pdfaColorantNamePdf] with the byte 0xC3 written raw, not as `#c3`.
final Uint8List pdfaColorantRawNamePdf = _pdfaXmpPdf(
  '',
  resources:
      '/Resources << /ColorSpace << /CS0 [/Separation /Custom\u00C3 '
      '/DeviceGray << /FunctionType 2 /Domain [0 1] /C0 [0] /C1 [1] '
      '/N 1 >>] >> >>',
);

/// A page whose Separation colorant name is the UTF-8 of `é` (0xC3 0xA9),
/// written raw: a valid UTF-8 name.
final Uint8List pdfaColorantUtf8NamePdf = _pdfaXmpPdf(
  '',
  resources:
      '/Resources << /ColorSpace << /CS0 [/Separation /Custom\u00C3\u00A9 '
      '/DeviceGray << /FunctionType 2 /Domain [0 1] /C0 [0] /C1 [1] '
      '/N 1 >>] >> >>',
);

/// A file whose permissions dictionary holds a key besides `UR3` and `DocMDP`.
final Uint8List pdfaPermissionsPdf = _pdfaXmpPdf(
  '',
  catalog: '/Perms << /Other << >> >>',
);

/// [_pdfaXmpPdf] with the catalog entries [catalog] and the objects [objects]
/// (6 and up).
Uint8List _pdfaCatalogPdf(String catalog, [List<String> objects = const []]) =>
    _pdfaXmpPdf('', catalog: catalog, objects: objects);

/// A file whose open action goes to a page, which PDF/A allows.
final Uint8List pdfaGoToOpenActionPdf = _pdfaCatalogPdf(
  '/OpenAction << /S /GoTo /D [3 0 R /Fit] >>',
);

/// A file whose open action launches a program.
final Uint8List pdfaLaunchOpenActionPdf = _pdfaCatalogPdf(
  '/OpenAction << /S /Launch /F (program.exe) >>',
);

/// A file whose open action is a named action PDF/A forbids.
final Uint8List pdfaNamedOpenActionPdf = _pdfaCatalogPdf(
  '/OpenAction << /S /Named /N /SomePage >>',
);

/// A file whose catalog holds additional actions.
final Uint8List pdfaCatalogActionsPdf = _pdfaCatalogPdf(
  '/AA << /WC << /S /URI /URI (http://example.com/) >> >>',
);

/// A file with an outline item that launches a program.
final Uint8List pdfaOutlineLaunchPdf = _pdfaCatalogPdf('/Outlines 6 0 R', [
  '<< /Type /Outlines /First 7 0 R /Last 7 0 R /Count 1 >>',
  '<< /Title (item) /Parent 6 0 R /A << /S /Launch /F (program.exe) >> >>',
]);

/// A file whose interactive form asks for its appearances to be made.
final Uint8List pdfaNeedAppearancesPdf = _pdfaCatalogPdf(
  '/AcroForm << /Fields [] /NeedAppearances true >>',
);

/// A file with an XFA form.
final Uint8List pdfaXfaPdf = _pdfaCatalogPdf('/AcroForm 6 0 R', [
  '<< /Fields [] /XFA 7 0 R >>',
  _streamBody('', '<xdp:xdp/>'),
]);

/// The text drawn on the page of [unusedResourcesPdf].
const unusedResourcesMarker = 'USEDRESOURCES PAGE';

/// One page that draws text in Helvetica and one 128×128 gray image, and
/// whose resources also list an embedded TrueType font and a second image of
/// pseudo-random bytes (they do not deflate) that no content uses.
final Uint8List unusedResourcesPdf = _unusedResourcesPdf();

Uint8List _unusedResourcesPdf() {
  final random = Random(23);
  String pixels() => String.fromCharCodes(
    List.generate(128 * 128, (_) => random.nextInt(256)),
  );
  final font = String.fromCharCodes(subsetCjkFallbackFont);
  const image =
      '/Type /XObject /Subtype /Image /Width 128 /Height 128 '
      '/ColorSpace /DeviceGray /BitsPerComponent 8';
  return _offsetPdf([
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Resources << /Font << /F1 5 0 R /F2 6 0 R >> /XObject << /Im1 8 0 R /Im2 10 0 R >> >> /Contents 4 0 R >>',
    _streamBody(
      '',
      'BT /F1 18 Tf 72 780 Td ($unusedResourcesMarker) Tj ET q 200 0 0 200 72 500 cm /Im1 Do Q',
    ),
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
    '<< /Type /Font /Subtype /TrueType /BaseFont /UnusedFace /FontDescriptor 7 0 R >>',
    '<< /Type /FontDescriptor /FontName /UnusedFace /Flags 4 /FontBBox [0 0 1000 1000] /ItalicAngle 0 /Ascent 800 /Descent -200 /CapHeight 700 /StemV 80 /FontFile2 9 0 R >>',
    _streamBody(image, pixels()),
    _streamBody('/Length1 ${font.length}', font),
    _streamBody(image, pixels()),
  ]);
}

/// Minimal valid PDF — US Letter page (612×792 points).
final Uint8List letterPdf = _offsetPdf([
  // 1: catalog
  '<< /Type /Catalog /Pages 2 0 R >>',
  // 2: page tree
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  // 3: page
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] >>',
]);

/// One blank US-Letter page (612×792 points) — the PDF the lifecycle
/// battery opens right after a failed open to prove recovery.
final Uint8List recoverProbePdf = _offsetPdf([
  // 1: catalog
  '<< /Type /Catalog /Pages 2 0 R >>',
  // 2: page tree
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  // 3: page
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] >>',
]);

/// [minimalPdf] with its `startxref` pointing 4 bytes past the `xref`
/// keyword: the DAMAGE IS DELIBERATE — a reader must rebuild the
/// cross-reference table to open it. qpdf reports it damaged
/// ("xref not found") and reconstructs it.
final Uint8List staleStartxrefPdf = _build(
  '%PDF-1.4\n'
  '1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n'
  '2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n'
  '3 0 obj\n<< /Type /Page /Parent 2 0 R '
  '/MediaBox [0 0 595 842] >>\nendobj\n'
  'xref\n0 4\n'
  '0000000000 65535 f \n'
  '0000000009 00000 n \n'
  '0000000058 00000 n \n'
  '0000000115 00000 n \n'
  'trailer\n<< /Size 4 /Root 1 0 R >>\n'
  'startxref\n190\n%%EOF\n',
);

/// Not a PDF — random bytes.
final Uint8List garbageBytes = Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8]);

/// Empty bytes.
final Uint8List emptyBytes = Uint8List(0);

/// Almost a PDF: header, then garbage — the damage is deliberate. Every
/// battery that must prove a non-PDF or corrupt file is refused opens
/// this instead of random noise, so the failure is a structure failure,
/// not a header failure.
final Uint8List brokenPdf = _build('%PDF-1.4\ngarbage after header\n');

/// A valid one-page PDF whose trailer has NO /Size, with 120 objects: the
/// 116 extra dictionaries are reachable from nothing, so only the
/// full-rewrite sweep reaches them. A reader that sizes new ids from a
/// fallback when /Size is missing collides new objects into ids that the
/// source already uses (it has objects far past 100).
final noSizePdf = _offsetPdf([
  // 1: catalog
  '<< /Type /Catalog /Pages 2 0 R >>',
  // 2: page tree
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  // 3: page
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /Helv 5 0 R >> >> /Contents 4 0 R >>',
  // 4: content stream — a marker the battery proves by extraction
  _streamBody('', 'q BT /Helv 12 Tf 72 720 Td (nosizemark) Tj ET Q\n'),
  // 5: Helvetica font
  '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
  // 6..120: scratch dictionaries reachable from nothing
  for (var i = 6; i <= 120; i++) '<< /Type /Scratch /N $i >>',
], trailerSize: false);

/// A valid one-page PDF whose xref lists one free entry (object 3, the
/// page) beside its in-use objects — the free-list body that a save with
/// forbidden free entries would punch a hole in. Object numbers actually
/// in use run 1, 2, 4; the sweep must skip 3 without erroring.
final freeEntryPdf = _offsetPdf(
  [
    // 1: catalog
    '<< /Type /Catalog /Pages 2 0 R >>',
    // 2: page tree
    '<< /Type /Pages /Kids [4 0 R] /Count 1 >>',
    // 3: a FREE xref entry — the body below is dead, marked unused
    'zz dead body: its xref entry says f and no object reads it',
    // 4: page
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] >>',
  ],
  freeIds: {3},
);

/// A valid one-page PDF whose font is object 5 at generation 1, referenced
/// as `5 1 R`: the shape a file takes after an editor freed a number and
/// reused it. A full rewrite writes every object at generation 0, so it
/// must write every reference at generation 0 too.
final genOnePdf = _offsetPdf(
  [
    // 1: catalog
    '<< /Type /Catalog /Pages 2 0 R >>',
    // 2: page tree
    '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
    // 3: page, its font at generation 1
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /Helv 5 1 R >> >> /Contents 4 0 R >>',
    // 4: content stream
    _streamBody('', 'q BT /Helv 12 Tf 72 720 Td (genonemark) Tj ET Q\n'),
    // 5: Helvetica font, generation 1
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
  ],
  generations: {5: 1},
);

/// A valid PDF except that the xref entry for object 4 (the page's
/// content stream) points at a non-object offset. The stream is nowhere
/// in the file, so the full-rewrite sweep cannot load it from where the
/// table says. Deliberately left out of handwritten_fixtures_test.dart:
/// its xref does not point where it says — that is the damage the
/// fixture carries, not a fixture bug.
final brokenObjectPdf = _brokenObjectPdf();

/// Three pages that show `alpha`, `beta` and `gamma`.
final Uint8List threeWordPagesPdf = _offsetPdf([
  '<< /Type /Catalog /Pages 2 0 R >>',
  '<< /Type /Pages /Kids [3 0 R 4 0 R 5 0 R] /Count 3 >>',
  for (var i = 0; i < 3; i++)
    [
      '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 200]',
      '/Resources << /Font << /F1 9 0 R >> >> /Contents ${6 + i} 0 R >>',
    ].join(' '),
  for (final word in ['alpha', 'beta', 'gamma'])
    _streamBody('', 'BT /F1 12 Tf 20 100 Td ($word) Tj ET'),
  '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
]);

/// [threeWordPagesPdf] with the bytes of its third page overwritten: the table
/// still points at them and no object stands there, so that page cannot be
/// read. Deliberately left out of handwritten_fixtures_test.dart, as
/// [brokenObjectPdf] is.
final Uint8List unreadablePagePdf = () {
  final bytes = Uint8List.fromList(threeWordPagesPdf);
  final text = String.fromCharCodes(bytes);
  final start = text.indexOf('5 0 obj');
  final end = text.indexOf('endobj', start) + 'endobj'.length;
  bytes.fillRange(start, end, 0x23);
  return bytes;
}();

/// A file whose root lists [kids] and counts [count], and holds [pages] pages.
/// Page `n` is object `10 + 2n` and shows `page-n-`; [group] is a node of the
/// tree, its object number, holding [grouped]. [padding] spreads the pages
/// over the file. Deliberately left out of handwritten_fixtures_test.dart: the
/// count is wrong, which is the damage it carries.
Uint8List _countedPagesPdf(
  String kids, {
  required int count,
  required int pages,
  required int group,
  required String grouped,
  required int held,
  int padding = 0,
}) {
  final last = 11 + 2 * (pages - 1);
  final objects = List<String>.filled(group > last ? group : last, 'null');
  objects[0] = '<< /Type /Catalog /Pages 2 0 R >>';
  objects[1] = '<< /Type /Pages /Kids [$kids] /Count $count >>';
  objects[2] = '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>';
  objects[group - 1] =
      '<< /Type /Pages /Parent 2 0 R /Kids [$grouped] /Count $held >>';
  for (var n = 0; n < pages; n++) {
    final id = 10 + 2 * n;
    objects[id - 1] =
        '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 200] '
        '/Resources << /Font << /F1 3 0 R >> >> /Contents ${id + 1} 0 R >>';
    objects[id] = _streamBody(
      '',
      'BT /F1 9 Tf 20 100 Td (page-$n-) Tj ET\n%${'x' * padding}',
    );
  }
  return _offsetPdf(objects);
}

String _pageRefs(int from, int to) =>
    [for (var n = from; n < to; n++) '${10 + 2 * n} 0 R'].join(' ');

/// Three pages, two of them in a group, under a root that counts its two
/// entries.
final Uint8List groupedPagesPdf = _countedPagesPdf(
  '5 0 R ${_pageRefs(2, 3)}',
  count: 2,
  pages: 3,
  group: 5,
  grouped: _pageRefs(0, 2),
  held: 2,
);

/// 83 pages under a root that counts 81, where the count cannot see it: the
/// group of three stands in the middle of the list and is the last object of
/// the file, far from the root.
final Uint8List uncountedPagesPdf = _countedPagesPdf(
  '${_pageRefs(0, 40)} 300 0 R ${_pageRefs(43, 83)}',
  count: 81,
  pages: 83,
  group: 300,
  grouped: _pageRefs(40, 43),
  held: 3,
  padding: 20000,
);

/// One page whose font, object 5, has a space in its name, so it is in the file
/// and does not parse. Left out of handwritten_fixtures_test.dart, as
/// [brokenObjectPdf] is.
final Uint8List unparsedFontPdf = _offsetPdf([
  '<< /Type /Catalog /Pages 2 0 R >>',
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  '''<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 200] /Contents 4 0 R
/Resources << /Font << /F1 5 0 R >> >> >>''',
  '<< /Length 36 >>\nstream\nBT /F1 12 Tf 10 100 Td (alpha) Tj ET\nendstream',
  '<< /Type /Font /Subtype /Type1 /BaseFont /AAAAAA+Two Words >>',
]);

/// One page with a grey image of 16 by 16, a comment standing between the
/// image's dictionary and its keyword `stream`, where white space may stand
/// (ISO 32000-1 7.2.3). An image with a side under 8 pixels is not extracted.
final Uint8List commentBeforeStreamPdf = _offsetPdf([
  '<< /Type /Catalog /Pages 2 0 R >>',
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  '''<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 200] /Contents 4 0 R
/Resources << /XObject << /Im1 5 0 R >> >> >>''',
  '<< /Length 32 >>\nstream\nq 100 0 0 100 50 50 cm /Im1 Do Q\nendstream',
  '''<< /Type /XObject /Subtype /Image /Width 16 /Height 16
/ColorSpace /DeviceGray /BitsPerComponent 8 /Length 256 >>
% the pixels follow
stream
${'Abyz' * 64}
endstream''',
]);

/// "Kto IBAN: 7" in Helvetica without `/Widths`, its second word set in two
/// pieces, the second beginning a thousandth and a half of a point before the
/// end of the first.
final Uint8List wordInTwoPiecesPdf = _offsetPdf([
  '<< /Type /Catalog /Pages 2 0 R >>',
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  '''<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 100] /Contents 4 0 R
/Resources << /Font << /F1 5 0 R >> >> >>''',
  '''<< /Length 59 >>
stream
BT /F1 10 Tf 20 50 Td (Kto I) Tj 20.555 0 Td (BAN: 7) Tj ET
endstream''',
  '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
]);

/// [threeWordPagesPdf] with the end of its second page's object blanked: the
/// object stands where the table says and does not parse. Deliberately left
/// out of handwritten_fixtures_test.dart, as [brokenObjectPdf] is.
final Uint8List unparsedPagePdf = () {
  final bytes = Uint8List.fromList(threeWordPagesPdf);
  final text = String.fromCharCodes(bytes);
  final object = text.indexOf('4 0 obj');
  final start = text.indexOf(']', text.indexOf('/MediaBox', object));
  bytes.fillRange(start, text.indexOf('endobj', object), 0x20);
  return bytes;
}();

/// Three pages that show `alpha`, `beta` and `gamma`, the object of the third
/// last in the file and the file cut off inside it, after its `/Parent`
/// reference has begun: the table and the trailer are gone with the cut, and
/// what is left of the page does not parse. Deliberately left out of
/// handwritten_fixtures_test.dart, as [brokenObjectPdf] is.
final Uint8List cutLastPagePdf = _cutInLastPage('/Parent 2 ');

/// [cutLastPagePdf] cut later, inside the page's `/MediaBox`: enough is left
/// for the reader to take it for a page, one with nothing on it.
final Uint8List cutLastPageStillReadPdf = _cutInLastPage('/MediaBox [0 0 200');

/// The three-page file, cut right after the first [last] in its last object,
/// the third page.
Uint8List _cutInLastPage(String last) {
  String page(int content) =>
      '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 200] '
      '/Resources << /Font << /F1 8 0 R >> >> /Contents $content 0 R >>';
  final whole = _offsetPdf([
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [3 0 R 4 0 R 9 0 R] /Count 3 >>',
    page(5),
    page(6),
    for (final word in ['alpha', 'beta', 'gamma'])
      _streamBody('', 'BT /F1 12 Tf 20 100 Td ($word) Tj ET'),
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
    page(7),
  ]);
  final text = String.fromCharCodes(whole);
  return whole.sublist(
    0,
    text.indexOf(last, text.indexOf('9 0 obj')) + last.length,
  );
}

Uint8List _brokenObjectPdf() {
  final b = StringBuffer('%PDF-1.7\n');
  final objects = <String>[
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /Helv 5 0 R >> >> /Contents 4 0 R >>',
  ];
  final offsets = <int>[];
  for (var i = 0; i < objects.length; i++) {
    offsets.add(b.length);
    b.write('${i + 1} 0 obj\n${objects[i]}\nendobj\n');
  }
  // The not-an-object bytes the content stream's entry points at. The
  // stream object itself is nowhere in the file — no recovery search can
  // find a `4 0 obj` header — so the sweep cannot load it at all.
  final garbageOffset = b.length;
  b.write('garbage with no object header\n');
  final xrefOffset = b.length;
  b.write(
    'xref\n0 5\n'
    '0000000000 65535 f \n'
    '${offsets[0].toString().padLeft(10, '0')} 00000 n \n'
    '${offsets[1].toString().padLeft(10, '0')} 00000 n \n'
    '${offsets[2].toString().padLeft(10, '0')} 00000 n \n'
    '${garbageOffset.toString().padLeft(10, '0')} 00000 n \n'
    'trailer\n<< /Size 5 /Root 1 0 R >>\n'
    'startxref\n$xrefOffset\n%%EOF\n',
  );
  final content = b.toString();
  assert(content.codeUnits.every((u) => u <= 0xFF));
  return Uint8List.fromList(content.codeUnits);
}

// Fixture strings are byte strings: each char's code unit IS the byte
// (Latin-1 escapes like ß emit the single PDFDocEncoding byte 0xDF).
// A char above U+00FF has no single byte — Uint8List.fromList would
// silently truncate it to the low byte, corrupting the fixture. Spell
// multi-byte sequences out as individual \u00XX escapes instead.
Uint8List _build(String content) {
  assert(
    content.codeUnits.every((u) => u <= 0xFF),
    'handwritten fixture contains a char above U+00FF — it would '
    'silently truncate to its low byte',
  );
  return Uint8List.fromList(content.codeUnits);
}

/// A face whose glyph of a printable ASCII code is that code less [shift]: the
/// tables a reader needs to accept it, taken from the DejaVu Sans subset, and a
/// map of its own. [padding] adds a table of that many bytes nothing reads.
Uint8List _shiftedFace(int shift, {int padding = 0}) {
  final face = latinSubsetFont;
  final head = ByteData.sublistView(face);
  Uint8List table(String tag) {
    final count = head.getUint16(4);
    for (var i = 0; i < count; i++) {
      final row = 12 + 16 * i;
      if (String.fromCharCodes(face, row, row + 4) == tag) {
        final at = head.getUint32(row + 8);
        return face.sublist(at, at + head.getUint32(row + 12));
      }
    }
    throw StateError('no $tag table');
  }

  List<int> words(List<int> values) => [
    for (final v in values) ...[(v >> 8) & 0xFF, v & 0xFF],
  ];
  // One subtable (3, 1) of format 4: the codes 0x20 to 0x7E, and the end.
  final cmap =
      words([0, 1, 3, 1, 0, 12]) +
      words([4, 32, 0, 4, 4, 1, 0, 0x7E, 0xFFFF, 0, 0x20, 0xFFFF]) +
      words([(0x10000 - shift) & 0xFFFF, 1, 0, 0]);
  final tables = <(String, List<int>)>[
    ('cmap', cmap),
    ('head', table('head')),
    ('hhea', table('hhea')),
    ('hmtx', table('hmtx')),
    ('maxp', table('maxp')),
    if (padding > 0) ('zpad', Uint8List(padding)),
  ];
  List<int> longs(List<int> values) => [
    for (final v in values) ...words([v >> 16, v & 0xFFFF]),
  ];
  final out = <int>[
    0,
    1,
    0,
    0,
    ...words([tables.length, 64, 2, 16]),
  ];
  final data = <int>[];
  for (final (tag, bytes) in tables) {
    final at = 12 + 16 * tables.length + data.length;
    out
      ..addAll(tag.codeUnits)
      ..addAll(longs([0, at, bytes.length]));
    data.addAll(bytes);
    while (data.length % 4 != 0) {
      data.add(0);
    }
  }
  return Uint8List.fromList(out..addAll(data));
}

String _faceStream(Uint8List face) =>
    _streamBody('/Length1 ${face.length}', String.fromCharCodes(face));

const _faceDescriptor =
    '<< /Type /FontDescriptor /FontName /LentFace /Flags 32 '
    '/FontBBox [-1021 -463 1793 1232] /ItalicAngle 0 /Ascent 928 '
    '/Descent -236 /CapHeight 729 /StemV 80 ';

/// A page that shows `201` in a simple font with a program, then [shown] by
/// glyph numbers in a composite font of its family without one, which reads
/// through the simple font's map. [width] tells the fonts of one file from
/// those of another. [padding] makes the program that large, so that the
/// composite font is read only when its text is shown.
Uint8List borrowedMapPdf(String shown, {required int width, int padding = 0}) {
  const shift = 23;
  final codes = [
    for (final c in shown.codeUnits)
      (c - shift).toRadixString(16).padLeft(4, '0').toUpperCase(),
  ].join();
  return _offsetPdf([
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
    ('<< /Type /Page /Parent 2 0 R /MediaBox [0 0 1800 200] /Contents 4 0 R '
        '/Resources << /Font << /F1 5 0 R /F2 7 0 R >> >> >>'),
    _streamBody('', 'BT /F1 24 Tf 40 100 Td (201) Tj /F2 24 Tf <$codes> Tj ET'),
    ('<< /Type /Font /Subtype /TrueType /BaseFont /LentFace '
        '/Encoding /WinAnsiEncoding /FirstChar 48 /LastChar 50 '
        '/Widths [636 636 636] /FontDescriptor 6 0 R >>'),
    '$_faceDescriptor/FontFile2 10 0 R >>',
    ('<< /Type /Font /Subtype /Type0 /BaseFont /LentFace '
        '/Encoding /Identity-H /DescendantFonts [8 0 R] >>'),
    ('<< /Type /Font /Subtype /CIDFontType2 /BaseFont /LentFace '
        '/CIDSystemInfo << /Registry (Adobe) /Ordering (Identity) '
        '/Supplement 0 >> /DW $width /FontDescriptor 9 0 R >>'),
    '$_faceDescriptor>>',
    _faceStream(_shiftedFace(shift, padding: padding)),
  ]);
}

/// Two composite fonts alike but for the program behind a referenced list: the
/// same codes read as `gg` with [shift] 23 and as `hh` with 24.
Uint8List listedProgramPdf(int shift, {required int width}) => _offsetPdf([
  '<< /Type /Catalog /Pages 2 0 R >>',
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  ('<< /Type /Page /Parent 2 0 R /MediaBox [0 0 400 200] /Contents 4 0 R '
      '/Resources << /Font << /F1 5 0 R >> >> >>'),
  _streamBody('', 'BT /F1 24 Tf 40 100 Td <00500050> Tj ET'),
  ('<< /Type /Font /Subtype /Type0 /BaseFont /Face /Encoding /Identity-H '
      '/DescendantFonts 9 0 R >>'),
  ('<< /Type /Font /Subtype /CIDFontType2 /BaseFont /Face /CIDSystemInfo '
      '<< /Registry (Adobe) /Ordering (Identity) /Supplement 0 >> '
      '/DW $width /FontDescriptor 7 0 R >>'),
  ('<< /Type /FontDescriptor /FontName /Face /FontBBox [0 0 1000 1000] '
      '/ItalicAngle 0 /Flags 4 /Ascent 900 /Descent -200 /StemV 80 '
      '/FontFile2 8 0 R >>'),
  _faceStream(_shiftedFace(shift)),
  '[6 0 R]',
]);

/// `AA` in a composite font whose width of `A` is [advance] thousandths, given
/// by reference.
Uint8List referencedWidthsPdf(int advance) => _offsetPdf([
  '<< /Type /Catalog /Pages 2 0 R >>',
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  ('<< /Type /Page /Parent 2 0 R /MediaBox [0 0 400 200] /Contents 4 0 R '
      '/Resources << /Font << /F1 5 0 R >> >> >>'),
  _streamBody('', 'BT /F1 24 Tf 40 100 Td <00410041> Tj ET'),
  ('<< /Type /Font /Subtype /Type0 /BaseFont /Face /Encoding /Identity-H '
      '/DescendantFonts [6 0 R] >>'),
  ('<< /Type /Font /Subtype /CIDFontType2 /BaseFont /Face /CIDSystemInfo '
      '<< /Registry (Adobe) /Ordering (Identity) /Supplement 0 >> '
      '/W 7 0 R >>'),
  '[65 [$advance]]',
]);

/// Body of a stream object (`<<dict /Length N>>\nstream\n<data>\nendstream`);
/// `_offsetPdf` wraps it in `N 0 obj … endobj`. ASCII-only, so char length ==
/// byte length == the `/Length` the reader needs.
String _streamBody(String dict, String data) =>
    '<< $dict /Length ${data.length} >>\nstream\n$data\nendstream';

/// Three pages of text and a form of one field, every part an object of its
/// own, each followed by a comment longer than one read of a source. So reading
/// an object is a read of its own: a sweep that fails one read at a time
/// reaches every object, the form's parts an append reads after the pages
/// included, with a handful of reads.
final Uint8List spreadPagesPdf = _offsetPdf(_spreadObjects);

final List<String> _spreadObjects = () {
  // Longer than the largest read window of a source (1 MiB).
  final filler = 'f' * 1100000;
  return [
    for (final object in [
      '<< /Type /Catalog /Pages 2 0 R /AcroForm 10 0 R >>',
      '<< /Type /Pages /Kids [3 0 R 4 0 R 5 0 R] /Count 3 >>',
      for (var i = 0; i < 3; i++)
        [
          '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 200]',
          if (i == 0) '/Annots [11 0 R]',
          '/Resources << /Font << /F1 6 0 R >> >> /Contents ${7 + i} 0 R >>',
        ].join(' '),
      '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
      for (var i = 0; i < 3; i++)
        _streamBody('', 'BT /F1 12 Tf 20 100 Td (SPREAD-$i) Tj ET'),
      '<< /Fields 12 0 R /DR 13 0 R /DA (/F1 0 Tf 0 g) >>',
      '<< /Type /Annot /Subtype /Widget /FT /Tx /T (a) /Rect [0 0 10 10] /P 3 0 R >>',
      '[11 0 R]',
      '<< /Font << /F1 6 0 R >> >>',
    ])
      '$object\n%$filler',
  ];
}();

/// A form as a public tax form lays one out, each name ending in an index:
/// `topmostSubform` holds `Page1`, which holds the text field `f1_01` (its own
/// widget), the text field `f1_02` with two widgets, and the group `Group` of
/// the one field `f1_03`. Each value is the field's short name in capitals,
/// `F1_01` and so on.
final Uint8List hierarchicalFormPdf = _offsetPdf([
  '<< /Type /Catalog /Pages 2 0 R /AcroForm << /Fields [4 0 R] /DA (/Helv 10 Tf 0 g) >> >>',
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 600 800] /Annots [6 0 R 8 0 R 9 0 R 11 0 R] >>',
  '<< /T (topmostSubform[0]) /Kids [5 0 R] >>',
  '<< /T (Page1[0]) /Parent 4 0 R /Kids [6 0 R 7 0 R 10 0 R] >>',
  '<< /Type /Annot /Subtype /Widget /FT /Tx /T (f1_01[0]) /V (F1_01) /Parent 5 0 R /P 3 0 R /F 4 /Rect [10 700 110 720] >>',
  '<< /FT /Tx /T (f1_02[0]) /V (F1_02) /Parent 5 0 R /Kids [8 0 R 9 0 R] >>',
  '<< /Type /Annot /Subtype /Widget /Parent 7 0 R /P 3 0 R /F 4 /Rect [10 660 110 680] >>',
  '<< /Type /Annot /Subtype /Widget /Parent 7 0 R /P 3 0 R /F 4 /Rect [10 620 110 640] >>',
  '<< /T (Group[0]) /Parent 5 0 R /Kids [11 0 R] >>',
  '<< /Type /Annot /Subtype /Widget /FT /Tx /T (f1_03[0]) /V (F1_03) /Parent 10 0 R /P 3 0 R /F 4 /Rect [10 580 110 600] >>',
]);

/// Assemble [objects] (each a full object body, numbered 1..N in order) into a
/// PDF with a correct xref table — byte offsets are computed, not hand-typed,
/// so hand-authored multi-object fixtures can't drift. ASCII-only: a
/// StringBuffer char position equals the byte offset.
///
/// [trailerSize] omits the trailer's /Size (which readers must then take
/// from the xref table itself). [freeIds] marks an in-use object number
/// as a free xref entry — its body still sits in the file unaddressed.
/// [info] points the trailer's /Info at that object number. [trailerExtra]
/// is written into the trailer dictionary after the other entries.
Uint8List _offsetPdf(
  List<String> objects, {
  int root = 1,
  bool trailerSize = true,
  Set<int> freeIds = const {},
  Map<int, int> generations = const {},
  int? info,
  String trailerExtra = '',
}) {
  final b = StringBuffer('%PDF-1.7\n');
  final offsets = <int>[];
  for (var i = 0; i < objects.length; i++) {
    offsets.add(b.length);
    final gen = generations[i + 1] ?? 0;
    b.write('${i + 1} $gen obj\n${objects[i]}\nendobj\n');
  }
  final xrefOffset = b.length;
  final size = objects.length + 1;
  b.write('xref\n0 $size\n0000000000 65535 f \n');
  for (var i = 0; i < offsets.length; i++) {
    final gen = (generations[i + 1] ?? 0).toString().padLeft(5, '0');
    final entry = freeIds.contains(i + 1)
        ? '0000000000 00001 f \n'
        : '${offsets[i].toString().padLeft(10, '0')} $gen n \n';
    b.write(entry);
  }
  final trailer = StringBuffer('trailer\n<< ');
  if (trailerSize) trailer.write('/Size $size ');
  trailer.write('/Root $root 0 R');
  if (info != null) trailer.write(' /Info $info 0 R');
  if (trailerExtra.isNotEmpty) trailer.write(' $trailerExtra');
  trailer.write(' >>\n');
  b.write(
    '$trailer'
    'startxref\n$xrefOffset\n%%EOF\n',
  );
  final content = b.toString();
  assert(
    content.codeUnits.every((u) => u <= 0xFF),
    'fixture contains a char above U+00FF',
  );
  return Uint8List.fromList(content.codeUnits);
}

/// A form whose page references its widgets through an INDIRECT
/// `/Annots 7 0 R` (obj 7 is the array `[4 0 R]`) rather than a direct array,
/// with one filled text widget (`Datum` = `01.01.2030`) that carries a real
/// appearance. `addImageStamp` used to read `/Annots` with an array-only
/// accessor and drop every existing widget when the reference was indirect;
/// dart-pdf only ever emits direct arrays, so this precondition can only be
/// hand-authored.
final Uint8List indirectAnnotsForm = _offsetPdf([
  // 1: catalog with an inline AcroForm listing the field
  '<< /Type /Catalog /Pages 2 0 R /AcroForm << /Fields [4 0 R] /DA (/Helv 0 Tf 0 g) /DR << /Font << /Helv 5 0 R >> >> >> >>',
  // 2: page tree
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  // 3: page — /Annots is an INDIRECT reference (obj 7), not a direct array
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /Helv 5 0 R >> >> /Contents 8 0 R /Annots 7 0 R >>',
  // 4: merged text field + widget, filled /V, real /AP -> obj 6
  '<< /FT /Tx /T (Datum) /V (01.01.2030) /Type /Annot /Subtype /Widget /Rect [66 479 204 508] /DA (/Helv 0 Tf 0 g) /AP << /N 6 0 R >> >>',
  // 5: Helvetica font
  '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
  // 6: the widget's appearance stream — renders the value when flattened
  _streamBody(
    '/Type /XObject /Subtype /Form /BBox [0 0 138 29]',
    '/Tx BMC\nq BT /Helv 10 Tf 2 10 Td (01.01.2030) Tj ET Q\nEMC\n',
  ),
  // 7: the INDIRECT /Annots array — a single widget reference
  '[4 0 R]',
  // 8: page content stream
  _streamBody('', 'q Q\n'),
]);

/// A text field `city` whose `/V` (日本) is in characters the `/DA` font has
/// no code for, with an appearance of its own that draws `OLDLOOK`, and no
/// `/NeedAppearances`.
final Uint8List cjkValueWithAppearanceForm = _offsetPdf([
  // 1: catalog
  '<< /Type /Catalog /Pages 2 0 R /AcroForm << /Fields [4 0 R] /DA (/Helv 0 Tf 0 g) /DR << /Font << /Helv 5 0 R >> >> >> >>',
  // 2: page tree
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  // 3: page
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 300] /Annots [4 0 R] >>',
  // 4: merged field and widget
  '<< /FT /Tx /T (city) /V <FEFF65E5672C> /Type /Annot /Subtype /Widget /Rect [50 100 250 130] /DA (/Helv 0 Tf 0 g) /AP << /N 6 0 R >> >>',
  // 5: Helvetica
  '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
  // 6: the appearance
  _streamBody(
    '/Type /XObject /Subtype /Form /BBox [0 0 200 30] /Resources << /Font << /Helv 5 0 R >> >>',
    'BT /Helv 12 Tf 2 10 Td (OLDLOOK) Tj ET\n',
  ),
]);

/// One page with one annotation of every kind a flatten treats its own way:
/// a link, a square, a redaction mark, a signed and an empty signature field,
/// a hidden and a shown text field, a square off the screen (NoView), a note
/// with an appearance and its popup, a note without one and its popup, and a
/// file attachment. Every appearance but the two text fields' is a box.
final Uint8List mixedAnnotationsForm = _offsetPdf([
  // 1: catalog
  '<< /Type /Catalog /Pages 2 0 R /AcroForm << /Fields [8 0 R 9 0 R 10 0 R 11 0 R] /SigFlags 3 /DA (/Helv 0 Tf 0 g) /DR << /Font << /Helv 5 0 R >> >> >> >>',
  // 2: page tree
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  // 3: page
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 300] /Annots [4 0 R 6 0 R 7 0 R 8 0 R 9 0 R 10 0 R 11 0 R 12 0 R 13 0 R 14 0 R 15 0 R 16 0 R 17 0 R] >>',
  // 4: link
  '<< /Type /Annot /Subtype /Link /Rect [10 10 90 30] /A << /S /URI /URI (https://example.com) >> >>',
  // 5: Helvetica
  '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
  // 6: square
  '<< /Type /Annot /Subtype /Square /Rect [10 40 60 60] /AP << /N 18 0 R >> >>',
  // 7: redaction mark
  '<< /Type /Annot /Subtype /Redact /Rect [10 70 60 90] >>',
  // 8: signed signature field
  '<< /FT /Sig /T (signed) /Type /Annot /Subtype /Widget /Rect [10 100 90 120] /V << /Type /Sig /Filter /Adobe.PPKLite /Contents <00> /ByteRange [0 0 0 0] >> /AP << /N 18 0 R >> >>',
  // 9: empty signature field
  '<< /FT /Sig /T (empty) /Type /Annot /Subtype /Widget /Rect [10 130 90 150] >>',
  // 10: hidden text field
  '<< /FT /Tx /T (hidden) /V (HIDDENVALUE) /Type /Annot /Subtype /Widget /F 2 /Rect [10 160 120 180] /DA (/Helv 0 Tf 0 g) /AP << /N 19 0 R >> >>',
  // 11: shown text field
  '<< /FT /Tx /T (shown) /V (SHOWNVALUE) /Type /Annot /Subtype /Widget /Rect [10 190 120 210] /DA (/Helv 0 Tf 0 g) /AP << /N 20 0 R >> >>',
  // 12: square that prints and is not shown
  '<< /Type /Annot /Subtype /Square /F 36 /Rect [10 220 60 240] /AP << /N 18 0 R >> >>',
  // 13: note with an appearance
  '<< /Type /Annot /Subtype /Text /Rect [150 10 170 30] /Popup 14 0 R /AP << /N 18 0 R >> >>',
  // 14: its popup
  '<< /Type /Annot /Subtype /Popup /Rect [180 10 280 60] /Parent 13 0 R >>',
  // 15: note without an appearance
  '<< /Type /Annot /Subtype /Text /Rect [150 70 170 90] /Popup 16 0 R >>',
  // 16: its popup
  '<< /Type /Annot /Subtype /Popup /Rect [180 70 280 120] /Parent 15 0 R >>',
  // 17: file attachment
  '<< /Type /Annot /Subtype /FileAttachment /Rect [150 130 170 150] /FS << /Type /Filespec /F (a.txt) >> /AP << /N 18 0 R >> >>',
  // 18: the box
  _streamBody(
    '/Type /XObject /Subtype /Form /BBox [0 0 20 20]',
    '0 g 0 0 20 20 re f\n',
  ),
  // 19: the hidden value's appearance
  _streamBody(
    '/Type /XObject /Subtype /Form /BBox [0 0 110 20] /Resources << /Font << /Helv 5 0 R >> >>',
    'BT /Helv 10 Tf 2 6 Td (HIDDENVALUE) Tj ET\n',
  ),
  // 20: the shown value's appearance
  _streamBody(
    '/Type /XObject /Subtype /Form /BBox [0 0 110 20] /Resources << /Font << /Helv 5 0 R >> >>',
    'BT /Helv 10 Tf 2 6 Td (SHOWNVALUE) Tj ET\n',
  ),
]);

/// A list box `list` over two options in characters the `/DA` font has no code
/// for (東京都, 渋谷区), the second chosen, a push button `button` whose value
/// is its caption (東京), and a combo box `combo` holding やあ. None has an
/// appearance.
final Uint8List cjkListAndCaptionForm = _offsetPdf([
  // 1: catalog
  '<< /Type /Catalog /Pages 2 0 R /AcroForm << /Fields [4 0 R 5 0 R 7 0 R] /DA (/Helv 0 Tf 0 g) /DR << /Font << /Helv 6 0 R >> >> >> >>',
  // 2: page tree
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  // 3: page
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 300] /Annots [4 0 R 5 0 R 7 0 R] >>',
  // 4: list box
  '<< /FT /Ch /T (list) /Type /Annot /Subtype /Widget /Rect [20 150 200 210] /DA (/Helv 14 Tf 0 g) /Opt [<FEFF67714EAC90FD> <FEFF6E0B8C37533A>] /V <FEFF6E0B8C37533A> >>',
  // 5: push button
  '<< /FT /Btn /Ff 65536 /T (button) /V <FEFF67714EAC> /Type /Annot /Subtype /Widget /Rect [20 50 200 90] /DA (/Helv 14 Tf 0 g) >>',
  // 6: Helvetica
  '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
  // 7: combo box
  '<< /FT /Ch /Ff 131072 /T (combo) /Opt [<FEFF30843042>] /V <FEFF30843042> /Type /Annot /Subtype /Widget /Rect [20 230 200 260] /DA (/Helv 14 Tf 0 g) >>',
]);

/// One page with four choice fields over the options `red green blue amber`:
/// the combo box `combo`, the list box `list`, the multi-select list box
/// `multi` and the editable combo box `free`, each holding `red`. The form
/// writer's dart-pdf does not emit a list box, so the fixture is authored.
final Uint8List choiceFormPdf = _offsetPdf([
  // 1: catalog with the four fields
  '<< /Type /Catalog /Pages 2 0 R /AcroForm << /Fields [5 0 R 6 0 R 7 0 R 8 0 R] /DA (/Helv 12 Tf 0 g) /DR << /Font << /Helv 4 0 R >> >> >> >>',
  // 2: page tree
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  // 3: page
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 300] /Contents 9 0 R /Annots [5 0 R 6 0 R 7 0 R 8 0 R] >>',
  // 4: Helvetica
  '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
  // 5..8: the fields, merged with their widgets
  _choiceWidget('combo', 1 << 17, '20 250 120 270'),
  _choiceWidget('list', 0, '20 150 120 230'),
  _choiceWidget('multi', 1 << 21, '150 150 250 230'),
  _choiceWidget('free', (1 << 17) | (1 << 18), '20 100 120 120'),
  // 9: page content
  _streamBody('', 'q Q\n'),
]);

String _choiceWidget(String name, int flags, String rect) =>
    '<< /Type /Annot /Subtype /Widget /FT /Ch /T ($name) /Ff $flags /V (red) '
    '/Opt [(red) (green) (blue) (amber)] /Rect [$rect] /F 4 /P 3 0 R '
    '/DA (/Helv 12 Tf 0 g) >>';

/// One page holding the widget [widget] (object 6) and the objects
/// [appearances] (numbered from 7); [acroForm] is added to the form's own
/// dictionary. Objects 4 and 5 are the fonts `/Helv` and `/ZaDb` that an
/// appearance draws with.
Uint8List _widgetPage(
  String widget,
  List<String> appearances, {
  String acroForm = '',
}) => _offsetPdf([
  // 1: catalog with the one field
  '<< /Type /Catalog /Pages 2 0 R /AcroForm << /Fields [6 0 R] /DA (/Helv 12 Tf 0 g) $acroForm >> >>',
  // 2: page tree
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  // 3: page, with no content of its own
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 300] /Annots [6 0 R] >>',
  // 4: Helvetica
  '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
  // 5: ZapfDingbats
  '<< /Type /Font /Subtype /Type1 /BaseFont /ZapfDingbats >>',
  // 6: the field, merged with its widget
  widget,
  // 7..: the appearance streams
  ...appearances,
]);

const String _widgetBase =
    '/Type /Annot /Subtype /Widget /F 4 /P 3 0 R /Rect [20 250 120 270] '
    '/DA (/Helv 12 Tf 0 g)';

/// An appearance stream (a form XObject) over a box [height] high that draws
/// [content] with `/Helv` and `/ZaDb`.
String _widgetAppearance(String content, {int height = 20}) => _streamBody(
  '/Type /XObject /Subtype /Form /BBox [0 0 100 $height] '
  '/Resources << /Font << /Helv 4 0 R /ZaDb 5 0 R >> >>',
  content,
);

/// A checked box whose `/AP /N` is a dictionary of states: `/Yes` (object 7)
/// draws the ZapfDingbats check glyph (code `4`, a heavy check mark), `/Off`
/// (object 8) draws nothing. The widget's `/AS` selects `/Yes`.
final Uint8List zapfCheckFormPdf = _widgetPage(
  '<< $_widgetBase /FT /Btn /T (agree) /V /Yes /AS /Yes '
  '/AP << /N << /Yes 7 0 R /Off 8 0 R >> >> >>',
  [
    _widgetAppearance('q BT /ZaDb 14 Tf 3 5 Td (4) Tj ET Q'),
    _widgetAppearance('q Q'),
  ],
);

/// One page with the annotation [annotation] (object 4) and the objects
/// [extra] (numbered from 5), for the proofs of what an appearance draws with.
/// A field has no form dictionary here; a widget is found through the page.
Uint8List _appearancePage(String annotation, List<String> extra) => _offsetPdf([
  '<< /Type /Catalog /Pages 2 0 R >>',
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 300] /Annots [4 0 R] >>',
  annotation,
  ...extra,
]);

const String _stamp =
    '/Type /Annot /Subtype /Stamp /F 4 /Rect [20 200 120 260]';

const String _appearanceFont =
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>';

/// A form XObject 100 by 60 with the resources [resources] that draws [content].
String _appearanceForm(String resources, String content) => _streamBody(
  '/Type /XObject /Subtype /Form /BBox [0 0 100 60] /Resources << $resources >>',
  content,
);

/// A stamp whose appearance writes a word in Helvetica, not embedded.
final Uint8List appearanceHelveticaPdf = _appearancePage(
  '<< $_stamp /AP << /N 5 0 R >> >>',
  [
    _appearanceForm('/Font << /F1 6 0 R >>', 'BT /F1 14 Tf 5 20 Td (OK) Tj ET'),
    _appearanceFont,
  ],
);

/// A page in an unembedded text font that no bundled face has the metrics of,
/// with widths of its own for every code.
Uint8List _noTwinFontPdf(String baseFont) {
  final widths = [for (var code = 32; code < 256; code++) 300 + code % 7 * 40];
  const page =
      '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 100] '
      '/Resources << /Font << /F1 5 0 R >> >> /Contents 4 0 R >>';
  final font =
      '<< /Type /Font /Subtype /Type1 /BaseFont /$baseFont '
      '/Encoding /WinAnsiEncoding /FirstChar 32 /LastChar 255 '
      '/Widths [${widths.join(' ')}] >>';
  return _offsetPdf([
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
    page,
    _streamBody('', 'BT /F1 18 Tf 10 40 Td (Narrow \\351 gq) Tj ET'),
    font,
  ]);
}

final Uint8List narrowFontPdf = _noTwinFontPdf('Helvetica-Narrow');
final Uint8List lightFontPdf = _noTwinFontPdf('Helvetica-Light');
final Uint8List blackFontPdf = _noTwinFontPdf('Arial-Black');
final Uint8List unknownFontPdf = _noTwinFontPdf('Garamond');

/// A stamp whose appearance draws a red, green, blue and yellow image, and
/// nothing that PDF/A may not hold.
final Uint8List
appearanceImagePdf = _appearancePage('<< $_stamp /AP << /N 5 0 R >> >>', [
  _appearanceForm('/XObject << /Im0 6 0 R >>', 'q 50 0 0 50 0 0 cm /Im0 Do Q'),
  _streamBody(
    '/Type /XObject /Subtype /Image /Width 2 /Height 2 /ColorSpace /DeviceRGB '
        '/BitsPerComponent 8 /Filter /ASCIIHexDecode',
    'FF000000FF000000FFFFFF00>',
  ),
]);

/// A stamp whose appearance fills a rectangle at half opacity, which PDF/A-1
/// does not allow.
final Uint8List appearanceAlphaPdf =
    _appearancePage('<< $_stamp /AP << /N 5 0 R >> >>', [
      _appearanceForm(
        '/ExtGState << /G0 << /Type /ExtGState /ca 0.5 >> >>',
        'q /G0 gs 1 0 0 rg 10 10 60 30 re f Q',
      ),
    ]);

/// A stamp whose rollover appearance alone writes in Helvetica, not embedded.
final Uint8List appearanceRolloverPdf = _appearancePage(
  '<< $_stamp /AP << /N 5 0 R /R 6 0 R >> >>',
  [
    _appearanceForm('', 'q 1 0 0 rg 10 10 60 30 re f Q'),
    _appearanceForm('/Font << /F1 7 0 R >>', 'BT /F1 14 Tf 5 20 Td (OK) Tj ET'),
    _appearanceFont,
  ],
);

/// A stamp whose appearance draws a form that draws a form, and the inner one
/// writes in Helvetica, not embedded.
final Uint8List appearanceNestedPdf = _appearancePage(
  '<< $_stamp /AP << /N 5 0 R >> >>',
  [
    _appearanceForm('/XObject << /Fm1 6 0 R >>', '/Fm1 Do'),
    _appearanceForm('/XObject << /Fm2 7 0 R >>', '/Fm2 Do'),
    _appearanceForm('/Font << /F1 8 0 R >>', 'BT /F1 14 Tf 5 20 Td (OK) Tj ET'),
    _appearanceFont,
  ],
);

/// A stamp whose appearance paints a tiling pattern that writes in Helvetica,
/// not embedded.
final Uint8List
appearancePatternPdf = _appearancePage('<< $_stamp /AP << /N 5 0 R >> >>', [
  _appearanceForm(
    '/Pattern << /P1 6 0 R >>',
    '/Pattern cs /P1 scn 0 0 100 60 re f',
  ),
  _streamBody(
    '/Type /Pattern /PatternType 1 /PaintType 1 /TilingType 1 /BBox [0 0 50 30] '
        '/XStep 50 /YStep 30 /Resources << /Font << /F1 7 0 R >> >>',
    'BT /F1 10 Tf 5 10 Td (OK) Tj ET',
  ),
  _appearanceFont,
]);

/// A stamp whose appearance writes with a Type 3 font whose glyph procedure
/// writes in Helvetica, not embedded.
final Uint8List appearanceType3Pdf = _appearancePage(
  '<< $_stamp /AP << /N 5 0 R >> >>',
  [
    _appearanceForm('/Font << /T3 6 0 R >>', 'BT /T3 20 Tf 10 20 Td (a) Tj ET'),
    ('<< /Type /Font /Subtype /Type3 /FontBBox [0 0 1000 1000] '
        '/FontMatrix [0.001 0 0 0.001 0 0] /FirstChar 97 /LastChar 97 '
        '/Widths [600] /Encoding << /Differences [97 /a] >> '
        '/CharProcs << /a 7 0 R >> /Resources << /Font << /F1 8 0 R >> >> >>'),
    _streamBody('', '600 0 d0 BT /F1 500 Tf 0 0 Td (b) Tj ET'),
    _appearanceFont,
  ],
);

/// A password field whose value is `secret` and whose appearance draws six
/// bullets (octal 267 in the standard encoding), as a viewer's own
/// appearance does.
final Uint8List passwordFormPdf = _widgetPage(
  '<< $_widgetBase /FT /Tx /Ff 8192 /T (pw) /V (secret) /AP << /N 7 0 R >> >>',
  [
    _widgetAppearance(
      '/Tx BMC q BT /Helv 12 Tf 2 5 Td (\\267\\267\\267\\267\\267\\267) Tj ET Q EMC',
    ),
  ],
);

/// A multi-select list box over `red green blue amber` holding `red` and
/// `blue`, with an appearance that draws the four options one to a line.
final Uint8List multiSelectAppearanceFormPdf = _widgetPage(
  '<< /Type /Annot /Subtype /Widget /F 4 /P 3 0 R /Rect [20 150 120 230] '
  '/DA (/Helv 12 Tf 0 g) /FT /Ch /Ff ${1 << 21} /T (multi) '
  '/V [(red) (blue)] /I [0 2] /Opt [(red) (green) (blue) (amber)] '
  '/AP << /N 7 0 R >> >>',
  [
    _widgetAppearance(
      '/Tx BMC q BT /Helv 12 Tf 2 66 Td (red) Tj 0 -14 Td (green) Tj '
      '0 -14 Td (blue) Tj 0 -14 Td (amber) Tj ET Q EMC',
      height: 80,
    ),
  ],
);

/// A text field whose value is `word` sixty times, in a box that holds three
/// of them; its appearance draws `word word word`.
final Uint8List overlongValueFormPdf = _widgetPage(
  '<< $_widgetBase /FT /Tx /T (note) /V (${'word ' * 60}) /AP << /N 7 0 R >> >>',
  [
    _widgetAppearance(
      '/Tx BMC q BT /Helv 12 Tf 2 5 Td (word word word) Tj ET Q EMC',
    ),
  ],
);

/// A text field with the value `hello world` and no appearance, in a form
/// that sets `/NeedAppearances`, so a viewer draws the value itself.
final Uint8List needAppearancesFormPdf = _widgetPage(
  '<< $_widgetBase /FT /Tx /T (note) /V (hello world) >>',
  const [],
  acroForm: '/NeedAppearances true',
);

const _columnWords = [
  'river',
  'stone',
  'garden',
  'window',
  'copper',
  'morning',
  'planet',
  'ladder',
  'violet',
  'harbor',
  'candle',
  'meadow',
  'thunder',
  'pocket',
  'silver',
  'orchard',
  'bridge',
  'lantern',
  'canyon',
  'feather',
  'marble',
  'island',
  'compass',
  'blanket',
  'forest',
  'whistle',
  'anchor',
  'velvet',
];

/// The text of line [line] of a column drawn by [_columnsPdf]: [words] words,
/// each followed by the column letter and the line number, so every word of
/// the page is different and a reader's order is checkable word by word.
String _columnLine(String column, int line, int words) => [
  for (var w = 0; w < words; w++)
    '${_columnWords[(line * 7 + w * 3 + column.codeUnitAt(0)) % _columnWords.length]}$column$line',
].join(' ');

/// A page of body text in columns of [lines] lines of [words] words each, at
/// the left edges [columnX], drawn in Helvetica 10 on a 612×792 page. The
/// content stream draws the page line by line across the columns, so the
/// stream order is not a reading order. [heading] is a full-width line over
/// the columns.
Uint8List _columnsPdf(
  List<double> columnX,
  int lines,
  int words, {
  String? heading,
}) {
  final content = StringBuffer();
  if (heading != null) {
    content.writeln('BT /F1 18 Tf 50 740 Td ($heading) Tj ET');
  }
  for (var line = 0; line < lines; line++) {
    for (var c = 0; c < columnX.length; c++) {
      final column = String.fromCharCode(65 + c);
      content.writeln(
        'BT /F1 10 Tf ${columnX[c]} ${700 - 14 * line} Td '
        '(${_columnLine(column, line, words)}) Tj ET',
      );
    }
  }
  return _offsetPdf([
    // 1: catalog
    '<< /Type /Catalog /Pages 2 0 R >>',
    // 2: page tree
    '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
    // 3: page
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >>',
    // 4: Helvetica
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
    // 5: the lines
    _streamBody('', content.toString()),
  ]);
}

/// One page of three lines, each a single word drawn in pieces that touch:
/// `Hello` as two `Tj` in one text object, `World` as one `TJ` array with a
/// kerning adjustment between its strings, and `Again` as two text objects
/// where the second starts where the first ends (Helvetica 12: `Ag` is 14.676
/// wide). Text and search must both read three whole words.
final Uint8List splitWordsPdf = _offsetPdf([
  // 1: catalog
  '<< /Type /Catalog /Pages 2 0 R >>',
  // 2: page tree
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  // 3: page
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 300] /Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >>',
  // 4: Helvetica
  '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
  // 5: the three words
  _streamBody(
    '',
    'BT /F1 12 Tf 40 250 Td (Hel) Tj (lo) Tj ET\n'
        'BT /F1 12 Tf 40 220 Td [(Wor) -20 (ld)] TJ ET\n'
        'BT /F1 12 Tf 40 190 Td (Ag) Tj ET\n'
        'BT /F1 12 Tf 54.676 190 Td (ain) Tj ET\n',
  ),
]);

/// One page of body text in two columns of twenty lines, drawn row by row
/// across the columns: a reader reads the left column down, then the right.
final Uint8List twoColumnTextPdf = _columnsPdf([50, 330], 20, 5);

/// One page with a full-width heading over two columns of twenty lines.
final Uint8List headedTwoColumnTextPdf = _columnsPdf(
  [50, 330],
  20,
  5,
  heading: 'Annual report of the harbor committee',
);

/// One page of body text in three columns of twenty lines.
final Uint8List threeColumnTextPdf = _columnsPdf([40, 230, 420], 20, 3);

/// One page that draws an image XObject (`/Im1`, 2×2 DeviceGray) and a
/// Form XObject (`/Fx1`, a filled square) with `/Resources` inherited from
/// the `Pages` node. `pageImages` must list `/Im1` alone: a `Do` is not an
/// image until its resource says `/Subtype /Image`. dart-pdf never puts a
/// form on a page and always writes page-level resources, so both
/// preconditions need hand-authoring.
final Uint8List imageAndFormPdf = _offsetPdf([
  // 1: catalog
  '<< /Type /Catalog /Pages 2 0 R >>',
  // 2: page tree — carries the /Resources the page inherits
  '<< /Type /Pages /Kids [3 0 R] /Count 1 /Resources << /XObject << /Im1 4 0 R /Fx1 5 0 R >> >> >>',
  // 3: page without its own /Resources
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 6 0 R >>',
  // 4: the image — 2×2 gray, 8 bpc, unfiltered; 'ABCD' are the four samples
  _streamBody(
    '/Type /XObject /Subtype /Image /Width 2 /Height 2 /ColorSpace /DeviceGray /BitsPerComponent 8',
    'ABCD',
  ),
  // 5: the form — a filled 50×50 square
  _streamBody(
    '/Type /XObject /Subtype /Form /BBox [0 0 50 50]',
    '0 0 50 50 re f\n',
  ),
  // 6: page content — image at (40, 700) scaled 100×50, then the form at (200, 600)
  _streamBody(
    '',
    'q 100 0 0 50 40 700 cm /Im1 Do Q\nq 1 0 0 1 200 600 cm /Fx1 Do Q\n',
  ),
]);

/// Length of [rampImagePdf]'s image stream: 640×480 gray samples.
const int rampImageBytes = 640 * 480;

/// One page drawing a 640×480 DeviceGray image whose unfiltered stream is
/// [rampImageBytes] bytes of a repeating 0..255 ramp, so a save that copies
/// the stream raw can be proven byte for byte.
final Uint8List rampImagePdf = _offsetPdf([
  // 1: catalog
  '<< /Type /Catalog /Pages 2 0 R >>',
  // 2: page tree
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  // 3: page
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /XObject << /Im1 4 0 R >> >> /Contents 5 0 R >>',
  // 4: the image, 300 KB with no /Filter
  _streamBody(
    '/Type /XObject /Subtype /Image /Width 640 /Height 480 '
    '/ColorSpace /DeviceGray /BitsPerComponent 8',
    String.fromCharCodes(List<int>.generate(rampImageBytes, (i) => i % 256)),
  ),
  // 5: page content
  _streamBody('', 'q 320 0 0 240 100 400 cm /Im1 Do Q\n'),
]);

/// Returns `width*height` two-digit hex bytes (rows in order, no
/// whitespace), value `((x + y) * 255 / (width + height - 2)).round()`
/// per pixel, ending with `>`. [repeat] writes each pixel's byte that
/// many times in a row — the RGB triple [colorKeyMaskPdf] needs from a
/// one-channel gradient. [lowByte], when given, is appended once after
/// each pixel's byte(s) — the 16-bit-per-component low byte
/// [gray16RawPdf] needs.
String _grayGradientHex(int width, int height, {int repeat = 1, int? lowByte}) {
  final buf = StringBuffer();
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final hex = ((x + y) * 255 / (width + height - 2))
          .round()
          .toRadixString(16)
          .padLeft(2, '0');
      for (var i = 0; i < repeat; i++) {
        buf.write(hex);
      }
      if (lowByte != null) buf.write(lowByte.toRadixString(16).padLeft(2, '0'));
    }
  }
  buf.write('>');
  return buf.toString();
}

/// ASCII bytes of [text] as two hex digits each, ending with `>` — the
/// `/Filter /ASCIIHexDecode` encoding [xfaFormPdf]'s XDP packet needs.
String _asciiHex(String text) {
  final buf = StringBuffer();
  for (final unit in text.codeUnits) {
    buf.write(unit.toRadixString(16).padLeft(2, '0'));
  }
  buf.write('>');
  return buf.toString();
}

/// A 16×16 DeviceGray image drawn only inside a Form XObject (`/Fx1`,
/// `/Matrix [0.25 0 0 0.25 0 0]`), composed with the page's own `cm` to
/// a 4 pt placement (288 ppi). `page_image_handles` must recurse into
/// Form XObjects to find it; dart-pdf never nests an image inside a
/// form this way.
final Uint8List imageInFormPdf = _offsetPdf([
  // 1: catalog
  '<< /Type /Catalog /Pages 2 0 R >>',
  // 2: page tree
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  // 3: page — resources hold only the form; the form holds the image
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /XObject << /Fx1 5 0 R >> >> /Contents 6 0 R >>',
  // 4: the image — 16×16 gray, 8 bpc, ASCIIHex gradient
  _streamBody(
    '/Type /XObject /Subtype /Image /Width 16 /Height 16 '
    '/ColorSpace /DeviceGray /BitsPerComponent 8 /Filter /ASCIIHexDecode',
    _grayGradientHex(16, 16),
  ),
  // 5: the form — scales its own coordinate space by 0.25 before drawing
  _streamBody(
    '/Type /XObject /Subtype /Form /BBox [0 0 16 16] '
        '/Matrix [0.25 0 0 0.25 0 0] /Resources << /XObject << /Im1 4 0 R >> >>',
    'q 16 0 0 16 0 0 cm /Im1 Do Q\n',
  ),
  // 6: page content — the form placed at (100, 100), scale 1
  _streamBody('', 'q 1 0 0 1 100 100 cm /Fx1 Do Q\n'),
]);

/// Two pages that draw the same form `Fm1`. `Fm1` draws the image `Im1` at
/// (10, 20), 100 × 50, and the form `Fm2`, which sits at (300, 400) and draws
/// the image `Im2` at 20 × 20. Moving an image of `Fm1` for one page must leave
/// the other page's forms as they are.
final Uint8List formImagesPdf = _offsetPdf([
  // 1: catalog
  '<< /Type /Catalog /Pages 2 0 R >>',
  // 2: page tree
  '<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 >>',
  // 3, 4: the pages, each drawing Fm1
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 600 800] /Resources << /XObject << /Fm1 6 0 R >> >> /Contents 7 0 R >>',
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 600 800] /Resources << /XObject << /Fm1 6 0 R >> >> /Contents 8 0 R >>',
  // 5: the image — 1×1 gray
  _streamBody(
    '/Type /XObject /Subtype /Image /Width 1 /Height 1 '
    '/ColorSpace /DeviceGray /BitsPerComponent 8',
    String.fromCharCode(128),
  ),
  // 6: Fm1
  _streamBody(
    '/Type /XObject /Subtype /Form /BBox [0 0 600 800] '
        '/Resources << /XObject << /Im1 5 0 R /Fm2 9 0 R >> >>',
    'q 100 0 0 50 10 20 cm /Im1 Do Q /Fm2 Do\n',
  ),
  // 7, 8: the page contents
  _streamBody('', '/Fm1 Do\n'),
  _streamBody('', '/Fm1 Do\n'),
  // 9: Fm2
  _streamBody(
    '/Type /XObject /Subtype /Form /BBox [0 0 600 800] '
        '/Matrix [1 0 0 1 300 400] /Resources << /XObject << /Im2 5 0 R >> >>',
    'q 20 0 0 20 0 0 cm /Im2 Do Q\n',
  ),
]);

/// One page that draws its own `/Im1` and the form `/Fm1`, which also draws
/// an `/Im1`, twice: the second draw 300 points above the first. Names repeat
/// between a page and its forms, so only a placement says which is meant.
final Uint8List repeatedImagesPdf = _offsetPdf([
  // 1: catalog
  '<< /Type /Catalog /Pages 2 0 R >>',
  // 2: page tree
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  // 3: the page
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 600 800] /Resources << /XObject << /Im1 4 0 R /Fm1 5 0 R >> >> /Contents 6 0 R >>',
  // 4: the image — 1×1 gray
  _streamBody(
    '/Type /XObject /Subtype /Image /Width 1 /Height 1 '
    '/ColorSpace /DeviceGray /BitsPerComponent 8',
    String.fromCharCode(128),
  ),
  // 5: Fm1
  _streamBody(
    '/Type /XObject /Subtype /Form /BBox [0 0 600 800] '
        '/Resources << /XObject << /Im1 4 0 R >> >>',
    'q 100 0 0 50 10 20 cm /Im1 Do Q\n',
  ),
  // 6: the page content
  _streamBody(
    '',
    'q 60 0 0 60 400 500 cm /Im1 Do Q /Fm1 Do q 1 0 0 1 0 300 cm /Fm1 Do Q\n',
  ),
]);

/// One 32×32 DeviceGray XObject (`/Im1`) shared by two pages through
/// inherited `/Resources`, drawn at 32 pt (72 ppi) on page 0 and 8 pt
/// (288 ppi) on page 1. Proves a shared image is decided once, not once
/// per placement — dart-pdf never reuses one XObject across pages.
final Uint8List sharedImagePdf = _offsetPdf([
  // 1: catalog
  '<< /Type /Catalog /Pages 2 0 R >>',
  // 2: page tree — the shared image lives in the INHERITED /Resources
  '<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 /Resources << /XObject << /Im1 5 0 R >> >> >>',
  // 3: page 0 — no /Resources of its own
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 6 0 R >>',
  // 4: page 1 — no /Resources of its own
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 7 0 R >>',
  // 5: the image — 32×32 gray, 8 bpc, ASCIIHex gradient
  _streamBody(
    '/Type /XObject /Subtype /Image /Width 32 /Height 32 '
    '/ColorSpace /DeviceGray /BitsPerComponent 8 /Filter /ASCIIHexDecode',
    _grayGradientHex(32, 32),
  ),
  // 6: page 0 content — placed at 32 pt (72 ppi)
  _streamBody('', 'q 32 0 0 32 50 50 cm /Im1 Do Q\n'),
  // 7: page 1 content — placed at 8 pt (288 ppi)
  _streamBody('', 'q 8 0 0 8 50 50 cm /Im1 Do Q\n'),
]);

/// A Separation (spot-colour) image — `/ColorSpace [/Separation /Spot
/// /DeviceGray << /FunctionType 2 ... >>]` — a colour space the image
/// reducer's design marks unsupported. No producer available to this
/// suite writes Separation images; only hand-authoring can.
final Uint8List separationImagePdf = _offsetPdf([
  // 1: catalog
  '<< /Type /Catalog /Pages 2 0 R >>',
  // 2: page tree
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  // 3: page
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /XObject << /Im1 4 0 R >> >> /Contents 5 0 R >>',
  // 4: the image — 32×32 Separation, 8 bpc, ASCIIHex gradient
  _streamBody(
    '/Type /XObject /Subtype /Image /Width 32 /Height 32 '
    '/ColorSpace [/Separation /Spot /DeviceGray '
    '<< /FunctionType 2 /Domain [0 1] /C0 [1] /C1 [0] /N 1 >>] '
    '/BitsPerComponent 8 /Filter /ASCIIHexDecode',
    _grayGradientHex(32, 32),
  ),
  // 5: page content — placed at 8 pt (288 ppi)
  _streamBody('', 'q 8 0 0 8 50 50 cm /Im1 Do Q\n'),
]);

/// [inks] samples a pixel, each a gradient of `x + y` shifted by its
/// position among the inks, as `width*height*inks` two-digit hex bytes
/// ending with `>`: the data of a DeviceN image.
String _inkGradientHex(int width, int height, int inks) {
  final buf = StringBuffer();
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      for (var k = 0; k < inks; k++) {
        final v =
            (((x + y) * (k + 1) * 255 / (width + height - 2)).round() % 256);
        buf.write(v.toRadixString(16).padLeft(2, '0'));
      }
    }
  }
  buf.write('>');
  return buf.toString();
}

/// Two inks a pixel whose sum is always even, so that a tint transform that
/// averages them gives a whole number of levels and no reader's rounding
/// can differ from another's: ink A is `4x`, ink B is `4x + 2y`. Returned as
/// hex bytes ending with `>`.
String _evenPairHex(int width, int height) {
  final buf = StringBuffer();
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      for (final v in [4 * x, 4 * x + 2 * y]) {
        buf.write(v.toRadixString(16).padLeft(2, '0'));
      }
    }
  }
  buf.write('>');
  return buf.toString();
}

/// A page that draws the image object 4 (and its tint function, object 5,
/// when [function] is given) at 8 pt (288 ppi).
Uint8List _imagePage(String imageBody, {String? function}) => _offsetPdf([
  // 1: catalog
  '<< /Type /Catalog /Pages 2 0 R >>',
  // 2: page tree
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  // 3: page
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /XObject << /Im1 4 0 R >> >> /Contents 6 0 R >>',
  // 4: the image
  imageBody,
  // 5: the tint function, or a placeholder dictionary nothing reads
  function ?? '<< >>',
  // 6: page content — placed at 8 pt (288 ppi)
  _streamBody('', 'q 8 0 0 8 50 50 cm /Im1 Do Q\n'),
]);

/// A two-ink DeviceN image over DeviceGray, 8 bpc, no palette, whose tint
/// transform averages the inks and inverts the result. Two inks fit no pixel format, so a reader that
/// ignores the tint transform has no colour to give it at all.
final Uint8List devicenTwoInkImagePdf = _imagePage(
  _streamBody(
    '/Type /XObject /Subtype /Image /Width 32 /Height 32 '
    '/ColorSpace [/DeviceN [/A /B] /DeviceGray 5 0 R] '
    '/BitsPerComponent 8 /Filter /ASCIIHexDecode',
    _evenPairHex(32, 32),
  ),
  function: _streamBody(
    '/FunctionType 4 /Domain [0 1 0 1] /Range [0 1]',
    '{ add 2 div 1 exch sub }',
  ),
);

/// A three-ink DeviceN image over DeviceRGB, 8 bpc, whose type 4
/// (PostScript) tint transform inverts each ink into one channel. Read as
/// RGB samples, as a reader that ignores the tint transform does, every
/// colour is inverted.
final Uint8List devicenThreeInkImagePdf = _imagePage(
  _streamBody(
    '/Type /XObject /Subtype /Image /Width 32 /Height 32 '
    '/ColorSpace [/DeviceN [/A /B /C] /DeviceRGB 5 0 R] '
    '/BitsPerComponent 8 /Filter /ASCIIHexDecode',
    _inkGradientHex(32, 32, 3),
  ),
  function: _streamBody(
    '/FunctionType 4 /Domain [0 1 0 1 0 1] /Range [0 1 0 1 0 1]',
    '{ 1 exch sub 3 1 roll 1 exch sub 3 1 roll 1 exch sub 3 1 roll }',
  ),
);

/// Three samples a pixel for inks `[/A /B /None]`: A is `8x`, B is `8y`, and
/// the `/None` sample is 150 plus the 0 to 2 that makes the three sum to a
/// multiple of 3, so that a tint transform that averages them gives a whole
/// number of levels and no reader's rounding can differ from another's.
/// Returned as hex bytes ending with `>`.
String _noneInkHex(int width, int height) {
  final buf = StringBuffer();
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final a = 8 * x;
      final b = 8 * y;
      for (final v in [a, b, 150 + (3 - (a + b) % 3) % 3]) {
        buf.write(v.toRadixString(16).padLeft(2, '0'));
      }
    }
  }
  buf.write('>');
  return buf.toString();
}

/// A DeviceN image over DeviceGray with the colorants `[/A /B /None]`, whose
/// tint transform averages the three components and inverts the result.
/// ISO 32000-1, 8.6.6.5: "when the DeviceN colour space reverts to its
/// alternate colour space, those components shall be passed to the tint
/// transformation function, which may use them as desired", so the `/None`
/// sample darkens the pixel as an ink's does; a reader that dropped it would
/// draw every pixel lighter.
final Uint8List devicenNoneInkImagePdf = _imagePage(
  _streamBody(
    '/Type /XObject /Subtype /Image /Width 32 /Height 32 '
    '/ColorSpace [/DeviceN [/A /B /None] /DeviceGray 5 0 R] '
    '/BitsPerComponent 8 /Filter /ASCIIHexDecode',
    _noneInkHex(32, 32),
  ),
  function: _streamBody(
    '/FunctionType 4 /Domain [0 1 0 1 0 1] /Range [0 1]',
    '{ add add 3 div 1 exch sub }',
  ),
);

/// A gray JPEG image (32×32, a diagonal gradient) in a Separation space whose
/// tint runs from white to ink, so its ink coverage is the opposite of how
/// bright its samples are.
final Uint8List dctSeparationImagePdf = _imagePage(
  _streamBody(
    '/Type /XObject /Subtype /Image /Width 32 /Height 32 '
        '/ColorSpace [/Separation /Spot /DeviceGray '
        '<< /FunctionType 2 /Domain [0 1] /C0 [1] /C1 [0] /N 1 >>] '
        '/BitsPerComponent 8 /Filter [/ASCIIHexDecode /DCTDecode]',
    'FFD8FFE000104A46494600010100000100010000FFDB0043000302020302020303030304'
        '030304050805050404050A070706080C0A0C0C0B0A0B0B0D0E12100D0E110E0B0B101610'
        '1113141515150C0F171816141812141514FFC0000B080020002001011100FFC4001F0000'
        '010501010101010100000000000000000102030405060708090A0BFFC400B51000020103'
        '03020403050504040000017D01020300041105122131410613516107227114328191A108'
        '2342B1C11552D1F02433627282090A161718191A25262728292A3435363738393A434445'
        '464748494A535455565758595A636465666768696A737475767778797A83848586878889'
        '8A92939495969798999AA2A3A4A5A6A7A8A9AAB2B3B4B5B6B7B8B9BAC2C3C4C5C6C7C8C9'
        'CAD2D3D4D5D6D7D8D9DAE1E2E3E4E5E6E7E8E9EAF1F2F3F4F5F6F7F8F9FAFFDA00080101'
        '00003F00FCF6F0D786B1B3E4AF58F0CF8671B3E4AF58F0CF867EE7C95EB1E19F0CFDCF92'
        'BE4FF0CF8671B3E4AF58F0CF867EE7C95EB1E19F0CFDCF92BD63C33E19FB9F257C9FE19F'
        '0CFDCF92BD63C33E19FB9F257AC7867C33F73E4AF57F0CF8673B3E4AF943C33E19FB9F25'
        '7AC7867C33F73E4AF57F0CF8673B3E4AF58F0D786B3B3E4AFFD9>',
  ),
);

/// A text field with a value and no appearance, in the form's Helvetica, on a
/// page that draws no text: the field alone needs the font.
final Uint8List unbuiltHelveticaFieldPdf = _offsetPdf([
  '<< /Type /Catalog /Pages 2 0 R /AcroForm << /Fields [4 0 R] /DR << /Font << /Helv 5 0 R >> >> /DA (/Helv 0 Tf 0 g) >> >>',
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 200] /Annots [4 0 R] >>',
  '<< /Type /Annot /Subtype /Widget /FT /Tx /T (name) /V (Hello) /Rect [50 150 150 170] /DA (/Helv 12 Tf 0 g) /F 4 >>',
  '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>',
]);

/// A progressive CMYK JPEG up to its first scan.
final Uint8List _cmykJpegHead = base64Decode(
  '/9j/7gAOQWRvYmUAZAAAAAAA/9sAQwAGBAUGBQQGBgUGBwcGCAoQCgoJCQoUDg8MEBcUGBgX'
  'FBYWGh0lHxobIxwWFiAsICMmJykqKRkfLTAtKDAlKCko/8IAFAgAEAAQBEMRAE0RAFkRAEsR'
  'AP/EABUAAQEAAAAAAAAAAAAAAAAAAAAH',
);

/// A page that draws a CMYK JPEG of [scans] scan headers and no scan data.
Uint8List _cmykScansPage(int scans) {
  final jpeg = [
    ..._cmykJpegHead,
    for (var i = 0; i < scans; i++) ...[0xFF, 0xDA, 0, 8, 1, 0, 0, 0, 0, 0],
    0xFF,
    0xD9,
  ];
  final hex = StringBuffer();
  for (final byte in jpeg) {
    hex.write(byte.toRadixString(16).padLeft(2, '0'));
  }
  return _imagePage(
    _streamBody(
      '/Type /XObject /Subtype /Image /Width 16 /Height 16 '
          '/ColorSpace /DeviceCMYK /BitsPerComponent 8 '
          '/Filter [/ASCIIHexDecode /DCTDecode]',
      '$hex>',
    ),
  );
}

/// A CMYK JPEG of 10,000 scans, past the engine's limit.
final Uint8List cmykScanLimitPdf = _cmykScansPage(10000);

/// A CMYK JPEG that stops after its header: an image no decoder reads.
final Uint8List cmykNoScanPdf = _cmykScansPage(0);

/// An Indexed image whose colours would take 1.2 GB, over the engine's limit
/// on a decoded image, in a stream of one byte.
final Uint8List indexedSizeLimitPdf = _imagePage(
  _streamBody(
    '/Type /XObject /Subtype /Image /Width 20000 /Height 20000 '
        '/ColorSpace [/Indexed /DeviceRGB 1 <000000FFFFFF>] '
        '/BitsPerComponent 8 /Filter /ASCIIHexDecode',
    '00>',
  ),
);

/// The same gradient as a JPEG 2000 (JP2) image in the same Separation space.
final Uint8List jpxSeparationImagePdf = _imagePage(
  _streamBody(
    '/Type /XObject /Subtype /Image /Width 32 /Height 32 '
        '/ColorSpace [/Separation /Spot /DeviceGray '
        '<< /FunctionType 2 /Domain [0 1] /C0 [1] /C1 [0] /N 1 >>] '
        '/BitsPerComponent 8 /Filter [/ASCIIHexDecode /JPXDecode]',
    '0000000C6A5020200D0A870A00000014667479706A703220000000006A7032200000002D'
        '6A703268000000166968647200000020000000200001070700000000000F636F6C720100'
        '00000000110000013F6A703263FF4FFF5100290000000000200000002000000000000000'
        '00000000200000002000000000000000000001070101FF52000C00000001000504040001'
        'FF5C00134040484850484850484850484850484850FF6400250001437265617465642062'
        '79204F70656E4A5045472076657273696F6E20322E352E34FF90000A0000000000BE0001'
        'FF93C7D404087BC7DA051F6810043F043FC3EA0487D40900220D01FE3F0B3D8177037FC1'
        'F38883E70F0074602219FF737F92430C037FF1911332AB19C20A35363FC0F90640F90640'
        '0A8036A199E4CA87804250793F033DA6340EE08E4D30ACFDE8DF1F5103F67C5C1607C07C'
        '2C407C2D400AD05FA7C78638DDBB2753356A4DB1BDA2478B4F0E1BFD652CBF9DAC293EF7'
        '9DFDCDA2C8FBB197A0FCD9C7D557033AA977108813246E44398D5EE6115DA6D7A9C2FFD9>',
  ),
);

/// A DeviceRGB image with a colour-key mask (`/Mask [0 0 0 0 0 0]`) — a
/// masking scheme distinct from a soft mask or a stencil, and one the
/// image reducer's design marks unsupported. No local producer writes
/// colour-key masks; only hand-authoring can.
final Uint8List colorKeyMaskPdf = _offsetPdf([
  // 1: catalog
  '<< /Type /Catalog /Pages 2 0 R >>',
  // 2: page tree
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  // 3: page
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /XObject << /Im1 4 0 R >> >> /Contents 5 0 R >>',
  // 4: the image — 32×32 RGB, 8 bpc, ASCIIHex gradient tripled per pixel
  _streamBody(
    '/Type /XObject /Subtype /Image /Width 32 /Height 32 '
    '/ColorSpace /DeviceRGB /BitsPerComponent 8 /Mask [0 0 0 0 0 0] '
    '/Filter /ASCIIHexDecode',
    _grayGradientHex(32, 32, repeat: 3),
  ),
  // 5: page content — placed at 8 pt (288 ppi)
  _streamBody('', 'q 8 0 0 8 50 50 cm /Im1 Do Q\n'),
]);

/// A stencil (`/ImageMask true`) drawn at 8 pt (288 ppi): 16 rows that
/// paint, 16 that do not. Proves the reducer's CCITT rewrite keeps
/// `/ImageMask true` and the mask's shape survives resampling.
final Uint8List stencilImageMaskPdf = _offsetPdf([
  // 1: catalog
  '<< /Type /Catalog /Pages 2 0 R >>',
  // 2: page tree
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  // 3: page
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /XObject << /Im1 4 0 R >> >> /Contents 5 0 R >>',
  // 4: the stencil — 16 rows paint (0), 16 rows do not (1); 4 bytes/row
  _streamBody(
    '/Type /XObject /Subtype /Image /ImageMask true /Width 32 /Height 32 '
        '/BitsPerComponent 1 /Filter /ASCIIHexDecode',
    '${List.filled(16, '00000000').join()}${List.filled(16, 'FFFFFFFF').join()}>',
  ),
  // 5: page content — fill colour blue, stencil placed at 8 pt (288 ppi)
  _streamBody('', '0 0 1 rg q 8 0 0 8 50 50 cm /Im1 Do Q\n'),
]);

/// A 4x4 stencil (`/ImageMask true`, no `/Interpolate`) of a checkerboard
/// above a diagonal edge, drawn [perSample] points a sample on a page that
/// holds only it, so the page's pixels are the image's resampling: smoothed
/// below four pixels a sample, the samples as they are from there.
Uint8List enlargedStencilPdf(int perSample) {
  final page = perSample * 4 + 20;
  return _offsetPdf([
    // 1: catalog
    '<< /Type /Catalog /Pages 2 0 R >>',
    // 2: page tree
    '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
    // 3: page
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 $page $page] /Resources << /XObject << /Im1 4 0 R >> >> /Contents 5 0 R >>',
    // 4: the stencil — rows 1010, 0101, 1100, 1000; sample 0 paints
    _streamBody(
      '/Type /XObject /Subtype /Image /ImageMask true /Width 4 /Height 4 '
          '/BitsPerComponent 1 /Filter /ASCIIHexDecode',
      'A050C080>',
    ),
    // 5: page content — mid gray, the stencil [perSample] points a sample
    _streamBody(
      '',
      '0.5 g q ${perSample * 4} 0 0 ${perSample * 4} 10 10 cm /Im1 Do Q\n',
    ),
  ]);
}

/// A bogus one-byte JBIG2 stream (`/Filter [/ASCIIHexDecode
/// /JBIG2Decode]`) — classification only, this package never decodes
/// JBIG2. No local producer writes JBIG2, and no JBIG2 encoder exists in
/// this toolchain either, so the stub is hand-authored and never meant
/// to decode.
final Uint8List jbig2StubPdf = _offsetPdf([
  // 1: catalog
  '<< /Type /Catalog /Pages 2 0 R >>',
  // 2: page tree
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  // 3: page
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /XObject << /Im1 4 0 R >> >> /Contents 5 0 R >>',
  // 4: the image — 32×32 gray, 1 bpc, a bogus one-byte JBIG2 payload
  _streamBody(
    '/Type /XObject /Subtype /Image /Width 32 /Height 32 '
        '/ColorSpace /DeviceGray /BitsPerComponent 1 '
        '/Filter [/ASCIIHexDecode /JBIG2Decode]',
    '00>',
  ),
  // 5: page content — placed at 8 pt (288 ppi)
  _streamBody('', 'q 8 0 0 8 50 50 cm /Im1 Do Q\n'),
]);

/// A 1-bit DeviceGray image stored RAW (`/Filter /ASCIIHexDecode`, no
/// CCITT) — 16 black rows then 16 white, drawn at 8 pt (288 ppi). No
/// local tool (ImageMagick 7.1.2, Pillow 12.2) writes a non-CCITT 1-bit
/// image into a PDF; only hand-authoring proves the reducer recompresses
/// a lossless 1-bit source to CCITT G4 rather than leaving it alone.
final Uint8List bilevelRawPdf = _offsetPdf([
  // 1: catalog
  '<< /Type /Catalog /Pages 2 0 R >>',
  // 2: page tree
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  // 3: page
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /XObject << /Im1 4 0 R >> >> /Contents 5 0 R >>',
  // 4: the image — 32×32 gray, 1 bpc, ASCIIHex, 16 black rows then 16 white
  _streamBody(
    '/Type /XObject /Subtype /Image /Width 32 /Height 32 '
        '/ColorSpace /DeviceGray /BitsPerComponent 1 /Filter /ASCIIHexDecode',
    '${List.filled(16, '00000000').join()}${List.filled(16, 'FFFFFFFF').join()}>',
  ),
  // 5: page content — placed at 8 pt (288 ppi)
  _streamBody('', 'q 8 0 0 8 50 50 cm /Im1 Do Q\n'),
]);

/// A 16-bit-per-component DeviceGray image stored RAW (`/Filter
/// /ASCIIHexDecode`), drawn at 32 pt (72 ppi). No local tool writes a
/// 16-bit sample into a PDF at all; only hand-authoring proves the
/// reducer collapses 16-bit sources to 8-bit.
final Uint8List gray16RawPdf = _offsetPdf([
  // 1: catalog
  '<< /Type /Catalog /Pages 2 0 R >>',
  // 2: page tree
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  // 3: page
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /XObject << /Im1 4 0 R >> >> /Contents 5 0 R >>',
  // 4: the image — 32×32 gray, 16 bpc, ASCIIHex; low byte fixed 0x80
  _streamBody(
    '/Type /XObject /Subtype /Image /Width 32 /Height 32 '
    '/ColorSpace /DeviceGray /BitsPerComponent 16 /Filter /ASCIIHexDecode',
    _grayGradientHex(32, 32, lowByte: 0x80),
  ),
  // 5: page content — placed at 32 pt (72 ppi)
  _streamBody('', 'q 32 0 0 32 50 50 cm /Im1 Do Q\n'),
]);

/// One page whose `/CropBox` is inset from its `/MediaBox` by a foreign
/// producer — `pageCropBox` must report the CropBox's own rect, never the
/// MediaBox. Crop rect in x/y/width/height: x 72, y 72, w 468, h 648. No
/// generator producer sets `/CropBox` distinct from `/MediaBox`, so only
/// hand-authoring can precondition this.
final Uint8List croppedPagePdf = _offsetPdf([
  // 1: catalog
  '<< /Type /Catalog /Pages 2 0 R >>',
  // 2: page tree
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  // 3: page — MediaBox 612x792, CropBox inset to [72 72 540 720]
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /CropBox [72 72 540 720] /Resources << /Font << /Helv 4 0 R >> >> /Contents 5 0 R >>',
  // 4: Helvetica font
  '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
  // 5: page content — the marker text
  _streamBody('', 'BT /Helv 24 Tf 100 400 Td (CROP) Tj ET\n'),
]);

/// A catalog whose `/OpenAction` runs JavaScript on open — the shape
/// `sanitize` must strip. The page carries its own marker text so the
/// same fixture can prove the page content survives sanitizing while the
/// action does not. No generator producer writes `/OpenAction`, so only
/// hand-authoring can precondition this.
final Uint8List openActionJavaScriptPdf = _offsetPdf([
  // 1: catalog — OpenAction fires a JavaScript alert
  '<< /Type /Catalog /Pages 2 0 R /OpenAction << /S /JavaScript /JS (app.alert\\(1\\)) >> >>',
  // 2: page tree
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  // 3: page
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /Helv 4 0 R >> >> /Contents 5 0 R >>',
  // 4: Helvetica font
  '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
  // 5: page content — the marker text
  _streamBody('', 'BT /Helv 24 Tf 100 400 Td (SANITIZE) Tj ET\n'),
]);

/// An XFA form whose `/AcroForm` has no AcroForm fields at all (`/Fields
/// []`) and carries its whole form in `/XFA 4 0 R` — object 4 is an
/// ASCIIHex-encoded XDP (built by [_asciiHex]) holding one `form1`
/// subform with a text field (`given`) and a checkbox field (`agree`).
/// Read against `vendor/pdf_oxide/src/xfa/parser.rs` and
/// `integration.rs`: `form1` becomes the analyzer's one page because
/// `parse_template` starts a page on the first `<subform>` it sees
/// regardless of name (`current_page.is_none()`), so no extra `pageSet`
/// element is needed. Declared truths from that code path: `hasXfa true`,
/// `fieldCount 2` (`XfaForm.field_count()`), `pageCount 1` (one non-empty
/// page pushed at end of `parse_template`), `fieldTypes ['Checkbox',
/// 'Text']` (`XfaFieldType::from_xfa_name` maps `checkButton` ->
/// `Checkbox` and `textEdit` -> `Text`; `analyze_xfa_document` `{:?}`-
/// formats, sorts and dedups them). No generator producer writes XFA, so
/// only hand-authoring can precondition this.
final Uint8List xfaFormPdf = _offsetPdf([
  // 1: catalog — no AcroForm fields, the whole form lives in the XFA packet
  '<< /Type /Catalog /Pages 2 0 R /AcroForm << /Fields [] /XFA 4 0 R >> >>',
  // 2: page tree
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  // 3: page
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] >>',
  // 4: the XFA packet — ASCIIHex-encoded XDP, one subform, two fields
  _streamBody(
    '/Filter /ASCIIHexDecode',
    _asciiHex(
      '<xdp:xdp xmlns:xdp="http://ns.adobe.com/xdp/">'
      '<template xmlns="http://www.xfa.org/schema/xfa-template/3.3/">'
      '<subform name="form1">'
      '<field name="given"><ui><textEdit/></ui></field>'
      '<field name="agree"><ui><checkButton/></ui></field>'
      '</subform></template></xdp:xdp>',
    ),
  ),
]);

/// One embedded file (`notes.txt`) reachable only through the document's
/// `/Names /EmbeddedFiles` tree — the shape an attachments-listing read
/// must walk, not a page annotation. The file spec (obj 5) carries `/F`,
/// `/UF` and `/Desc`; the embedded stream (obj 6) is unfiltered so its
/// declared `/Params /Size 11` is also its real byte count. No generator
/// producer embeds a file this way, so only hand-authoring can
/// precondition this.
final Uint8List attachmentPdf = _offsetPdf([
  // 1: catalog — embedded-files name tree pointing at the filespec (obj 5)
  '<< /Type /Catalog /Pages 2 0 R /Names << /EmbeddedFiles << /Names [(notes.txt) 5 0 R] >> >> >>',
  // 2: page tree
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  // 3: page
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R >>',
  // 4: blank page content stream
  _streamBody('', 'q Q\n'),
  // 5: file spec — /F, /UF, /Desc, /EF pointing at the embedded stream (obj 6)
  '<< /Type /Filespec /F (notes.txt) /UF (notes.txt) /Desc (Meeting notes) /EF << /F 6 0 R >> >>',
  // 6: the embedded file — unfiltered; /Params /Size matches the 11 real bytes
  _streamBody(
    '/Type /EmbeddedFile /Subtype /text#2Fplain /Params << /Size 11 >>',
    'hello notes',
  ),
]);

/// A single text field, near the top of the page, whose `/AP` is an
/// empty placeholder (`/Tx BMC EMC`) — the state a form writer leaves when it
/// sets `/NeedAppearances` instead of drawing the value. Used to prove the
/// *renderer* (not just the flattener) regenerates the value from `/V`.
final Uint8List emptyApTextForm = _offsetPdf([
  // 1: catalog with an inline AcroForm
  '<< /Type /Catalog /Pages 2 0 R /AcroForm << /Fields [4 0 R] /DA (/Helv 0 Tf 0 g) /DR << /Font << /Helv 5 0 R >> >> >> >>',
  // 2: page tree
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  // 3: page with a real /Contents and the widget in /Annots
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /Helv 5 0 R >> >> /Contents 7 0 R /Annots [4 0 R] >>',
  // 4: text field + widget near the top of the page, empty /AP -> obj 6
  '<< /FT /Tx /T (field) /Type /Annot /Subtype /Widget /Rect [72 700 520 740] /DA (/Helv 24 Tf 0 g) /AP << /N 6 0 R >> >>',
  // 5: Helvetica font
  '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
  // 6: empty appearance stream (the blank the writer left behind)
  _streamBody(
    '/Type /XObject /Subtype /Form /BBox [0 0 448 40]',
    '/Tx BMC\nEMC\n',
  ),
  // 7: page content stream (blank white page)
  _streamBody('', 'q Q\n'),
]);

/// Three button widgets, every one starting **off**, each carrying a real
/// two-state `/AP /N` dictionary so the correct output is provable from the
/// document alone: the on state fills its 60x60 box solid black, the off state
/// leaves it white with a hairline border.
///
/// Hand-authored because the preconditions cannot be produced by any foreign
/// writer we test against: dart-pdf always names a checkbox's on state `/Yes`,
/// and emits no radio group at all. `optin` deliberately names its on state
/// `/On`, so a `/V` hardcoded to `/Yes` matches no appearance state.
///
/// | Field | Kind | On-state name | Widget rect (PDF y) |
/// |---|---|---|---|
/// | `agree` | checkbox | `/Yes` | 700..760 |
/// | `optin` | checkbox | `/On` | 600..660 |
/// | `color` | radio, 2 kids | `/Red`, `/Blue` | 500..560 |
final Uint8List uncheckedButtonForm = _offsetPdf([
  // 1: catalog — inline AcroForm listing the three top-level fields
  '<< /Type /Catalog /Pages 2 0 R /AcroForm << /Fields [4 0 R 8 0 R 11 0 R] /DA (/Helv 0 Tf 0 g) /DR << /Font << /Helv 5 0 R >> >> >> >>',
  // 2: page tree
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  // 3: page — every widget in /Annots, blank white content
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /Helv 5 0 R >> >> /Contents 17 0 R /Annots [4 0 R 8 0 R 12 0 R 13 0 R] >>',
  // 4: `agree` — merged checkbox field + widget, off, on-state /Yes
  '<< /FT /Btn /T (agree) /V /Off /Type /Annot /Subtype /Widget /Rect [72 700 132 760] /AS /Off /AP << /N << /Yes 6 0 R /Off 7 0 R >> >> >>',
  // 5: Helvetica font
  '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
  // 6: agree ON appearance — solid black
  _streamBody(
    '/Type /XObject /Subtype /Form /BBox [0 0 60 60]',
    'q 0 g 0 0 60 60 re f Q\n',
  ),
  // 7: agree OFF appearance — white box, hairline border
  _streamBody(
    '/Type /XObject /Subtype /Form /BBox [0 0 60 60]',
    'q 1 g 0 0 60 60 re f 0 G 1 w 0.5 0.5 59 59 re S Q\n',
  ),
  // 8: `optin` — checkbox whose on state is /On, NOT /Yes
  '<< /FT /Btn /T (optin) /V /Off /Type /Annot /Subtype /Widget /Rect [72 600 132 660] /AS /Off /AP << /N << /On 9 0 R /Off 10 0 R >> >> >>',
  // 9: optin ON appearance — solid black
  _streamBody(
    '/Type /XObject /Subtype /Form /BBox [0 0 60 60]',
    'q 0 g 0 0 60 60 re f Q\n',
  ),
  // 10: optin OFF appearance
  _streamBody(
    '/Type /XObject /Subtype /Form /BBox [0 0 60 60]',
    'q 1 g 0 0 60 60 re f 0 G 1 w 0.5 0.5 59 59 re S Q\n',
  ),
  // 11: `color` — radio parent (/Ff bit 16 = Radio), two kid widgets
  '<< /FT /Btn /Ff 32768 /T (color) /V /Off /Kids [12 0 R 13 0 R] >>',
  // 12: color kid — on-state /Red
  '<< /Parent 11 0 R /Type /Annot /Subtype /Widget /Rect [72 500 132 560] /AS /Off /AP << /N << /Red 14 0 R /Off 16 0 R >> >> >>',
  // 13: color kid — on-state /Blue
  '<< /Parent 11 0 R /Type /Annot /Subtype /Widget /Rect [200 500 260 560] /AS /Off /AP << /N << /Blue 15 0 R /Off 16 0 R >> >> >>',
  // 14: Red ON appearance — solid black
  _streamBody(
    '/Type /XObject /Subtype /Form /BBox [0 0 60 60]',
    'q 0 g 0 0 60 60 re f Q\n',
  ),
  // 15: Blue ON appearance — solid black
  _streamBody(
    '/Type /XObject /Subtype /Form /BBox [0 0 60 60]',
    'q 0 g 0 0 60 60 re f Q\n',
  ),
  // 16: shared radio OFF appearance
  _streamBody(
    '/Type /XObject /Subtype /Form /BBox [0 0 60 60]',
    'q 1 g 0 0 60 60 re f 0 G 1 w 0.5 0.5 59 59 re S Q\n',
  ),
  // 17: page content stream — blank white page
  _streamBody('', 'q Q\n'),
]);

/// A radio group whose two on-states are named `/Yes` and `/No` — the shape
/// that makes "No" a state name rather than a way of saying "off". Both kids
/// start off; the on state fills its 60x60 box solid black.
///
/// | Kid | On-state | Widget rect (PDF y) | x |
/// |---|---|---|---|
/// | first | `/Yes` | 700..760 | 72..132 |
/// | second | `/No` | 700..760 | 200..260 |
final Uint8List yesNoRadioForm = _offsetPdf([
  // 1: catalog with an inline AcroForm
  '<< /Type /Catalog /Pages 2 0 R /AcroForm << /Fields [4 0 R] >> >>',
  // 2: page tree
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  // 3: page — both kid widgets in /Annots, blank white content
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 9 0 R /Annots [5 0 R 6 0 R] >>',
  // 4: radio parent — /Ff bit position 16 (0x8000) is Radio, ISO 32000-1 Table 227
  '<< /FT /Btn /Ff 32768 /T (answer) /V /Off /Kids [5 0 R 6 0 R] >>',
  // 5: kid whose on-state is /Yes
  '<< /Parent 4 0 R /Type /Annot /Subtype /Widget /Rect [72 700 132 760] /AS /Off /AP << /N << /Yes 7 0 R /Off 8 0 R >> >> >>',
  // 6: kid whose on-state is /No
  '<< /Parent 4 0 R /Type /Annot /Subtype /Widget /Rect [200 700 260 760] /AS /Off /AP << /N << /No 7 0 R /Off 8 0 R >> >> >>',
  // 7: shared ON appearance — solid black
  _streamBody(
    '/Type /XObject /Subtype /Form /BBox [0 0 60 60]',
    'q 0 g 0 0 60 60 re f Q\n',
  ),
  // 8: shared OFF appearance — white box, hairline border
  _streamBody(
    '/Type /XObject /Subtype /Form /BBox [0 0 60 60]',
    'q 1 g 0 0 60 60 re f 0 G 1 w 0.5 0.5 59 59 re S Q\n',
  ),
  // 9: page content stream — blank white page
  _streamBody('', 'q Q\n'),
]);

/// A radio group whose `/FT /Btn` and radio `/Ff` sit on the grandparent
/// only; the parent carries `/T (choice)` and the selected `/V /B`; the two
/// widgets (`/AS /A` and `/AS /B`) carry no `/T`. Also holds a text-field
/// group (`/FT /Tx` and `/V (shared)` on the parent) whose kid `/T (kid)`
/// inherits both.
final Uint8List inheritedFieldAttrsForm = _offsetPdf([
  // 1: catalog with an inline AcroForm
  '<< /Type /Catalog /Pages 2 0 R /AcroForm << /Fields [4 0 R 8 0 R] >> >>',
  // 2: page tree
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  // 3: page
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Annots [6 0 R 7 0 R] >>',
  // 4: grandparent — /FT and /Ff (radio, 0x8000) live only here
  '<< /FT /Btn /Ff 32768 /Kids [5 0 R] >>',
  // 5: parent — the field name and the selected option
  '<< /Parent 4 0 R /T (choice) /V /B /Kids [6 0 R 7 0 R] >>',
  // 6: widget for /A, no /T
  '<< /Parent 5 0 R /Type /Annot /Subtype /Widget /Rect [72 700 132 760] /AS /Off >>',
  // 7: widget for /B, no /T
  '<< /Parent 5 0 R /Type /Annot /Subtype /Widget /Rect [200 700 260 760] /AS /B >>',
  // 8: text group — /FT and /V live on the parent
  '<< /T (group) /FT /Tx /V (shared) /Kids [9 0 R] >>',
  // 9: kid with its own /T and nothing else
  '<< /Parent 8 0 R /T (kid) >>',
]);

/// A two-page document with a two-item outline tree (Chapter 1, Chapter 2)
/// whose destinations point at the /Fit view of their pages — the shape
/// the bookmark reader walks. dart-pdf emits no /Outlines, so only
/// hand-authoring can precondition this.
final Uint8List bookmarkedPdf = _offsetPdf([
  // 1: catalog
  '<< /Type /Catalog /Pages 2 0 R /Outlines 8 0 R >>',
  // 2: page tree
  '<< /Type /Pages /Kids [4 0 R 6 0 R] /Count 2 >>',
  // 3: Helvetica font
  '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
  // 4: page 1
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 5 0 R /Resources << /Font << /F1 3 0 R >> >> >>',
  // 5: page-1 content stream
  _streamBody('', 'BT /F1 12 Tf 100 700 Td (Chapter 1) Tj ET'),
  // 6: page 2
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 7 0 R /Resources << /Font << /F1 3 0 R >> >> >>',
  // 7: page-2 content stream
  _streamBody('', 'BT /F1 12 Tf 100 700 Td (Chapter 2) Tj ET'),
  // 8: outline tree
  '<< /Type /Outlines /First 9 0 R /Last 10 0 R /Count 2 >>',
  // 9: outline item 1
  '<< /Title (Chapter 1) /Parent 8 0 R /Next 10 0 R /Dest [4 0 R /Fit] >>',
  // 10: outline item 2
  '<< /Title (Chapter 2) /Parent 8 0 R /Prev 9 0 R /Dest [6 0 R /Fit] >>',
]);

/// A 16x8 JPEG, red left of blue, whose EXIF orientation is 6: every viewer
/// shows it 8x16 with red on top. cjpeg with an APP1 segment.
final Uint8List sidewaysRedBlueJpeg = Uint8List.fromList([
  0xFF,
  0xD8,
  0xFF,
  0xE1,
  0x00,
  0x22,
  0x45,
  0x78,
  0x69,
  0x66,
  0x00,
  0x00,
  0x49,
  0x49,
  0x2A,
  0x00,
  0x08,
  0x00,
  0x00,
  0x00,
  0x01,
  0x00,
  0x12,
  0x01,
  0x03,
  0x00,
  0x01,
  0x00,
  0x00,
  0x00,
  0x06,
  0x00,
  0x00,
  0x00,
  0x00,
  0x00,
  0x00,
  0x00,
  0xFF,
  0xE0,
  0x00,
  0x10,
  0x4A,
  0x46,
  0x49,
  0x46,
  0x00,
  0x01,
  0x01,
  0x00,
  0x00,
  0x01,
  0x00,
  0x01,
  0x00,
  0x00,
  0xFF,
  0xDB,
  0x00,
  0x43,
  0x00,
  0x02,
  0x01,
  0x01,
  0x01,
  0x01,
  0x01,
  0x02,
  0x01,
  0x01,
  0x01,
  0x02,
  0x02,
  0x02,
  0x02,
  0x02,
  0x04,
  0x03,
  0x02,
  0x02,
  0x02,
  0x02,
  0x05,
  0x04,
  0x04,
  0x03,
  0x04,
  0x06,
  0x05,
  0x06,
  0x06,
  0x06,
  0x05,
  0x06,
  0x06,
  0x06,
  0x07,
  0x09,
  0x08,
  0x06,
  0x07,
  0x09,
  0x07,
  0x06,
  0x06,
  0x08,
  0x0B,
  0x08,
  0x09,
  0x0A,
  0x0A,
  0x0A,
  0x0A,
  0x0A,
  0x06,
  0x08,
  0x0B,
  0x0C,
  0x0B,
  0x0A,
  0x0C,
  0x09,
  0x0A,
  0x0A,
  0x0A,
  0xFF,
  0xDB,
  0x00,
  0x43,
  0x01,
  0x02,
  0x02,
  0x02,
  0x02,
  0x02,
  0x02,
  0x05,
  0x03,
  0x03,
  0x05,
  0x0A,
  0x07,
  0x06,
  0x07,
  0x0A,
  0x0A,
  0x0A,
  0x0A,
  0x0A,
  0x0A,
  0x0A,
  0x0A,
  0x0A,
  0x0A,
  0x0A,
  0x0A,
  0x0A,
  0x0A,
  0x0A,
  0x0A,
  0x0A,
  0x0A,
  0x0A,
  0x0A,
  0x0A,
  0x0A,
  0x0A,
  0x0A,
  0x0A,
  0x0A,
  0x0A,
  0x0A,
  0x0A,
  0x0A,
  0x0A,
  0x0A,
  0x0A,
  0x0A,
  0x0A,
  0x0A,
  0x0A,
  0x0A,
  0x0A,
  0x0A,
  0x0A,
  0x0A,
  0x0A,
  0x0A,
  0x0A,
  0x0A,
  0x0A,
  0x0A,
  0x0A,
  0x0A,
  0xFF,
  0xC0,
  0x00,
  0x11,
  0x08,
  0x00,
  0x08,
  0x00,
  0x10,
  0x03,
  0x01,
  0x11,
  0x00,
  0x02,
  0x11,
  0x01,
  0x03,
  0x11,
  0x01,
  0xFF,
  0xC4,
  0x00,
  0x14,
  0x00,
  0x01,
  0x00,
  0x00,
  0x00,
  0x00,
  0x00,
  0x00,
  0x00,
  0x00,
  0x00,
  0x00,
  0x00,
  0x00,
  0x00,
  0x00,
  0x00,
  0x08,
  0xFF,
  0xC4,
  0x00,
  0x14,
  0x10,
  0x01,
  0x00,
  0x00,
  0x00,
  0x00,
  0x00,
  0x00,
  0x00,
  0x00,
  0x00,
  0x00,
  0x00,
  0x00,
  0x00,
  0x00,
  0x00,
  0x00,
  0xFF,
  0xC4,
  0x00,
  0x16,
  0x01,
  0x01,
  0x01,
  0x01,
  0x00,
  0x00,
  0x00,
  0x00,
  0x00,
  0x00,
  0x00,
  0x00,
  0x00,
  0x00,
  0x00,
  0x00,
  0x00,
  0x0A,
  0x08,
  0x09,
  0xFF,
  0xC4,
  0x00,
  0x14,
  0x11,
  0x01,
  0x00,
  0x00,
  0x00,
  0x00,
  0x00,
  0x00,
  0x00,
  0x00,
  0x00,
  0x00,
  0x00,
  0x00,
  0x00,
  0x00,
  0x00,
  0x00,
  0xFF,
  0xDA,
  0x00,
  0x0C,
  0x03,
  0x01,
  0x00,
  0x02,
  0x11,
  0x03,
  0x11,
  0x00,
  0x3F,
  0x00,
  0x17,
  0xA5,
  0x36,
  0xFE,
  0x08,
  0x65,
  0x50,
  0x35,
  0xEF,
  0xFF,
  0xD9,
]);

/// Valid 2x2 red PNG (73 bytes). Generated with Python zlib.
final Uint8List minimalPng = Uint8List.fromList([
  0x89,
  0x50,
  0x4E,
  0x47,
  0x0D,
  0x0A,
  0x1A,
  0x0A,
  0x00,
  0x00,
  0x00,
  0x0D,
  0x49,
  0x48,
  0x44,
  0x52,
  0x00,
  0x00,
  0x00,
  0x02,
  0x00,
  0x00,
  0x00,
  0x02,
  0x08,
  0x02,
  0x00,
  0x00,
  0x00,
  0xFD,
  0xD4,
  0x9A,
  0x73,
  0x00,
  0x00,
  0x00,
  0x10,
  0x49,
  0x44,
  0x41,
  0x54,
  0x78,
  0x9C,
  0x63,
  0xF8,
  0xCF,
  0xC0,
  0x00,
  0x44,
  0x0C,
  0x10,
  0x0A,
  0x00,
  0x1F,
  0xEE,
  0x03,
  0xFD,
  0x8B,
  0x5F,
  0x14,
  0xD4,
  0x00,
  0x00,
  0x00,
  0x00,
  0x49,
  0x45,
  0x4E,
  0x44,
  0xAE,
  0x42,
  0x60,
  0x82,
]);

final Uint8List testPkcs12 = Uint8List.fromList([
  0x30,
  0x82,
  0x1f,
  0x73,
  0x02,
  0x01,
  0x03,
  0x30,
  0x82,
  0x1f,
  0x1d,
  0x06,
  0x09,
  0x2a,
  0x86,
  0x48,
  0x86,
  0xf7,
  0x0d,
  0x01,
  0x07,
  0x01,
  0xa0,
  0x82,
  0x1f,
  0x0e,
  0x04,
  0x82,
  0x1f,
  0x0a,
  0x30,
  0x82,
  0x1f,
  0x06,
  0x30,
  0x82,
  0x0b,
  0xbd,
  0x06,
  0x09,
  0x2a,
  0x86,
  0x48,
  0x86,
  0xf7,
  0x0d,
  0x01,
  0x07,
  0x01,
  0xa0,
  0x82,
  0x0b,
  0xae,
  0x04,
  0x82,
  0x0b,
  0xaa,
  0x30,
  0x82,
  0x0b,
  0xa6,
  0x30,
  0x82,
  0x05,
  0xcf,
  0x06,
  0x0b,
  0x2a,
  0x86,
  0x48,
  0x86,
  0xf7,
  0x0d,
  0x01,
  0x0c,
  0x0a,
  0x01,
  0x02,
  0xa0,
  0x82,
  0x05,
  0x40,
  0x30,
  0x82,
  0x05,
  0x3c,
  0x30,
  0x66,
  0x06,
  0x09,
  0x2a,
  0x86,
  0x48,
  0x86,
  0xf7,
  0x0d,
  0x01,
  0x05,
  0x0d,
  0x30,
  0x59,
  0x30,
  0x38,
  0x06,
  0x09,
  0x2a,
  0x86,
  0x48,
  0x86,
  0xf7,
  0x0d,
  0x01,
  0x05,
  0x0c,
  0x30,
  0x2b,
  0x04,
  0x14,
  0xbc,
  0xc1,
  0xd0,
  0xc1,
  0x9e,
  0x39,
  0xf5,
  0xfb,
  0x28,
  0x1f,
  0xf1,
  0x97,
  0x0a,
  0xe0,
  0x12,
  0x02,
  0x10,
  0xd0,
  0x27,
  0xc6,
  0x02,
  0x02,
  0x27,
  0x10,
  0x02,
  0x01,
  0x20,
  0x30,
  0x0c,
  0x06,
  0x08,
  0x2a,
  0x86,
  0x48,
  0x86,
  0xf7,
  0x0d,
  0x02,
  0x09,
  0x05,
  0x00,
  0x30,
  0x1d,
  0x06,
  0x09,
  0x60,
  0x86,
  0x48,
  0x01,
  0x65,
  0x03,
  0x04,
  0x01,
  0x2a,
  0x04,
  0x10,
  0xe6,
  0x56,
  0x12,
  0x29,
  0xd9,
  0x54,
  0x5b,
  0x6a,
  0x76,
  0x9c,
  0x33,
  0x84,
  0xd5,
  0xf5,
  0xd2,
  0xd6,
  0x04,
  0x82,
  0x04,
  0xd0,
  0xf9,
  0x3d,
  0x5e,
  0x49,
  0x3d,
  0xc0,
  0x29,
  0x59,
  0x8b,
  0x32,
  0x57,
  0xfd,
  0xbf,
  0xad,
  0x72,
  0xcc,
  0x0b,
  0x8b,
  0x33,
  0x95,
  0x1d,
  0x9a,
  0xd9,
  0xfd,
  0xb7,
  0x34,
  0xe3,
  0xf0,
  0x5f,
  0x30,
  0x52,
  0x19,
  0x9e,
  0x4f,
  0xa8,
  0xaa,
  0x67,
  0x35,
  0x35,
  0xe8,
  0x80,
  0x63,
  0x30,
  0xfd,
  0x5c,
  0x7c,
  0x37,
  0x3c,
  0x42,
  0x0e,
  0x80,
  0x27,
  0x6c,
  0x3c,
  0x09,
  0x20,
  0x9c,
  0x2c,
  0x04,
  0x0f,
  0xaf,
  0xa3,
  0x61,
  0xda,
  0x5e,
  0xca,
  0xb4,
  0xed,
  0x5f,
  0x3b,
  0x64,
  0x62,
  0xfe,
  0xd2,
  0x88,
  0x80,
  0x72,
  0xfd,
  0x83,
  0x15,
  0x3b,
  0xa1,
  0x38,
  0x49,
  0x79,
  0xd8,
  0x6b,
  0xed,
  0xa6,
  0xc2,
  0xd2,
  0x72,
  0x6e,
  0xf5,
  0x8d,
  0xdf,
  0x15,
  0x95,
  0x1f,
  0x41,
  0xa7,
  0x63,
  0x52,
  0xfd,
  0x01,
  0x80,
  0x15,
  0x82,
  0x08,
  0xa5,
  0x56,
  0xce,
  0xde,
  0xb2,
  0x9e,
  0x5b,
  0x97,
  0x81,
  0xbb,
  0xd6,
  0xd8,
  0x4a,
  0x8d,
  0x91,
  0x90,
  0xfb,
  0x1a,
  0xa2,
  0x02,
  0xd3,
  0xf9,
  0xd2,
  0x5a,
  0x14,
  0xe3,
  0xa5,
  0xaf,
  0x99,
  0x4d,
  0x7b,
  0xaa,
  0xef,
  0x9a,
  0x04,
  0xd0,
  0xce,
  0xb3,
  0xaa,
  0x8a,
  0x2b,
  0x9d,
  0x48,
  0x43,
  0x94,
  0xbb,
  0xe2,
  0xbb,
  0x55,
  0xab,
  0xd5,
  0xe9,
  0x66,
  0x20,
  0x01,
  0x3c,
  0x13,
  0xb2,
  0xbd,
  0xd6,
  0xfe,
  0x4b,
  0xb4,
  0x21,
  0x1e,
  0x2c,
  0x78,
  0x11,
  0x7f,
  0x6c,
  0xe7,
  0xa9,
  0x21,
  0x2f,
  0x26,
  0xee,
  0xb1,
  0x86,
  0xb4,
  0xdf,
  0xb4,
  0xe5,
  0x35,
  0x99,
  0xb1,
  0xd2,
  0xdd,
  0x21,
  0xe9,
  0xa9,
  0xe5,
  0x51,
  0x5f,
  0x47,
  0x2c,
  0x50,
  0xf6,
  0xb3,
  0x73,
  0xd8,
  0xc4,
  0x62,
  0x77,
  0xbf,
  0xae,
  0x16,
  0xcb,
  0xcd,
  0x07,
  0x2d,
  0x60,
  0x89,
  0xae,
  0x06,
  0xf3,
  0xf5,
  0xa6,
  0xee,
  0x47,
  0xab,
  0x57,
  0x14,
  0x3e,
  0x70,
  0xdc,
  0x0f,
  0xae,
  0x8c,
  0x7a,
  0x26,
  0x55,
  0x2c,
  0x5f,
  0x05,
  0x41,
  0xc6,
  0xdc,
  0xf2,
  0x36,
  0x49,
  0x75,
  0xed,
  0xc8,
  0xaf,
  0xc8,
  0x72,
  0xf4,
  0x59,
  0x5b,
  0xbd,
  0x41,
  0x0d,
  0x86,
  0x7b,
  0x74,
  0x6f,
  0xe8,
  0x32,
  0x07,
  0xe9,
  0x0f,
  0x89,
  0x2a,
  0x7f,
  0x4a,
  0xd4,
  0x25,
  0xd3,
  0x26,
  0xa8,
  0xf3,
  0x3b,
  0xfc,
  0x44,
  0x60,
  0x7f,
  0x84,
  0x67,
  0xe2,
  0x87,
  0x39,
  0x8f,
  0x9f,
  0x07,
  0xdc,
  0xd7,
  0xa3,
  0x5c,
  0x29,
  0x1b,
  0x3f,
  0x57,
  0x7c,
  0x54,
  0xee,
  0xa5,
  0x05,
  0x6b,
  0x09,
  0xed,
  0x40,
  0x88,
  0x14,
  0x38,
  0x9a,
  0xd7,
  0x01,
  0xbe,
  0xa9,
  0x18,
  0xd4,
  0x39,
  0x5d,
  0xe8,
  0x38,
  0x8c,
  0x62,
  0x74,
  0x93,
  0x78,
  0xce,
  0xf9,
  0x9f,
  0xf2,
  0xf4,
  0x66,
  0xcc,
  0xe9,
  0x6a,
  0xd5,
  0xc5,
  0xa6,
  0xf6,
  0x42,
  0x66,
  0xf6,
  0x96,
  0xad,
  0x14,
  0xd1,
  0x20,
  0xfc,
  0x7b,
  0x2a,
  0x1b,
  0xb7,
  0x5d,
  0x33,
  0x92,
  0x21,
  0x91,
  0x29,
  0xea,
  0xff,
  0x18,
  0xac,
  0xa1,
  0x6d,
  0xf8,
  0xc0,
  0x03,
  0x38,
  0x6e,
  0x2e,
  0x2d,
  0x90,
  0x9d,
  0xc8,
  0x36,
  0x78,
  0x0d,
  0xa4,
  0x9b,
  0xc3,
  0xa2,
  0xe7,
  0xaa,
  0x0a,
  0xe2,
  0xdb,
  0xeb,
  0x0f,
  0x7e,
  0x11,
  0x42,
  0xcf,
  0x7b,
  0xd0,
  0xae,
  0x1c,
  0xaa,
  0x59,
  0xad,
  0x84,
  0x6e,
  0xb4,
  0xd6,
  0x8c,
  0x7f,
  0xb1,
  0x67,
  0x43,
  0xdd,
  0x45,
  0x4d,
  0xe0,
  0xe5,
  0x81,
  0x69,
  0x33,
  0xe2,
  0xbc,
  0x46,
  0xe9,
  0x23,
  0x04,
  0x27,
  0x7a,
  0x7a,
  0x5e,
  0x7a,
  0x3d,
  0x3a,
  0xea,
  0x29,
  0x59,
  0x8c,
  0x9e,
  0x77,
  0x03,
  0xe0,
  0x1c,
  0xec,
  0xc4,
  0xb5,
  0x67,
  0xf9,
  0xe4,
  0x4a,
  0x74,
  0x0e,
  0x6f,
  0x93,
  0xf3,
  0xd0,
  0x1b,
  0xd0,
  0x10,
  0x12,
  0xfc,
  0xdc,
  0xc8,
  0xca,
  0x5a,
  0x2e,
  0x1d,
  0x93,
  0xef,
  0xb0,
  0xb4,
  0x59,
  0x52,
  0xcd,
  0x79,
  0x68,
  0xfa,
  0x27,
  0x68,
  0xa2,
  0x71,
  0x9b,
  0xe8,
  0x11,
  0x96,
  0x8d,
  0x5b,
  0x50,
  0xa6,
  0xc5,
  0x11,
  0x48,
  0x6e,
  0xe0,
  0x1b,
  0xf4,
  0xb6,
  0x0d,
  0x5e,
  0xef,
  0x18,
  0x17,
  0xbe,
  0x9b,
  0x70,
  0xd8,
  0x9e,
  0x95,
  0xd7,
  0xca,
  0x96,
  0xb2,
  0x37,
  0x18,
  0xe1,
  0xba,
  0xad,
  0x8f,
  0x7e,
  0xc8,
  0x1d,
  0x26,
  0x21,
  0xdf,
  0xef,
  0x04,
  0x0b,
  0x5d,
  0xe1,
  0x5b,
  0x4a,
  0x49,
  0x81,
  0xc0,
  0x60,
  0xcf,
  0x6b,
  0x86,
  0xaf,
  0x48,
  0xca,
  0x4d,
  0xde,
  0x32,
  0x63,
  0x13,
  0xa2,
  0x90,
  0xf4,
  0x0a,
  0x07,
  0x99,
  0xc6,
  0x03,
  0x24,
  0xe1,
  0xdf,
  0x49,
  0x83,
  0x46,
  0x15,
  0xe4,
  0x5c,
  0x6b,
  0x26,
  0xb0,
  0x80,
  0xf2,
  0xac,
  0x19,
  0xe8,
  0x86,
  0xce,
  0x1c,
  0x28,
  0xe0,
  0x5c,
  0x7a,
  0x58,
  0xbe,
  0x97,
  0x01,
  0x0e,
  0x29,
  0x8a,
  0xeb,
  0x92,
  0xe1,
  0x61,
  0x8c,
  0x8a,
  0x3e,
  0x48,
  0x59,
  0x98,
  0x9e,
  0x7c,
  0x51,
  0xf1,
  0xfc,
  0xda,
  0x2b,
  0xfc,
  0x18,
  0xb0,
  0x98,
  0xf5,
  0x55,
  0xab,
  0x8e,
  0x20,
  0xe6,
  0x2b,
  0x67,
  0x37,
  0xb8,
  0xf7,
  0x9b,
  0x0e,
  0x49,
  0xfb,
  0xae,
  0x30,
  0x4a,
  0xcf,
  0x89,
  0xaa,
  0xb6,
  0x0c,
  0x3e,
  0x6a,
  0xd3,
  0x79,
  0xfa,
  0x41,
  0x7b,
  0x4f,
  0xca,
  0xd6,
  0x33,
  0x53,
  0xab,
  0x08,
  0x55,
  0xdf,
  0x97,
  0x8f,
  0xe7,
  0xcd,
  0xfe,
  0x25,
  0xa0,
  0x7a,
  0xee,
  0xfb,
  0xf6,
  0x86,
  0x11,
  0x96,
  0x59,
  0xe9,
  0xe7,
  0xf8,
  0xeb,
  0xe4,
  0xe3,
  0xcd,
  0x8d,
  0x9d,
  0xbf,
  0xef,
  0xcc,
  0x27,
  0xa5,
  0xa1,
  0xf4,
  0x2f,
  0xb4,
  0x3f,
  0x79,
  0x03,
  0x79,
  0x0d,
  0x74,
  0x2e,
  0xda,
  0xe0,
  0xc5,
  0x81,
  0x28,
  0x6e,
  0x9d,
  0x11,
  0x68,
  0x8e,
  0x15,
  0x09,
  0x98,
  0xda,
  0x11,
  0x69,
  0x55,
  0x3f,
  0x4b,
  0xaa,
  0xd3,
  0xa2,
  0x8c,
  0x7a,
  0x5e,
  0x43,
  0xc9,
  0x9c,
  0x6d,
  0xec,
  0xe3,
  0x12,
  0xb3,
  0xcf,
  0x02,
  0x21,
  0xf1,
  0x14,
  0x19,
  0xfe,
  0x94,
  0xc1,
  0x33,
  0x78,
  0xe1,
  0x9a,
  0xb2,
  0xc5,
  0xed,
  0xc3,
  0xe9,
  0x3d,
  0x6b,
  0x9c,
  0x9c,
  0xba,
  0x5c,
  0xbe,
  0xd7,
  0x2c,
  0x76,
  0xe5,
  0xf7,
  0xbb,
  0x6d,
  0xd1,
  0x22,
  0x08,
  0xc7,
  0xd8,
  0xda,
  0x9f,
  0x7f,
  0x70,
  0x01,
  0x0e,
  0xff,
  0xc8,
  0x0d,
  0xde,
  0x1b,
  0xd5,
  0x38,
  0x73,
  0x70,
  0x0d,
  0x00,
  0xa6,
  0x2d,
  0x05,
  0xae,
  0x91,
  0x93,
  0xc5,
  0xb4,
  0xb1,
  0x32,
  0x67,
  0xeb,
  0x1a,
  0x60,
  0xb5,
  0xa4,
  0x94,
  0x72,
  0xdd,
  0x81,
  0x15,
  0x3d,
  0x6d,
  0xf2,
  0xcb,
  0x2c,
  0x29,
  0x53,
  0x6c,
  0x07,
  0x4e,
  0x10,
  0x77,
  0xef,
  0x7c,
  0x4e,
  0x6b,
  0x8f,
  0x61,
  0x3c,
  0x95,
  0x6c,
  0x67,
  0xb6,
  0x63,
  0x4a,
  0x09,
  0x2e,
  0x5f,
  0x10,
  0xea,
  0x01,
  0xe2,
  0x63,
  0xfb,
  0x28,
  0x3f,
  0x33,
  0x0d,
  0x28,
  0xbc,
  0x97,
  0xeb,
  0xdb,
  0x1f,
  0x59,
  0xeb,
  0x42,
  0xd8,
  0x5b,
  0xdb,
  0x52,
  0xe7,
  0x61,
  0xa6,
  0x9a,
  0xf2,
  0x04,
  0xf7,
  0xc1,
  0xfc,
  0x7e,
  0x2d,
  0x41,
  0x11,
  0xf7,
  0x63,
  0xf9,
  0x77,
  0x61,
  0x2a,
  0xdf,
  0x7b,
  0xdf,
  0xb0,
  0x25,
  0x6d,
  0xd6,
  0xe8,
  0x4b,
  0x8a,
  0x6b,
  0xe7,
  0x94,
  0x7c,
  0x9e,
  0xcf,
  0x63,
  0x9c,
  0xee,
  0x38,
  0xa1,
  0xbe,
  0x2c,
  0xcb,
  0x54,
  0x56,
  0x18,
  0xd8,
  0x0e,
  0x5b,
  0xdf,
  0x3d,
  0x01,
  0xae,
  0x86,
  0x1e,
  0xe9,
  0xc8,
  0xbe,
  0xea,
  0x75,
  0xd1,
  0x2c,
  0xa9,
  0x75,
  0x58,
  0x89,
  0xe7,
  0x2d,
  0x1f,
  0x0e,
  0x93,
  0xcd,
  0x7a,
  0xaa,
  0x91,
  0x7a,
  0x04,
  0x9e,
  0xf1,
  0xca,
  0x93,
  0xef,
  0x8a,
  0x5a,
  0xaf,
  0x5f,
  0xf5,
  0x18,
  0xf4,
  0xb9,
  0x11,
  0x2e,
  0x09,
  0xc1,
  0xa7,
  0xc9,
  0x8c,
  0x63,
  0x46,
  0xbc,
  0x29,
  0xb8,
  0x24,
  0xaf,
  0xef,
  0xa0,
  0x3f,
  0x5e,
  0x8a,
  0x99,
  0xde,
  0x3e,
  0x8f,
  0x1a,
  0x45,
  0x68,
  0xb1,
  0xb6,
  0xc1,
  0xbe,
  0xf3,
  0x60,
  0x1a,
  0xd4,
  0x53,
  0xbb,
  0x8e,
  0x61,
  0x43,
  0x57,
  0x6b,
  0x42,
  0x32,
  0x85,
  0xcd,
  0xb8,
  0x76,
  0xde,
  0xc1,
  0x34,
  0x1b,
  0x7c,
  0xf2,
  0x97,
  0x7f,
  0xe9,
  0x43,
  0xff,
  0x15,
  0x4a,
  0x01,
  0x64,
  0xea,
  0xa7,
  0x4c,
  0xbf,
  0x36,
  0x71,
  0x6c,
  0xc9,
  0x94,
  0x02,
  0x6c,
  0x19,
  0xed,
  0x05,
  0xb6,
  0x3b,
  0xfc,
  0x65,
  0x69,
  0x81,
  0xf0,
  0x64,
  0x12,
  0x58,
  0xb5,
  0xcc,
  0x25,
  0x16,
  0xc7,
  0x67,
  0x47,
  0xa7,
  0xb6,
  0x0c,
  0xe3,
  0x37,
  0x02,
  0xc7,
  0xe7,
  0xd8,
  0xf9,
  0x6a,
  0x5d,
  0x7b,
  0x99,
  0x41,
  0xa5,
  0x0f,
  0x6c,
  0xfb,
  0x13,
  0xee,
  0x4f,
  0xb8,
  0x5e,
  0xcd,
  0xc4,
  0x70,
  0xdc,
  0x20,
  0x3f,
  0xbb,
  0xc5,
  0xfe,
  0xb0,
  0x13,
  0x3d,
  0x9f,
  0xe2,
  0x41,
  0xef,
  0x16,
  0xab,
  0x24,
  0x09,
  0x31,
  0xef,
  0x8d,
  0xc6,
  0x01,
  0xc9,
  0x0b,
  0x71,
  0x8c,
  0xbe,
  0x8a,
  0xbb,
  0x1d,
  0xa4,
  0x02,
  0x90,
  0x6c,
  0x13,
  0x52,
  0xae,
  0x7e,
  0xff,
  0x07,
  0x45,
  0xfd,
  0xa8,
  0x96,
  0x9b,
  0x2d,
  0x9b,
  0x10,
  0x15,
  0x24,
  0x7e,
  0xd0,
  0xc0,
  0xe8,
  0x85,
  0x93,
  0x84,
  0x76,
  0x81,
  0x03,
  0x76,
  0xca,
  0xc6,
  0xb9,
  0x87,
  0x0d,
  0x23,
  0x96,
  0x9e,
  0x77,
  0x47,
  0x81,
  0xd5,
  0xca,
  0x35,
  0x8e,
  0x0b,
  0x97,
  0x72,
  0x3d,
  0x9d,
  0xaa,
  0x30,
  0xf5,
  0xe2,
  0xa2,
  0x7c,
  0x39,
  0xc0,
  0x07,
  0xa1,
  0xa8,
  0x86,
  0xba,
  0x17,
  0x3c,
  0xfc,
  0x7f,
  0x45,
  0xda,
  0x61,
  0x39,
  0xcf,
  0xfd,
  0x13,
  0x22,
  0xff,
  0x8a,
  0xac,
  0xae,
  0x13,
  0xf1,
  0xed,
  0x23,
  0xa7,
  0x2d,
  0x7c,
  0xce,
  0x91,
  0xe6,
  0x71,
  0x9b,
  0x80,
  0xfe,
  0xf7,
  0x54,
  0x85,
  0x5b,
  0x5d,
  0x2a,
  0x0a,
  0x3d,
  0xb4,
  0xc8,
  0x79,
  0xa2,
  0xc1,
  0x67,
  0xd6,
  0xde,
  0xb2,
  0xc6,
  0xea,
  0xe4,
  0x8d,
  0x11,
  0x21,
  0x6d,
  0xc2,
  0x78,
  0x1f,
  0x0c,
  0x79,
  0x73,
  0x47,
  0xff,
  0x03,
  0x6d,
  0x90,
  0xea,
  0x8d,
  0x71,
  0x5c,
  0x04,
  0x3c,
  0x9c,
  0x9e,
  0x59,
  0x22,
  0x0c,
  0x1b,
  0x28,
  0xe5,
  0xe9,
  0xd0,
  0x60,
  0xa2,
  0x1c,
  0xe5,
  0xcb,
  0x31,
  0x7c,
  0x30,
  0x57,
  0x06,
  0x09,
  0x2a,
  0x86,
  0x48,
  0x86,
  0xf7,
  0x0d,
  0x01,
  0x09,
  0x14,
  0x31,
  0x4a,
  0x1e,
  0x48,
  0x00,
  0x63,
  0x00,
  0x35,
  0x00,
  0x66,
  0x00,
  0x65,
  0x00,
  0x35,
  0x00,
  0x32,
  0x00,
  0x33,
  0x00,
  0x61,
  0x00,
  0x2d,
  0x00,
  0x61,
  0x00,
  0x34,
  0x00,
  0x66,
  0x00,
  0x63,
  0x00,
  0x2d,
  0x00,
  0x34,
  0x00,
  0x61,
  0x00,
  0x38,
  0x00,
  0x39,
  0x00,
  0x2d,
  0x00,
  0x39,
  0x00,
  0x38,
  0x00,
  0x61,
  0x00,
  0x38,
  0x00,
  0x2d,
  0x00,
  0x65,
  0x00,
  0x32,
  0x00,
  0x37,
  0x00,
  0x34,
  0x00,
  0x65,
  0x00,
  0x65,
  0x00,
  0x32,
  0x00,
  0x31,
  0x00,
  0x62,
  0x00,
  0x62,
  0x00,
  0x63,
  0x00,
  0x64,
  0x30,
  0x21,
  0x06,
  0x09,
  0x2a,
  0x86,
  0x48,
  0x86,
  0xf7,
  0x0d,
  0x01,
  0x09,
  0x15,
  0x31,
  0x14,
  0x04,
  0x12,
  0x54,
  0x69,
  0x6d,
  0x65,
  0x20,
  0x31,
  0x37,
  0x31,
  0x30,
  0x36,
  0x39,
  0x32,
  0x32,
  0x30,
  0x32,
  0x32,
  0x39,
  0x30,
  0x30,
  0x82,
  0x05,
  0xcf,
  0x06,
  0x0b,
  0x2a,
  0x86,
  0x48,
  0x86,
  0xf7,
  0x0d,
  0x01,
  0x0c,
  0x0a,
  0x01,
  0x02,
  0xa0,
  0x82,
  0x05,
  0x40,
  0x30,
  0x82,
  0x05,
  0x3c,
  0x30,
  0x66,
  0x06,
  0x09,
  0x2a,
  0x86,
  0x48,
  0x86,
  0xf7,
  0x0d,
  0x01,
  0x05,
  0x0d,
  0x30,
  0x59,
  0x30,
  0x38,
  0x06,
  0x09,
  0x2a,
  0x86,
  0x48,
  0x86,
  0xf7,
  0x0d,
  0x01,
  0x05,
  0x0c,
  0x30,
  0x2b,
  0x04,
  0x14,
  0x54,
  0xde,
  0x81,
  0xc3,
  0xfa,
  0x93,
  0xe9,
  0x09,
  0x05,
  0x4e,
  0x46,
  0x13,
  0xa5,
  0x6d,
  0x4d,
  0x62,
  0x65,
  0xaa,
  0x40,
  0xb9,
  0x02,
  0x02,
  0x27,
  0x10,
  0x02,
  0x01,
  0x20,
  0x30,
  0x0c,
  0x06,
  0x08,
  0x2a,
  0x86,
  0x48,
  0x86,
  0xf7,
  0x0d,
  0x02,
  0x09,
  0x05,
  0x00,
  0x30,
  0x1d,
  0x06,
  0x09,
  0x60,
  0x86,
  0x48,
  0x01,
  0x65,
  0x03,
  0x04,
  0x01,
  0x2a,
  0x04,
  0x10,
  0x15,
  0x7c,
  0x35,
  0x94,
  0xa9,
  0x41,
  0x74,
  0x93,
  0x9a,
  0x47,
  0x86,
  0xcb,
  0x24,
  0xbc,
  0x67,
  0xdf,
  0x04,
  0x82,
  0x04,
  0xd0,
  0x38,
  0xe8,
  0x68,
  0x17,
  0x5b,
  0x68,
  0x5b,
  0xc3,
  0xb6,
  0x92,
  0xd0,
  0x11,
  0x1f,
  0xa8,
  0xe5,
  0xf0,
  0xd5,
  0x37,
  0xd3,
  0x6a,
  0xcd,
  0x9c,
  0x75,
  0xec,
  0x6b,
  0x10,
  0xab,
  0x7a,
  0xaa,
  0xf1,
  0xf2,
  0x44,
  0xe3,
  0x36,
  0x48,
  0x73,
  0x58,
  0x56,
  0xcd,
  0xed,
  0xbe,
  0xc6,
  0x6c,
  0x65,
  0x12,
  0x94,
  0x66,
  0x0d,
  0x3f,
  0x78,
  0x09,
  0xe0,
  0xc0,
  0xcc,
  0x91,
  0xe2,
  0xc9,
  0x74,
  0xaf,
  0x93,
  0xdb,
  0x06,
  0xf9,
  0xd8,
  0x19,
  0xbd,
  0x7d,
  0x05,
  0xfa,
  0xbf,
  0xa8,
  0xcd,
  0x25,
  0x24,
  0xaf,
  0x44,
  0xe1,
  0xd3,
  0x59,
  0x61,
  0x5c,
  0x1d,
  0x27,
  0x83,
  0x09,
  0x98,
  0x5a,
  0x50,
  0xf7,
  0x76,
  0x56,
  0x05,
  0x14,
  0x7d,
  0xce,
  0x0f,
  0xd0,
  0x62,
  0x94,
  0xef,
  0x44,
  0xe7,
  0x74,
  0x30,
  0x22,
  0x35,
  0x4f,
  0x0b,
  0x5a,
  0x82,
  0x09,
  0x39,
  0xd9,
  0xf2,
  0x1c,
  0x2c,
  0xf7,
  0xc0,
  0x7c,
  0x6e,
  0x15,
  0xfb,
  0xe1,
  0x24,
  0x33,
  0x5b,
  0x14,
  0xf9,
  0x1e,
  0xe9,
  0x5d,
  0x3a,
  0x92,
  0x79,
  0x87,
  0x05,
  0x58,
  0xb4,
  0xe5,
  0x4a,
  0xc4,
  0x44,
  0x3d,
  0x34,
  0xcd,
  0x51,
  0xda,
  0x67,
  0x5d,
  0x17,
  0x58,
  0xfa,
  0xf9,
  0x6f,
  0x98,
  0x9b,
  0x4b,
  0xd3,
  0x6f,
  0x1e,
  0x6d,
  0x23,
  0xe0,
  0xde,
  0xa2,
  0x10,
  0x81,
  0x34,
  0x8b,
  0x10,
  0x6c,
  0xb5,
  0xd2,
  0x5d,
  0xee,
  0x7f,
  0xf1,
  0xba,
  0xf0,
  0xc7,
  0x39,
  0xda,
  0xc8,
  0x59,
  0x76,
  0x5b,
  0x8d,
  0xcd,
  0x79,
  0xb8,
  0xc5,
  0xcd,
  0x35,
  0x07,
  0x06,
  0x83,
  0x1a,
  0xc6,
  0x8b,
  0x65,
  0x2c,
  0x27,
  0x63,
  0xbe,
  0xfa,
  0xde,
  0x03,
  0x15,
  0x11,
  0xe1,
  0xa8,
  0xc6,
  0x21,
  0x16,
  0xd0,
  0x8b,
  0x12,
  0x95,
  0x8e,
  0x9d,
  0x6d,
  0xd9,
  0x66,
  0x6d,
  0xc7,
  0xe1,
  0x22,
  0x2d,
  0x63,
  0x7e,
  0x90,
  0x9f,
  0x1d,
  0x23,
  0x32,
  0x21,
  0xf1,
  0x61,
  0x4e,
  0x08,
  0xe4,
  0x84,
  0x79,
  0x3c,
  0xe1,
  0x5e,
  0x56,
  0x3b,
  0xce,
  0xf2,
  0xbf,
  0x40,
  0xd8,
  0x4a,
  0x08,
  0x4f,
  0xf6,
  0xa5,
  0x35,
  0x60,
  0x2b,
  0x12,
  0x0c,
  0xf8,
  0xec,
  0xf1,
  0xda,
  0x96,
  0x4e,
  0xa5,
  0xe4,
  0x90,
  0xae,
  0xce,
  0xa7,
  0xf4,
  0xbe,
  0x15,
  0xf8,
  0x8d,
  0x0f,
  0x3b,
  0xfc,
  0xf4,
  0xcb,
  0xbf,
  0xd8,
  0x3f,
  0x4b,
  0x51,
  0xe6,
  0xfb,
  0xf9,
  0x74,
  0xb9,
  0x55,
  0x1c,
  0x2b,
  0x03,
  0x26,
  0xf9,
  0x37,
  0xe6,
  0x88,
  0x9f,
  0x2f,
  0x81,
  0xa0,
  0xcd,
  0xac,
  0xd5,
  0xc5,
  0xaa,
  0x0f,
  0xfc,
  0xb3,
  0x4e,
  0x5b,
  0x9a,
  0xe6,
  0x92,
  0x30,
  0x9a,
  0x9a,
  0x43,
  0x5a,
  0x67,
  0xc0,
  0x1c,
  0x19,
  0x71,
  0xf2,
  0x76,
  0xd3,
  0xee,
  0x9b,
  0x56,
  0xdf,
  0x01,
  0x28,
  0x0f,
  0x80,
  0x26,
  0x85,
  0x49,
  0x4e,
  0xe9,
  0x03,
  0x7a,
  0x67,
  0x36,
  0x31,
  0x3d,
  0x88,
  0x66,
  0xcb,
  0x48,
  0x22,
  0x0f,
  0xc5,
  0x9f,
  0x9c,
  0xa1,
  0x45,
  0x9e,
  0x2e,
  0x25,
  0x3a,
  0x8d,
  0x52,
  0x6d,
  0xc7,
  0x83,
  0x4f,
  0x4e,
  0xb7,
  0xd9,
  0x92,
  0x85,
  0x21,
  0x9a,
  0x80,
  0x79,
  0xea,
  0xf5,
  0xa0,
  0x73,
  0x10,
  0xd8,
  0xc4,
  0x64,
  0x05,
  0x2f,
  0xb7,
  0x21,
  0x4e,
  0x04,
  0xaf,
  0x27,
  0xf9,
  0x4c,
  0x73,
  0xcb,
  0x4c,
  0xfa,
  0x8a,
  0x9a,
  0xc3,
  0x70,
  0xcf,
  0x26,
  0xef,
  0x2e,
  0x16,
  0x38,
  0x63,
  0xf0,
  0xe7,
  0x64,
  0x06,
  0xca,
  0x9f,
  0x41,
  0x9a,
  0x5a,
  0x88,
  0xc3,
  0x97,
  0x93,
  0x36,
  0xc6,
  0x56,
  0x33,
  0x5c,
  0xc9,
  0x89,
  0xd4,
  0x37,
  0xcf,
  0xd8,
  0xae,
  0x90,
  0x5e,
  0xed,
  0xba,
  0x63,
  0x62,
  0xe9,
  0x8a,
  0x60,
  0x04,
  0x70,
  0xb1,
  0x11,
  0x34,
  0x91,
  0xe5,
  0xc3,
  0x49,
  0x42,
  0x62,
  0xda,
  0x2c,
  0xd3,
  0x84,
  0x18,
  0x7d,
  0xde,
  0xb6,
  0x8d,
  0x5a,
  0xb3,
  0x6a,
  0xac,
  0x06,
  0xb6,
  0xcd,
  0x9e,
  0xf5,
  0x45,
  0xe1,
  0xea,
  0xe1,
  0xc1,
  0x96,
  0xca,
  0x8a,
  0xa5,
  0xcc,
  0x7e,
  0xf0,
  0x27,
  0x44,
  0xb5,
  0x23,
  0x2e,
  0xad,
  0x02,
  0x27,
  0x60,
  0x79,
  0xd3,
  0xcd,
  0x00,
  0x98,
  0x2d,
  0xf6,
  0x89,
  0x35,
  0x55,
  0xea,
  0x24,
  0x54,
  0xf6,
  0xe9,
  0x15,
  0xf0,
  0x4e,
  0x08,
  0x51,
  0xb5,
  0x3a,
  0x42,
  0x31,
  0xbc,
  0x4f,
  0xdd,
  0x70,
  0x94,
  0xd2,
  0x6e,
  0x73,
  0x7f,
  0x9d,
  0xe8,
  0x77,
  0x85,
  0x02,
  0x6b,
  0x8a,
  0x22,
  0xa9,
  0x28,
  0xc4,
  0x16,
  0x14,
  0x80,
  0xc4,
  0x7e,
  0x4a,
  0x46,
  0xc7,
  0xd5,
  0x51,
  0x6b,
  0x87,
  0xed,
  0xe0,
  0xdc,
  0xcd,
  0xc0,
  0xa5,
  0x89,
  0x5c,
  0x1c,
  0x73,
  0x2f,
  0xff,
  0x03,
  0x16,
  0xc4,
  0xfc,
  0x31,
  0x5f,
  0x89,
  0x9c,
  0x42,
  0x6c,
  0x75,
  0xdf,
  0xee,
  0x99,
  0x52,
  0xbc,
  0x74,
  0xab,
  0x5f,
  0xf5,
  0x00,
  0xa5,
  0x25,
  0x36,
  0x69,
  0x82,
  0x5a,
  0x54,
  0xf4,
  0x59,
  0xe4,
  0x39,
  0xc5,
  0x94,
  0xef,
  0x31,
  0x49,
  0x1e,
  0x29,
  0x45,
  0xbf,
  0x4d,
  0xb0,
  0x36,
  0xfb,
  0xcf,
  0xe9,
  0x56,
  0x57,
  0xa6,
  0xd5,
  0xfa,
  0x85,
  0x27,
  0xe8,
  0xd7,
  0x5e,
  0xc1,
  0x2c,
  0x8f,
  0x1c,
  0xb7,
  0x99,
  0x22,
  0x49,
  0xba,
  0xfb,
  0xc0,
  0xa0,
  0xf9,
  0xa4,
  0xdf,
  0x4d,
  0xc7,
  0xd4,
  0xf4,
  0xdd,
  0x0f,
  0xa9,
  0x79,
  0x2e,
  0x3b,
  0xb6,
  0x8e,
  0xf6,
  0x1d,
  0xda,
  0x8e,
  0x08,
  0x71,
  0x12,
  0x04,
  0xb9,
  0x64,
  0xef,
  0x55,
  0x1b,
  0x70,
  0x07,
  0xc7,
  0xfd,
  0x62,
  0x13,
  0xbb,
  0xd1,
  0x85,
  0xc8,
  0x76,
  0xa8,
  0x51,
  0x1e,
  0x6c,
  0xa5,
  0x5d,
  0x34,
  0x2c,
  0x35,
  0xb0,
  0xe8,
  0x64,
  0x44,
  0x1b,
  0x53,
  0xc8,
  0xc4,
  0x24,
  0x8f,
  0xac,
  0xad,
  0x11,
  0x2b,
  0x03,
  0xca,
  0x3c,
  0x13,
  0x00,
  0x15,
  0xfa,
  0x41,
  0x98,
  0x0e,
  0x32,
  0xb2,
  0x86,
  0xad,
  0xb8,
  0xd4,
  0xa2,
  0xde,
  0x05,
  0x1d,
  0xc7,
  0xda,
  0x30,
  0x14,
  0x0b,
  0x7b,
  0xe3,
  0x59,
  0x78,
  0x5d,
  0x43,
  0xcd,
  0x22,
  0xac,
  0xca,
  0x2d,
  0xe4,
  0x0f,
  0xce,
  0x0b,
  0x65,
  0x5a,
  0x3c,
  0x83,
  0x7a,
  0xf8,
  0x3e,
  0x4b,
  0xca,
  0xad,
  0x52,
  0x13,
  0x5d,
  0x4b,
  0x76,
  0x4a,
  0x05,
  0x2b,
  0x89,
  0xbb,
  0x57,
  0x11,
  0xe0,
  0x90,
  0xba,
  0x32,
  0xc9,
  0x82,
  0xda,
  0xf8,
  0x85,
  0x67,
  0x6a,
  0x12,
  0xf8,
  0xb4,
  0x8b,
  0x41,
  0xa0,
  0xeb,
  0x9b,
  0xc2,
  0xce,
  0x21,
  0x7a,
  0xea,
  0x28,
  0xb7,
  0x6b,
  0x5b,
  0xdf,
  0x05,
  0xef,
  0xa5,
  0xa2,
  0x9c,
  0x10,
  0x96,
  0x83,
  0xf4,
  0x0a,
  0xbb,
  0x4b,
  0xbe,
  0x3c,
  0xcd,
  0xb1,
  0x8b,
  0x49,
  0x5a,
  0x59,
  0x11,
  0xea,
  0xcc,
  0x25,
  0x67,
  0x2c,
  0x9f,
  0x09,
  0xba,
  0xd2,
  0x0d,
  0x0b,
  0xf1,
  0xf6,
  0x97,
  0x49,
  0x50,
  0x98,
  0x98,
  0xe4,
  0xdb,
  0xf9,
  0x70,
  0x13,
  0x21,
  0x5f,
  0xb3,
  0xc6,
  0xcd,
  0x89,
  0x63,
  0x19,
  0x08,
  0x6e,
  0xd6,
  0x29,
  0x7a,
  0x41,
  0x2d,
  0x41,
  0x7a,
  0xb4,
  0x8e,
  0xbf,
  0x60,
  0x04,
  0x25,
  0x8a,
  0xda,
  0x0f,
  0xd1,
  0xa2,
  0x84,
  0xbd,
  0x60,
  0xb8,
  0x8d,
  0x57,
  0x06,
  0xee,
  0x5e,
  0xed,
  0xcd,
  0x88,
  0x18,
  0x32,
  0xcb,
  0x6f,
  0xf7,
  0xda,
  0x78,
  0x4b,
  0xfb,
  0x52,
  0x8e,
  0xa0,
  0xb2,
  0xe9,
  0x4f,
  0x67,
  0xda,
  0xd3,
  0x2a,
  0xc2,
  0x5a,
  0x54,
  0x20,
  0x6a,
  0x83,
  0xb8,
  0xe7,
  0x1f,
  0x1e,
  0x9e,
  0x63,
  0x2a,
  0x85,
  0xe6,
  0x13,
  0x89,
  0x93,
  0x07,
  0x03,
  0xae,
  0xad,
  0x7f,
  0x24,
  0x2f,
  0xb2,
  0xc6,
  0xec,
  0x68,
  0x32,
  0xb4,
  0x0f,
  0x4c,
  0x36,
  0x90,
  0x85,
  0x9c,
  0xe5,
  0x2a,
  0x76,
  0xac,
  0x5c,
  0x66,
  0x59,
  0xef,
  0x64,
  0xb0,
  0x91,
  0x11,
  0x5e,
  0x2c,
  0x66,
  0xd2,
  0x65,
  0xa6,
  0x59,
  0xfc,
  0xfe,
  0xd8,
  0x46,
  0x85,
  0xf1,
  0xeb,
  0xb8,
  0xd2,
  0x30,
  0xc9,
  0xc1,
  0xf3,
  0x8f,
  0xb3,
  0xd4,
  0x5c,
  0x0a,
  0x62,
  0x83,
  0xcf,
  0x90,
  0xaa,
  0x0c,
  0x2c,
  0xef,
  0xd7,
  0x2e,
  0x33,
  0x18,
  0x6c,
  0x08,
  0x87,
  0x2c,
  0xa1,
  0x0b,
  0xf0,
  0xd4,
  0x76,
  0xfe,
  0x81,
  0x91,
  0xfb,
  0xc2,
  0x32,
  0x16,
  0xa7,
  0x5d,
  0x15,
  0x5f,
  0xac,
  0xcc,
  0x4e,
  0xa5,
  0x53,
  0x73,
  0xd5,
  0x20,
  0x66,
  0x33,
  0x6e,
  0x70,
  0xc6,
  0x85,
  0x33,
  0xa3,
  0xf2,
  0xc5,
  0x44,
  0x6a,
  0xa9,
  0xc6,
  0x1f,
  0xa8,
  0x93,
  0x30,
  0xb5,
  0xa6,
  0x48,
  0x1e,
  0x0b,
  0xb5,
  0x8f,
  0xde,
  0x9c,
  0xe4,
  0xaf,
  0x83,
  0xad,
  0x53,
  0x25,
  0x40,
  0x5d,
  0x07,
  0x2b,
  0x6d,
  0xed,
  0xc8,
  0x15,
  0xc1,
  0x36,
  0x31,
  0x0d,
  0xdd,
  0x48,
  0x43,
  0xa2,
  0xd6,
  0x3a,
  0xc5,
  0x88,
  0x64,
  0xf2,
  0x91,
  0x56,
  0x3d,
  0x20,
  0xc2,
  0x81,
  0xed,
  0x22,
  0xae,
  0x51,
  0x6d,
  0x6d,
  0xbd,
  0x5f,
  0x06,
  0x25,
  0x0b,
  0xeb,
  0x8c,
  0x16,
  0xfb,
  0x36,
  0x14,
  0x48,
  0x42,
  0xb5,
  0x43,
  0xd1,
  0x7c,
  0xf3,
  0x0d,
  0x13,
  0x11,
  0x9f,
  0xd5,
  0x10,
  0x19,
  0xa0,
  0x9d,
  0x59,
  0x2c,
  0x89,
  0x98,
  0x2c,
  0x36,
  0x2a,
  0xc8,
  0x5d,
  0xd5,
  0x4b,
  0x11,
  0xe8,
  0xa9,
  0xaa,
  0x2b,
  0x0b,
  0x29,
  0x13,
  0xe9,
  0x05,
  0x6f,
  0x87,
  0x81,
  0xcf,
  0x9b,
  0xfb,
  0x89,
  0x5f,
  0xe7,
  0x12,
  0x53,
  0x13,
  0x4f,
  0xb2,
  0xf4,
  0xba,
  0x25,
  0x4d,
  0x4b,
  0x3d,
  0x00,
  0x9d,
  0x28,
  0x5c,
  0xe6,
  0x00,
  0xc8,
  0xbb,
  0x57,
  0xd7,
  0xbf,
  0xbc,
  0xdd,
  0x29,
  0x23,
  0x9a,
  0xec,
  0x83,
  0xee,
  0x44,
  0x08,
  0x59,
  0x6e,
  0xac,
  0x09,
  0x27,
  0x47,
  0x2d,
  0xb6,
  0xb3,
  0x24,
  0x99,
  0x0c,
  0xc6,
  0x14,
  0xfd,
  0x02,
  0xda,
  0xd0,
  0x04,
  0x8e,
  0x3f,
  0xdb,
  0xc5,
  0xd3,
  0x32,
  0x02,
  0x6e,
  0x27,
  0x5d,
  0xc0,
  0x53,
  0x2a,
  0xad,
  0xe9,
  0x71,
  0xb2,
  0x49,
  0x9e,
  0xbb,
  0x83,
  0x94,
  0x70,
  0x70,
  0x32,
  0x42,
  0x89,
  0xed,
  0x12,
  0xab,
  0x55,
  0xff,
  0x6f,
  0x6d,
  0xc6,
  0x06,
  0x67,
  0x53,
  0x56,
  0xd2,
  0x33,
  0xbf,
  0xbe,
  0xd1,
  0xdd,
  0x53,
  0x4d,
  0xe5,
  0x9c,
  0xd5,
  0x31,
  0x7c,
  0x30,
  0x57,
  0x06,
  0x09,
  0x2a,
  0x86,
  0x48,
  0x86,
  0xf7,
  0x0d,
  0x01,
  0x09,
  0x14,
  0x31,
  0x4a,
  0x1e,
  0x48,
  0x00,
  0x30,
  0x00,
  0x36,
  0x00,
  0x66,
  0x00,
  0x32,
  0x00,
  0x31,
  0x00,
  0x33,
  0x00,
  0x30,
  0x00,
  0x39,
  0x00,
  0x2d,
  0x00,
  0x62,
  0x00,
  0x32,
  0x00,
  0x62,
  0x00,
  0x64,
  0x00,
  0x2d,
  0x00,
  0x34,
  0x00,
  0x64,
  0x00,
  0x64,
  0x00,
  0x33,
  0x00,
  0x2d,
  0x00,
  0x62,
  0x00,
  0x38,
  0x00,
  0x38,
  0x00,
  0x37,
  0x00,
  0x2d,
  0x00,
  0x34,
  0x00,
  0x63,
  0x00,
  0x38,
  0x00,
  0x61,
  0x00,
  0x61,
  0x00,
  0x35,
  0x00,
  0x37,
  0x00,
  0x39,
  0x00,
  0x35,
  0x00,
  0x66,
  0x00,
  0x61,
  0x00,
  0x31,
  0x30,
  0x21,
  0x06,
  0x09,
  0x2a,
  0x86,
  0x48,
  0x86,
  0xf7,
  0x0d,
  0x01,
  0x09,
  0x15,
  0x31,
  0x14,
  0x04,
  0x12,
  0x54,
  0x69,
  0x6d,
  0x65,
  0x20,
  0x31,
  0x37,
  0x31,
  0x30,
  0x36,
  0x39,
  0x32,
  0x32,
  0x30,
  0x32,
  0x32,
  0x39,
  0x38,
  0x30,
  0x82,
  0x13,
  0x41,
  0x06,
  0x09,
  0x2a,
  0x86,
  0x48,
  0x86,
  0xf7,
  0x0d,
  0x01,
  0x07,
  0x06,
  0xa0,
  0x82,
  0x13,
  0x32,
  0x30,
  0x82,
  0x13,
  0x2e,
  0x02,
  0x01,
  0x00,
  0x30,
  0x82,
  0x13,
  0x27,
  0x06,
  0x09,
  0x2a,
  0x86,
  0x48,
  0x86,
  0xf7,
  0x0d,
  0x01,
  0x07,
  0x01,
  0x30,
  0x66,
  0x06,
  0x09,
  0x2a,
  0x86,
  0x48,
  0x86,
  0xf7,
  0x0d,
  0x01,
  0x05,
  0x0d,
  0x30,
  0x59,
  0x30,
  0x38,
  0x06,
  0x09,
  0x2a,
  0x86,
  0x48,
  0x86,
  0xf7,
  0x0d,
  0x01,
  0x05,
  0x0c,
  0x30,
  0x2b,
  0x04,
  0x14,
  0x7c,
  0x1b,
  0x54,
  0x68,
  0xa3,
  0x7f,
  0x02,
  0x0d,
  0x9d,
  0x67,
  0x44,
  0x95,
  0x9b,
  0x9e,
  0x74,
  0x62,
  0xb2,
  0x68,
  0x0a,
  0xdc,
  0x02,
  0x02,
  0x27,
  0x10,
  0x02,
  0x01,
  0x20,
  0x30,
  0x0c,
  0x06,
  0x08,
  0x2a,
  0x86,
  0x48,
  0x86,
  0xf7,
  0x0d,
  0x02,
  0x09,
  0x05,
  0x00,
  0x30,
  0x1d,
  0x06,
  0x09,
  0x60,
  0x86,
  0x48,
  0x01,
  0x65,
  0x03,
  0x04,
  0x01,
  0x2a,
  0x04,
  0x10,
  0xd2,
  0xca,
  0xdb,
  0xf9,
  0xfc,
  0x6a,
  0x46,
  0xbb,
  0xe4,
  0xd1,
  0x42,
  0x9e,
  0x69,
  0x12,
  0x8d,
  0x9b,
  0x80,
  0x82,
  0x12,
  0xb0,
  0xee,
  0x39,
  0x66,
  0x88,
  0xdb,
  0xa0,
  0xa5,
  0x93,
  0xc2,
  0xb8,
  0xe2,
  0x33,
  0x80,
  0xe0,
  0x99,
  0x86,
  0x42,
  0x19,
  0xbb,
  0x12,
  0xf2,
  0xf7,
  0xa4,
  0x33,
  0x13,
  0x2b,
  0x9b,
  0x45,
  0x27,
  0xfd,
  0x31,
  0x78,
  0xd9,
  0xf6,
  0x1d,
  0xc8,
  0x84,
  0x7d,
  0x3e,
  0xce,
  0x81,
  0x83,
  0xdc,
  0x25,
  0x7d,
  0x15,
  0x94,
  0x33,
  0x67,
  0x8e,
  0xfd,
  0xd5,
  0xaf,
  0x0c,
  0x45,
  0x6b,
  0x24,
  0x9c,
  0x68,
  0x28,
  0xf9,
  0x66,
  0xa7,
  0xfe,
  0xb2,
  0x78,
  0xbd,
  0x69,
  0x0c,
  0xf5,
  0xa0,
  0xd5,
  0x53,
  0x9e,
  0x78,
  0x14,
  0x20,
  0x47,
  0xb9,
  0x0e,
  0x92,
  0xbf,
  0xe8,
  0xc8,
  0xd5,
  0xfa,
  0x26,
  0x8c,
  0x3b,
  0x44,
  0xd1,
  0x84,
  0x23,
  0x57,
  0xdd,
  0x89,
  0x32,
  0xeb,
  0x63,
  0x2a,
  0xaf,
  0xd3,
  0x48,
  0xcd,
  0x17,
  0xfb,
  0x95,
  0xbb,
  0x2f,
  0x60,
  0x0f,
  0x38,
  0xa2,
  0x8d,
  0xbd,
  0xc6,
  0x98,
  0x96,
  0xb9,
  0x52,
  0xd2,
  0x4d,
  0x45,
  0xe5,
  0x16,
  0xa7,
  0x0b,
  0xd9,
  0x10,
  0x33,
  0x4b,
  0xd8,
  0x1a,
  0x73,
  0xc3,
  0xb3,
  0xad,
  0x3e,
  0xcc,
  0x2f,
  0x94,
  0x78,
  0x0b,
  0x73,
  0x44,
  0x3e,
  0xaf,
  0xdc,
  0xa6,
  0x8f,
  0xcb,
  0x82,
  0x7f,
  0xe8,
  0xcf,
  0x5f,
  0xa9,
  0xcb,
  0x32,
  0x0f,
  0x4a,
  0x8a,
  0x17,
  0x3b,
  0x80,
  0xb5,
  0x35,
  0xf6,
  0x06,
  0xd7,
  0x9f,
  0xe4,
  0x5d,
  0x8f,
  0x26,
  0x7b,
  0x9a,
  0xac,
  0xb1,
  0xbd,
  0xda,
  0x30,
  0x1d,
  0x75,
  0x8a,
  0x8b,
  0xaf,
  0xf6,
  0x34,
  0x4b,
  0xb9,
  0xa5,
  0xbf,
  0xce,
  0x6e,
  0x2f,
  0xc6,
  0x24,
  0xe2,
  0xca,
  0x76,
  0x79,
  0x7c,
  0x06,
  0xe0,
  0xea,
  0xd9,
  0xb6,
  0x12,
  0xcc,
  0x72,
  0x88,
  0x00,
  0xc6,
  0xe4,
  0xb5,
  0x7f,
  0x3a,
  0xd4,
  0xef,
  0xc0,
  0x03,
  0x3d,
  0x3b,
  0x2d,
  0x97,
  0x55,
  0x0e,
  0xce,
  0x9f,
  0x70,
  0x33,
  0x19,
  0x78,
  0xd6,
  0xf3,
  0x78,
  0x1d,
  0xd3,
  0x66,
  0x86,
  0x10,
  0xaa,
  0xc4,
  0x38,
  0xe7,
  0xeb,
  0x91,
  0xe7,
  0x66,
  0x24,
  0x60,
  0x67,
  0x31,
  0x9e,
  0x35,
  0xba,
  0x09,
  0xb2,
  0xd4,
  0xbd,
  0xda,
  0x75,
  0x27,
  0xb9,
  0x63,
  0xf7,
  0x84,
  0x9c,
  0xa6,
  0x38,
  0x81,
  0xc2,
  0xfe,
  0x14,
  0x88,
  0xf5,
  0x5a,
  0xa6,
  0xee,
  0xe9,
  0x3e,
  0xce,
  0xb2,
  0x22,
  0x1e,
  0xf3,
  0x9b,
  0xa5,
  0x1d,
  0x45,
  0x10,
  0x55,
  0xcf,
  0x6c,
  0xb9,
  0xee,
  0x18,
  0x04,
  0xc3,
  0x1e,
  0xc9,
  0x91,
  0xbb,
  0xb2,
  0xc9,
  0x92,
  0xab,
  0xec,
  0x7d,
  0x16,
  0xff,
  0x60,
  0x0d,
  0xb5,
  0x3d,
  0x34,
  0xb9,
  0x7a,
  0x2c,
  0x5b,
  0x73,
  0xf9,
  0x49,
  0xc2,
  0x3e,
  0x7a,
  0xd3,
  0x55,
  0x89,
  0xe5,
  0xc3,
  0x12,
  0xf9,
  0x1e,
  0xd5,
  0xf6,
  0x56,
  0x46,
  0x25,
  0x90,
  0x01,
  0xd3,
  0x38,
  0xcf,
  0x06,
  0x58,
  0x7f,
  0xda,
  0x3b,
  0x49,
  0x81,
  0xc3,
  0x91,
  0x20,
  0x40,
  0xc9,
  0xb1,
  0xde,
  0xac,
  0x18,
  0x35,
  0x15,
  0x4d,
  0xb3,
  0x70,
  0x13,
  0xe8,
  0xce,
  0x8b,
  0x59,
  0xc1,
  0x6d,
  0x58,
  0x79,
  0x60,
  0x8b,
  0x55,
  0x99,
  0xd9,
  0x8e,
  0x12,
  0xf3,
  0xb4,
  0x9f,
  0x99,
  0x24,
  0x1a,
  0x22,
  0x95,
  0xa9,
  0x77,
  0x0a,
  0xbb,
  0x0b,
  0xdc,
  0x78,
  0xc2,
  0xf6,
  0x40,
  0xaa,
  0x8b,
  0xda,
  0x1b,
  0xf4,
  0x7e,
  0xbc,
  0x7b,
  0x29,
  0x01,
  0xfe,
  0xd1,
  0xfb,
  0x23,
  0x68,
  0x88,
  0xa0,
  0xc2,
  0xfd,
  0x20,
  0xc4,
  0x96,
  0xf8,
  0x5d,
  0xdc,
  0x92,
  0x2d,
  0xe4,
  0x52,
  0x1a,
  0xe7,
  0x5b,
  0xcb,
  0x2c,
  0xd9,
  0xf7,
  0xf8,
  0x15,
  0x84,
  0xca,
  0x17,
  0x63,
  0xd1,
  0x77,
  0xc1,
  0xd4,
  0x67,
  0x68,
  0x4d,
  0xa4,
  0xd2,
  0x96,
  0x24,
  0x8b,
  0xf1,
  0x3a,
  0xa8,
  0x58,
  0xbd,
  0x16,
  0xac,
  0x77,
  0xc5,
  0x29,
  0x7a,
  0x88,
  0xdf,
  0x4e,
  0x03,
  0x3d,
  0x4f,
  0x12,
  0x1e,
  0xe0,
  0x44,
  0x82,
  0xec,
  0x9e,
  0x63,
  0xd8,
  0x25,
  0x34,
  0xcb,
  0x45,
  0x23,
  0xd8,
  0x18,
  0x6f,
  0x6c,
  0xfa,
  0xe7,
  0x8c,
  0xa5,
  0xf0,
  0x6a,
  0x4f,
  0xfe,
  0x3e,
  0xf3,
  0xc8,
  0x7d,
  0xca,
  0xad,
  0xd0,
  0x0f,
  0xbc,
  0xd9,
  0x14,
  0xe6,
  0xf5,
  0xc6,
  0x8e,
  0x70,
  0x3a,
  0xe4,
  0x6a,
  0x2b,
  0xcd,
  0xfd,
  0x9a,
  0x2d,
  0xac,
  0x6c,
  0xe5,
  0xfa,
  0x5d,
  0xf3,
  0x3b,
  0x71,
  0x25,
  0x23,
  0x30,
  0x5a,
  0x6c,
  0xb5,
  0x70,
  0x2c,
  0x45,
  0xfa,
  0x67,
  0xb6,
  0x1e,
  0x92,
  0x55,
  0x36,
  0xfc,
  0xb5,
  0xb1,
  0xa7,
  0x4e,
  0x00,
  0xf8,
  0x47,
  0xca,
  0xb5,
  0x50,
  0xa7,
  0xb1,
  0x61,
  0x2a,
  0xb3,
  0x54,
  0xc0,
  0x56,
  0xd9,
  0x4c,
  0x68,
  0x18,
  0x7b,
  0x08,
  0xb9,
  0x68,
  0x45,
  0xae,
  0x42,
  0xb2,
  0x24,
  0x28,
  0xad,
  0x38,
  0xc0,
  0xc2,
  0xe3,
  0xc9,
  0x16,
  0x50,
  0xdf,
  0x83,
  0x9a,
  0xe9,
  0x49,
  0x63,
  0xad,
  0x7e,
  0xe8,
  0xfa,
  0x50,
  0x5b,
  0x05,
  0xab,
  0x08,
  0x26,
  0xa3,
  0x2d,
  0x17,
  0xb7,
  0x78,
  0x9f,
  0xa3,
  0x1b,
  0x45,
  0xbd,
  0x26,
  0xfe,
  0x3d,
  0x38,
  0x71,
  0x3e,
  0x8f,
  0x79,
  0xef,
  0xf8,
  0x1d,
  0x3f,
  0x27,
  0x6f,
  0x5b,
  0x47,
  0x28,
  0x4f,
  0x61,
  0x07,
  0x77,
  0xd1,
  0xbc,
  0xc2,
  0x31,
  0xb2,
  0x4b,
  0x9d,
  0xb4,
  0xca,
  0xae,
  0x05,
  0x5e,
  0x5e,
  0x92,
  0xdd,
  0xfc,
  0xa6,
  0x39,
  0xff,
  0xd4,
  0x5f,
  0x40,
  0x6f,
  0x2f,
  0x98,
  0x1c,
  0x29,
  0xeb,
  0x0d,
  0x43,
  0xf4,
  0xe7,
  0x5a,
  0xe7,
  0xdf,
  0xb5,
  0x8e,
  0x2e,
  0x0d,
  0x1d,
  0x15,
  0x69,
  0x7c,
  0x2d,
  0x7d,
  0x68,
  0x5a,
  0x45,
  0xbb,
  0x3f,
  0x89,
  0xa7,
  0x04,
  0xd7,
  0x2e,
  0xe2,
  0x8c,
  0xcb,
  0x93,
  0x53,
  0x5b,
  0x4d,
  0xde,
  0x78,
  0xae,
  0x27,
  0x7a,
  0xbf,
  0xfb,
  0x11,
  0xaf,
  0x9e,
  0xa1,
  0xcd,
  0xd8,
  0x7e,
  0x12,
  0x09,
  0xc6,
  0xaa,
  0xc4,
  0x81,
  0x95,
  0xee,
  0x52,
  0xc2,
  0x03,
  0x24,
  0xca,
  0x1c,
  0xaf,
  0x9b,
  0xf1,
  0xcf,
  0xac,
  0xb9,
  0x35,
  0x4a,
  0x11,
  0xff,
  0xe9,
  0x5b,
  0xe1,
  0x76,
  0x42,
  0xa1,
  0x1e,
  0x82,
  0x14,
  0xfe,
  0xaa,
  0x5b,
  0x7e,
  0x5d,
  0xd4,
  0xac,
  0x05,
  0x65,
  0x2d,
  0xb0,
  0x46,
  0x27,
  0x10,
  0x0f,
  0xc1,
  0x36,
  0xf6,
  0x9d,
  0x0f,
  0x21,
  0x3b,
  0x1f,
  0x4d,
  0x4b,
  0xe2,
  0x79,
  0xab,
  0x9e,
  0x62,
  0x60,
  0xe5,
  0xa4,
  0x9d,
  0xb1,
  0x92,
  0xf9,
  0xd4,
  0x21,
  0x81,
  0xcb,
  0x21,
  0x60,
  0xcd,
  0x56,
  0x46,
  0x44,
  0x2a,
  0x6e,
  0xcd,
  0x30,
  0x25,
  0x08,
  0x48,
  0xa0,
  0x03,
  0x80,
  0x35,
  0x2f,
  0xad,
  0xf7,
  0xd0,
  0x19,
  0xca,
  0xda,
  0xfb,
  0x0c,
  0x74,
  0xfc,
  0xdc,
  0x7e,
  0xd7,
  0xf0,
  0x67,
  0xc0,
  0x46,
  0xd0,
  0x81,
  0x33,
  0xdd,
  0x3e,
  0xd1,
  0x03,
  0x3a,
  0x2e,
  0x75,
  0x48,
  0x1a,
  0xf4,
  0x2e,
  0xac,
  0xf1,
  0x83,
  0xd0,
  0x96,
  0xaf,
  0x57,
  0x6f,
  0xcf,
  0x88,
  0xf3,
  0x2b,
  0xb6,
  0xde,
  0x29,
  0x15,
  0xc7,
  0x5b,
  0x4e,
  0x20,
  0x2e,
  0x15,
  0xe8,
  0xdf,
  0x98,
  0x1b,
  0xc4,
  0xd0,
  0xf3,
  0x45,
  0x56,
  0xf0,
  0x44,
  0xca,
  0xbe,
  0x11,
  0x88,
  0x47,
  0x7a,
  0xda,
  0xe2,
  0x45,
  0xe5,
  0x7f,
  0x6d,
  0xab,
  0x8c,
  0x59,
  0x5e,
  0xc9,
  0xaa,
  0xd1,
  0x9a,
  0x50,
  0xdc,
  0xee,
  0x46,
  0x2a,
  0x0d,
  0x5d,
  0xb2,
  0x96,
  0x5d,
  0x92,
  0x72,
  0x9b,
  0x27,
  0x5b,
  0x8c,
  0xbb,
  0xe3,
  0xbd,
  0x6b,
  0xea,
  0x5f,
  0x9a,
  0x2c,
  0xf0,
  0x7b,
  0x62,
  0xbd,
  0xdc,
  0x7b,
  0xa7,
  0xeb,
  0xf3,
  0xcb,
  0x0d,
  0xdd,
  0x1e,
  0x2f,
  0x9b,
  0x96,
  0xfe,
  0xc5,
  0x15,
  0xa0,
  0x6d,
  0x5b,
  0x7b,
  0x80,
  0xcc,
  0xea,
  0xd2,
  0x4e,
  0xc6,
  0xd3,
  0x7b,
  0xfd,
  0xa1,
  0x3c,
  0x07,
  0x4d,
  0x69,
  0x7a,
  0xff,
  0x7c,
  0xc6,
  0x52,
  0x7c,
  0xa4,
  0x0b,
  0xa8,
  0x2d,
  0x3b,
  0x38,
  0x8e,
  0xaa,
  0x7c,
  0x47,
  0xa9,
  0x1b,
  0xad,
  0x86,
  0x1f,
  0x72,
  0xc5,
  0xd0,
  0xc9,
  0x12,
  0x84,
  0x88,
  0x33,
  0x42,
  0x1d,
  0x50,
  0x13,
  0xbb,
  0x3f,
  0x91,
  0x2d,
  0xa1,
  0xcf,
  0x92,
  0x12,
  0x07,
  0x40,
  0x41,
  0xd3,
  0x78,
  0x4f,
  0x54,
  0x44,
  0x79,
  0x58,
  0x93,
  0xcc,
  0x46,
  0x7d,
  0x9f,
  0x08,
  0x2f,
  0x14,
  0x40,
  0xfa,
  0x4d,
  0xc5,
  0xa8,
  0xe0,
  0x3e,
  0xe7,
  0xc9,
  0x86,
  0xad,
  0x66,
  0xba,
  0x31,
  0x31,
  0xbb,
  0x57,
  0x81,
  0x4d,
  0x14,
  0x97,
  0x93,
  0xb2,
  0x9a,
  0x84,
  0x6e,
  0xe4,
  0xa9,
  0xbc,
  0x19,
  0x16,
  0xc5,
  0x26,
  0x9f,
  0xbe,
  0x54,
  0x92,
  0xc1,
  0x19,
  0x8b,
  0xea,
  0x3a,
  0x10,
  0xd4,
  0x1f,
  0x3d,
  0x42,
  0x1c,
  0x93,
  0x69,
  0x67,
  0x53,
  0x2d,
  0x0c,
  0x57,
  0x48,
  0xcb,
  0x1d,
  0x3c,
  0x11,
  0x40,
  0xcc,
  0x6c,
  0x3d,
  0x98,
  0xdd,
  0xe4,
  0x45,
  0xaa,
  0x6e,
  0xec,
  0xd5,
  0xe8,
  0x1c,
  0xa9,
  0x19,
  0x43,
  0x18,
  0xf6,
  0x18,
  0xa0,
  0x02,
  0xa6,
  0x38,
  0x45,
  0x6e,
  0x41,
  0xbd,
  0xd5,
  0xd7,
  0xaf,
  0x87,
  0x96,
  0xf2,
  0xb7,
  0x8d,
  0x1e,
  0x22,
  0xe5,
  0x8a,
  0x83,
  0xcb,
  0x05,
  0x63,
  0xa6,
  0xed,
  0x20,
  0x8e,
  0x9f,
  0x0e,
  0x01,
  0xc2,
  0x6e,
  0xf3,
  0x54,
  0x2e,
  0x18,
  0xda,
  0xaa,
  0x8d,
  0xaf,
  0x4a,
  0xfa,
  0x98,
  0x65,
  0x0c,
  0x14,
  0x3a,
  0xdb,
  0x1c,
  0x8a,
  0x84,
  0x32,
  0x30,
  0x67,
  0x7f,
  0x17,
  0x8d,
  0xc0,
  0xb2,
  0x15,
  0x51,
  0x6c,
  0x98,
  0x11,
  0xe7,
  0x4d,
  0xc8,
  0x6c,
  0xd6,
  0xe9,
  0xfe,
  0xad,
  0x68,
  0xca,
  0xc4,
  0xbd,
  0xbf,
  0x71,
  0xf0,
  0xda,
  0x52,
  0x7c,
  0x3e,
  0x77,
  0xd2,
  0x6b,
  0x6b,
  0x21,
  0xe5,
  0x69,
  0x1a,
  0x0f,
  0xa5,
  0x08,
  0xd2,
  0x69,
  0x55,
  0x4d,
  0x16,
  0xbb,
  0x02,
  0x16,
  0xff,
  0x2e,
  0x47,
  0x33,
  0x18,
  0xb8,
  0x78,
  0x24,
  0x19,
  0x0a,
  0xe2,
  0x67,
  0x69,
  0xa0,
  0x5e,
  0x91,
  0x73,
  0x68,
  0xd9,
  0x8f,
  0xcf,
  0x69,
  0x96,
  0xf5,
  0x60,
  0x44,
  0x9d,
  0xcc,
  0x2f,
  0x17,
  0xa9,
  0x0e,
  0x31,
  0x41,
  0xe2,
  0x74,
  0xdb,
  0xe2,
  0x07,
  0x1c,
  0x9f,
  0xe5,
  0x07,
  0x49,
  0xeb,
  0x37,
  0x5a,
  0x15,
  0x02,
  0xa8,
  0x75,
  0x06,
  0x3b,
  0x02,
  0x0c,
  0xcb,
  0xfe,
  0xbd,
  0x96,
  0xe1,
  0x04,
  0x8c,
  0x77,
  0xc1,
  0x00,
  0xb3,
  0xd8,
  0x07,
  0xcd,
  0xf0,
  0x00,
  0x5d,
  0x56,
  0x25,
  0xdf,
  0x91,
  0x07,
  0x02,
  0x9c,
  0xac,
  0xe4,
  0xe6,
  0x64,
  0x04,
  0x24,
  0xcb,
  0xf4,
  0x7d,
  0x6a,
  0xd5,
  0xa5,
  0xd0,
  0x62,
  0x18,
  0x5c,
  0xd9,
  0xfe,
  0x2a,
  0x1a,
  0x6b,
  0xd9,
  0xfe,
  0xb2,
  0x34,
  0xa4,
  0xc6,
  0x6a,
  0xf1,
  0x93,
  0x90,
  0x24,
  0x32,
  0x1c,
  0xa3,
  0x10,
  0x36,
  0xb6,
  0xe7,
  0x34,
  0x2b,
  0xcc,
  0xb8,
  0xc8,
  0xfc,
  0x51,
  0xf6,
  0x1e,
  0xe3,
  0x8b,
  0xc4,
  0xed,
  0xb8,
  0x9b,
  0xd1,
  0x93,
  0x56,
  0x41,
  0xf8,
  0x9b,
  0x22,
  0x65,
  0x8b,
  0x3c,
  0x7b,
  0xc4,
  0x58,
  0xb9,
  0x4c,
  0x23,
  0x10,
  0xcf,
  0x59,
  0xcc,
  0x08,
  0xb9,
  0x95,
  0x85,
  0xc7,
  0x46,
  0xaf,
  0x59,
  0xa7,
  0x9f,
  0x27,
  0x44,
  0x9c,
  0x58,
  0x16,
  0xf2,
  0xd3,
  0x23,
  0x29,
  0x87,
  0x1c,
  0x4e,
  0x4f,
  0x6b,
  0x12,
  0x40,
  0x38,
  0xce,
  0xfa,
  0xb8,
  0x21,
  0x30,
  0x43,
  0x05,
  0xd1,
  0x35,
  0x3a,
  0xa4,
  0x3d,
  0x17,
  0x7c,
  0x99,
  0xf5,
  0xfb,
  0x48,
  0x7d,
  0x5f,
  0xfa,
  0x2b,
  0xd9,
  0x9f,
  0xcd,
  0xcc,
  0xd5,
  0x68,
  0x53,
  0x0b,
  0x51,
  0xab,
  0x61,
  0x8f,
  0xf3,
  0xce,
  0x3f,
  0x5a,
  0x3e,
  0xe5,
  0xf0,
  0x08,
  0x2f,
  0x28,
  0xac,
  0x5f,
  0x01,
  0x07,
  0x24,
  0xf1,
  0x88,
  0x73,
  0x7c,
  0xba,
  0x4e,
  0xdb,
  0x94,
  0x79,
  0xe2,
  0x1e,
  0x68,
  0x11,
  0x7e,
  0x5b,
  0xc1,
  0x40,
  0x5e,
  0xbe,
  0x13,
  0x79,
  0x44,
  0xb9,
  0x17,
  0x5f,
  0x65,
  0x40,
  0xa2,
  0xb6,
  0x13,
  0x96,
  0x45,
  0xe3,
  0x88,
  0x9c,
  0xd3,
  0x72,
  0x60,
  0xde,
  0x6e,
  0x7d,
  0x24,
  0x63,
  0x44,
  0x35,
  0xe8,
  0x2e,
  0xd1,
  0xa2,
  0xa8,
  0xf7,
  0x54,
  0xdc,
  0x40,
  0x17,
  0xe3,
  0x92,
  0xbb,
  0xe4,
  0x08,
  0x21,
  0x68,
  0x89,
  0x0f,
  0xca,
  0x69,
  0xbe,
  0xfb,
  0xdc,
  0xc5,
  0x94,
  0x52,
  0x72,
  0x73,
  0xa0,
  0xe3,
  0xa8,
  0x89,
  0xf1,
  0xc1,
  0xdc,
  0x38,
  0x03,
  0x9c,
  0xf0,
  0x4d,
  0xfa,
  0x96,
  0xb7,
  0x71,
  0x1f,
  0x0a,
  0x2b,
  0x08,
  0x1f,
  0xbe,
  0x71,
  0x35,
  0xd1,
  0xb8,
  0xd1,
  0x85,
  0x7e,
  0xac,
  0x03,
  0xad,
  0x70,
  0x0b,
  0xde,
  0xfe,
  0xcb,
  0xdd,
  0x85,
  0x6f,
  0x85,
  0xfc,
  0xf3,
  0xef,
  0xc9,
  0x1f,
  0x3f,
  0x9b,
  0x74,
  0xed,
  0xb9,
  0x93,
  0x47,
  0xaf,
  0x67,
  0x12,
  0xea,
  0xdc,
  0x69,
  0xd9,
  0x80,
  0xce,
  0x40,
  0x57,
  0xaf,
  0xdd,
  0x65,
  0x45,
  0x15,
  0xdd,
  0x40,
  0x09,
  0x53,
  0xbf,
  0x87,
  0x12,
  0x84,
  0x8a,
  0xd7,
  0x61,
  0x09,
  0x89,
  0xe5,
  0x08,
  0x83,
  0x10,
  0xc3,
  0x74,
  0x84,
  0xe6,
  0x8e,
  0xb3,
  0xaa,
  0x9e,
  0x08,
  0xcf,
  0xc9,
  0x63,
  0x97,
  0x7e,
  0x71,
  0xf4,
  0x91,
  0x9f,
  0x49,
  0x66,
  0xf6,
  0x29,
  0x17,
  0x32,
  0x9d,
  0x6f,
  0xef,
  0x3b,
  0x8e,
  0xfa,
  0x4b,
  0x79,
  0x3d,
  0x46,
  0xc4,
  0x06,
  0x9e,
  0x45,
  0x1a,
  0x7a,
  0x29,
  0x91,
  0x72,
  0xd1,
  0xdc,
  0x0a,
  0xfc,
  0x1e,
  0x15,
  0xd6,
  0x76,
  0xd2,
  0x6e,
  0x0e,
  0xd1,
  0xef,
  0x4c,
  0x8e,
  0x0f,
  0xac,
  0x02,
  0xd1,
  0x31,
  0xe5,
  0x02,
  0x6d,
  0x9a,
  0x24,
  0xf1,
  0x29,
  0xbc,
  0x48,
  0x8a,
  0x9b,
  0xff,
  0xcf,
  0x48,
  0x4d,
  0x3f,
  0x76,
  0x6b,
  0x69,
  0xff,
  0xcd,
  0x3c,
  0x4f,
  0x24,
  0x13,
  0xad,
  0x45,
  0xf0,
  0xc3,
  0xcd,
  0x60,
  0x57,
  0x42,
  0x74,
  0xad,
  0x0e,
  0x2e,
  0x2c,
  0x4e,
  0xdc,
  0x12,
  0x5b,
  0x04,
  0x3d,
  0xec,
  0x55,
  0xbe,
  0x8f,
  0x74,
  0x18,
  0xc3,
  0x06,
  0x32,
  0xe3,
  0x98,
  0x3e,
  0xe0,
  0x2a,
  0x64,
  0x9a,
  0x25,
  0x4c,
  0xb1,
  0x96,
  0x25,
  0x8c,
  0xa8,
  0x22,
  0x17,
  0xeb,
  0xaf,
  0x37,
  0xed,
  0x40,
  0x65,
  0x27,
  0xa6,
  0x17,
  0x74,
  0x7b,
  0x6f,
  0x2f,
  0xce,
  0xb9,
  0x6b,
  0xa4,
  0x0a,
  0xcb,
  0x7e,
  0x07,
  0xce,
  0xf1,
  0x77,
  0xa6,
  0xac,
  0x70,
  0x0e,
  0x20,
  0xc8,
  0xde,
  0xf2,
  0xec,
  0xe2,
  0xb6,
  0x48,
  0xe8,
  0xfb,
  0x93,
  0xe8,
  0x7b,
  0xbe,
  0x89,
  0x86,
  0xb4,
  0x5b,
  0x34,
  0x80,
  0x15,
  0x76,
  0x82,
  0x84,
  0x73,
  0x2e,
  0x10,
  0x4d,
  0xba,
  0x03,
  0x87,
  0x60,
  0x23,
  0x91,
  0x40,
  0xc7,
  0x6d,
  0x11,
  0x7a,
  0x05,
  0x69,
  0x20,
  0x72,
  0x39,
  0x70,
  0x56,
  0x49,
  0x2d,
  0x32,
  0xda,
  0x12,
  0xd8,
  0x11,
  0x03,
  0x74,
  0x3a,
  0xa6,
  0x7c,
  0xf5,
  0x64,
  0xd0,
  0x1c,
  0x30,
  0x18,
  0x3e,
  0xce,
  0x1d,
  0xd6,
  0x1d,
  0xd6,
  0x2b,
  0x1c,
  0x92,
  0xaf,
  0xbe,
  0x6c,
  0xb7,
  0x2f,
  0xec,
  0x6a,
  0xc3,
  0x44,
  0xcc,
  0xb8,
  0xb8,
  0xd9,
  0x42,
  0xcc,
  0x9d,
  0x34,
  0xfb,
  0xa8,
  0x40,
  0xa3,
  0x10,
  0x9b,
  0x94,
  0x63,
  0xf5,
  0x62,
  0x1e,
  0x90,
  0x04,
  0xe7,
  0xa5,
  0x0d,
  0xc7,
  0x70,
  0xa4,
  0x6f,
  0x3d,
  0x6e,
  0xbe,
  0xfa,
  0x57,
  0x9c,
  0x39,
  0x79,
  0x66,
  0x70,
  0x24,
  0x8f,
  0xf3,
  0x60,
  0xdc,
  0x62,
  0xa8,
  0xbe,
  0x51,
  0xf6,
  0x84,
  0xcf,
  0xad,
  0xd6,
  0x64,
  0x4f,
  0x75,
  0x26,
  0x70,
  0x85,
  0x31,
  0x32,
  0xdb,
  0xa1,
  0xb5,
  0x4e,
  0x34,
  0x87,
  0x45,
  0x46,
  0x6c,
  0x66,
  0x45,
  0x64,
  0xfa,
  0x42,
  0x2a,
  0x96,
  0xd4,
  0x26,
  0x53,
  0x51,
  0x1d,
  0x26,
  0xea,
  0x46,
  0xb9,
  0xd5,
  0x94,
  0x9f,
  0xdd,
  0x37,
  0x05,
  0x7d,
  0xcd,
  0x19,
  0x5a,
  0xde,
  0x87,
  0x9e,
  0x85,
  0x66,
  0x67,
  0xbe,
  0x76,
  0x25,
  0x13,
  0xb2,
  0x82,
  0x1b,
  0xf4,
  0xa5,
  0xea,
  0xf2,
  0x81,
  0x81,
  0x12,
  0x93,
  0x3a,
  0xfb,
  0xa6,
  0xf7,
  0x2b,
  0x21,
  0x60,
  0x21,
  0x76,
  0x61,
  0x59,
  0x31,
  0x2b,
  0xa8,
  0xb2,
  0xec,
  0xb3,
  0xa6,
  0x44,
  0x29,
  0x28,
  0x38,
  0x40,
  0x2c,
  0x88,
  0x9e,
  0xa8,
  0xee,
  0x14,
  0x10,
  0x0b,
  0x0e,
  0x65,
  0xbb,
  0x5c,
  0x6c,
  0xea,
  0xab,
  0x22,
  0x29,
  0xc9,
  0xaa,
  0xb4,
  0x5a,
  0x85,
  0x76,
  0x26,
  0x5e,
  0x51,
  0x48,
  0x4d,
  0x26,
  0x19,
  0x3b,
  0xf6,
  0x79,
  0xd5,
  0x10,
  0xa7,
  0x87,
  0x7a,
  0xeb,
  0x14,
  0xac,
  0x41,
  0x7a,
  0xd2,
  0x86,
  0xa1,
  0xb6,
  0x15,
  0x55,
  0xea,
  0xc5,
  0x9c,
  0xec,
  0x50,
  0x16,
  0x91,
  0x53,
  0x79,
  0xf3,
  0x23,
  0xe2,
  0x68,
  0x4e,
  0xa9,
  0x27,
  0x3d,
  0x97,
  0xd2,
  0xd5,
  0xa0,
  0xe4,
  0xa5,
  0x86,
  0x54,
  0x6e,
  0x91,
  0x74,
  0x0e,
  0x11,
  0x70,
  0xbb,
  0x47,
  0xfe,
  0x52,
  0x42,
  0xc3,
  0x28,
  0x8e,
  0x99,
  0xf8,
  0x1e,
  0xee,
  0xd0,
  0x20,
  0x08,
  0x25,
  0x07,
  0x77,
  0x11,
  0xc3,
  0x87,
  0x5e,
  0x6a,
  0x7c,
  0x08,
  0xa9,
  0x78,
  0x9b,
  0x00,
  0x0e,
  0x61,
  0x3d,
  0x18,
  0x1f,
  0x78,
  0x32,
  0x7a,
  0xfb,
  0xdc,
  0x3c,
  0x99,
  0x28,
  0xc3,
  0x65,
  0x03,
  0x6c,
  0x92,
  0x2d,
  0x78,
  0x1b,
  0xa1,
  0x4c,
  0xe9,
  0x22,
  0x27,
  0xde,
  0xee,
  0x2e,
  0xa5,
  0x85,
  0x18,
  0x4c,
  0x8a,
  0x9c,
  0x30,
  0xd8,
  0xf2,
  0x65,
  0xd0,
  0x4a,
  0x45,
  0x04,
  0xa7,
  0x8c,
  0x28,
  0xd7,
  0xee,
  0x39,
  0xea,
  0xcb,
  0xca,
  0x08,
  0xe5,
  0xac,
  0xcf,
  0xe1,
  0xbc,
  0x25,
  0xb8,
  0xc3,
  0xc5,
  0x74,
  0x8c,
  0x41,
  0x9d,
  0xc0,
  0x5d,
  0xbb,
  0xac,
  0x5b,
  0x58,
  0x0d,
  0xe3,
  0x1e,
  0xde,
  0x68,
  0x95,
  0x8f,
  0xf3,
  0x5f,
  0x6e,
  0x87,
  0x6c,
  0x1c,
  0xf8,
  0x94,
  0xf4,
  0x7d,
  0xa8,
  0xc7,
  0x8e,
  0x6b,
  0xbc,
  0xd6,
  0x08,
  0xa7,
  0x1c,
  0x3e,
  0xa5,
  0xb1,
  0xce,
  0x14,
  0xed,
  0xa0,
  0xae,
  0xca,
  0xea,
  0x0b,
  0xe1,
  0x96,
  0x40,
  0x93,
  0xa4,
  0xba,
  0xe2,
  0x5d,
  0x59,
  0x0e,
  0xe7,
  0x24,
  0x5b,
  0x44,
  0x5c,
  0x6c,
  0x09,
  0xd4,
  0xdf,
  0xd9,
  0x28,
  0x3e,
  0x03,
  0xe2,
  0x88,
  0x35,
  0x32,
  0x6c,
  0x21,
  0x3b,
  0x51,
  0xd7,
  0x05,
  0x26,
  0x37,
  0xb4,
  0xf8,
  0xf8,
  0x76,
  0x13,
  0xed,
  0x66,
  0x83,
  0xe8,
  0xf2,
  0x56,
  0xa1,
  0x91,
  0xbc,
  0x85,
  0xc5,
  0x9c,
  0xad,
  0xbb,
  0x7f,
  0xfe,
  0x5b,
  0xc3,
  0xf9,
  0x3f,
  0xc8,
  0x82,
  0xb9,
  0x63,
  0x62,
  0xa0,
  0x7d,
  0xc2,
  0xa6,
  0x09,
  0x9a,
  0x15,
  0x5f,
  0x1f,
  0x1c,
  0x6b,
  0x27,
  0xfb,
  0x20,
  0xcd,
  0x46,
  0xb7,
  0x04,
  0xf3,
  0xed,
  0x4a,
  0x13,
  0x98,
  0x44,
  0x26,
  0xc4,
  0x07,
  0x28,
  0xaa,
  0xe4,
  0xd2,
  0xaf,
  0xa5,
  0x14,
  0x8f,
  0x97,
  0x6e,
  0x0a,
  0xf2,
  0xfe,
  0xbf,
  0x08,
  0xbe,
  0x29,
  0x50,
  0xd3,
  0x63,
  0xe5,
  0x1b,
  0xf9,
  0x58,
  0xc2,
  0x93,
  0x24,
  0x2a,
  0xad,
  0x0e,
  0xb3,
  0x93,
  0x4e,
  0xdc,
  0x89,
  0xe3,
  0xc1,
  0x9e,
  0x43,
  0x2e,
  0xeb,
  0xb8,
  0x7f,
  0x43,
  0x64,
  0x02,
  0x30,
  0x94,
  0x94,
  0x0c,
  0xeb,
  0xf4,
  0xc8,
  0x13,
  0xeb,
  0x77,
  0x0b,
  0x48,
  0x1a,
  0x79,
  0x41,
  0x5a,
  0xd2,
  0x3f,
  0xa9,
  0x4d,
  0x84,
  0x2e,
  0x74,
  0x0c,
  0xc5,
  0x98,
  0x26,
  0x5e,
  0xcf,
  0x01,
  0xc9,
  0x06,
  0xac,
  0xde,
  0xc9,
  0xe3,
  0xc8,
  0xd3,
  0x21,
  0x37,
  0x7d,
  0x75,
  0xba,
  0x06,
  0xfb,
  0xf7,
  0x49,
  0x50,
  0x2e,
  0xb5,
  0xaa,
  0x8a,
  0x8f,
  0xbe,
  0x72,
  0xcb,
  0x9c,
  0x88,
  0x02,
  0x9b,
  0x28,
  0xe1,
  0x7a,
  0xfd,
  0xb5,
  0x62,
  0x44,
  0x9f,
  0xde,
  0xdf,
  0x05,
  0x32,
  0xb0,
  0x19,
  0x0b,
  0x56,
  0x46,
  0x2b,
  0x9f,
  0x2a,
  0x95,
  0x85,
  0xf5,
  0x40,
  0x6f,
  0x07,
  0x07,
  0xae,
  0x88,
  0x11,
  0xf9,
  0xb7,
  0x19,
  0x66,
  0x5e,
  0xc3,
  0x55,
  0x57,
  0x77,
  0x8e,
  0xb1,
  0xcb,
  0x9f,
  0xaa,
  0xd1,
  0xd2,
  0x2f,
  0xfd,
  0xe3,
  0xf6,
  0xae,
  0x2c,
  0xa2,
  0x6f,
  0xdc,
  0xd3,
  0x4f,
  0xcf,
  0xe6,
  0xdd,
  0x06,
  0xd5,
  0x11,
  0x8c,
  0xf8,
  0xc3,
  0xe3,
  0xf3,
  0xe3,
  0x48,
  0x68,
  0x40,
  0x8b,
  0x95,
  0x57,
  0xa0,
  0x43,
  0x1b,
  0x7e,
  0xdc,
  0x24,
  0x30,
  0xc0,
  0x43,
  0x7f,
  0xf7,
  0x81,
  0xe4,
  0x3e,
  0x37,
  0xe8,
  0x84,
  0x8d,
  0xbc,
  0x76,
  0xa2,
  0xa5,
  0x43,
  0x5f,
  0x6e,
  0xb1,
  0x58,
  0x37,
  0x87,
  0x07,
  0xb4,
  0xc5,
  0xbd,
  0xd5,
  0x0a,
  0x8c,
  0x03,
  0x95,
  0x05,
  0xde,
  0x47,
  0x19,
  0xda,
  0x01,
  0xb6,
  0x08,
  0x72,
  0x34,
  0x5e,
  0xa1,
  0x5f,
  0x07,
  0xae,
  0xaf,
  0xe5,
  0xf1,
  0xda,
  0x26,
  0x6d,
  0xf8,
  0xc2,
  0x50,
  0x1e,
  0x80,
  0xbd,
  0x7b,
  0x00,
  0xd4,
  0x8f,
  0x2e,
  0x42,
  0x80,
  0xe1,
  0xbe,
  0x7b,
  0x61,
  0x56,
  0x1c,
  0x63,
  0x3f,
  0xa3,
  0xab,
  0xaf,
  0xde,
  0x79,
  0x1e,
  0x71,
  0xfb,
  0xc9,
  0x30,
  0x5c,
  0x55,
  0xf4,
  0x5f,
  0x93,
  0xa9,
  0xa0,
  0x3a,
  0x4c,
  0x06,
  0x41,
  0xfa,
  0xfd,
  0x17,
  0x9f,
  0xc7,
  0x5a,
  0xe5,
  0x0f,
  0x7c,
  0xe3,
  0x2b,
  0x2e,
  0xd3,
  0x63,
  0xda,
  0x68,
  0x8b,
  0xbe,
  0x09,
  0xea,
  0x36,
  0x95,
  0x43,
  0x61,
  0xff,
  0x7c,
  0x46,
  0x38,
  0xb8,
  0xc3,
  0xda,
  0x8f,
  0xae,
  0x72,
  0x31,
  0x34,
  0xe8,
  0xdd,
  0xec,
  0x1b,
  0x27,
  0x79,
  0x7a,
  0x2f,
  0x9e,
  0xbf,
  0x2b,
  0x08,
  0xa4,
  0xdf,
  0x79,
  0x9b,
  0xdb,
  0x68,
  0xc3,
  0x54,
  0xe8,
  0x66,
  0xd4,
  0x38,
  0xf4,
  0x27,
  0x2d,
  0x85,
  0x15,
  0xef,
  0x02,
  0xf9,
  0x02,
  0xdd,
  0xf9,
  0x3f,
  0x7f,
  0x52,
  0x9a,
  0xd7,
  0x5e,
  0x55,
  0x17,
  0x91,
  0x69,
  0x1f,
  0x8a,
  0x52,
  0xa8,
  0x20,
  0xf6,
  0x8c,
  0x36,
  0x4c,
  0xbc,
  0xcf,
  0x76,
  0xae,
  0xc9,
  0x47,
  0xfa,
  0xbb,
  0xfe,
  0x9b,
  0xa6,
  0xbf,
  0x78,
  0x30,
  0xe9,
  0x5b,
  0x3e,
  0xe9,
  0x26,
  0x74,
  0x58,
  0xe5,
  0x90,
  0xea,
  0xd2,
  0xd5,
  0x77,
  0x16,
  0x92,
  0xd2,
  0x02,
  0x4f,
  0x05,
  0x57,
  0x4b,
  0x5f,
  0xaa,
  0x4e,
  0x4a,
  0x7d,
  0xdf,
  0x7f,
  0xa4,
  0xf6,
  0x0d,
  0x41,
  0xf2,
  0xf0,
  0xa0,
  0x52,
  0xdf,
  0xe1,
  0x5b,
  0x6a,
  0x92,
  0x6b,
  0xcb,
  0x2f,
  0x7f,
  0x13,
  0xcf,
  0x00,
  0x51,
  0xdb,
  0x92,
  0x76,
  0x8e,
  0x67,
  0x73,
  0x30,
  0xb1,
  0xaf,
  0xb7,
  0x42,
  0x34,
  0xf5,
  0xa0,
  0xf5,
  0x61,
  0xcf,
  0x24,
  0xca,
  0x40,
  0xf9,
  0x54,
  0xef,
  0x3c,
  0xb2,
  0x1f,
  0x95,
  0xa5,
  0xf7,
  0xd1,
  0xee,
  0xf7,
  0x24,
  0x8a,
  0x40,
  0x73,
  0x97,
  0xc7,
  0x51,
  0x49,
  0x31,
  0xd2,
  0x85,
  0xe9,
  0x9e,
  0x66,
  0xf4,
  0x02,
  0x87,
  0xc7,
  0x6d,
  0x15,
  0xc2,
  0xd9,
  0x4e,
  0x7f,
  0xfc,
  0xc6,
  0xad,
  0x4c,
  0x27,
  0x60,
  0x2d,
  0xbc,
  0x26,
  0x18,
  0x82,
  0x7c,
  0xa7,
  0x7a,
  0x3a,
  0xc5,
  0xde,
  0x79,
  0x7a,
  0xcf,
  0xf8,
  0xf5,
  0x9a,
  0x59,
  0xcd,
  0xad,
  0x94,
  0xb7,
  0x30,
  0x1e,
  0x93,
  0x5d,
  0x1a,
  0x83,
  0x24,
  0x80,
  0x95,
  0xd1,
  0x67,
  0x22,
  0xea,
  0x24,
  0x4d,
  0x0c,
  0x40,
  0x1f,
  0x26,
  0x94,
  0x32,
  0xf1,
  0xde,
  0xc0,
  0xd4,
  0x94,
  0xf1,
  0x55,
  0xdb,
  0x39,
  0x43,
  0xa1,
  0xf0,
  0xa7,
  0x99,
  0xc3,
  0x24,
  0xfe,
  0x70,
  0x37,
  0x6c,
  0x6a,
  0xe0,
  0x51,
  0x64,
  0x10,
  0x86,
  0xf1,
  0xb9,
  0x21,
  0xca,
  0x4a,
  0xa6,
  0xa7,
  0xf5,
  0xd0,
  0xcc,
  0xb4,
  0xa3,
  0xbb,
  0x7a,
  0xe2,
  0xfb,
  0x96,
  0xaa,
  0x2e,
  0x51,
  0x91,
  0x0a,
  0x42,
  0x08,
  0xf7,
  0x9e,
  0x72,
  0x46,
  0xc7,
  0x28,
  0x58,
  0xb7,
  0x56,
  0xd4,
  0x87,
  0x9e,
  0x1d,
  0xd6,
  0x0f,
  0x9a,
  0x94,
  0x85,
  0x4a,
  0x92,
  0x2e,
  0xa3,
  0xb2,
  0x47,
  0x24,
  0xf0,
  0x67,
  0x28,
  0x22,
  0x6b,
  0xc1,
  0xbd,
  0x83,
  0x23,
  0x1e,
  0xa9,
  0x11,
  0x54,
  0xde,
  0xb9,
  0x7f,
  0xde,
  0x27,
  0xec,
  0x39,
  0x90,
  0x9b,
  0xfd,
  0x80,
  0xfc,
  0xa2,
  0x6a,
  0x16,
  0xec,
  0x49,
  0x4a,
  0xa3,
  0x81,
  0x72,
  0xcc,
  0x84,
  0x59,
  0xd6,
  0xd0,
  0xa0,
  0x82,
  0xa2,
  0x9b,
  0xa4,
  0xcd,
  0x22,
  0xd2,
  0x31,
  0x87,
  0xe4,
  0xc6,
  0xd3,
  0xfc,
  0x6b,
  0xd5,
  0xa5,
  0xdc,
  0x7e,
  0x82,
  0xcb,
  0xc2,
  0x60,
  0x9f,
  0x93,
  0xbd,
  0x58,
  0xf3,
  0x94,
  0x43,
  0xd2,
  0x5c,
  0x58,
  0x17,
  0x99,
  0xc9,
  0xbf,
  0x6b,
  0x4d,
  0x33,
  0xc1,
  0x69,
  0xd3,
  0x1b,
  0x71,
  0x86,
  0x69,
  0xec,
  0x44,
  0x55,
  0xe7,
  0x16,
  0x60,
  0x2d,
  0x70,
  0xe0,
  0xc1,
  0xab,
  0xec,
  0x19,
  0x06,
  0xbe,
  0xbf,
  0x8a,
  0x4a,
  0x79,
  0x98,
  0x2d,
  0xad,
  0xff,
  0x8d,
  0x9e,
  0x48,
  0x7e,
  0x06,
  0xeb,
  0x45,
  0x30,
  0x64,
  0x26,
  0x67,
  0x90,
  0x5c,
  0x4d,
  0x00,
  0x90,
  0x44,
  0x5c,
  0x08,
  0xb3,
  0x88,
  0xa2,
  0xc9,
  0x8f,
  0xca,
  0xed,
  0x1d,
  0xdd,
  0x3a,
  0x9c,
  0x91,
  0xf8,
  0xa4,
  0x08,
  0xe6,
  0x41,
  0xc9,
  0xe2,
  0xce,
  0x70,
  0xc0,
  0x46,
  0x4b,
  0x05,
  0xe4,
  0x84,
  0xe6,
  0xa1,
  0x70,
  0xb1,
  0xe4,
  0xd6,
  0x88,
  0xca,
  0x87,
  0x15,
  0x58,
  0x14,
  0x12,
  0x14,
  0x7d,
  0xe2,
  0xa2,
  0x68,
  0xad,
  0xc8,
  0xcd,
  0x11,
  0xc1,
  0x33,
  0xd2,
  0xfb,
  0x08,
  0x6b,
  0x94,
  0x73,
  0x7a,
  0x0b,
  0x2f,
  0x32,
  0xfb,
  0x5b,
  0xa0,
  0xa7,
  0x7b,
  0x20,
  0xfd,
  0xfb,
  0xd8,
  0xef,
  0x6e,
  0x4f,
  0xee,
  0xf8,
  0x79,
  0xd6,
  0xdf,
  0xa4,
  0x4e,
  0x39,
  0xfa,
  0x20,
  0xa6,
  0xbf,
  0xc5,
  0xf3,
  0xbb,
  0xde,
  0xf9,
  0x25,
  0x58,
  0xb8,
  0xa3,
  0x6f,
  0x48,
  0xea,
  0x89,
  0xb1,
  0xde,
  0xd9,
  0x18,
  0x7f,
  0x7a,
  0x7b,
  0x94,
  0xcb,
  0xf7,
  0xa0,
  0xa5,
  0x9a,
  0x81,
  0x27,
  0x5a,
  0xaf,
  0xfd,
  0x3d,
  0x91,
  0xd9,
  0xc4,
  0x9f,
  0x10,
  0xa6,
  0x6b,
  0x0c,
  0x71,
  0x92,
  0x21,
  0x6e,
  0x02,
  0xc7,
  0x1c,
  0xfc,
  0x68,
  0xf0,
  0x78,
  0x9c,
  0xdf,
  0x7e,
  0x56,
  0x0f,
  0xca,
  0x61,
  0x3f,
  0x17,
  0xe4,
  0x5d,
  0xc7,
  0x46,
  0x03,
  0x2f,
  0x1b,
  0xce,
  0x35,
  0x5d,
  0x4f,
  0xb6,
  0x0d,
  0xb5,
  0xf4,
  0x14,
  0xdf,
  0x42,
  0x53,
  0xbf,
  0x81,
  0x83,
  0x55,
  0x17,
  0x5c,
  0xac,
  0x8d,
  0xa2,
  0x6b,
  0xe6,
  0xc6,
  0x5b,
  0x3e,
  0x47,
  0x81,
  0xef,
  0x74,
  0x2c,
  0x66,
  0x28,
  0xbf,
  0x41,
  0x70,
  0x2b,
  0x65,
  0x36,
  0x2c,
  0xfc,
  0x5b,
  0xb4,
  0x98,
  0x0d,
  0x31,
  0xcc,
  0xe0,
  0xf8,
  0x16,
  0x8d,
  0xbf,
  0x73,
  0x2f,
  0xec,
  0xc5,
  0xc4,
  0x95,
  0xcc,
  0xa6,
  0xe3,
  0xee,
  0xda,
  0x8b,
  0x24,
  0x0f,
  0x29,
  0x44,
  0x56,
  0x37,
  0xd4,
  0x32,
  0x8b,
  0x61,
  0xb1,
  0x0e,
  0x5c,
  0x80,
  0xa2,
  0xf5,
  0xd9,
  0x01,
  0xd2,
  0x59,
  0x12,
  0xe5,
  0x93,
  0xdd,
  0xb7,
  0xfe,
  0xd7,
  0xb5,
  0xd7,
  0xad,
  0xaf,
  0x0d,
  0x76,
  0xec,
  0x03,
  0x40,
  0x83,
  0x57,
  0x1e,
  0x3a,
  0x25,
  0x0c,
  0xce,
  0x56,
  0xf5,
  0xfb,
  0xbe,
  0x54,
  0x6e,
  0xab,
  0x96,
  0x90,
  0xf4,
  0xa6,
  0x62,
  0x45,
  0x0b,
  0xd9,
  0x50,
  0xdf,
  0x91,
  0x2c,
  0x44,
  0xe5,
  0x23,
  0x19,
  0x7b,
  0x3f,
  0x08,
  0x18,
  0xe1,
  0xa4,
  0xac,
  0x20,
  0x58,
  0xe2,
  0x61,
  0xf4,
  0x86,
  0x75,
  0x28,
  0x1f,
  0x66,
  0x15,
  0x63,
  0x25,
  0x8f,
  0x8d,
  0x34,
  0x8c,
  0x9b,
  0xbc,
  0x6c,
  0xac,
  0x26,
  0xa8,
  0xb5,
  0xb6,
  0x0c,
  0x2a,
  0xa3,
  0xf2,
  0x26,
  0x35,
  0x00,
  0x20,
  0x5c,
  0x12,
  0x9c,
  0x94,
  0xe2,
  0x2b,
  0xc0,
  0x4f,
  0xae,
  0x6d,
  0xe2,
  0xd9,
  0x42,
  0x99,
  0x75,
  0xc4,
  0x07,
  0x97,
  0x8e,
  0x63,
  0x54,
  0xa2,
  0xac,
  0x90,
  0xdb,
  0x08,
  0x3a,
  0xd6,
  0x9a,
  0x41,
  0xfe,
  0x1f,
  0x44,
  0x15,
  0xe0,
  0x4f,
  0xfe,
  0xe3,
  0xee,
  0x8a,
  0x6d,
  0xf3,
  0x3a,
  0xa1,
  0x85,
  0x18,
  0x09,
  0xda,
  0x86,
  0x34,
  0x3a,
  0x51,
  0x2d,
  0x1c,
  0xa9,
  0x1f,
  0x17,
  0x8f,
  0x5a,
  0x14,
  0x8b,
  0x8a,
  0x68,
  0x60,
  0xac,
  0x1a,
  0x52,
  0x74,
  0x36,
  0xc1,
  0xa4,
  0x84,
  0xc4,
  0x1e,
  0x7d,
  0x17,
  0x14,
  0xd3,
  0x85,
  0x73,
  0x96,
  0xfc,
  0x70,
  0x23,
  0x0b,
  0x5a,
  0x5a,
  0xc1,
  0xae,
  0x4c,
  0xd6,
  0xca,
  0xfc,
  0x82,
  0x14,
  0x7e,
  0xf0,
  0x46,
  0x27,
  0xcd,
  0x27,
  0xf9,
  0x62,
  0xa0,
  0x58,
  0x5d,
  0x36,
  0x58,
  0x46,
  0x58,
  0xca,
  0x1e,
  0xc5,
  0xe9,
  0x55,
  0xc4,
  0x55,
  0xcc,
  0xfc,
  0x7c,
  0x44,
  0x6c,
  0xe2,
  0xa8,
  0xb8,
  0xb0,
  0x6e,
  0xf0,
  0x67,
  0x9b,
  0xb7,
  0x24,
  0x8f,
  0xd7,
  0x4e,
  0x0f,
  0x60,
  0x45,
  0xb4,
  0x47,
  0x5e,
  0x51,
  0x80,
  0xc8,
  0xb7,
  0x95,
  0xbb,
  0xbd,
  0x56,
  0x11,
  0x40,
  0xaf,
  0xd0,
  0xae,
  0x6c,
  0xb3,
  0x5c,
  0x95,
  0xf3,
  0x51,
  0xcb,
  0x12,
  0x94,
  0x11,
  0x7a,
  0xec,
  0xeb,
  0xfa,
  0x96,
  0x49,
  0x8b,
  0x8c,
  0x50,
  0x68,
  0x42,
  0x63,
  0xee,
  0xa8,
  0xed,
  0xb3,
  0x2e,
  0x47,
  0xc1,
  0x18,
  0xf9,
  0x44,
  0x31,
  0xb0,
  0x6b,
  0x52,
  0x6f,
  0x12,
  0xb1,
  0x38,
  0xd9,
  0x8c,
  0xcc,
  0xd8,
  0x5a,
  0x04,
  0x25,
  0x9b,
  0xf9,
  0x9e,
  0x9f,
  0xbd,
  0x66,
  0x2f,
  0xc3,
  0x61,
  0x21,
  0x45,
  0xf1,
  0x95,
  0xb3,
  0x8e,
  0xfb,
  0xec,
  0x2f,
  0x16,
  0xfb,
  0x01,
  0x03,
  0x75,
  0x64,
  0x50,
  0xe7,
  0xaa,
  0x24,
  0x6c,
  0x19,
  0x7f,
  0x1e,
  0x82,
  0x7b,
  0x4d,
  0x2b,
  0x6d,
  0x5c,
  0xd0,
  0x9d,
  0x34,
  0x4e,
  0x46,
  0x69,
  0x7b,
  0xef,
  0x48,
  0x84,
  0x31,
  0x5d,
  0x2e,
  0x80,
  0x57,
  0x76,
  0x3b,
  0xcb,
  0xe4,
  0x22,
  0x5c,
  0x0d,
  0x74,
  0xed,
  0x14,
  0xe5,
  0xcf,
  0x51,
  0x5c,
  0x14,
  0xc8,
  0xfb,
  0x77,
  0x7e,
  0xdb,
  0x19,
  0xb4,
  0xcf,
  0xeb,
  0xd9,
  0x02,
  0xec,
  0xea,
  0x24,
  0x8b,
  0x28,
  0x36,
  0xe4,
  0x04,
  0xd5,
  0x30,
  0xd5,
  0x04,
  0x76,
  0x61,
  0x6d,
  0xc8,
  0x4c,
  0xf2,
  0x06,
  0x40,
  0xa2,
  0xfd,
  0x72,
  0xb2,
  0xa0,
  0xc2,
  0xe7,
  0x60,
  0xc9,
  0x0d,
  0xd8,
  0xc8,
  0xc9,
  0x57,
  0xbb,
  0xab,
  0x1a,
  0x4b,
  0xd6,
  0x5b,
  0x79,
  0x82,
  0x4f,
  0xb2,
  0x3b,
  0xa3,
  0x2e,
  0x0c,
  0xb6,
  0xa9,
  0xce,
  0x70,
  0xab,
  0x15,
  0x94,
  0x8b,
  0xfb,
  0x8d,
  0xe3,
  0x22,
  0xcc,
  0xa2,
  0xa2,
  0x47,
  0x6a,
  0xfe,
  0x1e,
  0x31,
  0x2a,
  0x51,
  0xa5,
  0x07,
  0x74,
  0x65,
  0xd8,
  0x1a,
  0xe2,
  0xa5,
  0xa0,
  0xf1,
  0xde,
  0xf8,
  0xe2,
  0x70,
  0x46,
  0x4f,
  0xb0,
  0xfa,
  0x40,
  0xcd,
  0x76,
  0x7d,
  0x24,
  0x75,
  0x43,
  0x24,
  0x58,
  0xf2,
  0x12,
  0xec,
  0x72,
  0x27,
  0x53,
  0x38,
  0x55,
  0x8a,
  0x95,
  0x79,
  0x1e,
  0x99,
  0xcd,
  0x80,
  0x5c,
  0xc8,
  0x79,
  0xb1,
  0xf9,
  0x89,
  0xe3,
  0x74,
  0x5a,
  0xf0,
  0xc0,
  0xc0,
  0xbb,
  0x48,
  0x00,
  0x18,
  0x4d,
  0xea,
  0x6e,
  0xed,
  0xd3,
  0x53,
  0x0c,
  0xec,
  0xd2,
  0xfb,
  0xea,
  0x75,
  0x0d,
  0x5e,
  0xf4,
  0xff,
  0xdd,
  0xfa,
  0x36,
  0x5e,
  0x81,
  0x7d,
  0x27,
  0x4f,
  0x3b,
  0x83,
  0x0e,
  0x60,
  0xee,
  0x09,
  0xd9,
  0x0e,
  0xe7,
  0x27,
  0xec,
  0x84,
  0x68,
  0x65,
  0xb2,
  0xa0,
  0x11,
  0xe4,
  0x78,
  0x68,
  0x0e,
  0x5f,
  0xac,
  0xcf,
  0x8a,
  0xfb,
  0xcf,
  0xc3,
  0xd1,
  0xcc,
  0xa7,
  0x1f,
  0xd6,
  0xba,
  0x9e,
  0x36,
  0xa4,
  0x93,
  0xce,
  0x90,
  0xdf,
  0x29,
  0x0e,
  0xe7,
  0x4f,
  0x23,
  0x2e,
  0xd9,
  0x59,
  0x5f,
  0xbf,
  0x74,
  0xc7,
  0x25,
  0xe1,
  0x0a,
  0x72,
  0x86,
  0xa8,
  0xe5,
  0x13,
  0x93,
  0xa1,
  0xc2,
  0xf4,
  0x58,
  0xb2,
  0xc0,
  0x1c,
  0x9c,
  0x99,
  0x32,
  0x83,
  0xd7,
  0x9d,
  0xb3,
  0x22,
  0x42,
  0xc4,
  0x1c,
  0xe9,
  0xc2,
  0x92,
  0x6e,
  0x21,
  0xe8,
  0xf0,
  0xa9,
  0x81,
  0xfb,
  0x03,
  0x07,
  0x54,
  0x60,
  0x73,
  0x8e,
  0xc7,
  0x2b,
  0x2f,
  0x0e,
  0x96,
  0xd2,
  0xdb,
  0xff,
  0x27,
  0x65,
  0x3d,
  0x08,
  0x71,
  0xb4,
  0x14,
  0x19,
  0xde,
  0xc2,
  0x85,
  0xa5,
  0x7a,
  0xe3,
  0xa6,
  0xcb,
  0xdc,
  0xf3,
  0x2f,
  0x2f,
  0x27,
  0x41,
  0xe3,
  0x92,
  0xf6,
  0xf3,
  0xd6,
  0x57,
  0x26,
  0x26,
  0xe9,
  0xd8,
  0xf1,
  0x54,
  0x9c,
  0x33,
  0x4c,
  0xa7,
  0xbc,
  0x58,
  0x44,
  0xb4,
  0xc8,
  0x8c,
  0x31,
  0x5a,
  0x79,
  0xb8,
  0xd9,
  0xbf,
  0x9c,
  0xe7,
  0xfe,
  0xfb,
  0x74,
  0x63,
  0xf4,
  0x1a,
  0xfc,
  0x0d,
  0x5a,
  0xf8,
  0x86,
  0xec,
  0xcf,
  0x0f,
  0x4b,
  0xa4,
  0xf3,
  0x92,
  0xdc,
  0x04,
  0x9f,
  0x87,
  0xa8,
  0xa5,
  0x0a,
  0x39,
  0x8d,
  0xa3,
  0xff,
  0x5a,
  0x8b,
  0x15,
  0x29,
  0x80,
  0x9e,
  0x03,
  0x0f,
  0xec,
  0xb3,
  0x2f,
  0x59,
  0xc7,
  0x4e,
  0x99,
  0x35,
  0xc3,
  0x6c,
  0x23,
  0x97,
  0xc5,
  0x22,
  0x9e,
  0x0c,
  0x5e,
  0x52,
  0xce,
  0x14,
  0xe6,
  0x24,
  0x00,
  0x52,
  0x9b,
  0xa2,
  0x2e,
  0x99,
  0x30,
  0xa4,
  0x5f,
  0xae,
  0x49,
  0xcb,
  0x09,
  0x43,
  0xe8,
  0x85,
  0xad,
  0xae,
  0xa6,
  0xd1,
  0x88,
  0xbe,
  0x79,
  0x5a,
  0x7d,
  0x4f,
  0x51,
  0x3d,
  0x6c,
  0xce,
  0xf7,
  0xc9,
  0x75,
  0xa3,
  0xb4,
  0x3d,
  0xe1,
  0x8b,
  0xc0,
  0x43,
  0x1e,
  0x4d,
  0x4c,
  0x17,
  0x2e,
  0x39,
  0xbe,
  0xb4,
  0x9d,
  0x4a,
  0x71,
  0x4a,
  0x44,
  0xa0,
  0xd9,
  0x59,
  0xe5,
  0x5e,
  0x12,
  0x39,
  0xf9,
  0x13,
  0x51,
  0xd4,
  0xaa,
  0x44,
  0x6a,
  0xe7,
  0xc3,
  0x4c,
  0xf0,
  0x6f,
  0xe1,
  0x32,
  0x89,
  0x0f,
  0x1f,
  0x6b,
  0xc9,
  0x45,
  0x19,
  0xdb,
  0x4c,
  0x0c,
  0xbc,
  0x1a,
  0x83,
  0xd8,
  0x07,
  0x31,
  0x53,
  0x7c,
  0xe1,
  0x88,
  0xc2,
  0x28,
  0xa3,
  0xda,
  0x9f,
  0xbd,
  0x30,
  0x5a,
  0x62,
  0xbb,
  0xa9,
  0x3d,
  0x9b,
  0x1b,
  0x43,
  0x7b,
  0x28,
  0x60,
  0x67,
  0x99,
  0x71,
  0x13,
  0x6f,
  0xe8,
  0x62,
  0x4e,
  0xa7,
  0x71,
  0xc6,
  0x18,
  0x02,
  0x6d,
  0x45,
  0x31,
  0xec,
  0x00,
  0x29,
  0x72,
  0xcf,
  0x45,
  0x7c,
  0x25,
  0x63,
  0xaf,
  0x1a,
  0x99,
  0x62,
  0xbf,
  0x74,
  0x7f,
  0x80,
  0x96,
  0x6f,
  0x1a,
  0x9c,
  0xe4,
  0xbb,
  0xfd,
  0x7f,
  0x84,
  0xc5,
  0xf8,
  0x32,
  0xcf,
  0x4e,
  0xb4,
  0xcb,
  0x12,
  0xa5,
  0x9b,
  0x37,
  0x2e,
  0x45,
  0x8b,
  0xdb,
  0x40,
  0x41,
  0xef,
  0x9f,
  0x1a,
  0xa9,
  0x03,
  0xb3,
  0xc3,
  0x18,
  0xfa,
  0x65,
  0x39,
  0xc3,
  0x98,
  0xc7,
  0xa2,
  0x2f,
  0x76,
  0x03,
  0xa8,
  0x7b,
  0x57,
  0xd3,
  0xda,
  0x77,
  0x5f,
  0x3a,
  0xc7,
  0x75,
  0xc0,
  0xff,
  0x39,
  0xfd,
  0x05,
  0x18,
  0x02,
  0x94,
  0xde,
  0xc6,
  0x24,
  0xb0,
  0x8f,
  0x52,
  0x7e,
  0x5f,
  0x1a,
  0x5a,
  0xab,
  0x0e,
  0x0d,
  0x51,
  0xf7,
  0x53,
  0x3a,
  0x89,
  0x85,
  0x38,
  0x52,
  0x97,
  0x27,
  0xef,
  0x4a,
  0xe1,
  0x6c,
  0xcf,
  0x63,
  0x02,
  0xfc,
  0x53,
  0x19,
  0xae,
  0x18,
  0xa2,
  0xc0,
  0x1f,
  0x8d,
  0xd3,
  0xeb,
  0xc1,
  0xe5,
  0xf5,
  0x11,
  0xda,
  0x38,
  0x27,
  0x9b,
  0xbf,
  0xb9,
  0x33,
  0xe2,
  0xf1,
  0x4e,
  0xa7,
  0xd8,
  0xa8,
  0x80,
  0x17,
  0x3a,
  0x38,
  0x1b,
  0xe3,
  0xb2,
  0xb9,
  0x40,
  0xe8,
  0xdf,
  0xff,
  0x15,
  0xc9,
  0xea,
  0x07,
  0xa9,
  0xcd,
  0x6d,
  0x64,
  0x89,
  0xb2,
  0xf0,
  0xa9,
  0xd8,
  0x99,
  0x75,
  0x77,
  0x8e,
  0xd9,
  0xc8,
  0xa8,
  0x39,
  0x41,
  0x16,
  0x68,
  0x3c,
  0x6d,
  0xf2,
  0x0f,
  0x36,
  0x58,
  0x64,
  0xfd,
  0xcd,
  0xcb,
  0x96,
  0x0f,
  0xb9,
  0x4e,
  0xf8,
  0x0e,
  0xdb,
  0xcb,
  0x63,
  0xbe,
  0x1d,
  0x6b,
  0x15,
  0x49,
  0x9d,
  0x3f,
  0xa4,
  0xa4,
  0x5c,
  0xdb,
  0x2d,
  0x3f,
  0x01,
  0xf6,
  0x4d,
  0x7e,
  0x34,
  0x8d,
  0xb0,
  0xff,
  0x51,
  0xb5,
  0x4f,
  0x3f,
  0x6d,
  0x8a,
  0x44,
  0xd4,
  0x8f,
  0xcd,
  0xee,
  0xb6,
  0x89,
  0x62,
  0x9e,
  0x89,
  0x7b,
  0xa9,
  0xf7,
  0x9a,
  0x16,
  0xd8,
  0xac,
  0xec,
  0x74,
  0xb6,
  0x52,
  0xe8,
  0x7c,
  0x72,
  0x56,
  0x8e,
  0x34,
  0xdb,
  0x58,
  0xf6,
  0x00,
  0xc9,
  0xe2,
  0xd0,
  0x10,
  0x66,
  0x9e,
  0xcb,
  0x11,
  0x97,
  0x3c,
  0xf3,
  0x63,
  0x36,
  0x69,
  0x8d,
  0xbb,
  0xfb,
  0xc4,
  0x7b,
  0xfa,
  0xb3,
  0x02,
  0x9d,
  0xc1,
  0x70,
  0x41,
  0x62,
  0x49,
  0xe2,
  0xbe,
  0x71,
  0x7f,
  0xc6,
  0xfa,
  0x95,
  0x52,
  0xbe,
  0x51,
  0x88,
  0x8d,
  0xf4,
  0xb5,
  0x3b,
  0xa0,
  0xa1,
  0x23,
  0xee,
  0x13,
  0xfd,
  0x96,
  0x66,
  0xd8,
  0x0d,
  0xe0,
  0x44,
  0x61,
  0x9e,
  0x29,
  0x02,
  0x1f,
  0x41,
  0xd9,
  0xc3,
  0x77,
  0xc8,
  0x03,
  0xf9,
  0x01,
  0x6a,
  0x9c,
  0x20,
  0xf0,
  0xa9,
  0xee,
  0xc2,
  0x33,
  0xbc,
  0x97,
  0x79,
  0xbc,
  0xfe,
  0x67,
  0x7e,
  0x9c,
  0x04,
  0x2d,
  0x07,
  0x06,
  0xa4,
  0x3a,
  0x3a,
  0x6c,
  0x9c,
  0x69,
  0x90,
  0x64,
  0xff,
  0x48,
  0xfe,
  0x5b,
  0x66,
  0x8b,
  0xa7,
  0xf7,
  0x55,
  0xf3,
  0xde,
  0xe2,
  0x9c,
  0x9d,
  0x87,
  0x83,
  0xbe,
  0xc7,
  0x7e,
  0xba,
  0x8d,
  0x17,
  0x5b,
  0x1b,
  0xd0,
  0xf0,
  0xff,
  0x83,
  0x07,
  0xe3,
  0xfb,
  0x47,
  0x90,
  0x69,
  0xe4,
  0x99,
  0x88,
  0x19,
  0x32,
  0x61,
  0xce,
  0xe7,
  0x2f,
  0x1d,
  0x6c,
  0x95,
  0x3c,
  0x71,
  0x1e,
  0x82,
  0x01,
  0xc7,
  0xee,
  0x34,
  0xc2,
  0xc8,
  0x51,
  0x0c,
  0x11,
  0x20,
  0x88,
  0xdb,
  0xcc,
  0x1d,
  0x37,
  0x7b,
  0xca,
  0x72,
  0x50,
  0x27,
  0xa5,
  0xa9,
  0x6b,
  0x06,
  0xb4,
  0x52,
  0x0d,
  0x91,
  0xa7,
  0xfe,
  0x00,
  0xbd,
  0x39,
  0x14,
  0x5a,
  0x92,
  0xae,
  0x24,
  0xc0,
  0x52,
  0x6a,
  0x11,
  0xdc,
  0xd3,
  0xf2,
  0xff,
  0x78,
  0x81,
  0x7e,
  0xb5,
  0x7b,
  0x68,
  0xf4,
  0xe5,
  0xae,
  0x56,
  0xd7,
  0x36,
  0xe4,
  0x39,
  0x79,
  0xef,
  0xe0,
  0xc0,
  0x2b,
  0x07,
  0xe8,
  0x44,
  0xf5,
  0x77,
  0xe3,
  0xca,
  0x74,
  0xbb,
  0xcd,
  0xd1,
  0x92,
  0x73,
  0x47,
  0xf2,
  0x3e,
  0x42,
  0x5d,
  0x09,
  0x34,
  0x0a,
  0x42,
  0x2e,
  0x33,
  0x55,
  0x43,
  0x1b,
  0xbb,
  0x44,
  0x8f,
  0x5f,
  0xbb,
  0x1b,
  0x6c,
  0xef,
  0xf0,
  0x6e,
  0x4b,
  0x6c,
  0x81,
  0x05,
  0x28,
  0x03,
  0x76,
  0xc4,
  0x1f,
  0x77,
  0xde,
  0xb8,
  0x25,
  0x88,
  0x44,
  0xe6,
  0xec,
  0xf6,
  0x69,
  0x98,
  0x7f,
  0x63,
  0x64,
  0x1e,
  0xf7,
  0xa0,
  0x94,
  0x68,
  0x1f,
  0xad,
  0x10,
  0x46,
  0x9f,
  0x21,
  0x1c,
  0xe0,
  0x03,
  0xc5,
  0xa8,
  0x6a,
  0x7a,
  0x24,
  0x93,
  0xe6,
  0x71,
  0xbc,
  0x04,
  0x49,
  0xa7,
  0xe1,
  0xb6,
  0x75,
  0x7a,
  0xaa,
  0xa0,
  0x51,
  0x77,
  0xb3,
  0xcf,
  0x16,
  0xe2,
  0x12,
  0xa8,
  0x93,
  0xf2,
  0xcd,
  0xad,
  0x03,
  0x51,
  0x15,
  0x77,
  0x0a,
  0x73,
  0xee,
  0x90,
  0x72,
  0xf0,
  0x50,
  0x20,
  0x43,
  0xb1,
  0x0f,
  0x5f,
  0x12,
  0xa9,
  0xe2,
  0x18,
  0xf1,
  0x9e,
  0x4a,
  0x83,
  0xec,
  0xea,
  0xdb,
  0xb6,
  0x5b,
  0x0f,
  0x13,
  0xdc,
  0x3f,
  0xda,
  0x88,
  0xe7,
  0x49,
  0xaf,
  0x36,
  0xcc,
  0x3b,
  0x56,
  0x66,
  0xa8,
  0x16,
  0xf6,
  0xcc,
  0x22,
  0xe5,
  0xad,
  0xb5,
  0x3a,
  0x98,
  0xf5,
  0x89,
  0x4e,
  0x84,
  0x21,
  0xc4,
  0xb2,
  0x23,
  0xc4,
  0x25,
  0x45,
  0x7a,
  0xc2,
  0x44,
  0xcd,
  0xde,
  0x6c,
  0x0c,
  0x55,
  0xbf,
  0x78,
  0x88,
  0x5a,
  0x64,
  0x3a,
  0x10,
  0xac,
  0x34,
  0xab,
  0x2b,
  0x63,
  0xf7,
  0x29,
  0xc3,
  0x65,
  0x72,
  0xc3,
  0x6b,
  0x06,
  0xd1,
  0x42,
  0x38,
  0x5e,
  0xb8,
  0x1f,
  0xf7,
  0x3a,
  0x55,
  0xf7,
  0x2c,
  0xde,
  0x17,
  0xc5,
  0x99,
  0x6c,
  0xfd,
  0x56,
  0x86,
  0x30,
  0x4d,
  0x30,
  0x31,
  0x30,
  0x0d,
  0x06,
  0x09,
  0x60,
  0x86,
  0x48,
  0x01,
  0x65,
  0x03,
  0x04,
  0x02,
  0x01,
  0x05,
  0x00,
  0x04,
  0x20,
  0x18,
  0xb0,
  0x34,
  0xb0,
  0x41,
  0x7a,
  0x8c,
  0x91,
  0x60,
  0xd6,
  0x19,
  0x6b,
  0xd6,
  0x22,
  0x09,
  0x6a,
  0xfd,
  0x81,
  0x81,
  0x37,
  0x82,
  0xa0,
  0x28,
  0xf6,
  0x2f,
  0x82,
  0x96,
  0x5d,
  0x9b,
  0x2a,
  0xac,
  0x83,
  0x04,
  0x14,
  0xbf,
  0x93,
  0x6e,
  0xfa,
  0xe5,
  0x91,
  0xa3,
  0x07,
  0x7a,
  0x12,
  0x55,
  0xe9,
  0x51,
  0xb3,
  0x3e,
  0xa1,
  0x90,
  0x97,
  0x1a,
  0x96,
  0x02,
  0x02,
  0x27,
  0x10,
]);

/// Minimal AcroForm whose field name, value, and document title are
/// PDFDocEncoding literals (single Latin-1 bytes: 0xDF, 0xF6, 0xFC) --
/// the ISO 32000-1 s7.9.2.2 non-UTF-16 branch. Adobe-InDesign-class
/// producers ship forms with exactly this /T shape. The bytes are NOT
/// valid UTF-8; a reader that decodes them as UTF-8 sees U+FFFD.
/// Field "Prüfstraße und Hausnr", value "Königsallee 42, München",
/// title "Straßen-Formular für Prüfung" -- all invented for this
/// fixture.
final Uint8List formPdfdocNamePdf = _offsetPdf([
  // 1: catalog with the AcroForm
  '<< /Type /Catalog /Pages 2 0 R /AcroForm << /Fields [4 0 R] /DR << /Font << /Helv 5 0 R >> >> /DA (/Helv 0 Tf 0 g) >> >>',
  // 2: page tree
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  // 3: page
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Annots [4 0 R] >>',
  // 4: widget with the PDFDocEncoding name and value
  '<< /Type /Annot /Subtype /Widget /FT /Tx /T (Pr\u00fcfstra\u00dfe und Hausnr) /V (K\u00f6nigsallee 42, M\u00fcnchen) /Rect [50 700 300 720] /DA (/Helv 12 Tf 0 g) /F 4 >>',
  // 5: Helvetica font
  '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>',
  // 6: document info — the PDFDocEncoding title
  '<< /Title (Stra\u00dfen-Formular f\u00fcr Pr\u00fcfung) >>',
], info: 6);

/// [formPdfdocNamePdf] with a normal appearance (an empty form XObject, object
/// 7) on its widget, the one thing PDF/A asks of an annotation.
final Uint8List widgetWithAppearancePdf = _offsetPdf([
  // 1: catalog with the AcroForm
  '<< /Type /Catalog /Pages 2 0 R /AcroForm << /Fields [4 0 R] /DR << /Font << /Helv 5 0 R >> >> /DA (/Helv 0 Tf 0 g) >> >>',
  // 2: page tree
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  // 3: page
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Annots [4 0 R] >>',
  // 4: widget with the PDFDocEncoding name and value, and an appearance
  '<< /Type /Annot /Subtype /Widget /FT /Tx /T (Pr\u00fcfstra\u00dfe und Hausnr) /V (K\u00f6nigsallee 42, M\u00fcnchen) /Rect [50 700 300 720] /DA (/Helv 12 Tf 0 g) /F 4 /AP << /N 7 0 R >> >>',
  // 5: Helvetica font
  '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>',
  // 6: document info — the PDFDocEncoding title
  '<< /Title (Stra\u00dfen-Formular f\u00fcr Pr\u00fcfung) >>',
  // 7: the widget's normal appearance
  _streamBody('/Type /XObject /Subtype /Form /BBox [0 0 250 20]', ''),
], info: 6);

/// Minimal AcroForm whose field name is a UTF-16BE hex string with
/// BOM (`<FEFF...>`) -- the ISO 32000-1 s7.9.2.2 UTF-16 branch.
/// pdf-lib and headless-Chrome-generated forms ship this /T shape.
/// Same invented field name as [formPdfdocNamePdf]; no default
/// value.
final Uint8List formUtf16NamePdf = _offsetPdf([
  // 1: catalog with the AcroForm
  '<< /Type /Catalog /Pages 2 0 R /AcroForm << /Fields [4 0 R] /DR << /Font << /Helv 5 0 R >> >> /DA (/Helv 0 Tf 0 g) >> >>',
  // 2: page tree
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  // 3: page
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Annots [4 0 R] >>',
  // 4: widget with the UTF-16BE hex-string name
  '<< /Type /Annot /Subtype /Widget /FT /Tx /T <FEFF0050007200FC0066007300740072006100DF006500200075006E006400200048006100750073006E0072> /Rect [50 700 300 720] /DA (/Helv 12 Tf 0 g) /F 4 >>',
  // 5: Helvetica font
  '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>',
]);

/// Minimal AcroForm whose field name is RAW UTF-8 bytes in a literal
/// string (sharp-s as 0xC3 0x9F) -- spec-violating, but real:
/// LibreOffice-class producers write /T this way. A spec-strict
/// PDFDocEncoding decode reads these bytes as mojibake. Same invented
/// field name as [formPdfdocNamePdf]; no default value.
final Uint8List formUtf8NamePdf = _offsetPdf([
  // 1: catalog with the AcroForm
  '<< /Type /Catalog /Pages 2 0 R /AcroForm << /Fields [4 0 R] /DR << /Font << /Helv 5 0 R >> >> /DA (/Helv 0 Tf 0 g) >> >>',
  // 2: page tree
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  // 3: page
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Annots [4 0 R] >>',
  // 4: widget with the raw-UTF-8-bytes-in-a-literal name
  '<< /Type /Annot /Subtype /Widget /FT /Tx /T (Pr\u00c3\u00bcfstra\u00c3\u009fe und Hausnr) /Rect [50 700 300 720] /DA (/Helv 12 Tf 0 g) /F 4 >>',
  // 5: Helvetica font
  '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>',
]);

/// Eight pages in a two-level page tree, where every structure that can
/// point at a page does: the catalog `/Dests` dictionary, a `/Names /Dests`
/// name tree (with an alias per page that names the page's destination by
/// name), `/PageLabels` (i, ii, then P-1 …), an outline item per page, a link annotation from each page to
/// the next, an `/OpenAction` to the last page, and one AcroForm text field
/// per page. The pages carry no `/MediaBox` and no `/Resources` of their
/// own: both are inherited from the two inner `/Pages` nodes (300×400, font
/// `/F1`), so a save that re-parents a page must copy them onto it.
///
/// Page `i` shows the text `PAGE-i-SECRET` from an `ASCIIHexDecode` content
/// stream, which a save copies byte for byte, and its field holds the value
/// `VALUE-i-SECRET`: [pagePruneTruth] gives the raw bytes of both, so a test
/// can prove a dropped page's objects are absent from the output. dart-pdf
/// and qpdf write neither the inherited attributes nor this set of page
/// references, so the fixture is hand-authored (#261).
final Uint8List pagePrunePdf = () {
  final n = pagePruneTruth.pageCount;
  // Objects 1–9 are shared; page i owns objects 10 + 5i … 14 + 5i: the
  // page, its content, its link, its field widget, its outline item.
  int page(int i) => 10 + 5 * i;
  String ref(int id) => '$id 0 R';
  String all(String Function(int i) f) =>
      [for (var i = 0; i < n; i++) f(i)].join(' ');

  final catalog =
      '<< /Type /Catalog /Pages 2 0 R /Dests 5 0 R /Names 6 0 R '
      '/Outlines 8 0 R /OpenAction [${ref(page(n - 1))} /Fit] '
      '/PageLabels << /Nums [0 << /S /r >> 2 << /S /D /P (P-) >>] >> '
      '/AcroForm << /Fields [${all((i) => ref(page(i) + 3))}] '
      '/DR << /Font << /Helv 9 0 R >> >> /DA (/Helv 12 Tf 0 g) >> >>';
  final root =
      '<< /Type /Pages /Kids [3 0 R 4 0 R] /Count $n /MediaBox [0 0 612 792] >>';
  String inner(int half) {
    final kids = [
      for (var i = 0; i < n ~/ 2; i++) ref(page(half * n ~/ 2 + i)),
    ];
    return '<< /Type /Pages /Parent 2 0 R /Count ${n ~/ 2} '
        '/Kids [${kids.join(' ')}] /MediaBox [0 0 300 400] '
        '/Resources << /Font << /F1 9 0 R >> >> >>';
  }

  final dests = '<< ${all((i) => '/d$i [${ref(page(i))} /Fit]')} >>';
  // Each alias names page i's destination by name, and sorts before it,
  // so a single pass over the array meets the alias first.
  final nameTree =
      '<< /Names [${all((i) => '(${pagePruneTruth.alias(i)}) (n$i)')} '
      '${all((i) => '(n$i) [${ref(page(i))} /Fit]')}] '
      '/Limits [(${pagePruneTruth.alias(0)}) (n${n - 1})] >>';
  final outlines =
      '<< /Type /Outlines /First ${ref(page(0) + 4)} '
      '/Last ${ref(page(n - 1) + 4)} /Count $n >>';
  const font = '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>';

  String pageDict(int i) =>
      '<< /Type /Page /Parent ${i < n ~/ 2 ? 3 : 4} 0 R '
      '/Contents ${ref(page(i) + 1)} '
      '/Annots [${ref(page(i) + 2)} ${ref(page(i) + 3)}] >>';
  String link(int i) =>
      '<< /Type /Annot /Subtype /Link /Rect [0 0 20 20] '
      '/Dest [${ref(page((i + 1) % n))} /Fit] >>';
  String widget(int i) =>
      '<< /Type /Annot /Subtype /Widget /FT /Tx /T (field_$i) '
      '/V (${pagePruneTruth.value(i)}) /Rect [20 20 200 40] '
      '/P ${ref(page(i))} >>';
  String item(int i) {
    final prev = i > 0 ? ' /Prev ${ref(page(i - 1) + 4)}' : '';
    final next = i < n - 1 ? ' /Next ${ref(page(i + 1) + 4)}' : '';
    return '<< /Title (Page $i) /Parent 8 0 R '
        '/Dest [${ref(page(i))} /Fit]$prev$next >>';
  }

  return _offsetPdf([
    catalog,
    root,
    inner(0),
    inner(1),
    dests,
    '<< /Dests 7 0 R >>',
    nameTree,
    outlines,
    font,
    for (var i = 0; i < n; i++) ...[
      pageDict(i),
      _streamBody('/Filter /ASCIIHexDecode', pagePruneTruth.contentHex(i)),
      link(i),
      widget(i),
      item(i),
    ],
  ]);
}();

/// What [pagePrunePdf] holds, per page.
const pagePruneTruth = PagePruneTruth._();

class PagePruneTruth {
  const PagePruneTruth._();

  int get pageCount => 8;

  /// The visible text of page [i].
  String marker(int i) => 'PAGE-$i-SECRET';

  /// The value of page [i]'s form field.
  String value(int i) => 'VALUE-$i-SECRET';

  /// The name-tree key of the named destination that names page [i]'s.
  String alias(int i) => 'alias$i';

  /// Page [i]'s label: lower-case roman for the first two, then `P-1` on.
  String label(int i) => i < 2 ? const ['i', 'ii'][i] : 'P-${i - 1}';

  /// Page [i]'s content stream as its hex bytes, `>` included.
  String contentHex(int i) {
    final ops = 'BT /F1 18 Tf 20 200 Td (${marker(i)}) Tj ET';
    return '${ops.codeUnits.map((u) => u.toRadixString(16).padLeft(2, '0')).join()}>';
  }

  /// Every page's inherited media box, width and height.
  (double, double) get mediaBox => (300, 400);
}

/// A one-page form certified at DocMDP [level] (ISO 32000-1 §12.8.2.2):
/// the catalog's `/Perms /DocMDP` names a signature dictionary whose
/// `/Reference` carries the level. The signature itself is a placeholder:
/// the incremental save reads only the level, and no reader in the
/// battery verifies the bytes. It has one text field, `name`.
Uint8List certifiedPdf(int level) {
  const catalog =
      '<< /Type /Catalog /Pages 2 0 R /Perms << /DocMDP 5 0 R >> '
      '/AcroForm << /Fields [4 0 R] /DR << /Font << /Helv 6 0 R >> >> '
      '/DA (/Helv 12 Tf 0 g) >> >>';
  const widget =
      '<< /Type /Annot /Subtype /Widget /FT /Tx /T (name) /Rect [20 20 200 40] '
      '/P 3 0 R /DA (/Helv 12 Tf 0 g) >>';
  final signature =
      '<< /Type /Sig /Filter /Adobe.PPKLite /SubFilter /adbe.pkcs7.detached '
      '/Contents <00> /ByteRange [0 0 0 0] /Reference [<< /Type /SigRef '
      '/TransformMethod /DocMDP /TransformParams << /Type /TransformParams '
      '/P $level /V /1.2 >> >>] >>';
  return _offsetPdf([
    catalog,
    '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 300] /Annots [4 0 R] >>',
    widget,
    signature,
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
  ]);
}

/// Two tagged pages whose structure tree and annotations cross pages: each
/// page has a `/StructElem` with `/Pg` naming it, `/ParentTree` maps both
/// pages' content, and the note on page 0 replies (`/IRT`) to the note on
/// page 1. Dropping page 1 leaves the structure element and the reply
/// pointing at objects the save does not write (objects 4 and 10).
final Uint8List structTreePdf = () {
  const resources = '/Resources << /Font << /F1 5 0 R >> >>';
  String page(int i) =>
      '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 300] $resources '
      '/Contents ${7 + i} 0 R /StructParents $i /Annots [${9 + i} 0 R] >>';
  String content(int i) => _streamBody(
    '',
    '/P << /MCID 0 >> BDC BT /F1 12 Tf 20 200 Td (TAGGED-$i) Tj ET EMC',
  );
  String element(int i) =>
      '<< /Type /StructElem /S /P /P 6 0 R /Pg ${3 + i} 0 R /K 0 >>';
  const catalog =
      '<< /Type /Catalog /Pages 2 0 R /StructTreeRoot 6 0 R '
      '/MarkInfo << /Marked true >> >>';
  const reply =
      '<< /Type /Annot /Subtype /Text /Rect [0 0 20 20] /Contents (reply) '
      '/IRT 10 0 R >>';
  return _offsetPdf([
    catalog,
    '<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 >>',
    page(0),
    page(1),
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
    '<< /Type /StructTreeRoot /K [11 0 R 12 0 R] /ParentTree 13 0 R >>',
    content(0),
    content(1),
    reply,
    '<< /Type /Annot /Subtype /Text /Rect [0 0 20 20] /Contents (note) >>',
    element(0),
    element(1),
    '<< /Nums [0 [11 0 R] 1 [12 0 R]] >>',
  ]);
}();

/// The text of [inheritedPageAttrsPdf]'s page.
const inheritedPageMarker = 'INHERITEDTEXT';

/// One page whose /MediaBox (300 x 400), /Rotate (90) and /Resources live
/// only on its /Pages node, so a merge must carry what the page tree gave it.
final Uint8List inheritedPageAttrsPdf = () {
  const pages =
      '<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 300 400] '
      '/Rotate 90 /Resources << /Font << /F1 5 0 R >> >> >>';
  return _offsetPdf([
    '<< /Type /Catalog /Pages 2 0 R >>',
    pages,
    '<< /Type /Page /Parent 2 0 R /Contents 4 0 R >>',
    _streamBody('', 'BT /F1 18 Tf 20 200 Td ($inheritedPageMarker) Tj ET'),
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
  ]);
}();

/// Three pages under a nested page tree: the root holds an inner /Pages node
/// (pages 4 and 5) and page 6, none with a /Rotate of its own.
final Uint8List nestedPageTreePdf = _offsetPdf([
  '<< /Type /Catalog /Pages 2 0 R >>',
  '<< /Type /Pages /Kids [3 0 R 6 0 R] /Count 3 >>',
  '<< /Type /Pages /Parent 2 0 R /Kids [4 0 R 5 0 R] /Count 2 >>',
  '<< /Type /Page /Parent 3 0 R /MediaBox [0 0 100 100] >>',
  '<< /Type /Page /Parent 3 0 R /MediaBox [0 0 100 100] >>',
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] >>',
]);

const _pagesWithCountedMarks =
    '<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 /Resources << /Font << /Helv 5 0 R >> '
    '/XObject << /ImA 6 0 R /ImB 9 0 R /Fm 7 0 R >> >> >>';

/// Two pages that draw the same marks through inherited resources, each with
/// one of every mark a redaction counts under the box `x 20 y 20 w 100 h 100`:
/// the text `SECRET` (6 glyphs), a filled rectangle inside the box (1 path), a
/// gray image inside it (`/ImA`, removed), a gray image half under it (`/ImB`,
/// overwritten), and a form that straddles the box (`/Fm`, specialized) whose
/// own content fills a rectangle inside the box (1 more path). The wire
/// reports sum a page's counts and a document's, so a count the engine drops
/// reads 0 here.
final Uint8List redactionCountsPdf = _offsetPdf([
  // 1: catalog
  '<< /Type /Catalog /Pages 2 0 R >>',
  // 2: page tree holding the resources both pages inherit
  _pagesWithCountedMarks,
  // 3, 4: the pages
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 300] /Contents 8 0 R >>',
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 300] /Contents 8 0 R >>',
  // 5: font
  '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
  // 6: a 2x2 gray image
  _streamBody(
    '/Type /XObject /Subtype /Image /Width 2 /Height 2 /ColorSpace /DeviceGray '
        '/BitsPerComponent 8',
    '\x10\x80\x40\xf0',
  ),
  // 7: a form whose box straddles the redaction box and whose content fills
  // a rectangle inside it once placed at 100,100
  _streamBody(
    '/Type /XObject /Subtype /Form /BBox [0 0 100 100]',
    '0 0 10 10 re f\n',
  ),
  // 8: the content of both pages
  _streamBody(
    '',
    'BT /Helv 12 Tf 1 0 0 1 30 100 Tm (SECRET) Tj ET\n'
        '30 30 20 20 re f\n'
        'q 20 0 0 20 40 60 cm /ImA Do Q\n'
        'q 100 0 0 100 90 90 cm /ImB Do Q\n'
        'q 1 0 0 1 100 100 cm /Fm Do Q\n',
  ),
  // 9: the second gray image
  _streamBody(
    '/Type /XObject /Subtype /Image /Width 2 /Height 2 /ColorSpace /DeviceGray '
        '/BitsPerComponent 8',
    '\x10\x80\x40\xf0',
  ),
]);

/// Two pages whose word `SECRET` stands at x 103 to 152, y 150, after ten `A`s,
/// only for a reader that keeps the text state as the format says: on the
/// first a `Q` ends a font of 40 pt, on the second an ExtGState sets the font
/// a `Tf` of 40 pt set before it. `PUBLIC` is drawn at y 60 on both.
final Uint8List textStatePdf = _offsetPdf([
  // 1: catalog
  '<< /Type /Catalog /Pages 2 0 R >>',
  // 2: page tree holding the resources both pages inherit
  ('<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 /Resources << '
      '/Font << /F1 5 0 R >> /ExtGState << /GS1 << /Font [5 0 R 12] >> >> >> >>'),
  // 3, 4: the pages
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 300] /Contents 6 0 R >>',
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 300] /Contents 7 0 R >>',
  // 5: font
  '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
  // 6, 7: the contents
  _streamBody(
    '',
    '/F1 12 Tf q /F1 40 Tf Q BT 1 0 0 1 20 150 Tm (AAAAAAAAAA SECRET) Tj '
        '1 0 0 1 20 60 Tm (PUBLIC) Tj ET\n',
  ),
  _streamBody(
    '',
    '/F1 40 Tf /GS1 gs BT 1 0 0 1 20 150 Tm (AAAAAAAAAA SECRET) Tj '
        '1 0 0 1 20 60 Tm (PUBLIC) Tj ET\n',
  ),
]);

/// One page that draws `SECRET` at y 150, with a text field `under` over it and
/// a field `left` at y 20, and the places outside the page a redaction leaves:
/// each is there only when its argument asks for it. [info] is the body of the
/// `/Info` dictionary, and [leftValue] the value of `left`.
Uint8List textElsewherePdf({
  bool bookmarks = false,
  String? info,
  bool xmp = false,
  bool attachments = false,
  String leftValue = '',
}) => _offsetPdf(info: info == null ? null : 12, [
  // 1: catalog
  ('<< /Type /Catalog /Pages 2 0 R /AcroForm << /Fields [6 0 R 7 0 R] >> '
      '${bookmarks ? '/Outlines 8 0 R ' : ''}'
      '${xmp ? '/Metadata 13 0 R ' : ''}'
      '${attachments ? '/Names << /EmbeddedFiles << /Names [(a.txt) 10 0 R] >> >> ' : ''}>>'),
  // 2: page tree
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  // 3: page
  ('<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 300] /Contents 4 0 R '
      '/Resources << /Font << /F1 5 0 R >> >> /Annots [6 0 R 7 0 R] >>'),
  // 4: content
  _streamBody('', 'BT /F1 12 Tf 1 0 0 1 20 150 Tm (SECRET) Tj ET\n'),
  // 5: font
  '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
  // 6: the field under the box
  ('<< /Type /Annot /Subtype /Widget /FT /Tx /T (under) /V (SECRET) '
      '/Rect [15 145 80 165] /P 3 0 R >>'),
  // 7: the field outside it
  ('<< /Type /Annot /Subtype /Widget /FT /Tx /T (left) /V ($leftValue) '
      '/Rect [15 15 80 35] /P 3 0 R >>'),
  // 8, 9: the outline
  '<< /Type /Outlines /First 9 0 R /Last 9 0 R /Count 1 >>',
  '<< /Title (SECRET) /Parent 8 0 R /Dest [3 0 R /Fit] >>',
  // 10, 11: the attached file
  '<< /Type /Filespec /F (a.txt) /EF << /F 11 0 R >> >>',
  _streamBody('/Type /EmbeddedFile', 'SECRET'),
  // 12: the document information
  '<< ${info ?? ''} >>',
  // 13: the XMP packet
  _streamBody('/Type /Metadata /Subtype /XML', '<x:xmpmeta/>'),
]);

/// Five pages, MediaBox [0 0 300 300], one Helvetica font in each page's own
/// /Resources, and per page its own uncompressed content stream
/// `BT /F1 12 Tf 30 150 Td (PAGE-MARK-n) Tj ET` (n = 1..5) and its own 1x1
/// DeviceGray image XObject `/Imn`, drawn with `q 10 0 0 10 30 30 cm /Imn Do Q`.
/// The image's stream dictionary carries `/Name /PAGE-IMG-n`, so a qpdf dump
/// shows which page's image survived an edit.
final Uint8List pageMarkersFivePdf = _offsetPdf([
  // 1: catalog
  '<< /Type /Catalog /Pages 2 0 R >>',
  // 2: page tree
  '<< /Type /Pages /Kids [3 0 R 6 0 R 9 0 R 12 0 R 15 0 R] /Count 5 >>',
  for (var n = 1; n <= 5; n++) ...[
    // the page: object 3n, its content 3n+1, its image 3n+2
    ('<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 300] '
        '/Resources << /Font << /F1 << /Type /Font /Subtype /Type1 '
        '/BaseFont /Helvetica >> >> /XObject << /Im$n ${3 * n + 2} 0 R >> >> '
        '/Contents ${3 * n + 1} 0 R >>'),
    // its content
    _streamBody(
      '',
      'BT /F1 12 Tf 30 150 Td (PAGE-MARK-$n) Tj ET\n'
          'q 10 0 0 10 30 30 cm /Im$n Do Q',
    ),
    // its image
    _streamBody(
      '/Type /XObject /Subtype /Image /Width 1 /Height 1 '
          '/ColorSpace /DeviceGray /BitsPerComponent 8 /Name /PAGE-IMG-$n',
      '\x80',
    ),
  ],
]);

String _sanitizeXmp(String title) =>
    '<?xpacket begin="" id="W5M0MpCehiHzreSzNTczkc9d"?>\n'
    '<x:xmpmeta xmlns:x="adobe:ns:meta/">\n'
    '<rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">\n'
    '<rdf:Description rdf:about="" xmlns:dc="http://purl.org/dc/elements/1.1/">\n'
    '<dc:title><rdf:Alt><rdf:li xml:lang="x-default">$title</rdf:li></rdf:Alt>'
    '</dc:title>\n'
    '</rdf:Description>\n'
    '</rdf:RDF>\n'
    '</x:xmpmeta>\n'
    '<?xpacket end="w"?>';

/// One page that holds every kind of thing `sanitize` strips. Scripts (five
/// actions plus a form keystroke): the catalog `/OpenAction`, the catalog
/// `/AA`, the `/Names /JavaScript` tree, the page `/AA`, a Link annotation's
/// `/A` and a text field widget's `/AA /K`; each runs `app.alert(n)` except
/// the widget, which runs `AFNumber_Keystroke(2)`. Attachments: a
/// FileAttachment annotation whose filespec embeds `ATTACHED-BYTES`, and the
/// `/Names /EmbeddedFiles` entry `a.txt` embedding `NAMED-BYTES`. Metadata:
/// the catalog's XMP stream (`dc:title` `SANITIZE-XMP`), the trailer `/Info`
/// (`/Title` and `/Author` `SANITIZE-INFO`) and the drawn image's own `/Metadata`
/// XMP stream (`SANITIZE-IMG-XMP`).
final Uint8List sanitizeEverythingPdf = _offsetPdf([
  // 1: catalog
  (r'<< /Type /Catalog /Pages 2 0 R '
      r'/OpenAction << /S /JavaScript /JS (app.alert\(1\)) >> '
      r'/AA << /WC << /S /JavaScript /JS (app.alert\(2\)) >> >> '
      r'/Names << /JavaScript << /Names [(doc) << /S /JavaScript '
      r'/JS (app.alert\(3\)) >>] >> '
      r'/EmbeddedFiles << /Names [(a.txt) 9 0 R] >> >> '
      r'/AcroForm << /Fields [6 0 R] /DA (/Helv 0 Tf 0 g) >> '
      r'/Metadata 10 0 R >>'),
  // 2: page tree
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  // 3: the page
  (r'<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 300] '
      r'/Resources << /XObject << /Im1 12 0 R >> >> /Contents 4 0 R '
      r'/AA << /O << /S /JavaScript /JS (app.alert\(4\)) >> >> '
      r'/Annots [5 0 R 6 0 R 7 0 R] >>'),
  // 4: the content, which draws the image
  _streamBody('', 'q 50 0 0 50 30 200 cm /Im1 Do Q'),
  // 5: a Link annotation that runs a script
  (r'<< /Type /Annot /Subtype /Link /Rect [30 100 130 130] '
      r'/A << /S /JavaScript /JS (app.alert\(5\)) >> >>'),
  // 6: a text field widget with a keystroke script
  (r'<< /Type /Annot /Subtype /Widget /FT /Tx /T (field1) '
      r'/Rect [150 100 280 130] /P 3 0 R '
      r'/AA << /K << /S /JavaScript /JS (AFNumber_Keystroke\(2\)) >> >> >>'),
  // 7: a FileAttachment annotation with its own filespec
  ('<< /Type /Annot /Subtype /FileAttachment /Rect [30 40 50 60] /P 3 0 R '
      '/Name /PushPin /FS 8 0 R >>'),
  // 8: its filespec
  ('<< /Type /Filespec /F (attached.txt) /UF (attached.txt) '
      '/EF << /F 11 0 R >> >>'),
  // 9: the name tree's filespec
  '<< /Type /Filespec /F (a.txt) /UF (a.txt) /EF << /F 13 0 R >> >>',
  // 10: the catalog's XMP
  _streamBody('/Type /Metadata /Subtype /XML', _sanitizeXmp('SANITIZE-XMP')),
  // 11: the attachment's bytes
  _streamBody('/Type /EmbeddedFile', 'ATTACHED-BYTES'),
  // 12: the drawn image, with an XMP stream of its own
  _streamBody(
    '/Type /XObject /Subtype /Image /Width 1 /Height 1 '
        '/ColorSpace /DeviceGray /BitsPerComponent 8 /Metadata 14 0 R',
    '\x80',
  ),
  // 13: the name tree file's bytes
  _streamBody('/Type /EmbeddedFile', 'NAMED-BYTES'),
  // 14: the image's XMP
  _streamBody(
    '/Type /Metadata /Subtype /XML',
    _sanitizeXmp('SANITIZE-IMG-XMP'),
  ),
  // 15: the document information
  '<< /Title (SANITIZE-INFO) /Author (SANITIZE-INFO) >>',
], info: 15);

/// A field `a` whose kid `b` lists `a` as its own kid: a /Kids cycle a reader
/// must end.
final Uint8List kidsCycleForm = _offsetPdf([
  '<< /Type /Catalog /Pages 2 0 R /AcroForm << /Fields [4 0 R] >> >>',
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 200] >>',
  '<< /T (a) /FT /Tx /Kids [5 0 R] >>',
  '<< /T (b) /Parent 4 0 R /Kids [4 0 R] >>',
]);

/// [groups] radio groups. Group `i` is a parent field `g<i>` with one kid
/// widget that is a named field of its own, `g<i>.k`, whose only state is
/// `/On`: changing the parent's value and the kid's tooltip both stage the
/// kid widget, so the save must resolve the two edits in a fixed order.
Uint8List radioGroupsForm(int groups) {
  final parents = [for (var i = 0; i < groups; i++) '${4 + 2 * i} 0 R'];
  String kid(int parent) =>
      '<< /Subtype /Widget /Parent $parent 0 R /T (k) /Rect [0 0 10 10] '
      '/AS /Off /AP << /N << /On << >> /Off << >> >> >> >>';
  return _offsetPdf([
    '<< /Type /Catalog /Pages 2 0 R /AcroForm << /Fields [${parents.join(' ')}] >> >>',
    '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 200] >>',
    for (var i = 0; i < groups; i++) ...[
      '<< /FT /Btn /Ff 32768 /T (g$i) /Kids [${5 + 2 * i} 0 R] /V /Off >>',
      kid(4 + 2 * i),
    ],
  ]);
}

/// The content stream of [mergeSourcePdf]'s page: one line of text.
const mergeSourceContent =
    'BT\n/F1 12 Tf\n1 0 0 1 72 700 Tm\n(MERGEDTEXT) Tj\nET\n';

/// The 48 bytes of the unfiltered 4×4 RGB image of [mergeSourcePdf], none of
/// them a run a deflate or a re-encode would keep as is.
final Uint8List mergeSourceImage = Uint8List.fromList(const [
  7, 200, 13, 91, 42, 250, 3, 118, 66, 29, 180, 5, 99, 141, 77, 230, 18, 61, //
  154, 9, 205, 88, 37, 172, 24, 111, 246, 53, 130, 2, 195, 70, 16, 223, 84,
  149, 31, 167, 58, 240, 12, 104, 191, 45, 126, 8, 215, 93,
]);

/// One 300×400 page with [mergeSourceContent], the unfiltered image
/// [mergeSourceImage], a link whose /P and /Dest name the page, a text field
/// `mergedfield`, an /Outlines entry and an AcroForm with /DR. Object 7 is
/// reached by nothing.
final Uint8List mergeSourcePdf = _offsetPdf([
  ('<< /Type /Catalog /Pages 2 0 R /Outlines 9 0 R /AcroForm << /Fields [10 0 R] '
      '/DA (/Helv 0 Tf 0 g) /DR << /Font << /Helv 8 0 R >> >> >> >>'),
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  ('<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 400] /Contents 4 0 R '
      '/Resources << /Font << /F1 8 0 R >> /XObject << /Im1 5 0 R >> >> '
      '/Annots [6 0 R 10 0 R] >>'),
  _streamBody('', mergeSourceContent),
  _streamBody(
    '/Type /XObject /Subtype /Image /Width 4 /Height 4 /ColorSpace /DeviceRGB '
    '/BitsPerComponent 8',
    String.fromCharCodes(mergeSourceImage),
  ),
  ('<< /Type /Annot /Subtype /Link /Rect [10 10 90 40] /P 3 0 R '
      '/Dest [3 0 R /Fit] /Border [0 0 0] >>'),
  '<< /Unused true >>',
  '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
  '<< /Type /Outlines /Count 0 >>',
  ('<< /Type /Annot /Subtype /Widget /FT /Tx /T (mergedfield) '
      '/Rect [10 100 90 120] /P 3 0 R /DA (/Helv 0 Tf 0 g) >>'),
]);

/// One 300×400 page per entry of [markers], all sharing one Helvetica font.
/// The page's text is its marker in parentheses.
Uint8List markerPagesPdf(List<String> markers) {
  final fontId = 3 + 2 * markers.length;
  return _offsetPdf([
    '<< /Type /Catalog /Pages 2 0 R >>',
    ('<< /Type /Pages /Kids [${[for (var i = 0; i < markers.length; i++) '${3 + 2 * i} 0 R'].join(' ')}] '
        '/Count ${markers.length} >>'),
    for (var i = 0; i < markers.length; i++) ...[
      ('<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 400] '
          '/Contents ${4 + 2 * i} 0 R /Resources << /Font << /F1 $fontId 0 R >> >> >>'),
      _streamBody(
        '',
        'BT\n/F1 18 Tf\n1 0 0 1 20 200 Tm\n(${markers[i]}) Tj\nET\n',
      ),
    ],
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
  ]);
}

/// Two pages, the first with a link whose /Dest names the second.
final Uint8List linkedPairPdf = _offsetPdf([
  '<< /Type /Catalog /Pages 2 0 R >>',
  '<< /Type /Pages /Kids [3 0 R 5 0 R] /Count 2 /MediaBox [0 0 200 200] >>',
  '<< /Type /Page /Parent 2 0 R /Annots [4 0 R] >>',
  ('<< /Type /Annot /Subtype /Link /Rect [10 10 50 50] /P 3 0 R '
      '/Dest [5 0 R /Fit] >>'),
  '<< /Type /Page /Parent 2 0 R >>',
]);

/// [data] LZW-compressed the way a PDF's LZWDecode reads it: MSB-first codes
/// of 9 to 12 bits, a clear code first and whenever the 4096-entry table
/// fills, an end code last. [earlyChange] is the width switch the filter's
/// /EarlyChange entry names: true widens a code one table entry early (the
/// default), false at the entry itself.
///
/// `clears` counts the clear codes written, `widths` the code widths used.
({Uint8List bytes, int clears, Set<int> widths}) lzwEncode(
  List<int> data, {
  required bool earlyChange,
}) {
  const clear = 256, end = 257, tableFull = 4094;
  final early = earlyChange ? 1 : 0;
  final out = <int>[];
  var acc = 0, accBits = 0;
  var width = 9, next = 258, clears = 0;
  final widths = {9};
  var table = <int, int>{};

  void emit(int code) {
    acc = (acc << width) | code;
    accBits += width;
    while (accBits >= 8) {
      out.add((acc >> (accBits - 8)) & 0xFF);
      accBits -= 8;
    }
    acc &= (1 << accBits) - 1;
  }

  // A decoder trails the encoder by one table entry, so a code of the next
  // width is due once the encoder's next entry passes this point.
  void widen() {
    if (width < 12 && next == (1 << width) + 1 - early) {
      width++;
      widths.add(width);
    }
  }

  emit(clear);
  clears++;
  var prefix = -1;
  for (final byte in data) {
    if (prefix < 0) {
      prefix = byte;
      continue;
    }
    final key = (prefix << 8) | byte;
    final known = table[key];
    if (known != null) {
      prefix = known;
      continue;
    }
    emit(prefix);
    table[key] = next++;
    widen();
    if (next >= tableFull) {
      emit(clear);
      clears++;
      table = <int, int>{};
      next = 258;
      width = 9;
    }
    prefix = byte;
  }
  if (prefix >= 0) {
    emit(prefix);
    next++;
    widen();
  }
  emit(end);
  if (accBits > 0) out.add((acc << (8 - accBits)) & 0xFF);
  return (bytes: Uint8List.fromList(out), clears: clears, widths: widths);
}

/// The eight-letter tokens [lzwPageTokens] shows, one per line of the page.
final List<String> lzwPageTokens = () {
  var state = 20240229;
  return [
    for (var i = 0; i < 1500; i++)
      () {
        final letters = StringBuffer();
        for (var c = 0; c < 8; c++) {
          state = (state * 1664525 + 1013904223) & 0xFFFFFFFF;
          letters.write('ABCDEFGHIJKLMNOPQRSTUVWXYZ'[(state >> 24) % 26]);
        }
        return letters.toString();
      }(),
  ];
}();

/// The content stream of [lzwPagePdf]: a line of text per token of
/// [lzwPageTokens], long and varied enough that its LZW stream fills the
/// 4096-entry table several times over and so crosses every code width and
/// holds clear codes.
final Uint8List lzwPageContent = Uint8List.fromList(
  [
    for (var i = 0; i < lzwPageTokens.length; i++)
      ('BT /F1 8 Tf 1 0 0 1 ${10 + (i * 37) % 400} ${15800 - 10 * i} Tm '
          '(${lzwPageTokens[i]}) Tj ET\n'),
  ].join().codeUnits,
);

/// One page whose content stream is [stream] under /LZWDecode.
/// [decodeParms] is the text of the filter's /DecodeParms dictionary, none
/// when null.
Uint8List lzwPagePdf(
  Uint8List stream, {
  String? decodeParms,
  int bottom = 0,
}) => _offsetPdf([
  '<< /Type /Catalog /Pages 2 0 R >>',
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  ('<< /Type /Page /Parent 2 0 R /MediaBox [0 $bottom 600 16000] /Contents 4 0 R '
      '/Resources << /Font << /F1 5 0 R >> >> >>'),
  _streamBody(
    '/Filter /LZWDecode${decodeParms == null ? '' : ' /DecodeParms $decodeParms'}',
    String.fromCharCodes(stream),
  ),
  '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
]);

/// The trailer /ID of [keptEncryptionPdf]: two 16-byte strings.
const keptEncryptionId =
    '/ID [<11111111111111111111111111111111> <22222222222222222222222222222222>]';

/// A one-page AES-256 (V 5, R 6) source whose empty user password opens it.
/// Its /Encrypt dictionary is the engine writer's own, written once and
/// committed (the key wrapping behind /OE, /UE and /Perms is the part no
/// Dart code computes): O, U, OE, UE and Perms below belong to the empty user
/// password, the owner password `owner`, permissions -3900 and a file ID
/// whose first string is sixteen 0x11 bytes. Neither the page nor the
/// trailer holds an encrypted string or stream, so the file is valid
/// encrypted or not.
///
/// [encrypt] replaces or adds entries of the /Encrypt dictionary, each as the
/// text of its value; a null value removes the entry. [cfm] is the method of
/// the /StdCF crypt filter. [userPassword] swaps in the dictionary made for
/// the user password `secret`. [id] is the trailer's /ID entry, none when
/// empty.
Uint8List keptEncryptionPdf({
  Map<String, String?> encrypt = const {},
  String cfm = 'AESV3',
  bool userPassword = false,
  String id = keptEncryptionId,
}) {
  final entries = <String, String?>{
    'Filter': '/Standard',
    'V': '5',
    'R': '6',
    'Length': '256',
    'O': userPassword
        ? '<e1172bc62acb8c0d0ba33c9a13f4e1fb7cc147dee272d2beb0aa016fecc6e1509bd0688f788cce9e96f93b0f875d42d8>'
        : '<d7f965012db134a81ef430ac0c5398c835dfab9cde4432662d5a850c1332c0cdfa5f662345e7fbd630917df85f4e9284>',
    'U': userPassword
        ? '<e8f07e6f09e596661141685d2462cdfea305def6644f008cb71838cba5b71d49b340cde93350b5dfd7f16014d2ab0457>'
        : '<68e07762b8fe2531970e8064f96df6c012f641209af3ae044678a467d25bdeca587875ffef6e01b9d1a33370b849c1fc>',
    'OE': userPassword
        ? '<e20dd38d80cd96a77e4d38f8c50412376cf93bfb399cd4d469be7e553ea77f5c>'
        : '<d171584cfa0eb97511af8ca381c72b6b4e25751e47bb36d7f85f8ddb0ffc98b6>',
    'UE': userPassword
        ? '<f3ff7911b23123f3f948c4bb64b54eb83d4402e172a48197e77df0f7ee3d6921>'
        : '<53c94f1aba439a67eda1618d2df9b308af4578c296ac650e2ce6b5ff3cf50fa3>',
    'P': '-3900',
    'Perms': userPassword
        ? '<457c9dad6e5459db95961c79e25c7b2d>'
        : '<ea01b8c9fd2eea1be81c5e6dd445adfa>',
    'CF': '<< /StdCF << /AuthEvent /DocOpen /CFM /$cfm /Length 32 >> >>',
    'StmF': '/StdCF',
    'StrF': '/StdCF',
    ...encrypt,
  };
  return _offsetPdf([
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 10 10] >>',
    '<< ${[for (final e in entries.entries)
      if (e.value != null) '/${e.key} ${e.value}'].join(' ')} >>',
  ], trailerExtra: '/Encrypt 4 0 R $id');
}

/// The CMap text of a simple font's /ToUnicode stream: one byte codes, with
/// [body] as the bf sections.
String _toUnicodeCmap(String body, {String eol = '\n'}) => [
  'begincmap',
  '1 begincodespacerange',
  '<00> <FF>',
  'endcodespacerange',
  body,
  'endcmap',
  '',
].join(eol);

/// One page that draws four lines, each in a Helvetica whose /ToUnicode CMap
/// is laid out in a way a reader that takes one range per text line loses:
///
/// | Line (top down) | Font | The CMap | Text drawn | Extracted |
/// |---|---|---|---|---|
/// | 1 | `/F1` | bfrange, every line ends in a bare CR | `!"` | `HI` |
/// | 2 | `/F2` | three bfrange entries on one line | `!"#` | `HIJ` |
/// | 3 | `/F3` | notdefrange alone, every line ends in a bare CR | codes 1, 2 | nothing: a notdefrange maps to a CID, never to Unicode |
/// | 4 | `/F4` | bfrange whose array holds one element per line | `!"#` | `HIJ` |
final Uint8List splitRangeCmapsPdf = _offsetPdf([
  // 1: catalog
  '<< /Type /Catalog /Pages 2 0 R >>',
  // 2: page tree
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  // 3: page
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Resources << /Font << /F1 5 0 R /F2 6 0 R /F3 7 0 R /F4 8 0 R >> >> /Contents 4 0 R >>',
  // 4: content — one line per font, top down
  _streamBody(
    '',
    'BT /F1 18 Tf 72 720 Td (!") Tj ET\n'
        'BT /F2 18 Tf 72 680 Td (!"#) Tj ET\n'
        'BT /F3 18 Tf 72 640 Td (\\001\\002) Tj ET\n'
        'BT /F4 18 Tf 72 600 Td (!"#) Tj ET',
  ),
  // 5-8: the four fonts
  '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /ToUnicode 9 0 R >>',
  '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /ToUnicode 10 0 R >>',
  '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /ToUnicode 11 0 R >>',
  '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /ToUnicode 12 0 R >>',
  // 9: F1's CMap
  _streamBody(
    '',
    _toUnicodeCmap(
      '2 beginbfrange\r<21> <21> <0048>\r<22> <22> <0049>\rendbfrange',
      eol: '\r',
    ),
  ),
  // 10: F2's CMap
  _streamBody(
    '',
    _toUnicodeCmap(
      '2 beginbfrange\n<21> <21> <0048> <22> <23> [<0049> <004A>]\nendbfrange',
    ),
  ),
  // 11: F3's CMap
  _streamBody(
    '',
    _toUnicodeCmap(
      '2 beginnotdefrange\r<01> <01> <0041>\r<02> <02> <0042>\rendnotdefrange',
      eol: '\r',
    ),
  ),
  // 12: F4's CMap
  _streamBody(
    '',
    _toUnicodeCmap(
      '1 beginbfrange\n<21> <23> [\n<0048>\n<0049>\n<004A>\n]\nendbfrange',
    ),
  ),
]);

/// The name of the font in [delimiterNamePdf]'s resources, as the file spells
/// it: it holds `(`, `)`, `<`, `>`, `[`, `]`, `{`, `}`, `/`, `%`, `#` and a
/// space.
const _delimiterFontName = 'F#28#29#3C#3E#5B#5D#7B#7D#2F#25#23#20';

/// One page that draws `!` in a font whose resource name holds every PDF
/// delimiter, `#`, a space and a non-ASCII byte. The font maps `!` to `X`
/// through /ToUnicode and is the only font the page has, so the text reads
/// `X` only while the name still finds the font.
final Uint8List delimiterNamePdf = _offsetPdf([
  // 1: catalog
  '<< /Type /Catalog /Pages 2 0 R >>',
  // 2: page tree
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  // 3: page
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Resources << /Font << /$_delimiterFontName 5 0 R >> >> /Contents 4 0 R >>',
  // 4: content
  _streamBody('', 'BT /$_delimiterFontName 18 Tf 72 720 Td (!) Tj ET'),
  // 5: the font
  '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /ToUnicode 6 0 R >>',
  // 6: its CMap
  _streamBody('', _toUnicodeCmap('1 beginbfchar\n<21> <0058>\nendbfchar')),
]);

/// One page that draws `!` in a font whose /ToUnicode maps it to `X`. The
/// font is the only one the page has; [resource] is its name in the page's
/// /Font dictionary and [content] the name the content stream selects it by,
/// each exactly as the file spells it: one character per byte, `#` escapes
/// included. The text reads `X` only while both spellings find the font.
Uint8List nameBytesPdf({
  required String resource,
  required String content,
}) => _offsetPdf([
  // 1: catalog
  '<< /Type /Catalog /Pages 2 0 R >>',
  // 2: page tree
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  // 3: page
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Resources << /Font << /$resource 5 0 R >> >> /Contents 4 0 R >>',
  // 4: content
  _streamBody('', 'BT /$content 18 Tf 72 720 Td (!) Tj ET'),
  // 5: the font
  '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /ToUnicode 6 0 R >>',
  // 6: its CMap
  _streamBody('', _toUnicodeCmap('1 beginbfchar\n<21> <0058>\nendbfchar')),
]);

/// One page that draws a 1×1 gray image named [name] in the file's spelling
/// (one character per byte, `#` escapes included), 100 points square at
/// (50, 50).
Uint8List imageNamePdf(String name) => _offsetPdf([
  // 1: catalog
  '<< /Type /Catalog /Pages 2 0 R >>',
  // 2: page tree
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  // 3: page
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Resources << /XObject << /$name 5 0 R >> >> /Contents 4 0 R >>',
  // 4: content
  _streamBody('', 'q 100 0 0 100 50 50 cm /$name Do Q'),
  // 5: the image
  _streamBody(
    '/Type /XObject /Subtype /Image /Width 1 /Height 1 /ColorSpace /DeviceGray /BitsPerComponent 8',
    '\x80',
  ),
]);

/// A radio group `r` whose only on-state is the name `#E9`: the single byte
/// 0xE9, which is no UTF-8.
final Uint8List latin1StateRadioPdf = _offsetPdf([
  // 1: catalog
  '<< /Type /Catalog /Pages 2 0 R /AcroForm << /Fields [4 0 R] >> >>',
  // 2: page tree
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  // 3: page
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 200] >>',
  // 4: the group
  '<< /FT /Btn /Ff 32768 /T (r) /Kids [5 0 R] /V /Off >>',
  // 5: its widget
  '<< /Subtype /Widget /Parent 4 0 R /T (k) /Rect [0 0 10 10] /AS /Off /AP << /N << /#E9 << >> /Off << >> >> >> >>',
]);

/// The two font names of [twoInvalidNamesPdf], one character per byte: `F`
/// with 0xE9, and `F` with 0xE8. Neither is UTF-8.
const twoInvalidNames = ['F\u00E9', 'F\u00E8'];

/// One page with two fonts whose names are different byte strings that are
/// no UTF-8, drawn on two lines: `!` reads `X` in the first and `Y` in the
/// second. The text holds both letters only while the two names stay apart.
final Uint8List twoInvalidNamesPdf = _offsetPdf([
  // 1: catalog
  '<< /Type /Catalog /Pages 2 0 R >>',
  // 2: page tree
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  // 3: page
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Resources << /Font << /${twoInvalidNames[0]} 5 0 R /${twoInvalidNames[1]} 7 0 R >> >> /Contents 4 0 R >>',
  // 4: content
  _streamBody(
    '',
    'BT /${twoInvalidNames[0]} 18 Tf 72 720 Td (!) Tj ET\n'
        'BT /${twoInvalidNames[1]} 18 Tf 72 680 Td (!) Tj ET',
  ),
  // 5: the first font
  '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /ToUnicode 6 0 R >>',
  // 6: its CMap
  _streamBody('', _toUnicodeCmap('1 beginbfchar\n<21> <0058>\nendbfchar')),
  // 7: the second font
  '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /ToUnicode 8 0 R >>',
  // 8: its CMap
  _streamBody('', _toUnicodeCmap('1 beginbfchar\n<21> <0059>\nendbfchar')),
]);

/// One page with two fonts, one named `F X` (a space) and one `F(Y` (a
/// delimiter), both spelled with `#` escapes, drawn far apart: `!` reads `X`
/// near the top and `Y` low on the page. Redacting the top line makes the
/// engine write the rest of the content stream again, so `Y` shows only
/// while that write spells the name `F#28Y` as the file did.
final Uint8List escapedNamesPdf = _offsetPdf([
  // 1: catalog
  '<< /Type /Catalog /Pages 2 0 R >>',
  // 2: page tree
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  // 3: page
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Resources << /Font << /F#20X 5 0 R /F#28Y 7 0 R >> >> /Contents 4 0 R >>',
  // 4: content
  _streamBody(
    '',
    'BT /F#20X 18 Tf 72 720 Td (!) Tj ET\n'
        'BT /F#28Y 18 Tf 72 300 Td (!) Tj ET',
  ),
  // 5: the first font
  '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /ToUnicode 6 0 R >>',
  // 6: its CMap
  _streamBody('', _toUnicodeCmap('1 beginbfchar\n<21> <0058>\nendbfchar')),
  // 7: the second font
  '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /ToUnicode 8 0 R >>',
  // 8: its CMap
  _streamBody('', _toUnicodeCmap('1 beginbfchar\n<21> <0059>\nendbfchar')),
]);

/// Two pages, each with a word at (20, 150) under a box the test redacts and
/// `PUBLIC` below it, and each secret in a place the page does not own: a
/// field whose widget is written inside `/Annots`, a structure element written
/// inside its parent, the lists of marked content both pages share, a viewport
/// over the word, and a hidden template page. The first page shows a blank
/// Type 3 glyph that states no box.
final Uint8List redactionLeftoversPdf = () {
  String page(int content, String extra) =>
      '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 300] '
      '/Contents $content 0 R /Resources 7 0 R $extra >>';
  String content(int page, String extra) => _streamBody(
    '',
    '/Span /MC$page BDC BT /F1 12 Tf 1 0 0 1 20 150 Tm (WORD) Tj ET EMC\n'
        'BT /F1 12 Tf 1 0 0 1 20 60 Tm (PUBLIC) Tj $extra ET',
  );
  return _offsetPdf([
    // 1: catalog
    ('<< /Type /Catalog /Pages 2 0 R /AcroForm << /Fields [9 0 R] >> '
        '/StructTreeRoot 10 0 R /Names << /Templates << /Names [(t) 12 0 R] >> >> >>'),
    // 2: page tree
    '<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 >>',
    // 3 and 4: the pages
    page(
      5,
      '/Annots [<< /Type /Annot /Subtype /Widget /Parent 9 0 R /Rect [20 145 60 165] >>] '
      '/VP [<< /BBox [10 140 90 170] /Name (SECRET-VIEWPORT) >>]',
    ),
    page(6, ''),
    // 5 and 6: their content
    content(0, '/T3 12 Tf 1 0 0 1 200 60 Tm ( ) Tj'),
    content(1, ''),
    // 7: the resources both name
    ('<< /Font << /F1 8 0 R /T3 13 0 R >> /Properties << '
        '/MC0 << /MCID 0 /ActualText (SECRET-FIRSTLIST) >> '
        '/MC1 << /ActualText (SECRET-SECONDLIST) >> >> >>'),
    // 8: font
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
    // 9: the field
    '<< /FT /Tx /T (name) /V (SECRET-VALUE) /DV (SECRET-DEFAULT) >>',
    // 10 and 11: the structure tree, and an element with one written inside it
    '<< /Type /StructTreeRoot /K 11 0 R >>',
    ('<< /Type /StructElem /S /P /P 10 0 R /Pg 3 0 R '
        '/K [<< /S /Span /K 0 /ActualText (SECRET-ACTUAL) /Alt (SECRET-ALT) >>] >>'),
    // 12: a page of no page tree
    '<< /Type /Template /MediaBox [0 0 300 300] >>',
    // 13 and 14: a Type 3 font of one blank glyph
    ('<< /Type /Font /Subtype /Type3 /FontBBox [0 0 0 0] /FontMatrix [0.001 0 0 0.001 0 0] '
        '/FirstChar 32 /LastChar 32 /Widths [500] /Encoding << /Differences [32 /space] >> '
        '/CharProcs << /space 14 0 R >> >>'),
    _streamBody('', '500 0 d0'),
  ]);
}();

/// One page with a text field `given`, and a mark in every place a sanitize
/// removes: `JS-` in a script, `META-` in metadata, `DATA-` in a program's own
/// data, `FILE-` in a file, `PLAY-` in media, `WEB-` in an address and `OUT-` in
/// an action that reaches outside. `KEPT-SCAN` is the picture of a JPEG and
/// `KEPT-JUMP` a jump that an action chains after one that goes.
final Uint8List sanitizePlacesPdf = () {
  String segment(int marker, String data) =>
      '\u00FF${String.fromCharCode(marker)}\u0000'
      '${String.fromCharCode(data.length + 2)}$data';
  return _offsetPdf([
    // 1: catalog
    ('<< /Type /Catalog /Pages 2 0 R /AcroForm << /Fields [4 0 R] /XFA 5 0 R >> '
        '/PieceInfo << /App << /Private (DATA-CATALOG) >> >> /Metadata 6 0 R >>'),
    // 2: page tree
    '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
    // 3: page
    ('<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 300] /AA << /O << /S /JavaScript /JS (JS-PAGE) >> >> '
        '/PieceInfo << /App << /Private (DATA-PAGE) >> >> /Annots [4 0 R 7 0 R 8 0 R 9 0 R 10 0 R 13 0 R 16 0 R 17 0 R 18 0 R] '
        '/Resources << /XObject << /Im0 12 0 R >> >> >>'),
    // 4: the field and its widget
    ('<< /Type /Annot /Subtype /Widget /FT /Tx /T (given) /V (v) /Rect [10 10 50 20] '
        '/AA << /K << /S /JavaScript /JS (JS-FIELD) >> >> >>'),
    // 5: the form's XFA layer
    _streamBody(
      '',
      '<template><event><script>JS-XFA</script></event></template>',
    ),
    // 6: XMP
    _streamBody('/Type /Metadata /Subtype /XML', 'META-XMP'),
    // 7 to 9: links
    '<< /Type /Annot /Subtype /Link /Rect [10 30 50 40] /A << /S /URI /URI (javascript:JS-LINK) >> >>',
    '<< /Type /Annot /Subtype /Link /Rect [10 50 50 60] /PA << /S /JavaScript /JS (JS-PA) >> >>',
    '<< /Type /Annot /Subtype /Link /Rect [10 70 50 80] /A << /S /URI /URI (WEB-ADDRESS) >> >>',
    // 10 and 11: a sound
    '<< /Type /Annot /Subtype /Sound /Rect [10 90 50 100] /Sound 11 0 R >>',
    _streamBody('/R 8000', 'PLAY-SOUND'),
    // 12: a JPEG with metadata inside it
    _streamBody(
      '/Type /XObject /Subtype /Image /Width 1 /Height 1 /ColorSpace /DeviceGray '
          '/BitsPerComponent 8 /Filter /DCTDecode',
      '\u00FF\u00D8${segment(0xE1, 'Exif\u0000\u0000META-EXIF')}'
          '${segment(0xFE, 'META-COMMENT')}${segment(0xDA, '\u0001')}KEPT-SCAN\u00FF\u00D9',
    ),
    // 13 and 14: a 3D model with a script
    '<< /Type /Annot /Subtype /3D /Rect [10 110 50 120] /3DD 14 0 R >>',
    _streamBody('/Type /3D /Subtype /U3D /OnInstantiate 15 0 R', 'PLAY-MODEL'),
    _streamBody('', 'JS-MODEL'),
    // 16 to 18: an attached file, a program and another document
    ('<< /Type /Annot /Subtype /FileAttachment /Rect [10 130 50 140] '
        '/FS << /Type /Filespec /F (a) /EF << /F 19 0 R >> >> >>'),
    ('<< /Type /Annot /Subtype /Link /Rect [10 150 50 160] /A << /S /Launch /F (OUT-PROGRAM) '
        '/Next << /S /GoTo /D [3 0 R /Fit] /Note (KEPT-JUMP) >> >> >>'),
    '<< /Type /Annot /Subtype /Link /Rect [10 170 50 180] /A << /S /GoToR /F (OUT-FILE) >> >>',
    _streamBody('/Type /EmbeddedFile', 'FILE-ATTACHED'),
  ]);
}();

/// A form that is XFA alone, with a script in it.
final Uint8List scriptedXfaFormPdf = _offsetPdf([
  // 1: catalog
  '<< /Type /Catalog /Pages 2 0 R /AcroForm << /Fields [] /XFA 4 0 R >> >>',
  // 2: page tree
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  // 3: page
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] >>',
  // 4: the XFA document
  _streamBody(
    '/Filter /ASCIIHexDecode',
    _asciiHex(
      '<xdp:xdp xmlns:xdp="http://ns.adobe.com/xdp/">'
      '<template xmlns="http://www.xfa.org/schema/xfa-template/3.3/">'
      '<subform name="form1"><field name="given"><ui><textEdit/></ui>'
      '<event activity="exit"><script>JS-XFAFORM</script></event>'
      '</field></subform></template></xdp:xdp>',
    ),
  ),
]);

/// One page of 300 by 300 points that shows `SECRET` and, away from it,
/// `PUBLIC`, with [page] in its dictionary. With [isSideways] the word runs up
/// the page, as a landscape page that `/Rotate` turns upright is written.
Uint8List turnedWordPdf({
  String page = '',
  bool isSideways = false,
}) => _offsetPdf([
  // 1: catalog
  '<< /Type /Catalog /Pages 2 0 R >>',
  // 2: page tree
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  // 3: page
  ('<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 300] /Contents 4 0 R '
      '/Resources << /Font << /F1 5 0 R >> >> $page >>'),
  // 4: content
  _streamBody(
    '',
    'BT /F1 20 Tf ${isSideways ? '0 1 -1 0 200 150' : '1 0 0 1 150 200'} Tm (SECRET) Tj '
        '1 0 0 1 40 60 Tm (PUBLIC) Tj ET',
  ),
  // 5: font
  '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
]);

/// One page with `SECRET` drawn at (20, 150) in a way that a redaction can judge
/// wrongly, and `PUBLIC` at (20, 60).
///
/// - `width`: thirty codes that the font's `/Widths` leaves out stand before the
///   word, which `/MissingWidth` puts at 207.
/// - `inherited`: a form draws both words, and only the page tree names it.
/// - `order`: a field under the word, named by the form's calculation order.
/// - `mark`: a `/Redact` annotation over the word, written inside `/Annots`.
/// - `image`: an image under the word, and one beside `PUBLIC`.
/// - `font`: the word is in a font the engine cannot place, on a second page.
Uint8List judgedRedactionPdf(String shape) {
  const word = 'BT /F1 12 Tf 1 0 0 1 20 150 Tm (SECRET) Tj ET\n';
  const public = 'BT /F1 12 Tf 1 0 0 1 20 60 Tm (PUBLIC) Tj ET\n';
  const own =
      '/Resources << /Font << /F1 5 0 R >> /XObject << /Im0 6 0 R /Im1 7 0 R >> >>';
  final spaces = ' ' * 30;
  final widths = List.filled(26, 700).join(' ');
  final (catalog, tree, page, content, font, six, seven) = switch (shape) {
    'width' => (
      '',
      '',
      own,
      'BT /F1 12 Tf 1 0 0 1 20 150 Tm (A${spaces}SECRET) Tj ET\n'
          'BT /F1 12 Tf 1 0 0 1 20 60 Tm (PUBLIC) Tj ET\n',
      '<< /Type /Font /Subtype /TrueType /BaseFont /Helvetica /Encoding /WinAnsiEncoding '
          '/FirstChar 65 /LastChar 90 /Widths [$widths] '
          '/FontDescriptor << /Type /FontDescriptor /MissingWidth 500 >> >>',
      '<< >>',
      '<< >>',
    ),
    'inherited' => (
      '',
      '/Resources << /XObject << /Fm 6 0 R >> >>',
      '',
      '/Fm Do\n',
      '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
      _streamBody(
        '/Type /XObject /Subtype /Form /BBox [0 0 300 300] /Resources << /Font << /F1 5 0 R >> >>',
        '$word$public',
      ),
      '<< >>',
    ),
    'order' => (
      '/AcroForm << /Fields [6 0 R] /CO [6 0 R] >>',
      '',
      '$own /Annots [7 0 R]',
      '$word$public',
      '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
      '<< /FT /Tx /T (total) /V (SECRET) /Kids [7 0 R] >>',
      '<< /Type /Annot /Subtype /Widget /Parent 6 0 R /Rect [20 145 70 165] >>',
    ),
    'mark' => (
      '',
      '',
      '$own /Annots [<< /Type /Annot /Subtype /Redact /Rect [15 140 100 170] >>]',
      '$word$public',
      '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
      '<< >>',
      '<< >>',
    ),
    'image' => (
      '',
      '',
      own,
      'q 60 0 0 20 20 145 cm /Im0 Do Q q 9 0 0 9 200 20 cm /Im1 Do Q $word$public',
      '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
      _streamBody(
        '/Type /XObject /Subtype /Image /Width 2 /Height 1 /ColorSpace /DeviceGray /BitsPerComponent 8',
        'AB',
      ),
      _streamBody(
        '/Type /XObject /Subtype /Image /Width 2 /Height 1 /ColorSpace /DeviceGray /BitsPerComponent 8',
        'CD',
      ),
    ),
    'font' => (
      '',
      '',
      own,
      '$word$public',
      '<< /Type /Font /Subtype /Type0 /BaseFont /X /Encoding /Unknown >>',
      '<< >>',
      '<< >>',
    ),
    _ => throw ArgumentError.value(shape, 'shape'),
  };
  return _offsetPdf([
    // 1: catalog
    '<< /Type /Catalog /Pages 2 0 R $catalog >>',
    // 2: page tree; the second page is blank before the one the shape is on
    shape == 'font'
        ? '<< /Type /Pages /Kids [8 0 R 3 0 R] /Count 2 >>'
        : '<< /Type /Pages /Kids [3 0 R] /Count 1 $tree >>',
    // 3 and 4: the page and its content
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 300] /Contents 4 0 R $page >>',
    _streamBody('', content),
    // 5: font
    font,
    // 6 and 7: what the shape needs
    six,
    seven,
    // 8: a blank page
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 300] >>',
  ]);
}

/// Two encrypted files this package wrote and could not read, each two pages
/// with its catalog in an object stream: the enciphered bytes of the stream
/// begin like Flate data. The password of both is `test-password`.
/// Deliberately left out of handwritten_fixtures_test.dart: they are locked.
final List<Uint8List> encryptedObjectStreamPdfs = [
  base64Decode(
    'JVBERi0xLjcKJYCBgoMKMjAgMCBvYmoKPDwvQ0YgPDwvU3RkQ0YgPDwvQXV0aEV2ZW50IC9E'
    'b2NPcGVuL0NGTSAvQUVTVjIvTGVuZ3RoIDE2Pj4+Pi9GaWx0ZXIgL1N0YW5kYXJkL0xlbmd0'
    'aCAxMjgvTyA8RkM1REY0RjYyQUI2QzMzOTUyQTg2NDBFQzFFRkFERjRFQ0Y3MTM4NTgyRDE0'
    'MTIzMkY0MDdDQkNCQzhGRDMwMz4vUCAtNC9SIDQvU3RtRiAvU3RkQ0YvU3RyRiAvU3RkQ0Yv'
    'VSA8NzUzQUYyNjk2QTJENDcxNDBDRjQxNzQ2RTIwNzRERDYwMDAwMDAwMDAwMDAwMDAwMDAw'
    'MDAwMDAwMDAwMDAwMD4vViA0Pj4KZW5kb2JqCjE2IDAgb2JqCjw8L0xlbmd0aCA5Nj4+CnN0'
    'cmVhbQpe9Fg4y9euFh18GvKGlzIc2hjtbKVxZcNDc0BGufZmNI4I7PhXY6a9Xe8YyaxxdxoO'
    '13vZRsqT1mY7qGZjoPh91GuuXyx9LTcgBn0h24OHnSkd4AITk5z0yt48c1nLXAAKZW5kc3Ry'
    'ZWFtCmVuZG9iagoxOCAwIG9iago8PC9MZW5ndGggOTY+PgpzdHJlYW0K8bnktSs1kR+VYnXg'
    'Koydbph+JFAIVMZAnVLTlbbciOGjsZGcu01qigThwDUP+PLs6hSAP37giRid7QgIus35ilrJ'
    'CPQpjj4eCHZ6o6dzfIhaFmQ81kpcPwTp/Wy0MgHjCmVuZHN0cmVhbQplbmRvYmoKMjEgMCBv'
    'YmoKPDwvRmlsdGVyIC9GbGF0ZURlY29kZS9GaXJzdCAzNy9MZW5ndGggMjcyL04gNi9UeXBl'
    'IC9PYmpTdG0+PgpzdHJlYW0K0zYYhX70MTe5b9AibY7XVn+CoHC1vIxLzh4466fj5HVMnVbW'
    'oXjosjZHiM2LiQ2ZpynhB3eMo1emD2xj9L8aKSmMdD0fvbTb1lgvZ2V14uhJHO5LGBNZMsmZ'
    'MomHfQQDeONKkhPa73q4wld9Y1Gkow4YBDE7IOowzlZb19+w+S3h+U+1BOxklCNSgjcPkctj'
    'DNFikJhjJe7PSZyqc4vVUXCJwa6QpSq9JsE8q67GyDYjbbkHufV7nY9BwK8hjN5vLaKTC5oF'
    'y0N35+kSU4Vd1ySH47XFC6fZcf51Lad3yk1hlIsCxx9gIxVnGWSSoNGZoVIbijmSY8bLzrXH'
    'LPtSgfM5jUBukmmV863Fd9vj9YoKZW5kc3RyZWFtCmVuZG9iagoyMiAwIG9iago8PC9FbmNy'
    'eXB0IDIwIDAgUi9GaWx0ZXIgL0ZsYXRlRGVjb2RlL0lEIFs8ODFBQjcxNzU1NEEzRUNFNTQ3'
    'OTc4Q0FDNDc4NDdERkM+IDw4MUFCNzE3NTU0QTNFQ0U1NDc5NzhDQUM0Nzg0N0RGQz5dL0lu'
    'Zm8gMTkgMCBSL0xlbmd0aCA1Ni9Sb290IDEzIDAgUi9TaXplIDIzL1R5cGUgL1hSZWYvVyBb'
    'MSAyIDJdPj4Kc3RyZWFtCnjalcuxDQAgDAPBdwI1FUswCxvDbkFRJqA5vQsDEcbEyfonvyRK'
    'TFo1m3Squhgg2yC/8ACjlhqKCmVuZHN0cmVhbQplbmRvYmoKc3RhcnR4cmVmCjk1NgolJUVP'
    'Rgo=',
  ),
  base64Decode(
    'JVBERi0xLjcKJYCBgoMKMjAgMCBvYmoKPDwvQ0YgPDwvU3RkQ0YgPDwvQXV0aEV2ZW50IC9E'
    'b2NPcGVuL0NGTSAvQUVTVjIvTGVuZ3RoIDE2Pj4+Pi9GaWx0ZXIgL1N0YW5kYXJkL0xlbmd0'
    'aCAxMjgvTyA8RkM1REY0RjYyQUI2QzMzOTUyQTg2NDBFQzFFRkFERjRFQ0Y3MTM4NTgyRDE0'
    'MTIzMkY0MDdDQkNCQzhGRDMwMz4vUCAtNC9SIDQvU3RtRiAvU3RkQ0YvU3RyRiAvU3RkQ0Yv'
    'VSA8NjU4NzNBN0IzREQ2ODRDRjhFRDU3RDY3M0IzOUJERDQwMDAwMDAwMDAwMDAwMDAwMDAw'
    'MDAwMDAwMDAwMDAwMD4vViA0Pj4KZW5kb2JqCjE2IDAgb2JqCjw8L0xlbmd0aCA5Nj4+CnN0'
    'cmVhbQqEhjzOb/AAxXhlTy77WB7DDzUMdWXsBsomZmPirGWPOhL2EevHmB/nYcjW8hj9KRzo'
    'DWGQS1ELnlYLDkChbs8cyU9OrEunEt49qNzSf3afhyKlnMjoT1/yVEO0VTOite0KZW5kc3Ry'
    'ZWFtCmVuZG9iagoxOCAwIG9iago8PC9MZW5ndGggOTY+PgpzdHJlYW0KhSC1HZByngP1PgbJ'
    'hb+fpdCSjQmJITwtHSCTY7nca17nywRnHISbDxFKere46sz12HFCAkGhA7yUuuDBmOyuKcG3'
    'Or+UL8v6mk7yo0yUDV+1ysJfitZEgPKzXIy9gkF8CmVuZHN0cmVhbQplbmRvYmoKMjEgMCBv'
    'YmoKPDwvRmlsdGVyIC9GbGF0ZURlY29kZS9GaXJzdCAzNy9MZW5ndGggMjcyL04gNi9UeXBl'
    'IC9PYmpTdG0+PgpzdHJlYW0KUjClEPoIcEmajvw5ZcrKmP1YUvyZHBgoSTSCJHYxUdKrp1EJ'
    'sE+O4RpAsnHwKvAQKmU+Lcs1Hr5DL6p3ByyLr6yCo0uoNyznqBZ6ztVXghnSOUouSihuzA73'
    'JGVavSZGjod1A02YN4Q8WHlcrZCZiKVGrvYD3pfvlf/pPkpqXB4Alvtl9Z+OXj2umcD5UoQ7'
    'daVtxlwvJSY2JDbAFd+VvKQKITbAk/qr5gfVt+6aE3SpTtBRrAJgjlYZNFFbZSLPqZSo417+'
    'BtIh0W6lBQ3W/lmoaRRKGD92dbwYDHQWrkamKJqAqAgbmWtX2PIrXC9+BCNZg3lkO7WdJ5If'
    'BfZCe2v+C5zsUF7+FQ9PaQ7HWHkKZW5kc3RyZWFtCmVuZG9iagoyMiAwIG9iago8PC9FbmNy'
    'eXB0IDIwIDAgUi9GaWx0ZXIgL0ZsYXRlRGVjb2RlL0lEIFs8OUVDOTZCRjFDNDM0OTkxRTU4'
    'MDg3RjgxQ0RFNjk4REY+IDw5RUM5NkJGMUM0MzQ5OTFFNTgwODdGODFDREU2OThERj5dL0lu'
    'Zm8gMTkgMCBSL0xlbmd0aCA1Ni9Sb290IDEzIDAgUi9TaXplIDIzL1R5cGUgL1hSZWYvVyBb'
    'MSAyIDJdPj4Kc3RyZWFtCnjalcuxDQAgDAPBdwI1FUswCxvDbkFRJqA5vQsDEcbEyfonvyRK'
    'TFo1m3Squhgg2yC/8ACjlhqKCmVuZHN0cmVhbQplbmRvYmoKc3RhcnR4cmVmCjk1NgolJUVP'
    'Rgo=',
  ),
];

/// Two pages, and a form that names the first object number no object has.
/// Deliberately left out of handwritten_fixtures_test.dart: the name
/// without an object is the damage it carries.
final Uint8List formNamesNextFreeObjectPdf = base64Decode(
  'JVBERi0xLjcKMSAwIG9iago8PCAvVHlwZSAvQ2F0YWxvZyAvUGFnZXMgMiAwIFIgL0Fjcm9G'
  'b3JtIDggMCBSID4+CmVuZG9iagoyIDAgb2JqCjw8IC9UeXBlIC9QYWdlcyAvS2lkcyBbMyAw'
  'IFIgNCAwIFJdIC9Db3VudCAyID4+CmVuZG9iagozIDAgb2JqCjw8IC9UeXBlIC9QYWdlIC9Q'
  'YXJlbnQgMiAwIFIgL01lZGlhQm94IFswIDAgMTAwIDEwMF0gL1Jlc291cmNlcyA8PCAvRm9u'
  'dCA8PCAvRjEgNyAwIFIgPj4gPj4gL0NvbnRlbnRzIDUgMCBSID4+CmVuZG9iago0IDAgb2Jq'
  'Cjw8IC9UeXBlIC9QYWdlIC9QYXJlbnQgMiAwIFIgL01lZGlhQm94IFswIDAgMTAwIDEwMF0g'
  'L1Jlc291cmNlcyA8PCAvRm9udCA8PCAvRjEgNyAwIFIgPj4gPj4gL0NvbnRlbnRzIDYgMCBS'
  'ID4+CmVuZG9iago1IDAgb2JqCjw8IC9MZW5ndGggMzMgPj4Kc3RyZWFtCkJUIC9GMSAxMiBU'
  'ZiAxMCA1MCBUZCAob25lKSBUaiBFVAplbmRzdHJlYW0KZW5kb2JqCjYgMCBvYmoKPDwgL0xl'
  'bmd0aCAzMyA+PgpzdHJlYW0KQlQgL0YxIDEyIFRmIDEwIDUwIFRkICh0d28pIFRqIEVUCmVu'
  'ZHN0cmVhbQplbmRvYmoKNyAwIG9iago8PCAvVHlwZSAvRm9udCAvU3VidHlwZSAvVHlwZTEg'
  'L0Jhc2VGb250IC9IZWx2ZXRpY2EgPj4KZW5kb2JqCnhyZWYKMCA4CjAwMDAwMDAwMDAgNjU1'
  'MzUgZiAKMDAwMDAwMDAwOSAwMDAwMCBuIAowMDAwMDAwMDc0IDAwMDAwIG4gCjAwMDAwMDAx'
  'MzcgMDAwMDAgbiAKMDAwMDAwMDI2MyAwMDAwMCBuIAowMDAwMDAwMzg5IDAwMDAwIG4gCjAw'
  'MDAwMDA0NzIgMDAwMDAgbiAKMDAwMDAwMDU1NSAwMDAwMCBuIAp0cmFpbGVyCjw8IC9TaXpl'
  'IDggL1Jvb3QgMSAwIFIgPj4Kc3RhcnR4cmVmCjYyNQolJUVPRgo=',
);

/// Two pages, and a page list that names an object, 99999, the file lacks.
/// Deliberately left out of handwritten_fixtures_test.dart: the name
/// without an object is the damage it carries.
final Uint8List pageListNamesMissingObjectPdf = base64Decode(
  'JVBERi0xLjcKMSAwIG9iago8PCAvVHlwZSAvQ2F0YWxvZyAvUGFnZXMgMiAwIFIgPj4KZW5k'
  'b2JqCjIgMCBvYmoKPDwgL1R5cGUgL1BhZ2VzIC9LaWRzIFszIDAgUiA0IDAgUiA5OTk5OSAw'
  'IFJdIC9Db3VudCAyID4+CmVuZG9iagozIDAgb2JqCjw8IC9UeXBlIC9QYWdlIC9QYXJlbnQg'
  'MiAwIFIgL01lZGlhQm94IFswIDAgMTAwIDEwMF0gL1Jlc291cmNlcyA8PCAvRm9udCA8PCAv'
  'RjEgNyAwIFIgPj4gPj4gL0NvbnRlbnRzIDUgMCBSID4+CmVuZG9iago0IDAgb2JqCjw8IC9U'
  'eXBlIC9QYWdlIC9QYXJlbnQgMiAwIFIgL01lZGlhQm94IFswIDAgMTAwIDEwMF0gL1Jlc291'
  'cmNlcyA8PCAvRm9udCA8PCAvRjEgNyAwIFIgPj4gPj4gL0NvbnRlbnRzIDYgMCBSID4+CmVu'
  'ZG9iago1IDAgb2JqCjw8IC9MZW5ndGggMzMgPj4Kc3RyZWFtCkJUIC9GMSAxMiBUZiAxMCA1'
  'MCBUZCAob25lKSBUaiBFVAplbmRzdHJlYW0KZW5kb2JqCjYgMCBvYmoKPDwgL0xlbmd0aCAz'
  'MyA+PgpzdHJlYW0KQlQgL0YxIDEyIFRmIDEwIDUwIFRkICh0d28pIFRqIEVUCmVuZHN0cmVh'
  'bQplbmRvYmoKNyAwIG9iago8PCAvVHlwZSAvRm9udCAvU3VidHlwZSAvVHlwZTEgL0Jhc2VG'
  'b250IC9IZWx2ZXRpY2EgPj4KZW5kb2JqCnhyZWYKMCA4CjAwMDAwMDAwMDAgNjU1MzUgZiAK'
  'MDAwMDAwMDAwOSAwMDAwMCBuIAowMDAwMDAwMDU4IDAwMDAwIG4gCjAwMDAwMDAxMzEgMDAw'
  'MDAgbiAKMDAwMDAwMDI1NyAwMDAwMCBuIAowMDAwMDAwMzgzIDAwMDAwIG4gCjAwMDAwMDA0'
  'NjYgMDAwMDAgbiAKMDAwMDAwMDU0OSAwMDAwMCBuIAp0cmFpbGVyCjw8IC9TaXplIDggL1Jv'
  'b3QgMSAwIFIgPj4Kc3RhcnR4cmVmCjYxOQolJUVPRgo=',
);

/// [threeWordPagesPdf] whose table [edit] changes, one string a row, the free
/// row first. The objects keep their places.
Uint8List _withRows(void Function(List<String> rows) edit) {
  final text = latin1.decode(threeWordPagesPdf);
  final from = text.indexOf('\n', text.indexOf('\nxref\n') + 6) + 1;
  final to = text.indexOf('trailer', from);
  final rows = [
    for (var at = from; at < to; at += 20) text.substring(at, at + 20),
  ];
  edit(rows);
  return latin1.encode(
    text.substring(0, from) + rows.join() + text.substring(to),
  );
}

/// Three pages whose table holds a comment between two rows. Deliberately left
/// out of handwritten_fixtures_test.dart with the two below: their tables are
/// the damage they carry.
final Uint8List commentedTablePdf = _withRows(
  (rows) => rows.insert(4, '% not a row of the table\n'),
);

/// Three pages, the second with a row that does not read.
final Uint8List unreadPageRowPdf = _withRows(
  (rows) => rows[4] = rows[4].replaceFirst(' n', ' z'),
);

/// Three pages under a page tree whose row does not read.
final Uint8List unreadPageTreeRowPdf = _withRows(
  (rows) => rows[2] = rows[2].replaceFirst(' n', ' z'),
);
