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
import '../../test/fixtures/third_party/tp_image_kinds.dart';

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
  'uaConformingPdf': uaConformingPdf,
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
  ///
  /// With [sources], qpdf judges only what the output adds: a save's job is
  /// not to repair its sources, so a warning any of them already carries (path,
  /// object stream and offset ignored) does not fail the output. Without any
  /// the check is strict. An error always fails.
  Future<String> checked(
    String file,
    Uint8List bytes, {
    String? password,
    List<CheckSource> sources = const [],
  }) async {
    final path = output(file, bytes);
    final r = await qpdf([
      '--check',
      if (password != null) '--password=$password',
      path,
    ]);
    final syntaxOk = r.out.contains(
      'No syntax or stream encoding errors found',
    );
    var ok = r.exitCode == 0 && syntaxOk;
    var reason = 'exit ${r.exitCode}: ${problems(r.out + r.err)}';
    if (!ok && r.exitCode == 3 && sources.isNotEmpty) {
      final known = <String>{};
      for (var i = 0; i < sources.length; i++) {
        final name = i == 0 ? 'source.pdf' : 'source-${i + 1}.pdf';
        final sourcePath = '$dir/$name';
        if (i > 0 || !File(sourcePath).existsSync()) {
          output(name, sources[i].bytes);
        }
        final pw = sources[i].password;
        final before = await qpdf([
          '--check',
          if (pw != null) '--password=$pw',
          sourcePath,
        ]);
        known.addAll(_warnings(before.out + before.err));
      }
      final added = _warnings(
        r.out + r.err,
      ).where((w) => !known.contains(w)).toList();
      ok = added.isEmpty;
      reason = 'warnings the save added: ${oneLine(added.join('; '))}';
    }
    expect('qpdf-check:$file', ok, reason);
    return path;
  }
}

/// An input of a case's output: its bytes and the password that opens it.
class CheckSource {
  const CheckSource(this.bytes, {this.password});

  final Uint8List bytes;
  final String? password;
}

/// The WARNING lines of a qpdf report with the file path and the
/// `object stream N,` / `at offset N` parts removed, so the same warning in
/// two files compares equal.
List<String> _warnings(String report) => [
  for (final line in report.split('\n'))
    if (line.startsWith('WARNING'))
      line
          .replaceFirst(RegExp(r'^WARNING: \S+'), 'WARNING:')
          .replaceAll(RegExp(r'object stream \d+,\s*'), '')
          .replaceAll(RegExp(r'(?:at )?offset \d+'), 'offset')
          .trim(),
];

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

/// The fourteen standard fonts a PDF may leave unembedded.
const base14 = {
  'Courier',
  'Courier-Bold',
  'Courier-BoldOblique',
  'Courier-Oblique',
  'Helvetica',
  'Helvetica-Bold',
  'Helvetica-BoldOblique',
  'Helvetica-Oblique',
  'Times-Roman',
  'Times-Bold',
  'Times-BoldItalic',
  'Times-Italic',
  'Symbol',
  'ZapfDingbats',
};

/// One font row of `pdffonts`.
class FontRow {
  const FontRow(
    this.name,
    this.type,
    this.encoding,
    this.embedded,
    this.unicode,
  );

  /// The `name` column without a subset prefix.
  final String name;

  /// The `type` column, such as `Type 1` or `CID TrueType`.
  final String type;

  /// The `encoding` column, such as `WinAnsi`, `Custom` or `Identity-H`.
  final String encoding;

  /// The `emb` column.
  final bool embedded;

  /// The `uni` column: the font has a ToUnicode map.
  final bool unicode;

  bool get isBase14 => base14.contains(name);

  /// A composite font, which maps codes to glyphs without a standard
  /// encoding.
  bool get isType0 => type.startsWith('CID');

  bool get hasStandardEncoding =>
      !(encoding == 'Custom' || encoding.startsWith('Identity'));
}

/// The rows of `pdffonts <file>`; null when pdffonts failed.
Future<List<FontRow>?> pdffonts(String file) async {
  final r = await runTool('pdffonts', [file]);
  if (r.exitCode != 0) return null;
  final row = RegExp(
    r'^(\S+)\s+(.*?)\s+(\S+)\s+(yes|no)\s+(yes|no)\s+(yes|no)\s+\d+\s+\d+\s*$',
  );
  return [
    for (final line in r.out.split('\n').skip(2))
      if (row.firstMatch(line) case final m?)
        FontRow(
          m.group(1)!.replaceFirst(RegExp(r'^[A-Z]{6}\+'), ''),
          m.group(2)!,
          m.group(3)!,
          m.group(4) == 'yes',
          m.group(6) == 'yes',
        ),
  ];
}

/// The fonts in each page's resources that nothing on the page draws with,
/// as `page N: <BaseFont>`; null when qpdf's view cannot be read. A font is
/// drawn with when a `Tf` of the page's content, of a form XObject it draws
/// or of an annotation's normal appearance names it.
Future<List<String>?> unusedPageFonts(String file) async {
  final r = await qpdf([
    '--json=2',
    '--json-key=pages',
    '--json-key=qpdf',
    '--json-stream-data=inline',
    file,
  ]);
  final Map<String, Object?> objects;
  final List<Object?> pages;
  try {
    final json = jsonDecode(r.out) as Map<String, Object?>;
    pages = json['pages'] as List<Object?>;
    objects = (json['qpdf'] as List<Object?>)[1] as Map<String, Object?>;
  } on Object {
    return null;
  }
  final ref = RegExp(r'^\d+ \d+ R$');
  Map<String, Object?>? entry(Object? v) => v is String && ref.hasMatch(v)
      ? objects['obj:$v'] as Map<String, Object?>?
      : null;
  Map<String, Object?>? dict(Object? v) {
    if (v is Map<String, Object?>) return v;
    final e = entry(v);
    if (e == null) return null;
    final value = e['value'];
    if (value is Map<String, Object?>) return value;
    final stream = e['stream'];
    return stream is Map<String, Object?>
        ? stream['dict'] as Map<String, Object?>?
        : null;
  }

  String? content(Object? v) {
    final stream = entry(v)?['stream'];
    final data = stream is Map<String, Object?> ? stream['data'] : null;
    return data is String ? latin1.decode(base64Decode(data)) : null;
  }

  final used = <String>{};

  void draw(String text, Map<String, Object?>? resources, Set<String> seen) {
    final fonts = dict(resources?['/Font']);
    for (final m in RegExp(
      r'(/[^\s/\[\]()<>]+)\s+[-\d.]+\s+Tf',
    ).allMatches(text)) {
      final font = fonts?[m.group(1)];
      if (font is String) used.add(font);
    }
    final xobjects = dict(resources?['/XObject']);
    for (final m in RegExp(r'(/[^\s/\[\]()<>]+)\s+Do\b').allMatches(text)) {
      final x = xobjects?[m.group(1)];
      if (x is! String || !seen.add(x)) continue;
      final inner = content(x);
      if (inner != null) {
        draw(inner, dict(dict(x)?['/Resources']) ?? resources, seen);
      }
    }
  }

  final unused = <String>[];
  for (final page in pages.cast<Map<String, Object?>>()) {
    final dictOfPage = dict(page['object']);
    final resources = dict(dictOfPage?['/Resources']);
    used.clear();
    final seen = <String>{};
    for (final c in page['contents'] as List<Object?>) {
      draw(content(c) ?? '', resources, seen);
    }
    final annots = dictOfPage?['/Annots'];
    for (final a in annots is List ? annots : const []) {
      final normal = dict(a)?['/AP'] is Map<String, Object?>
          ? (dict(a)!['/AP'] as Map<String, Object?>)['/N']
          : null;
      final inner = content(normal);
      if (inner != null) {
        draw(inner, dict(dict(normal)?['/Resources']) ?? resources, seen);
      }
    }
    final fonts = dict(resources?['/Font']);
    for (final f in (fonts ?? const <String, Object?>{}).entries) {
      if (f.value is String && !used.contains(f.value)) {
        unused.add(
          'page ${page['pageposfrom1']}: '
          '${dict(f.value)?['/BaseFont'] ?? f.key}',
        );
      }
    }
  }
  return unused;
}

/// One image row of `pdfimages -list`.
class ImageRow {
  const ImageRow(
    this.page,
    this.type,
    this.width,
    this.height,
    this.index,
    this.bitsPerComponent,
    this.object,
  );

  /// One-based page number.
  final int page;

  /// `image`, `mask`, `smask` or `stencil`.
  final String type;
  final int width;
  final int height;

  /// The `num` column: the row's place in the whole listing, which names the
  /// file `pdfimages -png` writes for it.
  final int index;

  /// The `bpc` column.
  final int bitsPerComponent;

  /// The object number of the image XObject.
  final int object;
}

/// The rows of `pdfimages -list <file>`; null when pdfimages failed.
Future<List<ImageRow>?> pdfimagesList(String file) async {
  final r = await runTool('pdfimages', ['-list', file]);
  if (r.exitCode != 0) return null;
  final row = RegExp(
    r'^\s*(\d+)\s+(\d+)\s+(\w+)\s+(\d+)\s+(\d+)\s+\S+\s+\d+\s+(\d+)\s+\S+\s+\S+\s+(\d+)\s',
  );
  return [
    for (final line in r.out.split('\n').skip(2))
      if (row.firstMatch(line) case final m?)
        ImageRow(
          int.parse(m.group(1)!),
          m.group(3)!,
          int.parse(m.group(4)!),
          int.parse(m.group(5)!),
          int.parse(m.group(2)!),
          int.parse(m.group(6)!),
          int.parse(m.group(7)!),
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

// ── Image fixtures and PNG to RGBA8 ──

/// Every fixture that draws an image, over the ways one is stored: Flate
/// gray, RGB, indexed and 16-bit, bilevel and CCITT, DCT in RGB and CMYK,
/// stencil (alone and enlarged), soft and colour-key masks, a Separation space, a JBIG2 stub and
/// an image reached through a form XObject.
final Map<String, Uint8List> imageFixtures = {
  'fImages': fImages,
  'fImagesSmask': fImagesSmask,
  'fImagesJpeg': fImagesJpeg,
  'fImagesHires': fImagesHires,
  'imageAndFontPdf': imageAndFontPdf,
  'imageAndFormPdf': imageAndFormPdf,
  'imageInFormPdf': imageInFormPdf,
  'rampImagePdf': rampImagePdf,
  'sharedImagePdf': sharedImagePdf,
  'separationImagePdf': separationImagePdf,
  'devicenTwoInkImagePdf': devicenTwoInkImagePdf,
  'devicenThreeInkImagePdf': devicenThreeInkImagePdf,
  'devicenNoneInkImagePdf': devicenNoneInkImagePdf,
  'dctSeparationImagePdf': dctSeparationImagePdf,
  'jpxSeparationImagePdf': jpxSeparationImagePdf,
  'colorKeyMaskPdf': colorKeyMaskPdf,
  'stencilImageMaskPdf': stencilImageMaskPdf,
  'stencilEnlarged2xPdf': enlargedStencilPdf(2),
  'stencilEnlarged80xPdf': enlargedStencilPdf(80),
  'bilevelRawPdf': bilevelRawPdf,
  'gray16RawPdf': gray16RawPdf,
  'jbig2StubPdf': jbig2StubPdf,
  'tpKindGray': tpKindGray,
  'tpKindCmykJpeg': tpKindCmykJpeg,
  'tpKindIndexed': tpKindIndexed,
  'tpKindBilevelG4': tpKindBilevelG4,
};

/// A decoded image: [pixels] holds four bytes a pixel, row by row.
class Rgba {
  Rgba(this.width, this.height, this.pixels);

  final int width;
  final int height;
  final Uint8List pixels;
}

/// Decodes a non-interlaced PNG of any colour type and depth to RGBA8; 16-bit
/// samples keep their high byte.
Rgba decodePng(Uint8List bytes) {
  const signature = [137, 80, 78, 71, 13, 10, 26, 10];
  for (var i = 0; i < 8; i++) {
    if (bytes[i] != signature[i]) throw const FormatException('not a PNG');
  }
  final data = ByteData.sublistView(bytes);
  var width = 0;
  var height = 0;
  var depth = 0;
  var type = 0;
  var interlace = 0;
  Uint8List? palette;
  Uint8List? transparency;
  final idat = BytesBuilder();
  var at = 8;
  while (at + 8 <= bytes.length) {
    final length = data.getUint32(at);
    final name = String.fromCharCodes(bytes.sublist(at + 4, at + 8));
    final body = Uint8List.sublistView(bytes, at + 8, at + 8 + length);
    switch (name) {
      case 'IHDR':
        width = ByteData.sublistView(body).getUint32(0);
        height = ByteData.sublistView(body).getUint32(4);
        depth = body[8];
        type = body[9];
        interlace = body[12];
      case 'PLTE':
        palette = body;
      case 'tRNS':
        transparency = body;
      case 'IDAT':
        idat.add(body);
    }
    at += 12 + length;
  }
  if (interlace != 0) throw const FormatException('interlaced PNG');
  final channels = switch (type) {
    0 => 1,
    2 => 3,
    3 => 1,
    4 => 2,
    6 => 4,
    _ => throw FormatException('PNG colour type $type'),
  };
  final bits = channels * depth;
  final stride = (width * bits + 7) ~/ 8;
  final step = (bits + 7) ~/ 8;
  final raw = Uint8List.fromList(ZLibDecoder().convert(idat.takeBytes()));
  final rows = Uint8List(stride * height);
  for (var y = 0; y < height; y++) {
    final filter = raw[y * (stride + 1)];
    final src = y * (stride + 1) + 1;
    for (var i = 0; i < stride; i++) {
      final left = i >= step ? rows[y * stride + i - step] : 0;
      final up = y > 0 ? rows[(y - 1) * stride + i] : 0;
      final upLeft = y > 0 && i >= step ? rows[(y - 1) * stride + i - step] : 0;
      final x = raw[src + i];
      final value = switch (filter) {
        0 => x,
        1 => x + left,
        2 => x + up,
        3 => x + ((left + up) >> 1),
        4 => x + _paeth(left, up, upLeft),
        _ => throw FormatException('PNG filter $filter'),
      };
      rows[y * stride + i] = value & 0xff;
    }
  }
  int sample(int y, int x, int c) {
    final n = x * channels + c;
    final base = y * stride;
    return switch (depth) {
      16 => (rows[base + n * 2] << 8) | rows[base + n * 2 + 1],
      8 => rows[base + n],
      _ =>
        (rows[base + (n * depth) ~/ 8] >> (8 - depth - (n * depth) % 8)) &
            ((1 << depth) - 1),
    };
  }

  int to8(int v) => switch (depth) {
    16 => v >> 8,
    8 => v,
    _ => v * 255 ~/ ((1 << depth) - 1),
  };
  final out = Uint8List(width * height * 4);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final o = (y * width + x) * 4;
      var r = 0;
      var g = 0;
      var b = 0;
      var a = 255;
      switch (type) {
        case 0:
          final v = sample(y, x, 0);
          r = g = b = to8(v);
          if (transparency != null &&
              transparency.length >= 2 &&
              v == (transparency[0] << 8 | transparency[1])) {
            a = 0;
          }
        case 2:
          final s = [sample(y, x, 0), sample(y, x, 1), sample(y, x, 2)];
          r = to8(s[0]);
          g = to8(s[1]);
          b = to8(s[2]);
          if (transparency != null &&
              transparency.length >= 6 &&
              s[0] == (transparency[0] << 8 | transparency[1]) &&
              s[1] == (transparency[2] << 8 | transparency[3]) &&
              s[2] == (transparency[4] << 8 | transparency[5])) {
            a = 0;
          }
        case 3:
          final i = sample(y, x, 0);
          r = palette![i * 3];
          g = palette[i * 3 + 1];
          b = palette[i * 3 + 2];
          if (transparency != null && i < transparency.length) {
            a = transparency[i];
          }
        case 4:
          r = g = b = to8(sample(y, x, 0));
          a = to8(sample(y, x, 1));
        case 6:
          r = to8(sample(y, x, 0));
          g = to8(sample(y, x, 1));
          b = to8(sample(y, x, 2));
          a = to8(sample(y, x, 3));
      }
      out[o] = r;
      out[o + 1] = g;
      out[o + 2] = b;
      out[o + 3] = a;
    }
  }
  return Rgba(width, height, out);
}

int _paeth(int a, int b, int c) {
  final p = a + b - c;
  final pa = (p - a).abs();
  final pb = (p - b).abs();
  final pc = (p - c).abs();
  if (pa <= pb && pa <= pc) return a;
  return pb <= pc ? b : c;
}
