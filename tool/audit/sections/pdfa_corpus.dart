// The PDF/A corpus section: holds validatePdfA to the labels of the veraPDF
// test corpus (PDF_A-1b at PDF/A-1b, PDF_A-2b at PDF/A-2b, PDF_A-3b at
// PDF/A-3b).
//
//   VERAPDF_CORPUS=<folder> dart run tool/audit/gate.dart --only pdfa-corpus
//
// <folder> is the one tool/audit/fetch_corpus.sh fills, which holds PDF_A-1b,
// PDF_A-2b and PDF_A-3b; the Makefile names it. The corpus labels each file in
// its name
// (`veraPDF test suite 6-2-2-t01-fail-a.pdf`: clause 6.2.2, expected verdict
// fail), and the one check of a row is that validatePdfA's verdict equals that
// label. A file the engine cannot open counts as not compliant.
//
// The table tool/audit/tables/pdfa_corpus.tsv holds one row per corpus file,
// `pdfa-corpus-<part>-<file name without its prefix and extension>`: pass for
// a file the engine judges as labelled, hollow for a mismatch it still has.
// The shared runner of the gate does the ratchet: a hollow row that now passes
// fails the gate until it is changed to pass.

import 'dart:io';

import 'package:pdf_manipulator/pdf_manipulator.dart';

import '../gate.dart';
import '../support.dart';

const _table = 'tool/audit/tables/pdfa_corpus.tsv';

final pdfaCorpusSection = Section(
  name: 'pdfa-corpus',
  tools: const ['corpus'],
  table: _table,
  run: (r) => runCaseTable(r, _table, _cases()),
);

const _parts = <String, PdfALevel>{
  'PDF_A-1b': PdfALevel.a1,
  'PDF_A-2b': PdfALevel.a2,
  'PDF_A-3b': PdfALevel.a3,
};

final _name = RegExp(
  r'^(?:veraPDF test suite )?(\d+(?:-\d+)*-t\d+-(pass|fail)-[a-z0-9]+)\.pdf$',
);

/// One case per corpus file, in the order of the corpus folder's paths.
List<Case> _cases() {
  final root = Platform.environment['VERAPDF_CORPUS']!;
  final cases = <Case>[];
  for (final part in _parts.entries) {
    final files =
        Directory('$root/${part.key}')
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) => f.path.endsWith('.pdf'))
            .toList()
          ..sort((a, b) => a.path.compareTo(b.path));
    for (final file in files) {
      final base = file.path.substring(file.path.lastIndexOf('/') + 1);
      final m = _name.firstMatch(base);
      if (m == null) {
        stderr.writeln('corpus file name follows no pattern: ${file.path}');
        exit(2);
      }
      cases.add(
        Case(
          'pdfa-corpus-${part.key.substring(6)}-${m.group(1)}',
          (ctx) => _file(ctx, file, part.value, m.group(2) == 'pass'),
        ),
      );
    }
  }
  return cases;
}

Future<void> _file(Ctx ctx, File file, PdfALevel level, bool labelPass) async {
  final bytes = file.readAsBytesSync();
  bool compliant;
  try {
    final doc = await ctx.pdf.open(PdfInput(MemorySource(bytes)));
    try {
      compliant = (await doc.validatePdfA(level: level)).isCompliant;
    } finally {
      await doc.dispose();
    }
  } on Object catch (e) {
    compliant = false;
    ctx.notes.add('open error: ${e.runtimeType}');
  }
  ctx.expect(
    'verdict-equals-label',
    compliant == labelPass,
    labelPass
        ? 'the file is labelled pass and validatePdfA calls it not compliant'
        : 'the file is labelled fail and validatePdfA calls it compliant',
  );
}
