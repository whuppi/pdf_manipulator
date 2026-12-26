// A tool script opens a zip through whuppi/ci's tool/ci/unpack_zip.sh: Git Bash
// on a Windows runner may have no `unzip`, and a Mac or a Linux run never shows
// it.
//
// io-exempt: the source-scan wall reads tool/ from disk.

@TestOn('vm')
library;

import 'dart:io';

import 'package:test/test.dart';

final _opens = RegExp(r'(?:^\s*|[;&|(]\s*|\b(?:then|do)\s+)(?:unzip|7z)\s');

/// `file:line` of each command in [scripts] (name to source) that opens an
/// archive itself.
List<String> directArchiveCommands(Map<String, String> scripts) => [
  for (final MapEntry(key: name, value: source) in scripts.entries)
    for (final (at, line) in source.split('\n').indexed)
      if (!line.trimLeft().startsWith('#') && _opens.hasMatch(line))
        '$name:${at + 1}',
];

void main() {
  test('every tool script opens a zip through unpack_zip', () {
    final scripts = {
      for (final f in Directory(
        'tool',
      ).listSync(recursive: true).whereType<File>())
        if (f.path.endsWith('.sh')) f.path: f.readAsStringSync(),
    };
    expect(scripts, isNotEmpty);
    expect(directArchiveCommands(scripts), isEmpty);
  });

  test('the wall sees a script that opens a zip itself', () {
    expect(
      directArchiveCommands({
        'x.sh': [
          r'unzip -o "$apk" -d "$tmp"',
          r'  7z x "-o$tmp" "$apk"',
          r'if true; then unzip -q a.zip; fi',
          r'# unzip -q a.zip, in a comment',
          r'bash tool/ci_tool.sh tool/ci/unpack_zip.sh "$apk" "$tmp"',
          r'command -v unzip >/dev/null',
        ].join('\n'),
      }),
      ['x.sh:1', 'x.sh:2', 'x.sh:3'],
    );
  });
}
