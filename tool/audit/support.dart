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

Future<Tool> runTool(String exe, List<String> args) async {
  final r = await Process.run(
    exe,
    args,
    stdoutEncoding: latin1,
    stderrEncoding: latin1,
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

Future<Tool> pdftotext(String file, {String? password, bool layout = false}) =>
    runTool('pdftotext', [
      if (password != null) ...['-upw', password],
      if (layout) '-layout',
      file,
      '-',
    ]);

Future<Tool> pdfinfo(String file) => runTool('pdfinfo', [file]);

int? pageCount(String info) {
  final m = RegExp(r'^Pages:\s+(\d+)', multiLine: true).firstMatch(info);
  return m == null ? null : int.parse(m.group(1)!);
}

String? infoField(String info, String field) => RegExp(
  '^$field:[ \\t]+(.*)\$',
  multiLine: true,
).firstMatch(info)?.group(1)?.trim();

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
