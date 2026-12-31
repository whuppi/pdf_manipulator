// The browser test runs never go through `dart test`.
//
// `dart test` runs this package's native build hook before it reads its
// arguments, so every `-p chrome` run would compile the host engine, which no
// browser test loads (minutes on a cold CI row). The Makefile starts the
// runner by its library instead, through $(TEST_NO_HOOK).
//
// That library, package:test/src/executable.dart, is not public API. This
// guard fails when a browser line goes back to `dart test`, and when the
// resolved test package no longer has the library, so an upgrade that moves
// it fails here and not as a silent return of the engine build.
//
// io-exempt: reads the Makefile and the package config from disk.

@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

/// The Makefile's recipe lines that run a browser platform.
List<String> _browserLines() {
  final lines = File('Makefile').readAsStringSync().split('\n');
  return [
    for (final line in lines)
      if (line.startsWith('\t') &&
          RegExp(r'-p (chrome|\$\(BROWSER\))').hasMatch(line))
        line,
  ];
}

void main() {
  test('every browser run starts the runner by its library', () {
    final lines = _browserLines();
    expect(lines, isNotEmpty, reason: 'the Makefile has browser runs');
    for (final line in lines) {
      expect(
        line,
        contains(r'$(TEST_NO_HOOK)'),
        reason:
            '`dart test` would run the native build hook first and compile '
            'the host engine: $line',
      );
      expect(line, isNot(contains(r'$(DART) test')), reason: line);
    }
  });

  test('TEST_NO_HOOK names the library the resolved test package has', () {
    final make = File('Makefile').readAsStringSync();
    final match = RegExp(
      r'^TEST_NO_HOOK\s*[:?]?=.*package:(test/src/executable\.dart)',
      multiLine: true,
    ).firstMatch(make);
    expect(match, isNotNull, reason: 'TEST_NO_HOOK names package:test/src/...');

    final config =
        jsonDecode(File('.dart_tool/package_config.json').readAsStringSync())
            as Map<String, Object?>;
    final testPackage = (config['packages']! as List)
        .cast<Map<String, Object?>>()
        .firstWhere((p) => p['name'] == 'test');
    // A root URI may lack its trailing slash, and resolving would then drop
    // the package's own folder.
    final rootText = testPackage['rootUri']! as String;
    final root = Uri.parse(rootText.endsWith('/') ? rootText : '$rootText/');
    final packageUri = testPackage['packageUri'] as String? ?? 'lib/';
    final base = File(
      '.dart_tool/package_config.json',
    ).absolute.parent.uri.resolveUri(root).resolve(packageUri);
    final library = File.fromUri(base.resolve('src/executable.dart'));
    expect(
      library.existsSync(),
      isTrue,
      reason: 'the test package moved src/executable.dart: ${library.path}',
    );
  });
}
