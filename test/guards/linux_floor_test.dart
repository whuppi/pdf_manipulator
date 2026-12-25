// One glibc floor, stated the same wherever it is stated: the newest changelog
// entry, the Linux row of the README's platform table, and LINUX_GLIBC_FLOOR
// of tool/versions.env, which the release is built and checked against.
//
// io-exempt: the wall reads the tree from disk.

@TestOn('vm')
library;

import 'dart:io';

import 'package:test/test.dart';

import 'changelog.dart';

/// The floors the three places state, as problems when they differ. The README
/// row marks its floor with a `+`; other versions it names, such as the Dart
/// SDK's own, carry none.
List<String> floorProblems({
  required String readme,
  required String entry,
  required String versions,
}) {
  final row = readme
      .split('\n')
      .firstWhere((l) => l.startsWith('| Linux |'), orElse: () => '');
  final stated = {
    for (final m in RegExp(r'glibc (\d+\.\d+)\+').allMatches(row)) m[1]!,
  };
  if (stated.length != 1) {
    return ['the README Linux row states $stated, not one floor'];
  }
  final floor = stated.single;
  final inEntry = [
    for (final m in RegExp(
      r'Linux libraries[^.\n]*?need glibc (\d+\.\d+)',
    ).allMatches(entry))
      m[1]!,
  ];
  final constant = RegExp(
    r'^LINUX_GLIBC_FLOOR="?([0-9.]+)"?',
    multiLine: true,
  ).firstMatch(versions)?[1];
  return [
    if (inEntry.isEmpty)
      'the newest changelog entry states no floor for the Linux libraries',
    for (final other in inEntry)
      if (other != floor)
        'the newest changelog entry says $other, the README $floor',
    if (constant == null)
      'tool/versions.env has no LINUX_GLIBC_FLOOR, so the build states no floor'
    else if (constant != floor)
      'LINUX_GLIBC_FLOOR is $constant, the README says $floor',
  ];
}

void main() {
  test('the changelog, the README and the build state one glibc floor', () {
    expect(
      floorProblems(
        readme: File('README.md').readAsStringSync(),
        entry: newestChangelogEntry().$2,
        versions: File('tool/versions.env').readAsStringSync(),
      ),
      isEmpty,
    );
  });

  group('the wall sees', () {
    const readme = '| Linux | x64 | needs glibc 2.28+; the SDK glibc 2.34 |';
    const entry = '- Changed the Linux libraries, both, to need glibc 2.28';
    List<String> problems({
      String versions = 'LINUX_GLIBC_FLOOR="2.28"\n',
      String log = entry,
      String row = readme,
    }) => floorProblems(readme: row, entry: log, versions: versions);

    test('three that agree', () {
      expect(problems(), isEmpty);
    });

    test('a build with no constant', () {
      expect(problems(versions: 'RUST_VERSION="1.93"\n'), [
        contains('no LINUX_GLIBC_FLOOR'),
      ]);
    });

    test('each place that differs or says nothing', () {
      expect(problems(versions: 'LINUX_GLIBC_FLOOR="2.35"\n'), hasLength(1));
      expect(
        problems(
          log: '$entry\n- Changed the Linux libraries to need glibc 2.35',
        ),
        hasLength(1),
      );
      expect(problems(log: '- Fixed a thing'), hasLength(1));
      expect(problems(row: '| Linux | x64 | any |'), hasLength(1));
    });
  });
}
