// The README's Linux row states the floor the release is built and checked
// against: LINUX_GLIBC_FLOOR of tool/versions.env, written as `glibc X.Y+`.
//
// io-exempt: reads README.md and tool/versions.env from disk.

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

void main() {
  test('the README states the floor the release is checked against', () {
    expect(_stated(File('README.md').readAsStringSync()), [_floor()]);
  });

  test('the wall sees a floor that differs, and a row without one', () {
    expect(_stated('| Linux | x64 | glibc 2.99+ | Native |'), ['2.99']);
    expect(_stated('| Linux | x64 | any | Native |'), isEmpty);
  });
}
