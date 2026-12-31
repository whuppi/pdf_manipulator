// A tool script runs Dart and Flutter from the variables the Makefile passes,
// unquoted: CI's rows export `DART="fvm dart"`, which quoted is one command
// name that no system has, and a bare `dart` misses the pinned SDK. A local run
// that passes `DART=dart` hides both.
//
// io-exempt: the source-scan wall reads tool/ from disk.

@TestOn('vm')
library;

import 'dart:io';

import 'package:test/test.dart';

/// Where a command may start in a line of shell.
const _start = r'(?:^\s*|[;&|(]\s*|\b(?:exec|then|do)\s+)';

// An array, `"${FLUTTER[@]}"`, keeps its words when quoted.
final _quoted = RegExp('$_start"\\\$\\{?(?:DART|FLUTTER)\\b(?!\\[@\\])');

final _bare = RegExp(
  '$_start(?:fvm\\s+)?(?:dart|flutter)\\s+(?:run|test|analyze|format|pub|build)\\b',
);

/// `file:line` of each command in [scripts] (name to source) that does not take
/// the SDK from its variable.
List<String> fixedSdkCommands(Map<String, String> scripts) => [
  for (final MapEntry(key: name, value: source) in scripts.entries)
    for (final (at, line) in source.split('\n').indexed)
      if (!line.trimLeft().startsWith('#') &&
          (_quoted.hasMatch(line) || _bare.hasMatch(line)))
        '$name:${at + 1}',
];

void main() {
  test('every tool script takes the SDK command from its variable', () {
    final scripts = {
      for (final f in Directory(
        'tool',
      ).listSync(recursive: true).whereType<File>())
        if (f.path.endsWith('.sh')) f.path: f.readAsStringSync(),
    };
    expect(scripts, isNotEmpty);
    expect(fixedSdkCommands(scripts), isEmpty);
  });

  test('the wall sees a quoted or a fixed SDK command', () {
    expect(
      fixedSdkCommands({
        'x.sh': [
          r'exec "${DART:-dart}" run tool/x.dart',
          'cd example && dart run tool/x.dart',
          'fvm flutter test',
          r'# "$DART" run, in a comment',
          r'exec $DART run tool/x.dart',
          r'DART="$DART" bash tool/x.sh',
          r'"${FLUTTER[@]}" drive',
        ].join('\n'),
      }),
      ['x.sh:1', 'x.sh:2', 'x.sh:3'],
    );
  });
}
