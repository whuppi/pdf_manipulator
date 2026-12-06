// The veraPDF corpus measurement (`make test-pdfa-corpus`): validates every
// file of the veraPDF test corpus (PDF_A-2b at PDF/A-2b, PDF_A-3b at PDF/A-3b)
// with `validatePdfA` and compares the verdict with the one the file's name
// carries (`-pass-` or `-fail-`). The gate measures; it does not fix the engine.
//
//   dart run tool/pdfa/corpus.dart <corpus dir> [--write]
//
// <corpus dir> is the folder tool/pdfa/fetch_corpus.sh fills, the one that
// holds PDF_A-2b and PDF_A-3b. A file name reads
// `veraPDF test suite 6-2-2-t01-fail-a.pdf`: clause 6.2.2, expected verdict
// fail. A file the engine cannot open counts as not compliant and is printed
// as an open error.
//
// Two kinds of mismatch:
//   false-pass  the file is labelled fail, the engine calls it compliant.
//   false-fail  the file is labelled pass, the engine calls it not compliant.
//
// The wall is a ratchet. tool/pdfa/corpus_known.tsv lists every current
// mismatch as `<part>\t<path inside the part>\t<kind>`, sorted. A mismatch the
// table lacks is a regression; a listed row that no longer mismatches must be
// removed, so the table shrinks with every fix. `--write` rewrites the table
// from the run.
//
// Dev tool: dart:io is at home here, never in tests. Exit 0 = the run matches
// the table, 1 = a regression or a stale row, 2 = bad setup (corpus missing, a
// file name that follows no pattern).

import 'dart:io';
import 'dart:typed_data';

import 'package:pdf_manipulator/pdf_manipulator.dart';

const _table = 'tool/pdfa/corpus_known.tsv';

const _parts = <String, PdfALevel>{
  'PDF_A-2b': PdfALevel.a2,
  'PDF_A-3b': PdfALevel.a3,
};

final _name = RegExp(
  r'^(?:veraPDF test suite )?(\d+(?:-\d+)*)-t\d+-(pass|fail)-[a-z0-9]+\.pdf$',
);

class _Clause {
  int files = 0;
  int falsePasses = 0;
  int falseFails = 0;
}

Future<void> main(List<String> args) async {
  final write = args.contains('--write');
  final paths = args.where((a) => !a.startsWith('--')).toList();
  if (paths.length != 1) {
    stderr.writeln(
      'usage: dart run tool/pdfa/corpus.dart <corpus dir> [--write]',
    );
    exit(2);
  }
  final root = Directory(paths.single);

  final files = <String, List<File>>{};
  for (final part in _parts.keys) {
    final dir = Directory('${root.path}/$part');
    if (!dir.existsSync()) {
      stderr.writeln(
        'corpus missing: ${dir.path} (run tool/pdfa/fetch_corpus.sh)',
      );
      exit(2);
    }
    final list =
        dir
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) => f.path.endsWith('.pdf'))
            .toList()
          ..sort((a, b) => a.path.compareTo(b.path));
    for (final f in list) {
      if (!_name.hasMatch(_base(f.path))) {
        stderr.writeln('file name follows no pattern: ${f.path}');
        exit(2);
      }
    }
    files[part] = list;
  }

  final pdf = Pdf();
  final mismatches = <String>[];
  final clauses = <String, _Clause>{};
  final totals = <String, _Clause>{for (final p in _parts.keys) p: _Clause()};
  var openErrors = 0;

  for (final part in _parts.keys) {
    final prefix = '${root.path}/$part/';
    for (final file in files[part]!) {
      final m = _name.firstMatch(_base(file.path))!;
      final clause = m.group(1)!.replaceAll('-', '.');
      final expectPass = m.group(2) == 'pass';
      final verdict = await _verdict(pdf, file, _parts[part]!);
      if (verdict == null) openErrors++;
      final compliant = verdict ?? false;

      final stat = clauses.putIfAbsent(
        '${part.substring(6)} $clause',
        _Clause.new,
      );
      for (final s in [stat, totals[part]!]) {
        s.files++;
      }
      String? kind;
      if (!expectPass && compliant) {
        kind = 'false-pass';
        stat.falsePasses++;
        totals[part]!.falsePasses++;
      } else if (expectPass && !compliant) {
        kind = 'false-fail';
        stat.falseFails++;
        totals[part]!.falseFails++;
      }
      if (kind != null) {
        mismatches.add('$part\t${file.path.substring(prefix.length)}\t$kind');
      }
    }
  }
  await pdf.dispose();
  mismatches.sort();

  _printTable(clauses, totals, openErrors);

  if (write) {
    File(
      _table,
    ).writeAsStringSync(mismatches.isEmpty ? '' : '${mismatches.join('\n')}\n');
    stdout.writeln('wrote $_table: ${mismatches.length} rows');
    return;
  }

  final known = File(_table).existsSync()
      ? File(_table).readAsLinesSync().where((l) => l.isNotEmpty).toSet()
      : <String>{};
  final got = mismatches.toSet();
  final regressions = (got.difference(known).toList()..sort());
  final stale = (known.difference(got).toList()..sort());
  for (final r in regressions) {
    stdout.writeln(
      'REGRESSION (not in the table): ${r.replaceAll('\t', '  ')}',
    );
  }
  for (final r in stale) {
    stdout.writeln(
      'STALE ROW (no longer a mismatch, remove it): ${r.replaceAll('\t', '  ')}',
    );
  }
  stdout.writeln(
    '${got.length} mismatches, ${regressions.length} regressions, ${stale.length} stale rows',
  );
  exit(regressions.isEmpty && stale.isEmpty ? 0 : 1);
}

String _base(String path) => path.substring(path.lastIndexOf('/') + 1);

/// The engine's verdict, or null when the file cannot be opened or validated.
Future<bool?> _verdict(Pdf pdf, File file, PdfALevel level) async {
  final Uint8List bytes = file.readAsBytesSync();
  try {
    final doc = await pdf.open(PdfInput(MemorySource(bytes)));
    try {
      return (await doc.validatePdfA(level: level)).isCompliant;
    } finally {
      await doc.dispose();
    }
  } on Object catch (e) {
    stdout.writeln('open error: ${file.path}: ${e.runtimeType}');
    return null;
  }
}

void _printTable(
  Map<String, _Clause> clauses,
  Map<String, _Clause> totals,
  int openErrors,
) {
  final keys = clauses.keys.toList()
    ..sort((a, b) {
      final byPass = clauses[b]!.falsePasses.compareTo(clauses[a]!.falsePasses);
      return byPass != 0 ? byPass : a.compareTo(b);
    });
  stdout.writeln(
    '${'clause'.padRight(16)}${'files'.padLeft(7)}${'false-pass'.padLeft(12)}${'false-fail'.padLeft(12)}',
  );
  for (final k in keys) {
    final c = clauses[k]!;
    stdout.writeln(
      '${k.padRight(16)}${'${c.files}'.padLeft(7)}${'${c.falsePasses}'.padLeft(12)}${'${c.falseFails}'.padLeft(12)}',
    );
  }
  for (final e in totals.entries) {
    final c = e.value;
    stdout.writeln(
      'total ${e.key}: ${c.files} files, ${c.falsePasses} false passes, ${c.falseFails} false fails',
    );
  }
  stdout.writeln('open errors: $openErrors');
}
