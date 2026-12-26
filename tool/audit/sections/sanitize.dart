// The sanitize section: qpdf's object listing and the decoded bytes must hold
// no trace of what a case asked to remove.

import 'dart:convert';

import '../../../test/fixtures/handwritten.dart';
import '../gate.dart';
import '../support.dart';

const _table = 'tool/audit/tables/sanitize.tsv';

final sanitizeSection = Section(
  name: 'sanitize',
  tools: const ['qpdf', 'pdfdetach', 'pdfinfo'],
  table: _table,
  run: (r) => runCaseTable(r, _table, _cases),
);

final _cases = [
  Case(
    'sanitize-js',
    (ctx) => _sanitize(ctx, metadata: false, js: true, attachments: false),
  ),
  Case(
    'sanitize-attachments',
    (ctx) => _sanitize(ctx, metadata: false, js: false, attachments: true),
  ),
  Case(
    'sanitize-metadata',
    (ctx) => _sanitize(ctx, metadata: true, js: false, attachments: false),
  ),
  Case(
    'sanitize-all',
    (ctx) => _sanitize(ctx, metadata: true, js: true, attachments: true),
  ),
];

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
  Ctx ctx, {
  required bool metadata,
  required bool js,
  required bool attachments,
}) async {
  final out = await rewrite(
    ctx,
    sanitizeEverythingPdf,
    (e) => e.sanitize({
      if (metadata) ...{.metadata, .applicationData},
      if (js) .scripts,
      if (attachments) ...{.attachments, .multimedia},
    }),
  );
  final file = await ctx.checked(
    'out.pdf',
    out,
    sources: [CheckSource(sanitizeEverythingPdf)],
  );
  final json = await qpdf(['--json=1', '--json-key=objects', file]);
  Object? objects;
  try {
    objects = jsonDecode(json.out);
  } on FormatException {
    ctx.expect('qpdf-json', false, firstLines(json.err, 2));
    return;
  }
  final keys = <String>{};
  final pairs = <String>{};
  _walk(objects, (key, value) {
    keys.add(key);
    if (value is String) pairs.add('$key=$value');
  });
  final decoded = await dump(file) ?? '';
  void absentKey(String key) =>
      ctx.expect('no-$key-key', !keys.contains(key), 'an object has $key');
  void absentPair(String pair) =>
      ctx.expect('no-$pair', !pairs.contains(pair), 'an object has $pair');
  void absentText(String text) =>
      ctx.expect('dump-no-$text', !decoded.contains(text), 'the dump holds it');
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
    final list = await runTool('pdfdetach', ['-list', file]);
    final count = RegExp(r'(\d+) embedded files?').firstMatch(list.out);
    ctx.expect(
      'pdfdetach-lists-0',
      count != null ? count.group(1) == '0' : list.out.trim().isEmpty,
      firstLines(list.out + list.err, 2),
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
    final info = await pdfinfo(file);
    ctx.expect(
      'pdfinfo-no-Title',
      infoField(info.out, 'Title') == null,
      'Title: ${infoField(info.out, 'Title')}',
    );
    ctx.expect(
      'pdfinfo-no-Author',
      infoField(info.out, 'Author') == null,
      'Author: ${infoField(info.out, 'Author')}',
    );
  }
}
