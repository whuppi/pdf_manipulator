// One setup command, named the same everywhere a user reads it.
//
// The command is `dart run pdf_manipulator:setup`. `flutter pub run ...` is
// said only where it differs: for a native target, which runs a flutter
// build, or as the fallback when a build hook fails, on a line that says so.
//
// io-exempt: the source-scan wall reads the tree from disk.

@TestOn('vm')
library;

import 'dart:io';

import 'package:test/test.dart';

const _constants = 'lib/src/setup_command.dart';
const _flutter = 'flutter pub run pdf_manipulator:setup';
final _target = RegExp(r'^\s+(<target>|(android|ios|macos|linux|windows)\b)');

/// The lines of [text] that name [_flutter] where `dart run` is meant.
List<String> wrongCommands(String path, String text) => [
  for (final (index, line) in text.split('\n').indexed)
    for (final m in _flutter.allMatches(line))
      if (!_target.hasMatch(line.substring(m.end)) &&
          !line.contains('build hook'))
        '$path:${index + 1}: ${line.trim()}',
];

/// A version heading as a key that sorts: the numbers, then a release above
/// its own prereleases, then the prerelease's number.
int _order(RegExpMatch head) =>
    int.parse(head[1]!) * 1000000000 +
    int.parse(head[2]!) * 1000000 +
    int.parse(head[3]!) * 1000 +
    int.parse(head[4] ?? '999');

/// The path and text of the section of the highest version in either
/// changelog.
(String, String) newestChangelogEntry() {
  final sections = <(int, String, String)>[];
  for (final path in ['CHANGELOG.pre.md', 'CHANGELOG.md']) {
    final text = File(path).readAsStringSync();
    final heads = RegExp(
      r'^## (\d+)\.(\d+)\.(\d+)(?:-dev\.(\d+))?$',
      multiLine: true,
    ).allMatches(text).toList();
    for (final (i, head) in heads.indexed) {
      final end = i + 1 < heads.length ? heads[i + 1].start : text.length;
      sections.add((_order(head), path, text.substring(head.start, end)));
    }
  }
  sections.sort((a, b) => a.$1.compareTo(b.$1));
  return (sections.last.$2, sections.last.$3);
}

void main() {
  Iterable<File> files(String folder, String suffix) => Directory(folder)
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => f.path.endsWith(suffix));

  test('the docs and the newest changelog entry name one command', () {
    final (path, entry) = newestChangelogEntry();
    expect([
      ...wrongCommands('README.md', File('README.md').readAsStringSync()),
      for (final f in files('docs', '.md'))
        ...wrongCommands(f.path, f.readAsStringSync()),
      ...wrongCommands(path, entry),
    ], isEmpty);
  });

  test('the Dart sources take the command from $_constants', () {
    expect([
      for (final folder in ['lib', 'bin', 'hook'])
        for (final f in files(folder, '.dart'))
          if (f.path != _constants)
            ...wrongCommands(f.path, f.readAsStringSync()),
    ], isEmpty);
  });

  test('the README names the fallback', () {
    expect(
      File('README.md').readAsStringSync().split('\n'),
      contains(allOf(contains(_flutter), contains('build hook'))),
    );
  });

  test('the wall sees the other spelling, and lets the two uses pass', () {
    expect(wrongCommands('x', 'run `$_flutter`'), hasLength(1));
    expect(wrongCommands('x', '$_flutter --force web'), hasLength(1));
    expect(wrongCommands('x', '$_flutter <target>'), isEmpty);
    expect(wrongCommands('x', 'If a build hook fails: $_flutter'), isEmpty);
  });
}
