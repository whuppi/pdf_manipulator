// What the sections of the outside-check gate share: the record of one case's
// checks, the wrappers around the outside tools, and the fixtures every
// section may run over.
//
// Dev tool: dart:io is at home here, never in tests.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:pdf_manipulator/pdf_manipulator.dart';

import '../../test/fixtures/generated/fixtures.dart';
import '../../test/fixtures/handwritten.dart';

/// The fixtures the PDF/A section converts and the save section rewrites.
final Map<String, Uint8List> gateFixtures = {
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

class Check {
  const Check(this.name, this.failure);

  final String name;

  /// Null when the check passed.
  final String? failure;
}

/// What one case recorded: its checks and the facts the report quotes.
class Ctx {
  Ctx(this.name, this.dir, this.pdf);

  final String name;
  final String dir;
  final Pdf pdf;
  final List<Check> checks = [];
  final List<String> notes = [];

  bool get passed => checks.every((c) => c.failure == null);

  void expect(String name, bool ok, [String reason = 'failed']) {
    checks.add(Check(name, ok ? null : oneLine(reason)));
  }

  /// Writes [bytes] to the case folder and returns the path.
  String output(String file, Uint8List bytes) {
    final path = '$dir/$file';
    File(path).writeAsBytesSync(bytes);
    return path;
  }

  /// [output] plus the `qpdf --check` verdict, recorded as `qpdf-check:<file>`.
  Future<String> checked(
    String file,
    Uint8List bytes, {
    String? password,
  }) async {
    final path = output(file, bytes);
    final r = await qpdf([
      '--check',
      if (password != null) '--password=$password',
      path,
    ]);
    final ok =
        r.exitCode == 0 &&
        r.out.contains('No syntax or stream encoding errors found');
    expect(
      'qpdf-check:$file',
      ok,
      'exit ${r.exitCode}: ${problems(r.out + r.err)}',
    );
    return path;
  }
}

class Tool {
  const Tool(this.exitCode, this.out, this.err);

  final int exitCode;
  final String out;
  final String err;
}

// ── Tools ──

/// Runs [exe]; its output is read as [encoding], latin-1 unless a case judges
/// non-ASCII text, which the poppler tools write as UTF-8.
Future<Tool> runTool(
  String exe,
  List<String> args, {
  Encoding encoding = latin1,
}) async {
  final r = await Process.run(
    exe,
    args,
    stdoutEncoding: encoding,
    stderrEncoding: encoding,
  );
  return Tool(r.exitCode, r.stdout as String, r.stderr as String);
}

Future<Tool> qpdf(List<String> args) => runTool('qpdf', args);

/// The bytes of [file] with every stream decoded and every object unpacked,
/// as latin-1 text; null when qpdf cannot write it.
Future<String?> dump(String file, {String? password}) async {
  final qdf = '$file.qdf';
  final r = await qpdf([
    '--qdf',
    '--object-streams=disable',
    '--decode-level=all',
    if (password != null) '--password=$password',
    file,
    qdf,
  ]);
  if ((r.exitCode != 0 && r.exitCode != 3) || !File(qdf).existsSync()) {
    return null;
  }
  return latin1.decode(File(qdf).readAsBytesSync());
}

Future<Tool> pdftotext(
  String file, {
  String? password,
  bool layout = false,
  int? page,
  Encoding encoding = latin1,
}) => runTool('pdftotext', [
  if (password != null) ...['-upw', password],
  if (layout) '-layout',
  if (page != null) ...['-f', '$page', '-l', '$page'],
  file,
  '-',
], encoding: encoding);

Future<Tool> pdfinfo(
  String file, {
  List<String> options = const [],
  Encoding encoding = latin1,
}) => runTool('pdfinfo', [...options, file], encoding: encoding);

int? pageCount(String info) {
  final m = RegExp(r'^Pages:\s+(\d+)', multiLine: true).firstMatch(info);
  return m == null ? null : int.parse(m.group(1)!);
}

String? infoField(String info, String field) => RegExp(
  '^$field:[ \\t]+(.*)\$',
  multiLine: true,
).firstMatch(info)?.group(1)?.trim();

/// One font row of `pdffonts`.
class FontRow {
  const FontRow(this.name, this.embedded, this.unicode);

  final String name;

  /// The `emb` column.
  final bool embedded;

  /// The `uni` column: the font has a ToUnicode map.
  final bool unicode;
}

/// The rows of `pdffonts <file>`; null when pdffonts failed.
Future<List<FontRow>?> pdffonts(String file) async {
  final r = await runTool('pdffonts', [file]);
  if (r.exitCode != 0) return null;
  final row = RegExp(
    r'^(\S+)\s.*?\s(yes|no)\s+(yes|no)\s+(yes|no)\s+\d+\s+\d+\s*$',
  );
  return [
    for (final line in r.out.split('\n').skip(2))
      if (row.firstMatch(line) case final m?)
        FontRow(m.group(1)!, m.group(2) == 'yes', m.group(4) == 'yes'),
  ];
}

/// One image row of `pdfimages -list`.
class ImageRow {
  const ImageRow(this.page, this.type, this.width, this.height);

  /// One-based page number.
  final int page;

  /// `image`, `mask`, `smask` or `stencil`.
  final String type;
  final int width;
  final int height;
}

/// The rows of `pdfimages -list <file>`; null when pdfimages failed.
Future<List<ImageRow>?> pdfimagesList(String file) async {
  final r = await runTool('pdfimages', ['-list', file]);
  if (r.exitCode != 0) return null;
  final row = RegExp(r'^\s*(\d+)\s+\d+\s+(\w+)\s+(\d+)\s+(\d+)\s');
  return [
    for (final line in r.out.split('\n').skip(2))
      if (row.firstMatch(line) case final m?)
        ImageRow(
          int.parse(m.group(1)!),
          m.group(2)!,
          int.parse(m.group(3)!),
          int.parse(m.group(4)!),
        ),
  ];
}

/// The numbers `pdfinfo -f 1 -l N` printed for [field] of [page] (one-based),
/// such as `size`, `rot` or `CropBox`; empty when the line is absent.
List<double> pageNumbers(String info, int page, String field) {
  final m = RegExp(
    '^Page\\s+$page\\s+$field:(.*)\$',
    multiLine: true,
  ).firstMatch(info);
  if (m == null) return const [];
  return [
    for (final n in RegExp(r'-?\d+(?:\.\d+)?').allMatches(m.group(1)!))
      double.parse(n.group(0)!),
  ];
}

/// [text] with every run of white space made one space.
String squash(String text) => text.replaceAll(RegExp(r'\s+'), ' ').trim();

/// Null when every string of [parts] stands in [text] in the order given,
/// else a reason; white space does not count.
String? inOrder(String text, List<String> parts) {
  final flat = squash(text);
  var at = 0;
  for (final part in parts) {
    final i = flat.indexOf(squash(part), at);
    if (i < 0) {
      return '"$part" is not in the text after offset $at: '
          '${oneLine(flat.length > 200 ? flat.substring(0, 200) : flat)}';
    }
    at = i + squash(part).length;
  }
  return null;
}

/// The markers `PAGE-MARK-n` of [text] in reading order.
List<int> markerOrder(String text) => [
  for (final m in RegExp(r'PAGE-MARK-(\d)').allMatches(text))
    int.parse(m.group(1)!),
];

String oneLine(String s) {
  final flat = s.replaceAll(RegExp(r'\s+'), ' ').trim();
  return flat.length > 160 ? '${flat.substring(0, 160)}...' : flat;
}

/// The warning and error lines of qpdf's report, the first three.
String problems(String s) => s
    .split('\n')
    .where((l) => l.contains('WARNING') || l.contains('ERROR'))
    .map(
      (l) => l.replaceFirstMapped(
        RegExp(r'^(\w+): \S+ \('),
        (m) => '${m.group(1)} (',
      ),
    )
    .take(3)
    .join(' | ');

String firstLines(String s, int n) => s
    .split('\n')
    .where((l) => l.trim().isNotEmpty)
    .where((l) => !l.startsWith('checking ') && !l.startsWith('PDF Version'))
    .take(n)
    .join(' | ');

// ── veraPDF ──

/// One veraPDF verdict: whether the file passes and the clauses of the rules
/// it failed.
class VeraVerdict {
  const VeraVerdict(this.compliant, this.clauses);

  final bool compliant;
  final Set<String> clauses;

  @override
  String toString() =>
      compliant ? 'pass' : 'fail:${(clauses.toList()..sort()).join(',')}';
}

/// The veraPDF launcher the `VERAPDF` variable names; a missing one is a bad
/// setup and exits 2.
String veraLauncher() {
  final launcher = Platform.environment['VERAPDF'];
  if (launcher == null || !File(launcher).existsSync()) {
    stderr.writeln(
      'VERAPDF must name the veraPDF launcher '
      '(bash tool/audit/install_verapdf.sh installs it).',
    );
    exit(2);
  }
  return launcher;
}

/// Runs veraPDF once for [flavour] (`1b`, `2b`, `3b`, `ua1`) over [files];
/// the result is keyed by file stem.
Map<String, VeraVerdict> veraPdf(
  String launcher,
  String flavour,
  List<String> files,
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
  final verdicts = <String, VeraVerdict>{};
  for (final file in files) {
    final name = file.split('/').last;
    final stem = name.substring(0, name.length - '.pdf'.length);
    verdicts[stem] = _parseJob(report, name);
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
VeraVerdict _parseJob(String report, String name) {
  for (final job in _job.allMatches(report)) {
    final body = job.group(1)!;
    final file = _jobName.firstMatch(body)?.group(1) ?? '';
    if (!file.endsWith('/$name')) continue;
    final compliant = _isCompliant.firstMatch(body)?.group(1);
    if (compliant == null) return const VeraVerdict(false, {'no-report'});
    return VeraVerdict(compliant == 'true', {
      for (final m in _failedRule.allMatches(body)) m.group(1)!,
    });
  }
  stderr.writeln('veraPDF printed no job for $name');
  exit(2);
}

// ── Engine helpers ──

PdfInput input(Uint8List bytes, {String? password}) =>
    PdfInput(MemorySource(bytes), password: password);

/// Opens [bytes], runs [body] on the editor and saves with [save].
Future<Uint8List> rewrite(
  Ctx ctx,
  Uint8List bytes,
  Future<void> Function(PdfEditor editor) body, {
  PdfSave save = const PdfSave.full(),
  String? password,
}) async {
  final sink = MemorySink();
  await ctx.pdf.rewrite(
    input(bytes, password: password),
    sink,
    body,
    save: save,
  );
  return sink.takeBytes();
}
