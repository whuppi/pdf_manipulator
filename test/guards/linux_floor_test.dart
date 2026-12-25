// The floor the release is built and checked against, LINUX_GLIBC_FLOOR of
// tool/versions.env, is the one the README's Linux row states, written as
// `glibc X.Y+`, and the one the newest changelog bullet about what the Linux
// libraries need names.
//
// io-exempt: reads README.md, CHANGELOG.pre.md and tool/versions.env from disk.

@TestOn('vm')
library;

import 'dart:io';

import 'package:test/test.dart';

String _floor() {
  final match = RegExp(
    r'^LINUX_GLIBC_FLOOR="([0-9]+\.[0-9]+)"',
    multiLine: true,
  ).firstMatch(File('tool/versions.env').readAsStringSync());
  return match?[1] ?? fail('tool/versions.env has no LINUX_GLIBC_FLOOR');
}

/// The `glibc X.Y+` floors the Linux row of [readme] names.
List<String> _stated(String readme) {
  final row = RegExp(
    r'^\| Linux \|.*$',
    multiLine: true,
  ).firstMatch(readme)?[0];
  return [
    for (final m in RegExp(r'glibc ([0-9]+\.[0-9]+)\+').allMatches(row ?? ''))
      m[1]!,
  ];
}

/// The floor the newest bullet of [changelog] that says what the Linux
/// libraries need names, or null when no bullet says so.
String? _inChangelog(String changelog) => RegExp(
  r'^- .*Linux libraries.*?need glibc ([0-9]+\.[0-9]+)',
  multiLine: true,
).firstMatch(changelog)?[1];

void main() {
  test('the README states the floor the release is checked against', () {
    expect(_stated(File('README.md').readAsStringSync()), [_floor()]);
  });

  test('the changelog names the same floor', () {
    expect(
      _inChangelog(File('CHANGELOG.pre.md').readAsStringSync()),
      _floor(),
    );
  });

  test('the wall sees a floor that differs, and a text without one', () {
    expect(_stated('| Linux | x64 | glibc 2.99+ | Native |'), ['2.99']);
    expect(_stated('| Linux | x64 | any | Native |'), isEmpty);
    expect(
      _inChangelog('- Changed the Linux libraries to need glibc 2.99'),
      '2.99',
    );
    expect(_inChangelog('- Changed the Linux libraries'), isNull);
  });
}
