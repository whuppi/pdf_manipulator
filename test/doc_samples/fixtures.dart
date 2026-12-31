// Inputs for the README sample tests, written by hand: the samples name a
// password, a form's fields and a search word that no other fixture holds.

import 'dart:convert';
import 'dart:typed_data';

/// The certificate and key of `testCertPem` in a PKCS#12 bundle whose
/// password is `p12-password`, the one the whole-file sample passes.
final Uint8List sampleCertificate = base64Decode(
  ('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'
      '9WMp4PkEED4j9+dYIp6GlVqCgDNhpsoCAggA'),
);

Uint8List _pdf(List<String> objects) {
  final out = StringBuffer('%PDF-1.7\n');
  final offsets = <int>[];
  for (var i = 0; i < objects.length; i++) {
    offsets.add(out.length);
    out.write('${i + 1} 0 obj\n${objects[i]}\nendobj\n');
  }
  final table = out.length;
  out.write('xref\n0 ${objects.length + 1}\n0000000000 65535 f \n');
  for (final offset in offsets) {
    out.write('${'$offset'.padLeft(10, '0')} 00000 n \n');
  }
  out.write(
    ('trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\n'
        'startxref\n$table\n%%EOF\n'),
  );
  return latin1.encode(out.toString());
}

String _stream(String content) =>
    '<< /Length ${content.length} >>\nstream\n$content\nendstream';

/// Pages that show one line of text each, at the given heights.
Uint8List textPdf(List<List<(double, String)>> pages) {
  final kids = [for (var i = 0; i < pages.length; i++) '${4 + i * 2} 0 R'];
  return _pdf([
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [${kids.join(' ')}] /Count ${pages.length} >>',
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
    for (var i = 0; i < pages.length; i++) ...[
      ('<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] '
          '/Resources << /Font << /F1 3 0 R >> >> /Contents ${5 + i * 2} 0 R >>'),
      _stream(
        [
          for (final (y, text) in pages[i])
            'BT /F1 12 Tf 80 $y Td ($text) Tj ET',
        ].join('\n'),
      ),
    ],
  ]);
}

/// The fields the form sample fills: a text field `name`, a checkbox `agree`,
/// a combo box `country` and a multi-select list `tags`.
final Uint8List sampleFormPdf = _pdf([
  ('<< /Type /Catalog /Pages 2 0 R /AcroForm << /Fields [5 0 R 6 0 R 7 0 R 8 0 R] '
      '/DA (/Helv 12 Tf 0 g) /DR << /Font << /Helv 4 0 R >> >> >> >>'),
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  ('<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] '
      '/Annots [5 0 R 6 0 R 7 0 R 8 0 R] >>'),
  '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
  ('<< /Type /Annot /Subtype /Widget /FT /Tx /T (name) /P 3 0 R '
      '/Rect [80 700 300 720] /DA (/Helv 12 Tf 0 g) >>'),
  ('<< /Type /Annot /Subtype /Widget /FT /Btn /T (agree) /P 3 0 R '
      '/Rect [80 660 100 680] /V /Off /AS /Off '
      '/AP << /N << /Yes 9 0 R /Off 9 0 R >> >> >>'),
  ('<< /Type /Annot /Subtype /Widget /FT /Ch /Ff 131072 /T (country) /P 3 0 R '
      '/Rect [80 620 300 640] /Opt [(DE) (FR)] /V (FR) /DA (/Helv 12 Tf 0 g) >>'),
  ('<< /Type /Annot /Subtype /Widget /FT /Ch /Ff 2097152 /T (tags) /P 3 0 R '
      '/Rect [80 500 300 600] /Opt [(a) (b) (c)] /DA (/Helv 12 Tf 0 g) >>'),
  '<< /Type /XObject /Subtype /Form /BBox [0 0 20 20] /Length 0 >>\nstream\n\nendstream',
]);
