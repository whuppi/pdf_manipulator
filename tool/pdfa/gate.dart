// The PDF/A conformance gate (`make test-pdfa`): converts the fixtures to
// PDF/A, has veraPDF judge each result, and holds the engine's own validator to
// what veraPDF says.
//
//   VERAPDF=<launcher> dart run tool/pdfa/gate.dart [--survey] [--out <dir>]
//                                                   [--table <file>]
//
// Table mode (default) reads tool/pdfa/expectations.tsv, which holds one row
// for every fixture at every level, and applies, per row:
//   1. conformant: the output is marked as PDF/A and veraPDF passes it.
//   2. unmarked: the output is not marked, veraPDF fails it and validatePdfA
//      does not pass it.
//   3. a marked output passes veraPDF, whatever the row says.
//   4. no false pass: validatePdfA passing the source or the output implies
//      veraPDF passes it.
//   5. control: veraPDF fails the source.
//   6. size: the output is at most the source plus the row's max_growth.
// An output is marked when its XMP packet, read from a plain save (no
// deflate, no object streams), holds `pdfaid:part`.
// `--survey` has no table: every fixture at a1, a2 and a3, printed only.
//
// Dev tool: dart:io is at home here, never in tests. Exit 0 = every row ok,
// 1 = a row failed, 2 = bad setup.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:pdf_manipulator/pdf_manipulator.dart';

import '../../test/fixtures/generated/fixtures.dart';
import '../../test/fixtures/handwritten.dart';

final Map<String, Uint8List> _registry = {
  'minimalPdf': minimalPdf,
  'letterPdf': letterPdf,
  'leakProbePdf': leakProbePdf,
  'dashTextThreePagePdf': dashTextThreePagePdf,
  'imageAndFontPdf': imageAndFontPdf,
  'formPdfdocNamePdf': formPdfdocNamePdf,
  'splitRangeCmapsPdf': splitRangeCmapsPdf,
  'openActionJavaScriptPdf': openActionJavaScriptPdf,
  'attachmentPdf': attachmentPdf,
  'fileIdPdf': fileIdPdf,
  'standard14TextPdf': standard14TextPdf,
  'standardEncodingQuotesPdf': standardEncodingQuotesPdf,
  'differencesPdf': differencesPdf,
  'symbolFontPdf': symbolFontPdf,
  'fFormFields': fFormFields,
  'fUnicode': fUnicode,
  'fType0Heading': fType0Heading,
  'fImages': fImages,
  'fAnnotations': fAnnotations,
};

const _levels = [PdfALevel.a1, PdfALevel.a2, PdfALevel.a3];

/// The veraPDF profile flavour of each level.
const _flavour = {PdfALevel.a1: '1b', PdfALevel.a2: '2b', PdfALevel.a3: '3b'};

/// One veraPDF verdict: whether the file passes and the clauses of the rules
/// it failed.
class _Verdict {
  const _Verdict(this.compliant, this.clauses);

  final bool compliant;
  final Set<String> clauses;

  @override
  String toString() =>
      compliant ? 'pass' : 'fail:${(clauses.toList()..sort()).join(',')}';
}

class _Row {
  const _Row(this.fixture, this.level, this.expect, this.maxGrowth);

  final String fixture;
  final PdfALevel level;
  final String expect;
  final int maxGrowth;
}

/// What the engine made of one fixture at one level.
class _Run {
  _Run(this.fixture, this.level);

  final String fixture;
  final PdfALevel level;
  Uint8List? output;
  String? convertError;
  bool? sourceCompliant;
  bool? outputCompliant;

  /// Whether the conversion wrote the PDF/A identification.
  bool? marked;
}

Future<void> main(List<String> args) async {
  final survey = args.contains('--survey');
  final out = _option(args, '--out') ?? 'target/pdfa/out';
  final tablePath = _option(args, '--table') ?? 'tool/pdfa/expectations.tsv';

  final launcher = Platform.environment['VERAPDF'];
  if (launcher == null || !File(launcher).existsSync()) {
    stderr.writeln(
      'VERAPDF must name the veraPDF launcher '
      '(bash tool/pdfa/install_verapdf.sh installs it).',
    );
    exit(2);
  }

  final List<_Row> rows = survey ? const [] : _readTable(tablePath);
  const levels = _levels;

  Directory(out).createSync(recursive: true);
  final pdf = Pdf();
  final runs = <_Run>[];
  for (final fixture in _registry.keys) {
    final bytes = _registry[fixture]!;
    File('$out/$fixture.source.pdf').writeAsBytesSync(bytes);
    for (final level in levels) {
      final run = _Run(fixture, level);
      run.sourceCompliant = await _engineVerdict(pdf, bytes, level);
      try {
        final sink = MemorySink();
        await pdf
            .editOnce(PdfInput(MemorySource(bytes)), sink)
            .convertToPdfA(level: level);
        run.output = sink.takeBytes();
        File('$out/$fixture.${level.wire}.pdf').writeAsBytesSync(run.output!);
        run.outputCompliant = await _engineVerdict(pdf, run.output!, level);
        run.marked = await _marked(pdf, bytes, level);
      } on Object catch (e) {
        run.convertError = e.runtimeType.toString();
      }
      runs.add(run);
    }
  }
  await pdf.dispose();

  final verdicts = <String, _Verdict>{};
  for (final level in levels) {
    final files = <String>[];
    for (final run in runs.where((r) => r.level == level)) {
      files.add('$out/${run.fixture}.source.pdf');
      if (run.output != null) {
        files.add('$out/${run.fixture}.${level.wire}.pdf');
      }
    }
    final unique = files.toSet().toList();
    verdicts.addAll(_veraPdf(launcher, _flavour[level]!, unique, level));
  }

  if (survey) {
    for (final run in runs) {
      final source = verdicts['${run.fixture}.source/${run.level.wire}']!;
      final output =
          verdicts['${run.fixture}.${run.level.wire}/${run.level.wire}'];
      stdout.writeln(
        '${run.fixture} ${run.level.wire} '
        'source=$source engine=${_word(run.sourceCompliant)} '
        'output=${run.convertError != null ? 'convert-error:${run.convertError}' : output} '
        'engine=${_word(run.outputCompliant)} '
        'marked=${_yesNo(run.marked)} '
        'bytes=${run.output?.length ?? 'none'}',
      );
    }
    return;
  }

  var failures = 0;
  for (final row in rows) {
    final run = runs.firstWhere(
      (r) => r.fixture == row.fixture && r.level == row.level,
    );
    final source = verdicts['${row.fixture}.source/${row.level.wire}']!;
    final output =
        verdicts['${row.fixture}.${row.level.wire}/${row.level.wire}'];
    final sourceBytes = _registry[row.fixture]!.length;
    final outputBytes = run.output?.length;
    final problems = <String>[];
    if (run.convertError != null) {
      problems.add('conversion threw ${run.convertError}');
    } else {
      if (row.expect == 'conformant') {
        if (!run.marked!) problems.add('the output is not marked');
        if (!output!.compliant) problems.add('veraPDF fails the output');
      }
      if (row.expect == 'unmarked') {
        if (run.marked!) problems.add('the output is marked');
        if (output!.compliant) {
          problems.add('veraPDF passes an unmarked output');
        }
        if (run.outputCompliant!) {
          problems.add('validatePdfA passes an unmarked output');
        }
      }
      if (run.marked! && !output!.compliant) {
        problems.add('a marked output fails veraPDF');
      }
      if (run.outputCompliant! && !output!.compliant) {
        problems.add('validatePdfA passes an output veraPDF fails');
      }
      if (outputBytes! > sourceBytes + row.maxGrowth) {
        problems.add('output grew past its bound');
      }
    }
    if (source.compliant) problems.add('control: veraPDF passes the source');
    if (run.sourceCompliant! && !source.compliant) {
      problems.add('validatePdfA passes a source veraPDF fails');
    }
    final ok = problems.isEmpty;
    if (!ok) failures++;
    stdout.writeln(
      '${row.fixture} ${row.level.wire} expect=${row.expect} '
      'verapdf=${output ?? 'none'} engine=${_word(run.outputCompliant)} '
      'marked=${_yesNo(run.marked)} '
      'bytes=${outputBytes ?? 'none'} max=${sourceBytes + row.maxGrowth} '
      '${ok ? 'ok' : 'FAIL ${problems.join('; ')}'}',
    );
  }
  stdout.writeln('${rows.length} rows, $failures failed');
  if (failures > 0) exit(1);
}

String? _option(List<String> args, String name) {
  final i = args.indexOf(name);
  return i >= 0 && i + 1 < args.length ? args[i + 1] : null;
}

String _word(bool? compliant) => switch (compliant) {
  true => 'pass',
  false => 'fail',
  null => 'none',
};

String _yesNo(bool? value) => switch (value) {
  true => 'yes',
  false => 'no',
  null => 'none',
};

/// Whether converting [bytes] at [level] writes the PDF/A identification. The
/// packet is a plain stream in a plain save, so it can be read as bytes; a
/// full save packs and deflates it.
Future<bool> _marked(Pdf pdf, Uint8List bytes, PdfALevel level) async {
  final editor = await pdf.edit(PdfInput(MemorySource(bytes)));
  try {
    await editor.convertToPdfA(level: level);
    final sink = MemorySink();
    await editor.save(
      sink,
      save: const PdfSave.full(
        deflate: PdfDeflate.none,
        garbageCollect: false,
        useObjectStreams: false,
      ),
    );
    return latin1.decode(sink.takeBytes()).contains('pdfaid:part');
  } finally {
    await editor.dispose();
  }
}

Future<bool> _engineVerdict(Pdf pdf, Uint8List bytes, PdfALevel level) async {
  final doc = await pdf.open(PdfInput(MemorySource(bytes)));
  try {
    return (await doc.validatePdfA(level: level)).isCompliant;
  } finally {
    await doc.dispose();
  }
}

List<_Row> _readTable(String path) {
  final file = File(path);
  if (!file.existsSync()) {
    stderr.writeln('no expectations table at $path');
    exit(2);
  }
  final rows = <_Row>[];
  for (final line in file.readAsLinesSync()) {
    if (line.trim().isEmpty || line.startsWith('#')) continue;
    final cells = line.split('\t');
    final level = _levels.where((l) => l.wire == cells.elementAtOrNull(1));
    final growth = int.tryParse(cells.elementAtOrNull(3) ?? '');
    final expect = cells.elementAtOrNull(2);
    if (cells.length != 4 ||
        level.isEmpty ||
        growth == null ||
        (expect != 'conformant' && expect != 'unmarked')) {
      stderr.writeln('bad row in $path: $line');
      exit(2);
    }
    rows.add(_Row(cells[0], level.single, expect!, growth));
  }
  final unknown = rows
      .map((r) => r.fixture)
      .toSet()
      .difference(_registry.keys.toSet());
  if (unknown.isNotEmpty) {
    stderr.writeln(
      'the table names fixtures the registry lacks: ${unknown.join(', ')}',
    );
    exit(2);
  }
  final wanted = {
    for (final fixture in _registry.keys)
      for (final level in _levels) '$fixture ${level.wire}',
  };
  final got = rows.map((r) => '${r.fixture} ${r.level.wire}').toList();
  if (got.length != wanted.length || !got.toSet().containsAll(wanted)) {
    stderr.writeln(
      'the table must hold each registry fixture at each level exactly once: '
      '${wanted.length} rows wanted, ${got.length} found',
    );
    exit(2);
  }
  return rows;
}

/// Runs veraPDF once for [flavour] over [files]; the result is keyed by
/// `<file stem>/<level>`.
Map<String, _Verdict> _veraPdf(
  String launcher,
  String flavour,
  List<String> files,
  PdfALevel level,
) {
  final result = Process.runSync(launcher, [
    '--format',
    'mrr',
    '-f',
    flavour,
    ...files,
  ], stdoutEncoding: utf8);
  if (result.exitCode > 1) {
    stderr.writeln('veraPDF failed (${result.exitCode}): ${result.stderr}');
    exit(2);
  }
  final report = result.stdout as String;
  final verdicts = <String, _Verdict>{};
  for (final file in files) {
    final name = file.split('/').last;
    final stem = name.substring(0, name.length - '.pdf'.length);
    verdicts['$stem/${level.wire}'] = _parseJob(report, name);
  }
  return verdicts;
}

final RegExp _job = RegExp(r'<job>(.*?)</job>', dotAll: true);
final RegExp _jobName = RegExp(r'<name>([^<]*)</name>');
final RegExp _isCompliant = RegExp(
  r'<validationReport [^>]*\bisCompliant="(true|false)"',
);
final RegExp _failedRule = RegExp(
  r'<rule [^>]*\bclause="([^"]+)"[^>]*\bstatus="failed"',
);

/// The verdict for the job whose file is named [name]; a job that did not
/// produce a validation report counts as a failure under the clause `no-report`.
_Verdict _parseJob(String report, String name) {
  for (final job in _job.allMatches(report)) {
    final body = job.group(1)!;
    final file = _jobName.firstMatch(body)?.group(1) ?? '';
    if (!file.endsWith('/$name')) continue;
    final compliant = _isCompliant.firstMatch(body)?.group(1);
    if (compliant == null) return const _Verdict(false, {'no-report'});
    return _Verdict(compliant == 'true', {
      for (final m in _failedRule.allMatches(body)) m.group(1)!,
    });
  }
  stderr.writeln('veraPDF printed no job for $name');
  exit(2);
}
