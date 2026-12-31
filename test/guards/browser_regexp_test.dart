// Nothing a browser run loads uses a regular expression lookbehind.
//
// Safari before 16.4 refuses the pattern when it is built ("invalid group
// specifier name"), and the oldest Safari the package supports is older than
// that. The newest browsers accept it, so only the floor row would say.
//
// The browser loads what the browser test files and the example app import,
// followed import by import, and the worker's scripts.
//
// io-exempt: reads the package's own source from disk.

@TestOn('vm')
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'source_scan.dart';

final _lookbehind = RegExp(r'\(\?<[=!]');

/// Every quoted URI of an `import`, `export` or `part` directive, a
/// conditional one's alternatives included.
final _directive = RegExp(
  r'^\s*(?:import|export|part)\s+(?!of\b)[^;]+;',
  multiLine: true,
);
final _uri = RegExp('[\'"]([^\'"]+\\.dart)[\'"]');

List<File> _files(String folder, String extension) => [
  if (Directory(folder).existsSync())
    for (final entry in Directory(folder).listSync(recursive: true))
      if (entry is File && entry.path.endsWith(extension)) entry,
];

/// The Dart files a browser compiles.
Set<String> _browserDart() {
  final pending = [
    for (final file in _files('test/ops/runners', '_test.dart'))
      if (p.basename(file.path).startsWith('web_')) file.path,
    for (final file in _files('example/lib', '.dart')) file.path,
    for (final file in _files('example/integration_test', '.dart')) file.path,
  ];
  final seen = <String>{};
  while (pending.isNotEmpty) {
    final path = p.posix.normalize(
      p.posix.joinAll(p.split(pending.removeLast())),
    );
    if (!seen.add(path)) continue;
    final text = stripComments(File(path).readAsStringSync());
    for (final directive in _directive.allMatches(text)) {
      for (final match in _uri.allMatches(directive[0]!)) {
        final uri = match[1]!;
        const own = 'package:pdf_manipulator/';
        if (uri.startsWith(own)) {
          pending.add('lib/${uri.substring(own.length)}');
        } else if (!uri.contains(':')) {
          final target = p.posix.join(p.posix.dirname(path), uri);
          // Generated fixtures are absent in a fresh checkout.
          if (File(target).existsSync()) pending.add(target);
        }
      }
    }
  }
  return seen;
}

void main() {
  test('no lookbehind in anything a browser loads', () {
    final dart = _browserDart();
    expect(
      dart,
      containsAll([
        'test/harness/forged_signature.dart',
        'test/ops/core/pdf_doc_battery.dart',
        'lib/pdf_manipulator.dart',
      ]),
      reason: 'the walk from the browser tests reaches what they import',
    );
    final scripts = [for (final file in _files('web_assets', '.js')) file.path];
    expect(scripts, isNotEmpty);

    final found = <String>[];
    for (final path in [...dart, ...scripts]) {
      final source = File(path).readAsStringSync();
      final text = path.endsWith('.dart') ? stripComments(source) : source;
      for (final match in _lookbehind.allMatches(text)) {
        found.add('$path:${lineOf(text, match.start)}');
      }
    }
    expect(
      found..sort(),
      isEmpty,
      reason:
          'Safari before 16.4 refuses a lookbehind: capture or consume what '
          'comes before instead',
    );
  });
}
