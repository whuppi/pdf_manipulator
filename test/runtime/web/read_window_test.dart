// The read windows have one home, in Rust; Dart mirrors them for the worker.
//
// io-exempt: reads the engine's constants.rs from disk to compare constants.

@TestOn('vm')
library;

import 'dart:io';

import 'package:pdf_manipulator/src/runtime/web/protocol.dart';
import 'package:test/test.dart';

/// A `pub const NAME: usize` of constants.rs: a product of integer literals.
int _rustConstant(String name) {
  final source = File(
    'vendor/pdf_oxide/src/host/constants.rs',
  ).readAsStringSync();
  final match = RegExp(
    'pub const $name: usize = ([0-9_]+(?:\\s*\\*\\s*[0-9_]+)*);',
  ).firstMatch(source);
  if (match == null) throw StateError('$name not found in constants.rs');
  return match
      .group(1)!
      .split('*')
      .map((factor) => int.parse(factor.trim().replaceAll('_', '')))
      .reduce((a, b) => a * b);
}

void main() {
  test('maxChunk is the engine\'s READ_BUF_CAPACITY', () {
    expect(SabLayout.maxChunk, _rustConstant('READ_BUF_CAPACITY'));
  });

  test('readWindowMax is the engine\'s READ_WINDOW_MAX', () {
    expect(SabLayout.readWindowMax, _rustConstant('READ_WINDOW_MAX'));
  });
}
