// CI caches the web modules and takes an exact hit as built, so its key has to
// cover every file a module is built from: else a stale module is tested.
//
// The files come from the source, not from a list kept here: what the Makefile
// rebuilds the modules for, which must hold every Dart file tool/compile.dart
// imports and every tracked file of the engine crate. Each must then be under a
// key path or match a key file of every row that uses the cache.
//
// io-exempt: reads the Makefile's inputs, the workflow and the sources from
// disk, and runs `make` and `git ls-files`.

@TestOn('vm && !windows')
library;

import 'dart:io';

import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

List<String> _lines(String program, List<String> args) {
  final result = Process.runSync(
    program,
    args,
    environment: {'CI': '', 'ARTIFACT_CACHE_CACHE_HIT': ''},
  );
  if (result.exitCode != 0) throw StateError('$program: ${result.stderr}');
  return (result.stdout as String)
      .split('\n')
      .where((l) => l.isNotEmpty)
      .toList();
}

/// The package's own Dart files [entry] imports, itself included.
Set<String> _imports(String entry) {
  final seen = <String>{};
  final pending = [entry];
  while (pending.isNotEmpty) {
    final path = pending.removeLast();
    if (!seen.add(path)) continue;
    for (final m in RegExp(
      r"^(?:import|export|part) '([^']+)'",
      multiLine: true,
    ).allMatches(File(path).readAsStringSync())) {
      final uri = m[1]!;
      if (uri.startsWith('package:pdf_manipulator/')) {
        pending.add('lib/${uri.substring('package:pdf_manipulator/'.length)}');
      } else if (!uri.contains(':')) {
        pending.add(Uri.parse(path).resolve(uri).path);
      }
    }
  }
  return seen;
}

/// Every row of the workflows that restores the module cache.
List<YamlMap> _cacheRows() {
  final doc =
      loadYaml(File('.github/workflows/checks.yml').readAsStringSync())
          as YamlMap;
  return [
    for (final job in (doc['jobs'] as YamlMap).values)
      for (final row
          in (((job as YamlMap)['strategy'] as YamlMap?)?['matrix']
                      as YamlMap?)?['include']
                  as YamlList? ??
              const [])
        if ((row as YamlMap)['artifact-cache-name'] == 'wasm') row,
  ];
}

bool _keyed(String input, YamlMap row) {
  final paths = '${row['artifact-cache-key-paths']}'.split(' ');
  final files = '${row['artifact-cache-key-files']}'.split(' ');
  return paths.any((p) => input.startsWith('$p/')) ||
      files.any(
        (f) => f.endsWith('/**')
            ? input.startsWith(f.substring(0, f.length - 2))
            : input == f,
      );
}

void main() {
  final inputs = _lines('make', ['-s', 'web-module-inputs']).toSet();

  test('the Makefile rebuilds the modules for every file of the build', () {
    final sources = {
      ..._imports('tool/compile.dart'),
      ..._lines('git', ['ls-files', '--', 'engine'])
        ..removeWhere((p) => p.endsWith('.gitignore')),
      'build.json',
    };
    expect(sources.difference(inputs), isEmpty);
  });

  test('the cache key of every row covers every input of the modules', () {
    final rows = _cacheRows();
    expect(rows, isNotEmpty);
    for (final row in rows) {
      final unkeyed = [
        for (final input in inputs)
          if (!_keyed(input, row)) input,
      ];
      expect(unkeyed, isEmpty, reason: '${row['name']}');
    }
  });
}
