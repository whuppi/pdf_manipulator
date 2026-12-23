// No Dart source in the native runtime stores a 32-bit word. The words of a
// channel buffer are Rust's, and a response word stored from Dart could be
// seen by the engine before the payload written ahead of it: the answer goes
// through `channel_answer_read` or `channel_answer_write`.
//
// io-exempt: the source-scan wall reads lib from disk.

@TestOn('vm')
library;

import 'dart:io';

import 'package:test/test.dart';

import 'source_scan.dart';

final _wordStore = RegExp(r'Uint32>\(\)\s*\.value\s*=[^=]');

/// `file:line` of each 32-bit store through a pointer in [files] (name to
/// source).
List<String> wordStores(Map<String, String> files) => [
  for (final MapEntry(key: name, value: raw) in files.entries)
    for (final m in _wordStore.allMatches(stripComments(raw)))
      '$name:${lineOf(raw, m.start)}',
];

Map<String, String> _sources() => {
  for (final f in Directory(
    'lib/src/runtime/native',
  ).listSync(recursive: true).whereType<File>())
    if (f.path.endsWith('.dart')) f.path: f.readAsStringSync(),
};

void main() {
  test('the native runtime stores no 32-bit word', () {
    final sources = _sources();
    expect(sources, isNotEmpty);
    expect(wordStores(sources), isEmpty);
  });

  test('the wall sees a word store', () {
    expect(
      wordStores({
        'x.dart':
            'void respond(int offset, int word) =>\n'
            '    (ptr + offset).cast<ffi.Uint32>().value = word;\n',
      }),
      ['x.dart:2'],
    );
  });
}
