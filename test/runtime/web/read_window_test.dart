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

/// [n] as the Rust source writes it: groups of three digits joined by `_`,
/// and a number below 1000 as it is.
String _grouped(int n) {
  final digits = n.toString();
  final out = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) out.write('_');
    out.write(digits[i]);
  }
  return out.toString();
}

void main() {
  test('maxChunk is the engine\'s READ_BUF_CAPACITY', () {
    expect(SabLayout.maxChunk, _rustConstant('READ_BUF_CAPACITY'));
  });

  test('readWindowMax is the engine\'s READ_WINDOW_MAX', () {
    expect(SabLayout.readWindowMax, _rustConstant('READ_WINDOW_MAX'));
  });

  test('readWindowBudget is the engine\'s READ_WINDOW_BUDGET', () {
    expect(SabLayout.readWindowBudget, _rustConstant('READ_WINDOW_BUDGET'));
  });

  // The table of `source_window` in constants.rs, row for row: a page that
  // sizes its buffer differently from the engine's blocks shortens every trip.
  test('windowFor is the engine\'s source_window', () {
    const table = <(int, int, int)>[
      (0, 1, 65536),
      (40000, 1, 65536),
      (65536, 1, 65536),
      (65537, 1, 131072),
      (300000, 2, 524288),
      (612000, 1, 1048576),
      (150000000, 1, 1048576),
      (150000000, 4, 1048576),
      (150000000, 15, 279620),
      (150000000, 100, 65536),
    ];
    for (final (length, sources, window) in table) {
      expect(
        SabLayout.windowFor(length, sources),
        window,
        reason: '$length bytes, $sources sources',
      );
    }
    final rust = File(
      'vendor/pdf_oxide/src/host/constants.rs',
    ).readAsStringSync();
    for (final (length, sources, window) in table) {
      final row = '(${_grouped(length)}, $sources, ${_grouped(window)})';
      expect(rust, contains(row), reason: 'the Rust table has this row');
    }
  });
}
