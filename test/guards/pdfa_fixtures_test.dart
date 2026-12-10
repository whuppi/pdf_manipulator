// Every PDF/A fixture of handwritten.dart is in the registry of
// test/fixtures/pdfa_fixtures.dart, which the convertToPdfA contract battery
// walks. A fixture added and not listed would be held to no contract.
//
// io-exempt: reads the fixture sources from disk.

@TestOn('vm')
library;

import 'dart:io';

import 'package:test/test.dart';

import '../fixtures/pdfa_fixtures.dart';

void main() {
  test('every pdfa fixture of handwritten.dart is in the registry', () {
    final declared = {
      for (final m in RegExp(
        r'^final Uint8List (pdfa\w*) =',
        multiLine: true,
      ).allMatches(File('test/fixtures/handwritten.dart').readAsStringSync()))
        m.group(1)!,
    };
    expect(declared, isNotEmpty);
    expect(pdfaFixtures.keys.toSet(), declared);
  });
}
