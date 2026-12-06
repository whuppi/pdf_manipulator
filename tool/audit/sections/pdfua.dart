// The PDF/UA section: holds validatePdfUa to what veraPDF's PDF/UA-1 profile
// says about every gate fixture.
//
//   VERAPDF=<launcher> dart run tool/audit/gate.dart --only pdfua
//
// Per fixture one row, both directions held: no false pass (validatePdfUa
// passing a file implies veraPDF passes it) and no false fail (veraPDF
// passing a file implies validatePdfUa passes it). Both verdicts are printed
// as notes. veraPDF judges the whole batch in one Java run, on the first
// case.

import 'dart:io';

import 'package:pdf_manipulator/pdf_manipulator.dart';

import '../gate.dart';
import '../support.dart';

const _table = 'tool/audit/tables/pdfua.tsv';

final pdfuaSection = Section(
  name: 'pdfua',
  tools: const ['verapdf'],
  table: _table,
  run: (r) => runCaseTable(r, _table, _cases),
);

final _cases = [
  for (final name in gateFixtures.keys)
    Case('pdfua-$name', (ctx) => _fixture(ctx, name)),
];

Map<String, VeraVerdict>? _verdicts;

/// veraPDF's verdict on every gate fixture, run once for the whole batch.
Map<String, VeraVerdict> _batch(Ctx ctx) {
  final known = _verdicts;
  if (known != null) return known;
  final dir = '${Directory(ctx.dir).parent.path}/pdfua-batch';
  Directory(dir).createSync(recursive: true);
  final files = [
    for (final e in gateFixtures.entries)
      (File('$dir/${e.key}.pdf')..writeAsBytesSync(e.value)).path,
  ];
  return _verdicts = veraPdf(veraLauncher(), 'ua1', files);
}

Future<void> _fixture(Ctx ctx, String name) async {
  final vera = _batch(ctx)[name]!;
  final doc = await ctx.pdf.open(input(gateFixtures[name]!));
  final PdfValidationReport report;
  try {
    report = await doc.validatePdfUa(level: PdfUaLevel.ua1);
  } finally {
    await doc.dispose();
  }
  final engine = report.isCompliant;
  ctx.notes.add('engine=${engine ? 'pass' : 'fail'} verapdf=$vera');
  ctx.expect(
    'no-false-pass',
    !engine || vera.compliant,
    'validatePdfUa passes a file veraPDF fails: $vera',
  );
  ctx.expect(
    'no-false-fail',
    engine || !vera.compliant,
    'validatePdfUa fails a file veraPDF passes: '
        '${report.errorCount} errors, ${report.warningCount} warnings',
  );
}
