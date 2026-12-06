// The outside-check gate (`make test-audit`): produces every output through
// the package's public Dart API and judges it with tools that did not come
// from the engine: qpdf, poppler-utils (pdftotext, pdfinfo, pdfimages,
// pdfdetach, pdfsig), openssl and veraPDF. The gate measures; it does not fix
// the engine.
//
//   dart run tool/audit/gate.dart [--only s1,s2] [--survey] [--out <dir>]
//   dart run tool/audit/gate.dart --needs [--only s1,s2]
//
// The gate is a list of sections (tool/audit/sections), each with its own
// table under tool/audit/tables. A section reports `<section>: N rows,
// M failed`, and the gate ends with `total: N rows, M failed`. `--only` runs
// the named sections, in the order the gate lists them; `--survey` has no
// table: every case printed, one line each.
//
// The six case sections share the runner below. Per row of a table:
//   1. pass: every check of the case passes.
//   2. hollow: at least one check fails; the failing checks are printed.
//   3. a hollow row whose case now passes fails the gate: the row must
//      change to pass, so a fixed feature is never left unguarded.
//
// Dev tool: dart:io is at home here, never in tests. Exit 0 = every row ok,
// 1 = a row failed, 2 = bad setup (an unknown section in --only, a tool
// missing, a bad table).
//
// `--needs` prints the tools of the selected sections, one per line, sorted
// and unique, and runs nothing else: the Makefile installs and checks what
// it names. A tool is an executable on PATH, except `verapdf`, which is the
// launcher the VERAPDF variable names, `pdfium`, which is the python the
// PDFIUM_PYTHON variable names, one that imports pypdfium2, and `corpus`, the
// veraPDF test corpus, the folder the VERAPDF_CORPUS variable names.

import 'dart:io';

import 'package:pdf_manipulator/pdf_manipulator.dart';

import 'sections/build.dart';
import 'sections/decorate.dart';
import 'sections/encrypt.dart';
import 'sections/forms.dart';
import 'sections/images.dart';
import 'sections/pages.dart';
import 'sections/pdfa.dart';
import 'sections/pdfa_corpus.dart';
import 'sections/pdfua.dart';
import 'sections/redact.dart';
import 'sections/render.dart';
import 'sections/sanitize.dart';
import 'sections/save.dart';
import 'sections/sign.dart';
import 'sections/text.dart';
import 'support.dart';

/// What a section is handed when it runs.
class SectionRun {
  SectionRun({required this.out, required this.survey});

  /// The folder the section writes its outputs under.
  final String out;

  final bool survey;
}

/// What a section reports: the table rows it judged and how many failed.
typedef SectionResult = ({int rows, int failed});

class Section {
  const Section({
    required this.name,
    required this.tools,
    required this.table,
    required this.run,
  });

  final String name;

  /// The executables the section needs on PATH; `verapdf` stands for the
  /// launcher the VERAPDF variable names, `pdfium` for the python the
  /// PDFIUM_PYTHON variable names, one that imports pypdfium2, and `corpus`
  /// for the veraPDF test corpus folder the VERAPDF_CORPUS variable names.
  final List<String> tools;

  /// The section's expectations table.
  final String table;

  /// Runs the section, prints its rows and returns its counts.
  final Future<SectionResult> Function(SectionRun r) run;
}

class Case {
  const Case(this.name, this.run);

  final String name;
  final Future<void> Function(Ctx ctx) run;
}

class _Row {
  const _Row(this.name, this.expect);

  final String name;
  final String expect;
}

final List<Section> _sections = [
  redactSection,
  encryptSection,
  signSection,
  sanitizeSection,
  pagesSection,
  saveSection,
  pdfaSection,
  pdfaCorpusSection,
  formsSection,
  textSection,
  imagesSection,
  buildSection,
  decorateSection,
  pdfuaSection,
  renderSection,
];

Future<void> main(List<String> args) async {
  final survey = args.contains('--survey');
  final out = optionOf(args, '--out') ?? 'target/audit/out';
  final only = optionOf(args, '--only');

  final names = _sections.map((s) => s.name).toList();
  final wanted = only == null ? names : only.split(',');
  final unknown = wanted.where((n) => !names.contains(n)).toList();
  if (unknown.isNotEmpty) {
    stderr.writeln(
      'unknown section: ${unknown.join(', ')} (sections: ${names.join(', ')})',
    );
    exit(2);
  }
  final selected = _sections.where((s) => wanted.contains(s.name)).toList();

  final tools = {for (final s in selected) ...s.tools};
  if (args.contains('--needs')) {
    for (final tool in tools.toList()..sort()) {
      stdout.writeln(tool);
    }
    return;
  }
  final missing = <String>[];
  for (final tool in tools) {
    if (tool == 'verapdf') {
      final launcher = Platform.environment['VERAPDF'];
      final ok =
          launcher != null &&
          File(launcher).existsSync() &&
          (File(launcher).statSync().mode & 0x49) != 0;
      if (!ok) missing.add(tool);
    } else if (tool == 'corpus') {
      final folder = Platform.environment['VERAPDF_CORPUS'];
      if (folder == null || !Directory('$folder/PDF_A-2b').existsSync()) {
        missing.add(tool);
      }
    } else if (tool == 'pdfium') {
      final python = Platform.environment['PDFIUM_PYTHON'];
      final ok =
          python != null &&
          File(python).existsSync() &&
          (await Process.run(python, ['-c', 'import pypdfium2'])).exitCode == 0;
      if (!ok) missing.add(tool);
    } else if ((await Process.run('which', [tool])).exitCode != 0) {
      missing.add(tool);
    }
  }
  if (missing.isNotEmpty) {
    stderr.writeln(
      'tools not found: ${missing.join(', ')} '
      '(bash tool/audit/install_tools.sh installs them; verapdf is '
      'installed by bash tool/audit/install_verapdf.sh and named by VERAPDF; '
      'pdfium is installed by bash tool/audit/install_pdfium.sh and named by '
      'PDFIUM_PYTHON; corpus is fetched by bash tool/audit/fetch_corpus.sh '
      'and named by VERAPDF_CORPUS).',
    );
    exit(2);
  }

  if (!survey) await _printWitnesses(tools.toList()..sort());

  var rows = 0;
  var failed = 0;
  for (final section in selected) {
    final result = await section.run(SectionRun(out: out, survey: survey));
    rows += result.rows;
    failed += result.failed;
    if (!survey) {
      stdout.writeln(
        '${section.name}: ${result.rows} rows, ${result.failed} failed',
      );
    }
  }
  if (!survey) stdout.writeln('total: $rows rows, $failed failed');
  if (failed > 0) exit(1);
}

/// Prints one line per witness the selected sections use, with its version, so
/// a witness that changed between machines or runs is visible in the log.
Future<void> _printWitnesses(List<String> tools) async {
  for (final tool in tools) {
    if (tool == 'corpus') {
      final folder = Platform.environment['VERAPDF_CORPUS']!;
      stdout.writeln(
        'witness corpus: veraPDF-corpus ${folder.substring(folder.lastIndexOf('/') + 1)}',
      );
      continue;
    }
    final String command;
    final List<String> args;
    switch (tool) {
      case 'verapdf':
        command = Platform.environment['VERAPDF']!;
        args = ['--version'];
      case 'pdfium':
        command = Platform.environment['PDFIUM_PYTHON']!;
        args = [
          '-c',
          'import pypdfium2; print("pypdfium2", pypdfium2.version.PYPDFIUM_INFO)',
        ];
      case 'qpdf':
        command = tool;
        args = ['--version'];
      case 'openssl':
        command = tool;
        args = ['version'];
      default:
        // The poppler tools print their version on stderr with -v.
        command = tool;
        args = ['-v'];
    }
    final result = await Process.run(command, args);
    final text = '${result.stdout}${result.stderr}'.trim();
    final line = text.isEmpty ? 'version unknown' : text.split('\n').first;
    stdout.writeln('witness $tool: $line');
  }
}

String? optionOf(List<String> args, String name) {
  final i = args.indexOf(name);
  return i >= 0 && i + 1 < args.length ? args[i + 1] : null;
}

/// Runs [cases] against the table at [tablePath]; returns the row and failed
/// counts.
Future<SectionResult> runCaseTable(
  SectionRun r,
  String tablePath,
  List<Case> cases,
) async {
  final pdf = Pdf();
  var failures = 0;
  if (r.survey) {
    for (final c in cases) {
      final ctx = await _runCase(c, r.out, pdf);
      stdout.writeln(_surveyLine(ctx));
      for (final note in ctx.notes) {
        stdout.writeln('  note: $note');
      }
    }
    await pdf.dispose();
    return (rows: 0, failed: 0);
  }
  final rows = _readTable(tablePath, cases.map((c) => c.name).toList());
  for (final c in cases) {
    final row = rows.firstWhere((r) => r.name == c.name);
    final ctx = await _runCase(c, r.out, pdf);
    final failing = [
      for (final check in ctx.checks)
        if (check.failure != null) '${check.name}: ${check.failure}',
    ];
    final problems = <String>[];
    if (row.expect == 'pass' && !ctx.passed) {
      problems.addAll(failing);
    }
    if (row.expect == 'hollow' && ctx.passed) {
      problems.add('now passes: change the row to pass');
    }
    if (problems.isNotEmpty) failures++;
    stdout.writeln(
      '${c.name} expect=${row.expect} '
      '${problems.isEmpty ? 'ok' : 'FAIL ${problems.join('; ')}'}',
    );
    if (row.expect == 'hollow' && !ctx.passed) {
      for (final f in failing) {
        stdout.writeln('  hollow: $f');
      }
    }
    for (final note in ctx.notes) {
      stdout.writeln('  note: $note');
    }
  }
  await pdf.dispose();
  return (rows: rows.length, failed: failures);
}

Future<Ctx> _runCase(Case c, String out, Pdf pdf) async {
  final dir = '$out/${c.name}';
  if (Directory(dir).existsSync()) Directory(dir).deleteSync(recursive: true);
  Directory(dir).createSync(recursive: true);
  final ctx = Ctx(c.name, dir, pdf);
  try {
    await c.run(ctx);
  } on Object catch (e) {
    ctx.expect('no-throw', false, '${e.runtimeType}: $e');
  }
  return ctx;
}

String _surveyLine(Ctx ctx) {
  final parts = [
    for (final c in ctx.checks)
      c.failure == null ? '${c.name}=ok' : '${c.name}=FAIL(${c.failure})',
  ];
  return '${ctx.name} ${ctx.passed ? 'pass' : 'hollow'} ${parts.join(' ')}';
}

List<_Row> _readTable(String path, List<String> caseNames) {
  final file = File(path);
  if (!file.existsSync()) {
    stderr.writeln('no expectations table at $path');
    exit(2);
  }
  final rows = <_Row>[];
  var first = true;
  for (final line in file.readAsLinesSync()) {
    if (line.trim().isEmpty || line.startsWith('#')) continue;
    final cells = line.split('\t');
    if (first) {
      first = false;
      if (cells.join('\t') == 'case\texpect') continue;
    }
    if (cells.length != 2 || (cells[1] != 'pass' && cells[1] != 'hollow')) {
      stderr.writeln('bad row in $path: $line');
      exit(2);
    }
    rows.add(_Row(cells[0], cells[1]));
  }
  final named = rows.map((r) => r.name).toList();
  final unknown = named.toSet().difference(caseNames.toSet());
  if (unknown.isNotEmpty) {
    stderr.writeln(
      'the table names cases the gate lacks: ${unknown.join(', ')}',
    );
    exit(2);
  }
  final unlisted = caseNames.toSet().difference(named.toSet());
  if (unlisted.isNotEmpty) {
    stderr.writeln('cases with no row in the table: ${unlisted.join(', ')}');
    exit(2);
  }
  if (named.length != named.toSet().length) {
    stderr.writeln('the table lists a case twice');
    exit(2);
  }
  return rows;
}
