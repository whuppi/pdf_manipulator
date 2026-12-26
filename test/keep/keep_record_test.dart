// Which public member needs which capability is stated twice: by the
// `KeepRecord.op('...')` call in the member, beside the code that needs the
// feature, and by `PdfCapability.apiMembers`, the names `keep: auto` scans an
// app for. The call is the source and the list must equal it, both ways: a
// gated member missing from the list is one `keep: auto` drops from an app
// that calls it. This guard reads the library source as text, as the other
// source-scan guards do.

// io-exempt: reads the package's own source from disk; build-time tooling
// that never runs in a browser.
import 'dart:io';

import 'package:pdf_manipulator/src/keep/capabilities.dart';
import 'package:test/test.dart';

import '../guards/source_scan.dart';
import '../harness/timeouts.dart';

/// One function or member as the source declares it. `owner` is null for a
/// top-level function.
typedef _Declaration = ({
  String? owner,
  String name,
  String body,
  Set<String> ops,
});

typedef _Library = ({
  List<_Declaration> declarations,
  Map<String, String?> parents,
  List<String> problems,
});

final _container = RegExp(
  r'^(?:(?:abstract|base|final|sealed|interface|mixin)\s+)*'
  r'(?:class|mixin|enum|extension type|extension)\s+(\w+)',
);
final _getter = RegExp(r'\bget\s+(\w+)');
final _callable = RegExp(r'\b(?!Function\b)(\w+)\s*(?:<[^(){};]*>)?\s*\(');
final _annotation = RegExp(r'^\s*@\w+(?:\([^()]*\))?');
final _op = RegExp(r'KeepRecord\s*\.\s*op\b');
final _opArgument = RegExp(r"KeepRecord\s*\.\s*op\(\s*'([^']*)'\s*\)");

/// The end of the string literal that opens at [at].
int _stringEnd(String text, int at) {
  final quote = text[at];
  final closer = text.startsWith(quote * 3, at) ? quote * 3 : quote;
  final raw = at > 0 && text[at - 1] == 'r';
  for (var i = at + closer.length; i < text.length; i++) {
    if (!raw && text[i] == r'\') {
      i++;
    } else if (text.startsWith(closer, i)) {
      return i + closer.length;
    }
  }
  return text.length;
}

/// The declarations of [text] between [from] and [to], each as its offsets:
/// one ends at a `;` or at the brace that closes its body.
List<(int, int)> _chunks(String text, int from, int to) {
  final chunks = <(int, int)>[];
  var begin = from;
  var i = from;
  while (i < to) {
    final c = text[i];
    if (c == "'" || c == '"') {
      i = _stringEnd(text, i);
    } else if (c == '(' || c == '[') {
      i = matchingClose(text, i) + 1;
    } else if (c == '{') {
      i = matchingClose(text, i) + 1;
      final next = text.substring(i, to).trimLeft();
      if (next.isEmpty || !';,.?:)]'.contains(next[0])) {
        chunks.add((begin, i));
        begin = i;
      }
    } else {
      i++;
      if (c == ';') {
        chunks.add((begin, i));
        begin = i;
      }
    }
  }
  return chunks;
}

String _withoutAnnotations(String chunk) {
  var rest = chunk;
  while (_annotation.hasMatch(rest)) {
    rest = rest.replaceFirst(_annotation, '');
  }
  return rest.trimLeft();
}

/// The name a function, method or getter is declared by, or null for any
/// other declaration.
String? _nameOf(String head) {
  final body = RegExp(r'\{|=>|;').firstMatch(head);
  final signature = body == null ? head : head.substring(0, body.start);
  return _getter.firstMatch(signature)?[1] ?? _callable.firstMatch(head)?[1];
}

/// Every declaration of [sources] (path to source without comments).
_Library _read(Map<String, String> sources) {
  final declarations = <_Declaration>[];
  final parents = <String, String?>{};
  final problems = <String>[];

  sources.forEach((path, text) {
    final attributed = <int>{};

    void declare(String? owner, int from, int to) {
      final chunk = text.substring(from, to);
      final name = _nameOf(_withoutAnnotations(chunk));
      if (name == null) return;
      final ops = <String>{};
      for (final m in _op.allMatches(chunk)) {
        final argument = _opArgument.matchAsPrefix(chunk, m.start);
        attributed.add(from + m.start);
        if (argument == null) {
          problems.add(
            '${owner ?? ''}.$name ($path:${lineOf(text, from + m.start)}) '
            'calls KeepRecord.op with no literal capability',
          );
        } else {
          ops.add(argument[1]!);
        }
      }
      declarations.add((owner: owner, name: name, body: chunk, ops: ops));
    }

    for (final (from, to) in _chunks(text, 0, text.length)) {
      final chunk = text.substring(from, to);
      final head = _withoutAnnotations(chunk);
      final container = _container.firstMatch(head);
      if (container == null) {
        declare(null, from, to);
        continue;
      }
      final owner = container[1]!;
      final open = chunk.indexOf('{', chunk.indexOf(owner));
      parents[owner] = RegExp(
        r'\bextends (\w+)',
      ).firstMatch(chunk.substring(0, open))?[1];
      final openAt = from + open;
      for (final (a, b) in _chunks(
        text,
        openAt + 1,
        matchingClose(text, openAt),
      )) {
        declare(owner, a, b);
      }
    }

    for (final m in _op.allMatches(text)) {
      if (!attributed.contains(m.start)) {
        problems.add(
          'KeepRecord.op at $path:${lineOf(text, m.start)} is in no '
          'declaration this guard can name',
        );
      }
    }
  });

  return (declarations: declarations, parents: parents, problems: problems);
}

String _label(_Declaration d) =>
    d.owner == null ? d.name : '${d.owner}.${d.name}';

bool _isPrivate(_Declaration d) =>
    d.name.startsWith('_') || (d.owner?.startsWith('_') ?? false);

/// The private declarations [from] calls: top-level ones, and those of its own
/// class.
Iterable<_Declaration> _privateCallees(_Library library, _Declaration from) {
  final called = {
    for (final m in RegExp(
      r'\b(_\w+)\s*(?:<[^(){};]*>)?\s*\(',
    ).allMatches(from.body))
      m[1]!,
  };
  return library.declarations.where(
    (d) =>
        d.name != from.name &&
        called.contains(d.name) &&
        (d.owner == null || d.owner == from.owner),
  );
}

/// The capabilities [d] records, itself or through the private functions it
/// calls; [reached] collects every declaration visited.
Set<String> _capabilitiesOf(
  _Library library,
  _Declaration d,
  Set<_Declaration> reached,
) {
  if (!reached.add(d)) return {};
  return {
    ...d.ops,
    for (final callee in _privateCallees(library, d))
      ..._capabilitiesOf(library, callee, reached),
  };
}

/// The class that declares [member], starting at [className] and going up.
String? _declaringClass(_Library library, String className, String member) {
  String? current = className;
  while (current != null) {
    if (library.declarations.any(
      (d) => d.owner == current && d.name == member,
    )) {
      return current;
    }
    current = library.parents[current];
  }
  return null;
}

/// Where the calls in [sources] and the [apiMembers] list disagree.
List<String> _disagreements(
  Map<String, String> sources,
  Map<String, PdfCapability> apiMembers,
) {
  final library = _read(sources);
  final problems = [...library.problems];
  final reached = <_Declaration>{};
  final gated = <(String?, String), Set<String>>{};

  for (final d in library.declarations) {
    if (_isPrivate(d)) continue;
    final capabilities = _capabilitiesOf(library, d, reached);
    if (capabilities.isEmpty) continue;
    (gated[(d.owner, d.name)] ??= {}).addAll(capabilities);
  }

  for (final d in library.declarations) {
    if (d.ops.isNotEmpty && !reached.contains(d)) {
      problems.add(
        '${_label(d)} calls KeepRecord.op and no public member reaches it',
      );
    }
  }

  // The owner of a bare key is `Pdf`, the class of the one-shots; a top-level
  // function or an extension member is named bare too.
  (String?, String) declarationOf(String key) {
    final parts = key.split('.');
    final owner = parts.length == 1 ? 'Pdf' : parts.first;
    return (_declaringClass(library, owner, parts.last), parts.last);
  }

  final listed = <(String?, String)>{};
  for (final MapEntry(key: key, value: capability) in apiMembers.entries) {
    final target = declarationOf(key);
    listed.add(target);
    final records = gated[target] ?? const <String>{};
    if (records.length != 1 || records.single != capability.wire) {
      problems.add(
        '$key: apiMembers says ${capability.wire}, the member calls '
        'KeepRecord.op with ${records.isEmpty ? 'nothing' : records.join(' and ')}',
      );
    }
  }

  for (final MapEntry(key: (owner, name), value: records) in gated.entries) {
    final label = owner == null ? name : '$owner.$name';
    if (records.length != 1) {
      problems.add(
        '$label calls KeepRecord.op with ${records.join(' and ')}: '
        'one member, one capability',
      );
    }
    if (!listed.contains((owner, name))) {
      problems.add(
        '$label: KeepRecord.op says ${records.join(' and ')}, apiMembers has '
        'no entry',
      );
    }
  }
  return problems;
}

/// Every `KeepRecord.op` call of `lib/`, in the files the barrel reaches: a
/// call elsewhere would be one no member of the public API carries.
List<String> _unreachedCalls(Map<String, String> reachable) => [
  for (final file in Directory('lib').listSync(recursive: true))
    if (file is File &&
        file.path.endsWith('.dart') &&
        !file.path.contains('record_use_shim') &&
        !reachable.keys.contains(file.path.replaceAll(r'\', '/')) &&
        _op.hasMatch(stripComments(file.readAsStringSync())))
      '${file.path} calls KeepRecord.op and the barrel does not reach it',
];

const _fabricated = '''
abstract base class PdfReads {
  PdfTask<String> text() {
    KeepRecord.op('extract');
    return _run();
  }

  PdfTask<void> render() => _render();
}

PdfTask<void> _render() {
  KeepRecord.op('render');
  return run();
}

class PdfDocument extends PdfReads {}
''';

void main() {
  test('apiMembers and the KeepRecord.op calls say the same', () {
    final sources = reachableSources();
    expect([
      ..._disagreements(sources, PdfCapability.apiMembers),
      ..._unreachedCalls(sources),
    ], isEmpty);
  }, timeout: t(10));

  group('the check can fail', () {
    const source = {'lib/fabricated.dart': _fabricated};
    const complete = {
      'PdfDocument.text': PdfCapability.extract,
      'PdfDocument.render': PdfCapability.render,
    };

    test('the complete list is accepted', () {
      expect(_disagreements(source, complete), isEmpty);
    }, timeout: t(5));

    test('a gated member missing from the list is refused', () {
      expect(
        _disagreements(source, {'PdfDocument.render': PdfCapability.render}),
        ['PdfReads.text: KeepRecord.op says extract, apiMembers has no entry'],
      );
    }, timeout: t(5));

    test('a wrong capability is refused', () {
      expect(
        _disagreements(source, {
          ...complete,
          'PdfDocument.render': PdfCapability.pdfa,
        }),
        [
          ('PdfDocument.render: apiMembers says pdfa, the member calls '
              'KeepRecord.op with render'),
        ],
      );
    }, timeout: t(5));

    test('a call no public member reaches is refused', () {
      expect(
        _disagreements({
          'lib/fabricated.dart': "void _orphan() { KeepRecord.op('render'); }",
        }, const {}),
        ['_orphan calls KeepRecord.op and no public member reaches it'],
      );
    }, timeout: t(5));

    test('two capabilities in one member are refused', () {
      expect(
        _disagreements(
          {
            'lib/fabricated.dart':
                "class Pdf { void a() { KeepRecord.op('render'); "
                "KeepRecord.op('pdfa'); } }",
          },
          const {'a': PdfCapability.render},
        ),
        isNotEmpty,
      );
    }, timeout: t(5));
  });
}
