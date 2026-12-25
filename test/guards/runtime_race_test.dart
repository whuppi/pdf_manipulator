// No `Future.any` in the runtime. Each future that loses a race keeps a
// listener that holds the winner's value, so a race against a future that
// lives as long as a lane or a job keeps every chunk it ever raced. A
// StopSignal cuts a wait short and keeps nothing.
//
// io-exempt: the source-scan wall reads lib from disk.

@TestOn('vm')
library;

import 'dart:io';

import 'package:test/test.dart';

import 'source_scan.dart';

final _race = RegExp(r'\bFuture\s*\.\s*any\b');

/// `file:line` of each `Future.any` in [files] (name to source).
List<String> races(Map<String, String> files) => [
  for (final MapEntry(key: name, value: raw) in files.entries)
    for (final m in _race.allMatches(stripComments(raw)))
      '$name:${lineOf(raw, m.start)}',
];

Map<String, String> _sources() => {
  for (final f in Directory(
    'lib/src/runtime',
  ).listSync(recursive: true).whereType<File>())
    if (f.path.endsWith('.dart')) f.path: f.readAsStringSync(),
};

void main() {
  test('the runtime races no future', () {
    expect(_sources(), isNotEmpty);
    expect(races(_sources()), isEmpty);
  });

  test('the wall sees a race', () {
    expect(races({'x.dart': 'await Future.any<int>([a, b]);\n'}), ['x.dart:1']);
  });
}
