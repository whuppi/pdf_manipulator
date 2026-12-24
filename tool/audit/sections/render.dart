// The render section: every page of the gate's fixtures (the first five of
// each) rendered by `render()` at 72 dpi, and page 1 of each also at 150 dpi,
// compared with pdftoppm and with PDFium (through pypdfium2, run by
// tool/audit/pdfium_render.py with the python PDFIUM_PYTHON names).
//
// Per pair of images two numbers are measured over RGB, a page with alpha
// composited on white first:
//   mad  the mean absolute difference of a channel, on the 0-255 scale.
//   bad  the fraction of pixels where any channel differs by more than 64.
// The spread is the pair (pdftoppm, PDFium); the nearer witness is the one
// with the smaller mad against ours.
//
// Per case:
//   1. size: ours and pdftoppm have the same pixel size, which follows from
//      the page box and dpi (the PdfRenderSize.dpi doc). PDFium may be one
//      row taller, see [_pdfiumRowsHigher]; any other size is a failure.
//   2. mad: ours against the nearer witness is at most
//      max(2 * spread mad, 3.0).
//   3. bad: the same witness's bad is at most max(2 * spread bad, 0.02).
// Two outside renderers disagree by the spread, so ours may disagree with the
// nearer one by twice that; it never needs to beat 3.0 and 0.02, the
// antialiasing floor seen on text pages.
//
// `--survey` writes <out>/render-survey.tsv, one line per case, and keeps
// every case's three images in its folder.

import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:pdf_manipulator/pdf_manipulator.dart';

import '../gate.dart';
import '../support.dart';

const _table = 'tool/audit/tables/render.tsv';

/// The most pages of one document the section renders.
const _maxPages = 5;

/// The floors of the rule: antialiasing alone moves a text page this far.
const _madFloor = 3.0;
const _badFloor = 0.02;

/// How many rows taller than pdftoppm's image PDFium's may be. pypdfium2
/// sizes a page as ceil(points * (dpi / 72)), and the product of a 792 pt
/// page at 150 dpi is 1650.0000000000002 in floating point, so it asks for
/// 1651 rows where pdftoppm and ours have 1650. The rows PDFium adds are
/// dropped from every comparison.
const _pdfiumRowsHigher = 1;

final renderSection = Section(
  name: 'render',
  tools: const ['pdftoppm', 'pdfinfo', 'pdfium'],
  table: _table,
  run: _run,
);

Future<SectionResult> _run(SectionRun r) async {
  final python = Platform.environment['PDFIUM_PYTHON']!;
  final survey = StringBuffer(
    'case\tsize\tppm_size\tpdfium_size\tmad_ppm\tbad_ppm\tmad_pdfium\t'
    'bad_pdfium\tmad_spread\tbad_spread\talpha_lt255\n',
  );
  final files = '${r.out}/render-fixtures';
  Directory(files).createSync(recursive: true);
  final fixtures = {...gateFixtures, ...imageFixtures};
  final cases = <Case>[];
  for (final e in fixtures.entries) {
    final path = '$files/${e.key}.pdf';
    File(path).writeAsBytesSync(e.value);
    final info = await pdfinfo(path);
    final pages = pageCount(info.out) ?? 0;
    for (var page = 1; page <= pages && page <= _maxPages; page++) {
      cases.add(
        Case(
          'render-${e.key}-p$page-72',
          (ctx) => _compare(ctx, python, e.value, path, page, 72, survey),
        ),
      );
    }
    if (pages > 0) {
      cases.add(
        Case(
          'render-${e.key}-p1-150',
          (ctx) => _compare(ctx, python, e.value, path, 1, 150, survey),
        ),
      );
    }
  }
  final result = await runCaseTable(r, _table, cases);
  if (r.survey) {
    File('${r.out}/render-survey.tsv').writeAsStringSync(survey.toString());
  }
  return result;
}

typedef _Metrics = ({double mad, double bad});

Future<void> _compare(
  Ctx ctx,
  String python,
  Uint8List bytes,
  String path,
  int page,
  int dpi,
  StringBuffer survey,
) async {
  final bitmap = await ctx.pdf.read(
    input(bytes),
    (doc) => doc.bitmap(
      page - 1,
      size: PdfRenderSize.dpi(dpi),
      format: const PdfRenderFormat.rgba(),
    ),
  );
  final ours = Rgba(bitmap.width, bitmap.height, bitmap.bytes);
  File('${ctx.dir}/ours.rgba').writeAsBytesSync(bitmap.bytes);

  final stem = '${ctx.dir}/pdftoppm';
  final ppm = await runTool('pdftoppm', [
    '-r',
    '$dpi',
    '-f',
    '$page',
    '-l',
    '$page',
    '-png',
    '-singlefile',
    path,
    stem,
  ]);
  ctx.expect('pdftoppm-ran', ppm.exitCode == 0, ppm.err);
  final pdfium = '${ctx.dir}/pdfium.png';
  final fium = await runTool(python, [
    'tool/audit/pdfium_render.py',
    path,
    '$page',
    '$dpi',
    pdfium,
  ]);
  ctx.expect('pdfium-ran', fium.exitCode == 0, fium.err);
  if (ppm.exitCode != 0 || fium.exitCode != 0) return;

  final theirs = decodePng(File('$stem.png').readAsBytesSync());
  final other = decodePng(File(pdfium).readAsBytesSync());
  final rowsHigher = other.height - ours.height;
  final sameSize =
      theirs.width == ours.width &&
      theirs.height == ours.height &&
      other.width == ours.width &&
      rowsHigher >= 0 &&
      rowsHigher <= _pdfiumRowsHigher;
  ctx.expect(
    'size',
    sameSize,
    'ours ${ours.width}x${ours.height}, pdftoppm ${theirs.width}x'
        '${theirs.height}, pdfium ${other.width}x${other.height}: pixel size is '
        'the page box in points times dpi / 72 (the PdfRenderSize.dpi doc)',
  );
  var alpha = 0;
  for (var i = 3; i < ours.pixels.length; i += 4) {
    if (ours.pixels[i] != 255) alpha++;
  }
  final alphaShare = alpha / (ours.width * ours.height);
  String num(double v) => v.toStringAsFixed(4);
  final _Metrics? a = sameSize ? _metrics(ours, theirs) : null;
  final _Metrics? b = sameSize ? _metrics(ours, other) : null;
  final _Metrics? s = sameSize ? _metrics(theirs, other) : null;
  String mad(_Metrics? m) => m == null ? 'n/a' : num(m.mad);
  String bad(_Metrics? m) => m == null ? 'n/a' : num(m.bad);
  ctx.notes.add(
    'ours-pdftoppm mad=${mad(a)} bad=${bad(a)} | '
    'ours-pdfium mad=${mad(b)} bad=${bad(b)} | '
    'pdftoppm-pdfium mad=${mad(s)} bad=${bad(s)} | '
    'alpha<255=${num(alphaShare)}',
  );
  survey.writeln(
    [
      ctx.name,
      '${ours.width}x${ours.height}',
      '${theirs.width}x${theirs.height}',
      '${other.width}x${other.height}',
      mad(a),
      bad(a),
      mad(b),
      bad(b),
      mad(s),
      bad(s),
      num(alphaShare),
    ].join('\t'),
  );
  if (a == null || b == null || s == null) return;

  final near = a.mad <= b.mad ? a : b;
  final witness = a.mad <= b.mad ? 'pdftoppm' : 'pdfium';
  final madLimit = max(2 * s.mad, _madFloor);
  final badLimit = max(2 * s.bad, _badFloor);
  ctx.expect(
    'mad',
    near.mad <= madLimit,
    'ours differs from $witness by mad ${num(near.mad)}, over the limit '
        '${num(madLimit)} (spread ${num(s.mad)})',
  );
  ctx.expect(
    'bad',
    near.bad <= badLimit,
    'ours differs from $witness in ${num(near.bad)} of its pixels, over the '
        'limit ${num(badLimit)} (spread ${num(s.bad)})',
  );
}

/// The metrics of [x] against [y] over the rows both have; the images share
/// a width.
_Metrics _metrics(Rgba x, Rgba y) {
  var sum = 0;
  var bad = 0;
  final count = x.width * min(x.height, y.height);
  for (var i = 0; i < count; i++) {
    final o = i * 4;
    final ax = x.pixels[o + 3];
    final ay = y.pixels[o + 3];
    var worst = 0;
    for (var c = 0; c < 3; c++) {
      final vx = (x.pixels[o + c] * ax + 255 * (255 - ax) + 127) ~/ 255;
      final vy = (y.pixels[o + c] * ay + 255 * (255 - ay) + 127) ~/ 255;
      final d = (vx - vy).abs();
      sum += d;
      if (d > worst) worst = d;
    }
    if (worst > 64) bad++;
  }
  return (mad: sum / (count * 3), bad: bad / count);
}
