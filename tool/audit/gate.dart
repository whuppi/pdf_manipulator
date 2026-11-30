// The outside-check audit gate (`make test-audit`): produces every output
// through the package's public Dart API and judges it with tools that did not
// come from the engine: qpdf, poppler-utils (pdftotext, pdfinfo, pdfimages,
// pdfdetach, pdfsig) and openssl. The gate measures; it does not fix the
// engine.
//
//   dart run tool/audit/gate.dart [--survey] [--out <dir>] [--table <file>]
//
// Table mode (default) reads tool/audit/expectations.tsv, which holds one row
// for every case (`case<TAB>expect`), and applies, per row:
//   1. pass: every check of the case passes.
//   2. hollow: at least one check fails; the failing checks are printed.
//   3. a hollow row whose case now passes fails the gate: the row must
//      change to pass, so a fixed feature is never left unguarded.
// `--survey` has no table: every case printed, one line each.
//
// Dev tool: dart:io is at home here, never in tests. Exit 0 = every row ok,
// 1 = a row failed, 2 = bad setup (a tool missing, a row naming an unknown
// case, a case with no row).

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:pdf_manipulator/pdf_manipulator.dart';

import '../../test/fixtures/generated/fixtures.dart';
import '../../test/fixtures/handwritten.dart';
import '../../test/fixtures/third_party/tp_encrypted.dart';

/// The fixtures every save case runs over: the PDF/A gate's registry and the
/// two fixtures this gate adds.
final Map<String, Uint8List> _saveRegistry = {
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
  'pageMarkersFivePdf': pageMarkersFivePdf,
  'sanitizeEverythingPdf': sanitizeEverythingPdf,
};

const _tools = [
  'qpdf',
  'pdftotext',
  'pdfinfo',
  'pdfimages',
  'pdfdetach',
  'pdfsig',
  'openssl',
];

const _ownerPassword = 'own3r';
const _userPassword = 'us3r';

/// The redaction box of the two redaction cases on `redactionCountsPdf`.
const _countsBox = PdfRect(x: 20, y: 20, width: 100, height: 100);

/// The redaction box over the marker line of `leakProbePdf`.
const _markerBox = PdfRect(x: 60, y: 705, width: 480, height: 40);

class _Check {
  const _Check(this.name, this.failure);

  final String name;

  /// Null when the check passed.
  final String? failure;
}

/// What one case recorded: its checks and the facts the report quotes.
class _Ctx {
  _Ctx(this.name, this.dir, this.pdf);

  final String name;
  final String dir;
  final Pdf pdf;
  final List<_Check> checks = [];
  final List<String> notes = [];

  bool get passed => checks.every((c) => c.failure == null);

  void expect(String name, bool ok, [String reason = 'failed']) {
    checks.add(_Check(name, ok ? null : _oneLine(reason)));
  }

  /// Writes [bytes] to the case folder and runs qpdf's own syntax check on it.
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
    final r = await _qpdf([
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
      'exit ${r.exitCode}: ${_problems(r.out + r.err)}',
    );
    return path;
  }
}

class _Case {
  const _Case(this.name, this.run);

  final String name;
  final Future<void> Function(_Ctx ctx) run;
}

class _Row {
  const _Row(this.name, this.expect);

  final String name;
  final String expect;
}

class _Tool {
  const _Tool(this.exitCode, this.out, this.err);

  final int exitCode;
  final String out;
  final String err;
}

Future<void> main(List<String> args) async {
  final survey = args.contains('--survey');
  final out = _option(args, '--out') ?? 'target/audit/out';
  final tablePath = _option(args, '--table') ?? 'tool/audit/expectations.tsv';

  final missing = <String>[];
  for (final tool in _tools) {
    if ((await Process.run('which', [tool])).exitCode != 0) missing.add(tool);
  }
  if (missing.isNotEmpty) {
    stderr.writeln(
      'tools not found: ${missing.join(', ')} '
      '(bash tool/audit/install_tools.sh installs them).',
    );
    exit(2);
  }

  final cases = _cases();
  if (!survey) {
    final rows = _readTable(tablePath, cases.map((c) => c.name).toList());
    await _runTable(cases, rows, out);
    return;
  }
  final pdf = Pdf();
  for (final c in cases) {
    final ctx = await _runCase(c, out, pdf);
    stdout.writeln(_surveyLine(ctx));
    for (final note in ctx.notes) {
      stdout.writeln('  note: $note');
    }
  }
  await pdf.dispose();
}

Future<void> _runTable(List<_Case> cases, List<_Row> rows, String out) async {
  final pdf = Pdf();
  var failures = 0;
  for (final c in cases) {
    final row = rows.firstWhere((r) => r.name == c.name);
    final ctx = await _runCase(c, out, pdf);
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
  stdout.writeln('${rows.length} rows, $failures failed');
  if (failures > 0) exit(1);
}

Future<_Ctx> _runCase(_Case c, String out, Pdf pdf) async {
  final dir = '$out/${c.name}';
  if (Directory(dir).existsSync()) Directory(dir).deleteSync(recursive: true);
  Directory(dir).createSync(recursive: true);
  final ctx = _Ctx(c.name, dir, pdf);
  try {
    await c.run(ctx);
  } on Object catch (e) {
    ctx.expect('no-throw', false, '${e.runtimeType}: $e');
  }
  return ctx;
}

String _surveyLine(_Ctx ctx) {
  final parts = [
    for (final c in ctx.checks)
      c.failure == null ? '${c.name}=ok' : '${c.name}=FAIL(${c.failure})',
  ];
  return '${ctx.name} ${ctx.passed ? 'pass' : 'hollow'} ${parts.join(' ')}';
}

String? _option(List<String> args, String name) {
  final i = args.indexOf(name);
  return i >= 0 && i + 1 < args.length ? args[i + 1] : null;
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

// ── Tools ──

Future<_Tool> _run(String exe, List<String> args) async {
  final r = await Process.run(
    exe,
    args,
    stdoutEncoding: latin1,
    stderrEncoding: latin1,
  );
  return _Tool(r.exitCode, r.stdout as String, r.stderr as String);
}

Future<_Tool> _qpdf(List<String> args) => _run('qpdf', args);

/// The bytes of [file] with every stream decoded and every object unpacked,
/// as latin-1 text; null when qpdf cannot write it.
Future<String?> _dump(String file, {String? password}) async {
  final qdf = '$file.qdf';
  final r = await _qpdf([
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

Future<_Tool> _pdftotext(
  String file, {
  String? password,
  bool layout = false,
}) => _run('pdftotext', [
  if (password != null) ...['-upw', password],
  if (layout) '-layout',
  file,
  '-',
]);

Future<_Tool> _pdfinfo(String file) => _run('pdfinfo', [file]);

int? _pageCount(String info) {
  final m = RegExp(r'^Pages:\s+(\d+)', multiLine: true).firstMatch(info);
  return m == null ? null : int.parse(m.group(1)!);
}

String? _infoField(String info, String field) => RegExp(
  '^$field:[ \\t]+(.*)\$',
  multiLine: true,
).firstMatch(info)?.group(1)?.trim();

/// The markers `PAGE-MARK-n` of [text] in reading order.
List<int> _markerOrder(String text) => [
  for (final m in RegExp(r'PAGE-MARK-(\d)').allMatches(text))
    int.parse(m.group(1)!),
];

String _oneLine(String s) {
  final flat = s.replaceAll(RegExp(r'\s+'), ' ').trim();
  return flat.length > 160 ? '${flat.substring(0, 160)}...' : flat;
}

/// The warning and error lines of qpdf's report, the first three.
String _problems(String s) => s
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

String _firstLines(String s, int n) => s
    .split('\n')
    .where((l) => l.trim().isNotEmpty)
    .where((l) => !l.startsWith('checking ') && !l.startsWith('PDF Version'))
    .take(n)
    .join(' | ');

// ── Engine helpers ──

PdfInput _input(Uint8List bytes, {String? password}) =>
    PdfInput(MemorySource(bytes), password: password);

/// Opens [bytes], runs [body] on the editor and saves with [save].
Future<Uint8List> _rewrite(
  _Ctx ctx,
  Uint8List bytes,
  Future<void> Function(PdfEditor editor) body, {
  PdfSave save = const PdfSave.full(),
  String? password,
}) async {
  final sink = MemorySink();
  await ctx.pdf.rewrite(
    _input(bytes, password: password),
    sink,
    body,
    save: save,
  );
  return sink.takeBytes();
}

// ── Cases ──

List<_Case> _cases() => [
  _Case('redact-counts', (ctx) => _redactCounts(ctx, editor: false)),
  _Case('redact-counts-editor', (ctx) => _redactCounts(ctx, editor: true)),
  _Case('redact-marker', _redactMarker),
  _Case('redact-incremental', _redactIncremental),
  _Case('encrypt-print-only', _encryptPrintOnly),
  _Case('encrypt-empty-user', _encryptEmptyUser),
  _Case('decrypt', (ctx) => _reopenEncrypted(ctx, remove: true)),
  _Case('encrypt-keep', (ctx) => _reopenEncrypted(ctx, remove: false)),
  _Case('sign-pkcs12', (ctx) => _sign(ctx, pkcs12: true)),
  _Case('sign-pem', (ctx) => _sign(ctx, pkcs12: false)),
  _Case('sign-tampered', _signTampered),
  _Case(
    'sanitize-js',
    (ctx) => _sanitize(ctx, metadata: false, js: true, attachments: false),
  ),
  _Case(
    'sanitize-attachments',
    (ctx) => _sanitize(ctx, metadata: false, js: false, attachments: true),
  ),
  _Case(
    'sanitize-metadata',
    (ctx) => _sanitize(ctx, metadata: true, js: false, attachments: false),
  ),
  _Case(
    'sanitize-all',
    (ctx) => _sanitize(ctx, metadata: true, js: true, attachments: true),
  ),
  _Case(
    'remove-pages',
    (ctx) => _pages(
      ctx,
      (e) => e.removePages(PdfPages.list([1, 3])),
      expectMarkers: [1, 3, 5],
    ),
  ),
  _Case(
    'keep-pages',
    (ctx) => _pages(
      ctx,
      (e) => e.keepPages(PdfPages.list([0, 4])),
      expectMarkers: [1, 5],
    ),
  ),
  _Case(
    'reorder',
    (ctx) => _pages(
      ctx,
      (e) => e.reorderPages(PdfPageOrder([4, 3, 2, 1, 0])),
      expectMarkers: [5, 4, 3, 2, 1],
    ),
  ),
  _Case('split-every-2', _splitEvery2),
  _Case('merge', _merge),
  for (final fixture in _saveRegistry.keys) ...[
    _Case('save-full-$fixture', (ctx) => _save(ctx, fixture, 'full')),
    _Case('save-packed-$fixture', (ctx) => _save(ctx, fixture, 'packed')),
    _Case(
      'save-incremental-$fixture',
      (ctx) => _save(ctx, fixture, 'incremental'),
    ),
    _Case('compress-$fixture', (ctx) => _save(ctx, fixture, 'compress')),
  ],
];

// Redaction

Future<void> _redactCounts(_Ctx ctx, {required bool editor}) async {
  final out = await _rewrite(ctx, redactionCountsPdf, (e) async {
    if (editor) {
      await e.markRedaction(0, [_countsBox]);
      await e.markRedaction(1, [_countsBox]);
      await e.applyRedactions();
    } else {
      await e.redact(0, [_countsBox]);
      await e.redact(1, [_countsBox]);
    }
  });
  final file = await ctx.checked('out.pdf', out);
  final text = await _pdftotext(file);
  ctx.expect('pdftotext-no-SECRET', !text.out.contains('SECRET'));
  final dump = await _dump(file);
  ctx.expect('dump-no-SECRET', dump != null && !dump.contains('SECRET'));
  final images = await _run('pdfimages', ['-list', file]);
  final pages = [
    for (final line in images.out.split('\n').skip(2))
      if (line.trim().isNotEmpty) line.trim().split(RegExp(r'\s+')).first,
  ];
  ctx.expect(
    'one-image-per-page',
    pages.length == 2 && pages.contains('1') && pages.contains('2'),
    'pdfimages -list pages: ${pages.join(',')}',
  );
}

Future<void> _redactMarker(_Ctx ctx) async {
  final out = await _rewrite(
    ctx,
    leakProbePdf,
    (e) => e.redact(0, [_markerBox]),
  );
  final file = await ctx.checked('out.pdf', out);
  final text = await _pdftotext(file);
  ctx.expect('pdftotext-no-marker', !text.out.contains(leakProbeMarker));
  final dump = await _dump(file);
  ctx.expect('dump-no-marker', dump != null && !dump.contains(leakProbeMarker));
}

Future<void> _redactIncremental(_Ctx ctx) async {
  final Uint8List out;
  try {
    out = await _rewrite(
      ctx,
      leakProbePdf,
      (e) => e.redact(0, [_markerBox]),
      save: const PdfSave.incremental(),
    );
  } on PdfError catch (e) {
    ctx.notes.add('the incremental save threw ${e.runtimeType}');
    ctx.expect('save-refused-or-clean', true);
    return;
  }
  final file = await ctx.checked('out.pdf', out);
  ctx.expect(
    'raw-bytes-no-marker',
    !latin1.decode(out).contains(leakProbeMarker),
    'the written file still holds the marker',
  );
  final dump = await _dump(file);
  ctx.expect('dump-no-marker', dump != null && !dump.contains(leakProbeMarker));
}

// Encryption

String _line(String text, String key) => text
    .split('\n')
    .firstWhere((l) => l.startsWith(key), orElse: () => '$key <missing>');

Future<void> _encryptPrintOnly(_Ctx ctx) async {
  final out = await _rewrite(
    ctx,
    leakProbePdf,
    (e) async {},
    save: const PdfSave.full(
      encryption: PdfEncryption.password(
        ownerPassword: _ownerPassword,
        userPassword: _userPassword,
        permissions: PdfPermissions(
          canPrint: true,
          canPrintHighQuality: true,
          canModify: false,
          canCopy: false,
          canAnnotate: false,
          canFillForms: false,
          canExtractForAccessibility: false,
          canAssemble: false,
        ),
      ),
    ),
  );
  final file = await ctx.checked('out.pdf', out, password: _userPassword);
  final req = await _qpdf(['--requires-password', file]);
  ctx.expect('requires-password', req.exitCode == 0, 'exit ${req.exitCode}');
  final asUser = await _qpdf([
    '--show-encryption',
    '--password=$_userPassword',
    file,
  ]);
  ctx.expect(
    'user-password',
    asUser.out.contains('Supplied password is user password'),
    _firstLines(asUser.out + asUser.err, 3),
  );
  final asOwner = await _qpdf([
    '--show-encryption',
    '--password=$_ownerPassword',
    file,
  ]);
  ctx.expect(
    'owner-password',
    asOwner.out.contains('Supplied password is owner password'),
    _firstLines(asOwner.out + asOwner.err, 3),
  );
  final wrong = await _qpdf(['--check', '--password=wrong', file]);
  ctx.expect(
    'wrong-password-refused',
    wrong.exitCode != 0,
    'qpdf --check --password=wrong exit ${wrong.exitCode}',
  );
  const wanted = {
    'print low resolution': 'allowed',
    'print high resolution': 'allowed',
    'modify anything': 'not allowed',
    'modify other': 'not allowed',
    'modify annotations': 'not allowed',
    'modify forms': 'not allowed',
    'modify document assembly': 'not allowed',
    'extract for any purpose': 'not allowed',
    'extract for accessibility': 'not allowed',
  };
  final wrongPerms = [
    for (final e in wanted.entries)
      if (_line(asOwner.out, '${e.key}:') != '${e.key}: ${e.value}')
        _line(asOwner.out, '${e.key}:'),
  ];
  ctx.expect(
    'permissions',
    wrongPerms.isEmpty,
    'differs from print-only: ${wrongPerms.join(' | ')}',
  );
  ctx.expect(
    'raw-bytes-no-marker',
    !latin1.decode(out).contains(leakProbeMarker),
  );
  final text = await _pdftotext(file, password: _userPassword);
  ctx.expect('pdftotext-has-marker', text.out.contains(leakProbeMarker));
  ctx.notes.addAll([
    _line(asOwner.out, 'R ='),
    _line(asOwner.out, 'stream encryption method'),
    _line(asOwner.out, 'string encryption method'),
  ]);
}

Future<void> _encryptEmptyUser(_Ctx ctx) async {
  final out = await _rewrite(
    ctx,
    leakProbePdf,
    (e) async {},
    save: const PdfSave.full(
      encryption: PdfEncryption.password(
        ownerPassword: _ownerPassword,
        userPassword: '',
      ),
    ),
  );
  final file = await ctx.checked('out.pdf', out);
  final req = await _qpdf(['--requires-password', file]);
  ctx.expect('requires-password-no', req.exitCode == 3, 'exit ${req.exitCode}');
  final asUser = await _qpdf(['--show-encryption', file]);
  ctx.expect(
    'empty-is-user-password',
    asUser.out.contains('Supplied password is user password'),
    _firstLines(asUser.out + asUser.err, 3),
  );
  final asOwner = await _qpdf([
    '--show-encryption',
    '--password=$_ownerPassword',
    file,
  ]);
  ctx.expect(
    'owner-password',
    asOwner.out.contains('Supplied password is owner password'),
    _firstLines(asOwner.out + asOwner.err, 3),
  );
  ctx.expect(
    'raw-bytes-no-marker',
    !latin1.decode(out).contains(leakProbeMarker),
  );
  final text = await _pdftotext(file);
  ctx.expect('pdftotext-has-marker', text.out.contains(leakProbeMarker));
}

Future<void> _reopenEncrypted(_Ctx ctx, {required bool remove}) async {
  const password = 'user-pw';
  final source = ctx.output('source.pdf', tpEncrypted);
  final expected = await _pdftotext(source, password: password);
  ctx.expect(
    'source-readable',
    expected.exitCode == 0 && expected.out.trim().isNotEmpty,
    'pdftotext -upw exit ${expected.exitCode}',
  );
  final out = await _rewrite(
    ctx,
    tpEncrypted,
    (e) async {},
    save: PdfSave.full(
      encryption: remove
          ? const PdfEncryption.remove()
          : const PdfEncryption.keep(),
    ),
    password: password,
  );
  if (remove) {
    final file = await ctx.checked('out.pdf', out);
    final enc = await _qpdf(['--is-encrypted', file]);
    ctx.expect('not-encrypted', enc.exitCode == 2, 'exit ${enc.exitCode}');
    final text = await _pdftotext(file);
    ctx.expect('text-equals-source', text.out == expected.out);
  } else {
    final file = await ctx.checked('out.pdf', out, password: password);
    final req = await _qpdf(['--requires-password', file]);
    ctx.expect('requires-password', req.exitCode == 0, 'exit ${req.exitCode}');
    final text = await _pdftotext(file, password: password);
    ctx.expect('text-equals-source', text.out == expected.out);
  }
}

// Signing

class _Signature {
  const _Signature(this.start, this.length, this.restStart, this.restLength);

  final int start;
  final int length;
  final int restStart;
  final int restLength;
}

Future<Uint8List> _signed(_Ctx ctx, {required bool pkcs12}) async {
  final sink = MemorySink();
  await ctx.pdf.sign(
    _input(leakProbePdf),
    sink,
    credentials: pkcs12
        ? PdfSigningCredentials.pkcs12(MemorySource(testPkcs12), 'changeit')
        : const PdfSigningCredentials.pem(testCertPem, testKeyPem),
  );
  return sink.takeBytes();
}

Future<bool> _verify(_Ctx ctx, Uint8List bytes) =>
    ctx.pdf.read(_input(bytes), (doc) => doc.verifySignatures());

/// openssl's verdict over the signed bytes and the signature, taken from the
/// file alone: the exit code, or a reason the inputs could not be built.
Future<int?> _opensslVerify(_Ctx ctx, Uint8List bytes) async {
  final text = latin1.decode(bytes);
  final range = RegExp(
    r'/ByteRange\s*\[\s*(\d+)\s+(\d+)\s+(\d+)\s+(\d+)\s*\]',
  ).firstMatch(text);
  if (range == null) return null;
  final r = _Signature(
    int.parse(range.group(1)!),
    int.parse(range.group(2)!),
    int.parse(range.group(3)!),
    int.parse(range.group(4)!),
  );
  final hex = RegExp(r'/Contents\s*<([0-9A-Fa-f]+)>')
      .allMatches(text)
      .map((m) => m.group(1)!)
      .firstWhere((h) => h.length > 100, orElse: () => '');
  if (hex.isEmpty) return null;
  final der = Uint8List.fromList([
    for (var i = 0; i + 1 < hex.length; i += 2)
      int.parse(hex.substring(i, i + 2), radix: 16),
  ]);
  final signed = BytesBuilder()
    ..add(bytes.sublist(r.start, r.start + r.length))
    ..add(bytes.sublist(r.restStart, r.restStart + r.restLength));
  File('${ctx.dir}/signed.bin').writeAsBytesSync(signed.takeBytes());
  File('${ctx.dir}/sig.der').writeAsBytesSync(der.sublist(0, _derLength(der)));
  final v = await _run('openssl', [
    'cms',
    '-verify',
    '-binary',
    '-inform',
    'DER',
    '-in',
    '${ctx.dir}/sig.der',
    '-content',
    '${ctx.dir}/signed.bin',
    '-noverify',
    '-out',
    '/dev/null',
  ]);
  return v.exitCode;
}

/// The length of the DER element at the start of [der], header included; the
/// whole list when the header is not a definite length.
int _derLength(Uint8List der) {
  if (der.length < 2) return der.length;
  final first = der[1];
  if (first < 0x80) return 2 + first;
  final n = first & 0x7f;
  if (n == 0 || n > 4 || der.length < 2 + n) return der.length;
  var len = 0;
  for (var i = 0; i < n; i++) {
    len = (len << 8) | der[2 + i];
  }
  final total = 2 + n + len;
  return total > der.length ? der.length : total;
}

Future<void> _sign(_Ctx ctx, {required bool pkcs12}) async {
  final out = await _signed(ctx, pkcs12: pkcs12);
  final file = await ctx.checked('out.pdf', out);
  final sig = await _run('pdfsig', [file]);
  ctx.expect(
    'pdfsig-valid',
    sig.out.contains('Signature Validation: Signature is Valid.'),
    _firstLines(
      sig.out.split('\n').where((l) => l.contains('Validation')).join('\n'),
      2,
    ),
  );
  final ssl = await _opensslVerify(ctx, out);
  ctx.expect('openssl-cms-verify', ssl == 0, 'exit $ssl');
  ctx.expect('verifySignatures', await _verify(ctx, out), 'returned false');
}

Future<void> _signTampered(_Ctx ctx) async {
  final out = await _signed(ctx, pkcs12: true);
  final at = latin1.decode(out).indexOf(leakProbeMarker);
  if (at < 0) {
    ctx.expect(
      'marker-in-signed-bytes',
      false,
      'the marker is not in the file',
    );
    return;
  }
  final tampered = Uint8List.fromList(out);
  tampered[at] = tampered[at] == 0x4c ? 0x4d : 0x4c;
  final file = ctx.output('out.pdf', tampered);
  final sig = await _run('pdfsig', [file]);
  ctx.expect(
    'pdfsig-invalid',
    !sig.out.contains('Signature is Valid.'),
    'pdfsig still prints "Signature is Valid."',
  );
  final ssl = await _opensslVerify(ctx, tampered);
  ctx.expect('openssl-cms-verify-fails', ssl != null && ssl != 0, 'exit $ssl');
  bool verdict;
  try {
    verdict = await _verify(ctx, tampered);
  } on PdfError catch (e) {
    ctx.notes.add('verifySignatures threw ${e.runtimeType}');
    verdict = false;
  }
  ctx.expect('verifySignatures-false', !verdict, 'returned true');
}

// Sanitize

/// Every key and every map of the objects qpdf lists, walked once.
void _walk(Object? node, void Function(String key, Object? value) onEntry) {
  if (node is Map) {
    for (final e in node.entries) {
      onEntry(e.key as String, e.value);
      _walk(e.value, onEntry);
    }
  } else if (node is List) {
    for (final item in node) {
      _walk(item, onEntry);
    }
  }
}

Future<void> _sanitize(
  _Ctx ctx, {
  required bool metadata,
  required bool js,
  required bool attachments,
}) async {
  final out = await _rewrite(
    ctx,
    sanitizeEverythingPdf,
    (e) => e.sanitize(
      stripMetadata: metadata,
      stripJavaScript: js,
      stripAttachments: attachments,
    ),
  );
  final file = await ctx.checked('out.pdf', out);
  final json = await _qpdf(['--json=1', '--json-key=objects', file]);
  Object? objects;
  try {
    objects = jsonDecode(json.out);
  } on FormatException {
    ctx.expect('qpdf-json', false, _firstLines(json.err, 2));
    return;
  }
  final keys = <String>{};
  final pairs = <String>{};
  _walk(objects, (key, value) {
    keys.add(key);
    if (value is String) pairs.add('$key=$value');
  });
  final dump = await _dump(file) ?? '';
  void absentKey(String key) =>
      ctx.expect('no-$key-key', !keys.contains(key), 'an object has $key');
  void absentPair(String pair) =>
      ctx.expect('no-$pair', !pairs.contains(pair), 'an object has $pair');
  void absentText(String text) =>
      ctx.expect('dump-no-$text', !dump.contains(text), 'the dump holds it');
  if (js) {
    absentKey('/JS');
    absentPair('/S=/JavaScript');
    absentKey('/AA');
    absentKey('/OpenAction');
    absentKey('/JavaScript');
    absentText('app.alert');
    absentText('AFNumber_Keystroke');
  }
  if (attachments) {
    final list = await _run('pdfdetach', ['-list', file]);
    final count = RegExp(r'(\d+) embedded files?').firstMatch(list.out);
    ctx.expect(
      'pdfdetach-lists-0',
      count != null ? count.group(1) == '0' : list.out.trim().isEmpty,
      _firstLines(list.out + list.err, 2),
    );
    absentPair('/Type=/EmbeddedFile');
    absentKey('/EF');
    absentPair('/Subtype=/FileAttachment');
    absentKey('/EmbeddedFiles');
    absentText('ATTACHED-BYTES');
    absentText('NAMED-BYTES');
  }
  if (metadata) {
    absentKey('/Metadata');
    absentText('SANITIZE-XMP');
    absentText('SANITIZE-IMG-XMP');
    absentText('SANITIZE-INFO');
    final info = await _pdfinfo(file);
    ctx.expect(
      'pdfinfo-no-Title',
      _infoField(info.out, 'Title') == null,
      'Title: ${_infoField(info.out, 'Title')}',
    );
    ctx.expect(
      'pdfinfo-no-Author',
      _infoField(info.out, 'Author') == null,
      'Author: ${_infoField(info.out, 'Author')}',
    );
  }
}

// Pages

Future<void> _checkPages(_Ctx ctx, String file, List<int> markers) async {
  final text = await _pdftotext(file);
  final found = _markerOrder(text.out);
  ctx.expect(
    'pdftotext-markers',
    found.join(',') == markers.join(','),
    'found ${found.join(',')}, wanted ${markers.join(',')}',
  );
  final info = await _pdfinfo(file);
  ctx.expect(
    'pdfinfo-pages',
    _pageCount(info.out) == markers.length,
    'Pages: ${_pageCount(info.out)}',
  );
  final dump = await _dump(file);
  for (var n = 1; n <= 5; n++) {
    if (markers.contains(n)) continue;
    ctx.expect(
      'dump-no-page-$n',
      dump != null &&
          !dump.contains('PAGE-MARK-$n') &&
          !dump.contains('PAGE-IMG-$n'),
      'the dump still holds page $n',
    );
  }
}

Future<void> _pages(
  _Ctx ctx,
  Future<void> Function(PdfEditor editor) edit, {
  required List<int> expectMarkers,
}) async {
  final out = await _rewrite(ctx, pageMarkersFivePdf, edit);
  final file = await ctx.checked('out.pdf', out);
  await _checkPages(ctx, file, expectMarkers);
}

Future<void> _splitEvery2(_Ctx ctx) async {
  final sinks = <int, MemorySink>{};
  final parts = await ctx.pdf.split(
    _input(pageMarkersFivePdf),
    (part) => sinks[part.index] = MemorySink(),
    by: const PdfSplitRule.every(2),
  );
  ctx.expect('three-parts', parts.length == 3, '${parts.length} parts');
  const wanted = [
    [1, 2],
    [3, 4],
    [5],
  ];
  for (var k = 0; k < parts.length && k < wanted.length; k++) {
    final bytes = sinks[parts[k].index]!.takeBytes();
    final file = await ctx.checked('part-${k + 1}.pdf', bytes);
    await _checkPages(ctx, file, wanted[k]);
  }
}

Future<void> _merge(_Ctx ctx) async {
  final sink = MemorySink();
  await ctx.pdf.merge([_input(pageMarkersFivePdf), _input(leakProbePdf)], sink);
  final file = await ctx.checked('out.pdf', sink.takeBytes());
  final info = await _pdfinfo(file);
  ctx.expect(
    'pdfinfo-pages',
    _pageCount(info.out) == 6,
    'Pages: ${_pageCount(info.out)}',
  );
  final text = (await _pdftotext(file)).out;
  final at = [
    for (var n = 1; n <= 5; n++) text.indexOf('PAGE-MARK-$n'),
    text.indexOf(leakProbeMarker),
  ];
  ctx.expect('pdftotext-order', _ascending(at), 'positions $at');
}

bool _ascending(List<int> v) {
  for (var i = 0; i < v.length; i++) {
    if (v[i] < 0 || (i > 0 && v[i] <= v[i - 1])) return false;
  }
  return true;
}

// Saves

Future<void> _save(_Ctx ctx, String fixture, String kind) async {
  final source = _saveRegistry[fixture]!;
  final sourceFile = ctx.output('source.pdf', source);
  Uint8List out;
  if (kind == 'compress') {
    final sink = MemorySink();
    await ctx.pdf.compress(_input(source), sink);
    out = sink.takeBytes();
  } else {
    try {
      out = await _rewrite(
        ctx,
        source,
        (e) => e.setMetadata(const PdfMetadata(title: 'AUDIT')),
        save: switch (kind) {
          'full' => const PdfSave.full(),
          'packed' => const PdfSave.full(
            deflate: PdfDeflate.best,
            garbageCollect: true,
            useObjectStreams: true,
          ),
          _ => const PdfSave.incremental(),
        },
      );
    } on PdfIncrementalRefused catch (e) {
      ctx.expect('incremental-save', false, 'PdfIncrementalRefused: $e');
      return;
    }
  }
  final file = await ctx.checked('out.pdf', out);
  final before = await _pdftotext(sourceFile, layout: true);
  if (before.exitCode != 0) {
    ctx.notes.add('source-unreadable: pdftotext exit ${before.exitCode}');
  } else {
    final after = await _pdftotext(file, layout: true);
    ctx.expect(
      'pdftotext-equals-source',
      after.exitCode == 0 && after.out == before.out,
      'exit ${after.exitCode}, '
          '${after.out.length} chars against ${before.out.length}',
    );
  }
  final sourceInfo = await _pdfinfo(sourceFile);
  final info = await _pdfinfo(file);
  if (sourceInfo.exitCode == 0) {
    ctx.expect(
      'pdfinfo-pages',
      _pageCount(info.out) == _pageCount(sourceInfo.out),
      'Pages ${_pageCount(info.out)} against ${_pageCount(sourceInfo.out)}',
    );
  }
  if (kind != 'compress') {
    ctx.expect(
      'pdfinfo-title',
      _infoField(info.out, 'Title') == 'AUDIT',
      'Title: ${_infoField(info.out, 'Title')}',
    );
  }
}
