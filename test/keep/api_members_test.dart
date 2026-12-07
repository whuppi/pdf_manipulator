// The detector matches the member part of each `apiMembers` key by name, so a
// key that names no real public member is a capability the detector never
// sees: `keep: auto` would drop it from an app that calls the real member.
// This guard reads the library source as text (the way the other source-scan
// guards do) and checks that every key's class declares, or inherits, a public
// member of that name, in a file the package barrel exports.

// io-exempt: reads the package's own source from disk; build-time tooling
// that never runs in a browser.
import 'dart:io';

import 'package:pdf_manipulator/src/keep/capabilities.dart';
import 'package:test/test.dart';

import '../guards/source_scan.dart';
import '../harness/timeouts.dart';

/// The barrel's exported files, and the `part` files of each.
Map<String, String> _reachableSources() {
  final sources = <String, String>{};
  void add(String path) {
    if (sources.containsKey(path)) return;
    final text = stripComments(File(path).readAsStringSync());
    sources[path] = text;
    for (final m in RegExp(
      r"^part '([^']+)';",
      multiLine: true,
    ).allMatches(text)) {
      add('${File(path).parent.path}/${m.group(1)}');
    }
  }

  final barrel = File('lib/pdf_manipulator.dart').readAsStringSync();
  for (final m in RegExp(
    r"^export '(src/[^']+)'",
    multiLine: true,
  ).allMatches(barrel)) {
    add('lib/${m.group(1)}');
  }
  return sources;
}

/// The body of the class named [name], and the class it extends, or null when
/// no class of that name is declared.
({String body, String? parent})? _classNamed(
  Map<String, String> sources,
  String name,
) {
  final decl = RegExp(
    '^(?:abstract |base |final |sealed |interface )*class $name\\b([^{]*)\\{',
    multiLine: true,
  );
  for (final text in sources.values) {
    final m = decl.firstMatch(text);
    if (m == null) continue;
    final open = m.end - 1;
    final body = text.substring(open, matchingClose(text, open));
    final extendsMatch = RegExp(r'\bextends (\w+)').firstMatch(m.group(1)!);
    return (body: body, parent: extendsMatch?.group(1));
  }
  return null;
}

/// Whether [className] or an ancestor declares the public member [member]
/// at class level (two-space indent, as the formatter writes it).
bool _declares(Map<String, String> sources, String className, String member) {
  final declaration = RegExp(
    '^  (?!return\\b|await\\b|throw\\b)[A-Za-z][^=;{\\n]*?\\b$member\\s*(?:<[^>\\n]*>)?\\(|'
    '^  [^\\n]*\\bget $member\\b',
    multiLine: true,
  );
  String? current = className;
  while (current != null) {
    final c = _classNamed(sources, current);
    if (c == null) return false;
    if (declaration.hasMatch(c.body)) return true;
    current = c.parent;
  }
  return false;
}

void main() {
  final sources = _reachableSources();

  test('every apiMembers key names a public member the barrel exports', () {
    for (final key in PdfCapability.apiMembers.keys) {
      final parts = key.split('.');
      final member = parts.last;
      expect(member, isNot(startsWith('_')), reason: '$key is private');
      // A bare key is a one-shot, a member of `Pdf`.
      final owner = parts.length == 1 ? 'Pdf' : parts.first;
      expect(
        _classNamed(sources, owner),
        isNotNull,
        reason: '$key: no class $owner in a file the barrel exports',
      );
      expect(
        _declares(sources, owner, member),
        isTrue,
        reason: '$key: $owner declares no public member $member',
      );
    }
  }, timeout: t(5));

  test('the check can fail: a member that does not exist is refused', () {
    expect(_declares(sources, 'Pdf', 'convertTo'), isFalse);
    expect(_declares(sources, 'Pdf', 'convertToOffice'), isTrue);
    expect(_declares(sources, 'PdfDocument', 'render'), isTrue);
    expect(_declares(sources, 'PdfDocument', 'convertToOffice'), isFalse);
  }, timeout: t(5));
}
