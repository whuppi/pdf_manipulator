// The oldest SDK the package supports is stated once and held everywhere:
// FLUTTER_FLOOR_VERSION and FLOOR_DART in tool/versions.env, the `sdk:` floor of
// pubspec.yaml, and the README line. CI's floor job installs FLUTTER_FLOOR_VERSION, so
// a pubspec floor that moved alone would be tested on an SDK that no longer
// matches it.
//
// io-exempt: reads pubspec.yaml, README.md and tool/versions.env from disk.

@TestOn('vm')
library;

import 'dart:io';

import 'package:test/test.dart';

String _pin(String name) {
  final match = RegExp(
    '^$name="([^"]+)"',
    multiLine: true,
  ).firstMatch(File('tool/versions.env').readAsStringSync());
  return match?[1] ?? fail('tool/versions.env has no $name');
}

void main() {
  test('the pubspec Dart floor is FLOOR_DART', () {
    final match = RegExp(
      r'^  sdk: "?>=([0-9.]+) <',
      multiLine: true,
    ).firstMatch(File('pubspec.yaml').readAsStringSync());
    expect(match?[1], _pin('FLOOR_DART'));
  });

  test('the README names the floor Flutter and Dart', () {
    final readme = File('README.md').readAsStringSync();
    final flutter = _pin('FLUTTER_FLOOR_VERSION').split('.').take(2).join('.');
    final dart = _pin('FLOOR_DART').split('.').take(2).join('.');
    expect(
      readme,
      contains('Minimum Flutter and Dart: **Flutter $flutter, Dart $dart**'),
    );
  });

  test('the floor Flutter is a full version, so CI installs one SDK', () {
    expect(_pin('FLUTTER_FLOOR_VERSION'), matches(RegExp(r'^\d+\.\d+\.\d+$')));
  });
}
