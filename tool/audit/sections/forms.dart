// The forms section: reading, filling, flattening, exporting and removing
// AcroForm fields must agree with what qpdf reads from the file and what
// pdftotext draws from it.

import 'dart:convert';
import 'dart:typed_data';

import 'package:pdf_manipulator/pdf_manipulator.dart';

import '../../../test/fixtures/generated/fixtures.dart';
import '../../../test/fixtures/handwritten.dart';
import '../gate.dart';
import '../support.dart';

const _table = 'tool/audit/tables/forms.tsv';

final formsSection = Section(
  name: 'forms',
  tools: const ['qpdf', 'pdftotext'],
  table: _table,
  run: (r) => runCaseTable(r, _table, _cases),
);

/// Every fixture with a form: text, button, radio and choice fields, values
/// set and unset, inherited attributes, names in three encodings and widgets
/// reached through an indirect `/Annots`.
final Map<String, Uint8List> _readFixtures = {
  'fFormFields': fFormFields,
  'fFormFieldsDe': fFormFieldsDe,
  'fFormFieldsProps': fFormFieldsProps,
  'choiceFormPdf': choiceFormPdf,
  'emptyApTextForm': emptyApTextForm,
  'uncheckedButtonForm': uncheckedButtonForm,
  'yesNoRadioForm': yesNoRadioForm,
  'inheritedFieldAttrsForm': inheritedFieldAttrsForm,
  'formPdfdocNamePdf': formPdfdocNamePdf,
  'formUtf16NamePdf': formUtf16NamePdf,
  'formUtf8NamePdf': formUtf8NamePdf,
  'indirectAnnotsForm': indirectAnnotsForm,
  'widgetWithAppearancePdf': widgetWithAppearancePdf,
};

final _cases = [
  for (final e in _readFixtures.entries)
    Case('read-${e.key}', (ctx) => _read(ctx, e.value)),
  Case(
    'fill-text',
    (ctx) => _fill(
      ctx,
      fFormFields,
      'fullname',
      const PdfFormFieldValue.text('Alice Example'),
      'Alice Example',
      showsText: true,
    ),
  ),
  Case(
    'fill-text-unicode',
    (ctx) => _fill(
      ctx,
      fFormFieldsDe,
      'Prüfstraße und Hausnr',
      const PdfFormFieldValue.text('Grüner Weg 7, Köln'),
      'Grüner Weg 7, Köln',
      showsText: true,
    ),
  ),
  Case(
    'fill-text-empty-field',
    (ctx) => _fill(
      ctx,
      fFormFieldsProps,
      'city',
      const PdfFormFieldValue.text('Berlin'),
      'Berlin',
      showsText: true,
    ),
  ),
  Case(
    'fill-checkbox-on',
    (ctx) => _fill(
      ctx,
      uncheckedButtonForm,
      'agree',
      const PdfFormFieldValue.checked(true),
      'on',
    ),
  ),
  Case(
    'fill-checkbox-off',
    (ctx) => _fill(
      ctx,
      fFormFields,
      'agree',
      const PdfFormFieldValue.checked(false),
      'off',
    ),
  ),
  Case(
    'fill-choice-combo',
    (ctx) => _fill(
      ctx,
      choiceFormPdf,
      'combo',
      const PdfFormFieldValue.choice('blue'),
      'blue',
    ),
  ),
  Case(
    'fill-choice-list',
    (ctx) => _fill(
      ctx,
      choiceFormPdf,
      'list',
      const PdfFormFieldValue.choice('green'),
      'green',
    ),
  ),
  Case('flatten-text', (ctx) => _flatten(ctx, fFormFields)),
  Case('flatten-unicode', (ctx) => _flatten(ctx, fFormFieldsDe)),
  Case('flatten-choice', (ctx) => _flatten(ctx, choiceFormPdf)),
  Case('flatten-buttons', (ctx) => _flatten(ctx, uncheckedButtonForm)),
  Case(
    'flatten-filled',
    (ctx) => _flatten(
      ctx,
      fFormFieldsProps,
      fill: {'city': 'Berlin', 'notes': 'Second floor, left door'},
    ),
  ),
  for (final format in PdfFormDataFormat.values)
    for (final fixture in {
      'fFormFields': fFormFields,
      'fFormFieldsDe': fFormFieldsDe,
      'choiceFormPdf': choiceFormPdf,
    }.entries)
      Case(
        'export-${format.wire}-${fixture.key}',
        (ctx) => _export(ctx, fixture.value, format),
      ),
  Case('remove-text', (ctx) => _remove(ctx, fFormFieldsProps, 'city')),
  Case('remove-checkbox', (ctx) => _remove(ctx, fFormFields, 'agree')),
  Case('remove-radio', (ctx) => _remove(ctx, uncheckedButtonForm, 'color')),
];

// ── What qpdf says about a form ──

/// A form as qpdf reads it: one entry per fully qualified name, the way a
/// reader groups the widgets of a radio group (ISO 32000-1, 12.7.3.2 and
/// 12.7.4.2.4; the tool is `qpdf --json --json-key=acroform`).
class _Form {
  _Form(this.fields, this.states, this.entries, this.widgets);

  /// Name to (kind, value), spelled as [_ours] spells them.
  final Map<String, (String, String)> fields;

  /// Name to the first widget's `/AS`.
  final Map<String, String> states;

  /// Name to the number of qpdf entries (widgets) under it.
  final Map<String, int> entries;

  /// Widget annotations reachable from the pages' `/Annots`.
  final int widgets;
}

Future<Object?> _qpdfJson(String file, String key) async {
  final r = await runTool('qpdf', [
    '--json=2',
    '--json-key=$key',
    file,
  ], encoding: utf8);
  try {
    return jsonDecode(r.out);
  } on FormatException {
    return null;
  }
}

/// The kind of a qpdf field, from `/FT` and `/Ff` (ISO 32000-1, 12.7.4.2.1:
/// bit 16 radio, bit 17 push button; 12.7.4.4: bit 18 combo box).
String _qpdfKind(Map<String, Object?> f) {
  final flags = f['fieldflags'] as int;
  return switch (f['fieldtype']) {
    '/Tx' => 'text',
    '/Btn' =>
      flags & (1 << 16) != 0
          ? 'button'
          : flags & (1 << 15) != 0
          ? 'radioGroup'
          : 'checkbox',
    '/Ch' => flags & (1 << 17) != 0 ? 'comboBox' : 'listBox',
    '/Sig' => 'signature',
    _ => 'unknown',
  };
}

/// qpdf's spelling of a value, without its type prefix: a string is `u:` or
/// `b:` text and a name starts with a slash (qpdf manual, JSON format,
/// version 2).
String _qpdfRaw(Object? v) => switch (v) {
  null => '',
  List() => v.map(_qpdfRaw).join(','),
  String() when v.startsWith('u:') || v.startsWith('b:') => v.substring(2),
  String() when v.startsWith('/') => v.substring(1),
  _ => '$v',
};

/// PDFDocEncoding's codes 0x18-0x1F and 0x80-0x9E, as code points (ISO
/// 32000-1, Annex D.3).
const _pdfDocLow = [0x2d8, 0x2c7, 0x2c6, 0x2d9, 0x2dd, 0x2db, 0x2da, 0x2dc];
const _pdfDocHigh = [
  0x2022, 0x2020, 0x2021, 0x2026, 0x2014, 0x2013, 0x192, 0x2044, 0x2039, //
  0x203a, 0x2212, 0x2030, 0x201e, 0x201c, 0x201d, 0x2018, 0x2019, 0x201a, //
  0x2122, 0xfb01, 0xfb02, 0x141, 0x152, 0x160, 0x178, 0x17d, 0x131, 0x142, //
  0x153, 0x161, 0x17e,
];

/// The character of PDFDocEncoding code [b]; U+FFFD for an undefined one
/// (ISO 32000-1, Annex D.3; qpdf prints an undefined code the same way).
int _pdfDocChar(int b) {
  if (b >= 0x18 && b <= 0x1f) return _pdfDocLow[b - 0x18];
  if (b >= 0x80 && b <= 0x9e) return _pdfDocHigh[b - 0x80];
  if (b == 0x7f || b == 0x9f || b == 0xad) return 0xfffd;
  return b == 0xa0 ? 0x20ac : b;
}

/// A name's text from its bytes: a text string is UTF-16BE after a BOM,
/// UTF-8 after the UTF-8 BOM, PDFDocEncoding otherwise (ISO 32000-1, 7.9.2.2;
/// the UTF-8 BOM is ISO 32000-2, 7.9.2.2). The user's ruling is the one
/// exception: a name with no BOM whose bytes are valid multi-byte UTF-8 is
/// read as UTF-8, and any other is PDFDocEncoding, U+FFFD for an undefined
/// code.
String _nameText(List<int> b) {
  final marked =
      (b.length >= 2 && b[0] == 0xfe && b[1] == 0xff) ||
      (b.length >= 3 && b[0] == 0xef && b[1] == 0xbb && b[2] == 0xbf);
  if (marked) return _pdfText(b);
  if (b.any((x) => x >= 0x80)) {
    try {
      return utf8.decode(b);
    } on FormatException {
      // Not UTF-8: PDFDocEncoding below.
    }
  }
  return String.fromCharCodes([for (final x in b) _pdfDocChar(x)]);
}

/// The partial name of the field object [ref], decoded by [_nameText] from
/// its own `/T` bytes. qpdf's JSON gives the name only as text, so the bytes
/// come from `qpdf --show-object`; an all-ASCII name needs no second look.
Future<String> _partialName(
  String file,
  String ref,
  Object? qpdfPartial,
) async {
  final text = _qpdfRaw(qpdfPartial);
  if (text.runes.every((c) => c < 0x80)) return text;
  final shown = await qpdf(['--show-object=${ref.split(' ').first}', file]);
  final at = RegExp(r'/T\s*(?=[(<])').firstMatch(shown.out);
  if (at == null) return text;
  return _nameText(_pdfStringBytes(shown.out.codeUnits, at.end).$1);
}

/// The fully qualified name of the qpdf field at [ref]: the partial names of
/// the node and its parents joined with periods (ISO 32000-1, 12.7.3.2).
Future<String> _fieldName(
  String file,
  Map<String, Object?> objects,
  Object? ref,
) async {
  final parts = <String>[];
  var node = ref;
  for (var depth = 0; node is String && depth < 64; depth++) {
    final dict = _resolve(objects, node);
    if (dict is! Map) break;
    if (dict['/T'] != null) {
      parts.add(await _partialName(file, node, dict['/T']));
    }
    node = dict['/Parent'];
  }
  return parts.reversed.join('.');
}

/// A checkbox is off with no `/V` or `/V /Off`, and a radio group with
/// `/V /Off` has no selection (ISO 32000-1, 12.7.4.2.3 and 12.7.4.2.4).
String _qpdfValue(String kind, Object? v) {
  final raw = _qpdfRaw(v);
  return switch (kind) {
    'checkbox' => raw.isEmpty || raw == 'Off' ? 'off' : 'on',
    'radioGroup' => raw == 'Off' ? '' : raw,
    _ => raw,
  };
}

Object? _resolve(Map<String, Object?> objects, Object? v) {
  if (v is String && RegExp(r'^\d+ \d+ R$').hasMatch(v)) {
    final o = objects['obj:$v'];
    return o is Map ? o['value'] : null;
  }
  return v;
}

/// The widget annotations in the pages' `/Annots` (ISO 32000-1, 12.5.2 and
/// 12.5.6.19), counted over qpdf's objects.
int _widgetCount(Object? qpdfJson) {
  final all = (qpdfJson as Map)['qpdf'] as List;
  final objects = (all[1] as Map).cast<String, Object?>();
  var count = 0;
  for (final o in objects.values) {
    final dict = o is Map ? o['value'] : null;
    if (dict is! Map || dict['/Type'] != '/Page') continue;
    final annots = _resolve(objects, dict['/Annots']);
    if (annots is! List) continue;
    for (final a in annots) {
      final annot = _resolve(objects, a);
      if (annot is Map && annot['/Subtype'] == '/Widget') count++;
    }
  }
  return count;
}

Future<_Form?> _qpdfForm(String file) async {
  final form = await _qpdfJson(file, 'acroform');
  final objects = await _qpdfJson(file, 'qpdf');
  if (form is! Map || objects is! Map) return null;
  final fields = <String, (String, String)>{};
  final states = <String, String>{};
  final entries = <String, int>{};
  final qpdfObjects = ((objects['qpdf'] as List)[1] as Map)
      .cast<String, Object?>();
  for (final raw in (form['acroform'] as Map)['fields'] as List) {
    final f = (raw as Map).cast<String, Object?>();
    final name = await _fieldName(file, qpdfObjects, f['object']);
    entries[name] = (entries[name] ?? 0) + 1;
    if (fields.containsKey(name)) continue;
    final kind = _qpdfKind(f);
    fields[name] = (kind, _qpdfValue(kind, f['value']));
    states[name] = (f['annotation'] as Map)['appearancestate'] as String;
  }
  return _Form(fields, states, entries, _widgetCount(objects));
}

/// Every fully qualified name in the field tree: the nodes reached from the
/// catalog's `/AcroForm /Fields` through `/Kids`, non-terminal ones too, each
/// named by its partial names joined with periods (ISO 32000-1, 12.7.3.1 and
/// 12.7.3.2). qpdf's form view lists only widget-backed fields, so its own
/// objects are the witness for the rest.
Future<Set<String>> _fieldTree(String file) async {
  final json = await _qpdfJson(file, 'qpdf');
  if (json is! Map) return {};
  final objects = ((json['qpdf'] as List)[1] as Map).cast<String, Object?>();
  final names = <String>{};
  final seen = <Object?>{};
  Future<void> walk(Object? node, String prefix) async {
    if (node is! String || !seen.add(node)) return;
    final field = _resolve(objects, node);
    if (field is! Map) return;
    final partial = field['/T'];
    final name = partial == null
        ? prefix
        : prefix.isEmpty
        ? await _partialName(file, node, partial)
        : '$prefix.${await _partialName(file, node, partial)}';
    if (name.isNotEmpty) names.add(name);
    final kids = _resolve(objects, field['/Kids']);
    if (kids is List) {
      for (final k in kids) {
        await walk(k, name);
      }
    }
  }

  for (final o in objects.values) {
    final catalog = o is Map ? o['value'] : null;
    if (catalog is! Map || catalog['/Type'] != '/Catalog') continue;
    final form = _resolve(objects, catalog['/AcroForm']);
    final fields = form is Map ? _resolve(objects, form['/Fields']) : null;
    if (fields is List) {
      for (final f in fields) {
        await walk(f, '');
      }
    }
  }
  return names;
}

// ── What the package says about a form ──

String _ourValue(PdfFormFieldValue v) => switch (v) {
  PdfTextValue(:final text) => text,
  PdfCheckedValue(:final isChecked) => isChecked ? 'on' : 'off',
  PdfChoiceValue(:final choice) => choice,
  PdfMultiChoiceValue(:final choices) => choices.join(','),
  PdfNoValue() => '',
};

/// Of equal names the first is compared, as [_qpdfForm] keeps the first
/// qpdf entry (the widgets of one field share its name, ISO 32000-1,
/// 12.7.3.2).
Map<String, (String, String)> _ours(List<PdfFormField> fields) => {
  for (final f in fields.reversed) f.name: (f.kind.wire, _ourValue(f.value)),
};

String _list(Iterable<String> names) => names.take(5).join(', ');

/// Records whether [ours] and [theirs] hold the same names, kinds and values.
void _compare(
  Ctx ctx,
  Map<String, (String, String)> ours,
  Map<String, (String, String)> theirs,
  Set<String> tree,
) {
  // Every field node is a field (ISO 32000-1, 12.7.3.1), and `formFields`
  // lists them all (its Dart doc), so the names of ours and of the field
  // tree must be the same set; qpdf's own list, which holds only
  // widget-backed fields, must lie inside both.
  final onlyOurs = ours.keys.where((k) => !tree.contains(k));
  final onlyTheirs = {
    ...tree,
    ...theirs.keys,
  }.where((k) => !ours.containsKey(k));
  ctx.expect(
    'field-names',
    onlyOurs.isEmpty && onlyTheirs.isEmpty,
    'only ours: ${_list(onlyOurs)}; only qpdf: ${_list(onlyTheirs)}',
  );
  final shared = ours.keys.where(theirs.containsKey);
  final kinds = [
    for (final k in shared)
      if (ours[k]!.$1 != theirs[k]!.$1)
        '$k: ${ours[k]!.$1} vs qpdf ${theirs[k]!.$1}',
  ];
  ctx.expect('field-kinds', kinds.isEmpty, _list(kinds));
  final values = [
    for (final k in shared)
      if (ours[k]!.$2 != theirs[k]!.$2)
        '$k: "${ours[k]!.$2}" vs qpdf "${theirs[k]!.$2}"',
  ];
  ctx.expect('field-values', values.isEmpty, _list(values));
}

// ── Cases ──

Future<void> _read(Ctx ctx, Uint8List bytes) async {
  final file = ctx.output('in.pdf', bytes);
  final theirs = await _qpdfForm(file);
  if (theirs == null) {
    ctx.expect('qpdf-json', false, 'qpdf printed no JSON');
    return;
  }
  final fields = await ctx.pdf.read(input(bytes), (doc) => doc.formFields());
  _compare(ctx, _ours(fields), theirs.fields, await _fieldTree(file));
}

Future<void> _fill(
  Ctx ctx,
  Uint8List bytes,
  String name,
  PdfFormFieldValue value,
  String expected, {
  bool showsText = false,
}) async {
  final before = await _qpdfForm(ctx.output('in.pdf', bytes));
  final out = await rewrite(ctx, bytes, (e) async {
    await e.field(name).setValue(value);
  });
  final file = await ctx.checked('out.pdf', out, sources: [CheckSource(bytes)]);
  final after = await _qpdfForm(file);
  if (before == null || after == null) {
    ctx.expect('qpdf-json', false, 'qpdf printed no JSON');
    return;
  }
  ctx.expect(
    'qpdf-value',
    after.fields[name]?.$2 == expected,
    'qpdf reads "${after.fields[name]?.$2}", wanted "$expected"',
  );
  final changed = [
    for (final e in before.fields.entries)
      if (e.key != name && after.fields[e.key] != e.value) e.key,
  ];
  ctx.expect(
    'other-fields-intact',
    changed.isEmpty &&
        after.fields.length == before.fields.length &&
        after.widgets == before.widgets,
    'changed: ${_list(changed)}; fields ${before.fields.length} to '
        '${after.fields.length}; widgets ${before.widgets} to ${after.widgets}',
  );
  final kind = after.fields[name]?.$1;
  if (kind == 'checkbox') {
    // A checkbox shows its on state in `/AS`, and `/Off` when off (ISO
    // 32000-1, 12.7.4.2.3), as qpdf reads it.
    final state = after.states[name];
    ctx.expect(
      'appearance-state',
      expected == 'on' ? state != '/Off' && state != '' : state == '/Off',
      '/AS is "$state" for a checkbox that is $expected',
    );
  }
  if (showsText) {
    final text = squash((await pdftotext(file, encoding: utf8)).out);
    ctx.expect(
      'pdftotext-shows-value',
      text.contains(expected),
      'pdftotext of the page: "${oneLine(text)}"',
    );
  }
}

Future<void> _flatten(
  Ctx ctx,
  Uint8List bytes, {
  Map<String, String> fill = const {},
}) async {
  final before = await _qpdfForm(ctx.output('in.pdf', bytes));
  if (before == null) {
    ctx.expect('qpdf-json', false, 'qpdf printed no JSON');
    return;
  }
  final out = await rewrite(ctx, bytes, (e) async {
    for (final f in fill.entries) {
      await e.field(f.key).setValue(PdfFormFieldValue.text(f.value));
    }
    await e.flattenForms();
  });
  final file = await ctx.checked('out.pdf', out, sources: [CheckSource(bytes)]);
  final after = await _qpdfForm(file);
  if (after == null) {
    ctx.expect('qpdf-json', false, 'qpdf printed no JSON');
    return;
  }
  ctx.expect(
    'no-fields',
    after.fields.isEmpty,
    'qpdf still lists: ${_list(after.fields.keys)}',
  );
  ctx.expect(
    'no-widgets',
    after.widgets == 0,
    '${after.widgets} widget annotations remain on the pages',
  );
  final held = [
    for (final e in before.fields.entries)
      if (e.value.$1 == 'text' ||
          e.value.$1 == 'comboBox' ||
          e.value.$1 == 'listBox')
        ...(fill[e.key] ?? e.value.$2).split(',').where((v) => v.isNotEmpty),
  ];
  final text = squash((await pdftotext(file, encoding: utf8)).out);
  final lost = held.where((v) => !text.contains(v)).toList();
  ctx.expect(
    'pdftotext-shows-values',
    lost.isEmpty,
    'not in the text: ${_list(lost)}; text: "${oneLine(text)}"',
  );
}

/// The name-to-value map of an XFDF export; a field with several values
/// joins them with a comma (Adobe's XFDF specification, `field` and `value`
/// elements).
Map<String, String> _parseXfdf(String xml) {
  String unescape(String s) => s
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'")
      .replaceAll('&amp;', '&');
  final tag = RegExp(
    r'<field\s+name="([^"]*)"\s*(/?)>|</field>|<value>(.*?)</value>',
    dotAll: true,
  );
  final out = <String, String>{};
  final names = <String>[];
  final filled = <bool>[];
  for (final m in tag.allMatches(xml)) {
    if (m.group(1) != null) {
      if (filled.isNotEmpty) filled[filled.length - 1] = true;
      names.add(unescape(m.group(1)!));
      filled.add(false);
      if (m.group(2) == '/') {
        out[names.join('.')] = '';
        names.removeLast();
        filled.removeLast();
      }
    } else if (m.group(3) != null) {
      final name = names.join('.');
      final value = unescape(m.group(3)!);
      out[name] = out.containsKey(name) && filled.last
          ? '${out[name]},$value'
          : value;
      filled[filled.length - 1] = true;
    } else {
      if (!filled.removeLast()) out[names.join('.')] = '';
      names.removeLast();
    }
  }
  return out;
}

/// A PDF text string: UTF-16BE after a byte-order mark, UTF-8 after the
/// UTF-8 one, PDFDocEncoding (read as Latin-1) otherwise (ISO 32000-1,
/// 7.9.2.2; the FDF names in the export are compared as written).
String _pdfText(List<int> b) {
  if (b.length >= 2 && b[0] == 0xfe && b[1] == 0xff) {
    return String.fromCharCodes([
      for (var i = 2; i + 1 < b.length; i += 2) b[i] << 8 | b[i + 1],
    ]);
  }
  if (b.length >= 3 && b[0] == 0xef && b[1] == 0xbb && b[2] == 0xbf) {
    return utf8.decode(b.sublist(3));
  }
  return latin1.decode(b);
}

/// Reads one PDF object from [s] at [at]: a dictionary becomes a map, an
/// array a list, a string its text, a name its characters with a leading
/// slash, anything else its token. Returns the object and the next offset.
(Object?, int) _pdfObject(List<int> s, int at) {
  bool space(int c) => c == 32 || c == 10 || c == 13 || c == 9 || c == 12;
  bool delimiter(int c) => '()<>[]{}/%'.codeUnits.contains(c);
  while (at < s.length && space(s[at])) {
    at++;
  }
  final c = s[at];
  if (c == 0x3c && s[at + 1] == 0x3c) {
    final dict = <String, Object?>{};
    at += 2;
    while (true) {
      while (space(s[at])) {
        at++;
      }
      if (s[at] == 0x3e) return (dict, at + 2);
      final (key, afterKey) = _pdfObject(s, at);
      final (value, afterValue) = _pdfObject(s, afterKey);
      dict['$key'] = value;
      at = afterValue;
    }
  }
  if (c == 0x5b) {
    final list = <Object?>[];
    at++;
    while (true) {
      while (space(s[at])) {
        at++;
      }
      if (s[at] == 0x5d) return (list, at + 1);
      final (value, after) = _pdfObject(s, at);
      list.add(value);
      at = after;
    }
  }
  if (c == 0x28 || c == 0x3c) {
    final (bytes, after) = _pdfStringBytes(s, at);
    return (_pdfText(bytes), after);
  }
  var end = at + 1;
  while (end < s.length && !space(s[end]) && !delimiter(s[end])) {
    end++;
  }
  return (String.fromCharCodes(s.sublist(at, end)), end);
}

/// The bytes of the literal `(...)` or hex `<...>` string that starts at
/// [at], and the offset after it.
(List<int>, int) _pdfStringBytes(List<int> s, int at) {
  if (s[at] == 0x3c) {
    final end = s.indexOf(0x3e, at);
    final hex = String.fromCharCodes(
      s.sublist(at + 1, end),
    ).replaceAll(RegExp(r'\s'), '');
    final padded = hex.length.isOdd ? '${hex}0' : hex;
    return (
      [
        for (var i = 0; i < padded.length; i += 2)
          int.parse(padded.substring(i, i + 2), radix: 16),
      ],
      end + 1,
    );
  }
  final bytes = <int>[];
  var depth = 1;
  at++;
  while (depth > 0) {
    var b = s[at++];
    if (b == 0x5c) {
      b = s[at++];
      b = switch (b) {
        0x6e => 10,
        0x72 => 13,
        0x74 => 9,
        0x62 => 8,
        0x66 => 12,
        _ when b >= 0x30 && b <= 0x37 => () {
          var v = b - 0x30;
          for (var i = 0; i < 2 && s[at] >= 0x30 && s[at] <= 0x37; i++) {
            v = v * 8 + s[at++] - 0x30;
          }
          return v & 0xff;
        }(),
        _ => b,
      };
      bytes.add(b);
    } else if (b == 0x28) {
      depth++;
      bytes.add(b);
    } else if (b == 0x29) {
      depth--;
      if (depth > 0) bytes.add(b);
    } else {
      bytes.add(b);
    }
  }
  return (bytes, at);
}

/// The name-to-value map of an FDF export: every `/T` joined down the
/// `/Kids`, its `/V` as text (a name without its slash) (ISO 32000-1,
/// 12.7.7.3.2, FDF fields). An array `/V` (a multi-select list box,
/// 12.7.4.4) is joined with a comma: this check's own form for comparing, not
/// the spec's.
Map<String, String> _parseFdf(Uint8List bytes) {
  final out = <String, String>{};
  void walk(Object? field, String prefix) {
    if (field is! Map) return;
    final partial = field['/T'];
    final name = partial is String
        ? (prefix.isEmpty ? partial : '$prefix.$partial')
        : prefix;
    final kids = field['/Kids'];
    if (kids is List) {
      for (final k in kids) {
        walk(k, name);
      }
      return;
    }
    final v = field['/V'];
    out[name] = switch (v) {
      null => '',
      List() => v.map((e) => '$e'.replaceFirst(RegExp('^/'), '')).join(','),
      String() when v.startsWith('/') => v.substring(1),
      _ => '$v',
    };
  }

  final at = latin1.decode(bytes).indexOf('/Fields');
  final (fields, _) = _pdfObject(bytes, at + '/Fields'.length);
  for (final f in fields as List) {
    walk(f, '');
  }
  return out;
}

Future<void> _export(Ctx ctx, Uint8List bytes, PdfFormDataFormat format) async {
  final theirs = await _qpdfForm(ctx.output('in.pdf', bytes));
  if (theirs == null) {
    ctx.expect('qpdf-json', false, 'qpdf printed no JSON');
    return;
  }
  final sink = MemorySink();
  await ctx.pdf.read(
    input(bytes),
    (doc) => doc.exportFormData(sink, format: format),
  );
  final exported = sink.takeBytes();
  ctx.output('export.${format.wire}', exported);
  final ours = format == PdfFormDataFormat.xfdf
      ? _parseXfdf(utf8.decode(exported))
      : _parseFdf(exported);
  // An exported checkbox value is its on state's name, or `/Off` (ISO
  // 32000-1, 12.7.4.2.3 and 12.7.7.3.2); qpdf's `/AS` names the state.
  final want = {
    for (final e in theirs.fields.entries)
      e.key: switch (e.value.$1) {
        'checkbox' =>
          e.value.$2 == 'on' ? theirs.states[e.key]!.substring(1) : 'Off',
        _ => e.value.$2,
      },
  };
  final onlyOurs = ours.keys.where((k) => !want.containsKey(k));
  final onlyTheirs = want.keys.where((k) => !ours.containsKey(k));
  ctx.expect(
    'export-names',
    onlyOurs.isEmpty && onlyTheirs.isEmpty,
    'only in the export: ${_list(onlyOurs)}; only in qpdf: ${_list(onlyTheirs)}',
  );
  final values = [
    for (final k in ours.keys.where(want.containsKey))
      if (ours[k] != want[k]) '$k: "${ours[k]}" vs qpdf "${want[k]}"',
  ];
  ctx.expect('export-values', values.isEmpty, _list(values));
}

Future<void> _remove(Ctx ctx, Uint8List bytes, String name) async {
  final before = await _qpdfForm(ctx.output('in.pdf', bytes));
  final out = await rewrite(ctx, bytes, (e) async {
    await e.field(name).remove();
  });
  final file = await ctx.checked('out.pdf', out, sources: [CheckSource(bytes)]);
  final after = await _qpdfForm(file);
  if (before == null || after == null) {
    ctx.expect('qpdf-json', false, 'qpdf printed no JSON');
    return;
  }
  ctx.expect(
    'field-gone',
    !after.fields.containsKey(name),
    'qpdf still lists $name',
  );
  final widgets = before.widgets - (before.entries[name] ?? 0);
  ctx.expect(
    'widget-gone',
    after.widgets == widgets,
    '${after.widgets} widgets remain, wanted $widgets',
  );
  final changed = [
    for (final e in before.fields.entries)
      if (e.key != name && after.fields[e.key] != e.value) e.key,
  ];
  ctx.expect(
    'other-fields-intact',
    changed.isEmpty && after.fields.length == before.fields.length - 1,
    'changed: ${_list(changed)}; fields ${before.fields.length} to '
        '${after.fields.length}',
  );
}
