// A public enum or sealed type that may grow says so in its documentation, with
// the word `default`: without that sentence a new value or subtype in a minor
// release breaks the build of an app that wrote an exhaustive switch.
//
// io-exempt: the source-scan wall reads lib from disk.

@TestOn('vm')
library;

import 'dart:io';

import 'package:test/test.dart';

/// Types whose set is closed for good: a rectangle's corners, the four quarter
/// turns, the four text markups a PDF defines, in front of the page or behind
/// it, and how hard a deflate works.
const _closed = {
  'PdfCorner',
  'PdfDeflate',
  'PdfMarkupKind',
  'PdfRotation',
  'PdfWatermarkLayer',
};

final _declaration = RegExp(
  r'((?:^///.*\n|^@.*\n)*)^(?:enum|sealed (?:base )?class) (Pdf\w+)',
  multiLine: true,
);

/// Each enum and sealed class of [source], with whether it says it may grow.
Map<String, bool> growthOf(String source) => {
  for (final m in _declaration.allMatches(source))
    m[2]!: _says(m[1]!.replaceAll(RegExp(r'\n///\s*'), ' ')),
};

bool _says(String doc) =>
    doc.contains('A later release may add') && doc.contains('default');

void main() {
  final found = {
    for (final file in Directory('lib/src/types').listSync().whereType<File>())
      ...growthOf(file.readAsStringSync()),
  };

  test('a public enum or sealed type that may grow says so', () {
    expect([
      for (final MapEntry(key: name, value: says) in found.entries)
        if (!says && !_closed.contains(name)) name,
    ], isEmpty);
  });

  test('a type closed for good exists and does not say it may grow', () {
    expect(_closed.difference(found.keys.toSet()), isEmpty);
    expect([
      for (final name in _closed)
        if (found[name] ?? false) name,
    ], isEmpty);
  });

  test('the wall sees a sentence, and its absence', () {
    expect(
      growthOf(
        '/// A later release may add a kind: give a switch over\n'
        '/// this a default.\nenum PdfA {}\n\n'
        '/// Only a kind.\nsealed class PdfB {}\n',
      ),
      {'PdfA': true, 'PdfB': false},
    );
  });
}
