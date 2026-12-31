// A test server another origin reaches sends Cross-Origin-Resource-Policy with
// its Access-Control-Allow-Origin: Firefox before 120 refuses a worker's
// scripts on an isolated page without it, and only the floor rows run that
// Firefox.
//
// io-exempt: the source-scan wall reads test/harness/ from disk.

@TestOn('vm')
library;

import 'dart:io';

import 'package:test/test.dart';

/// The files of [sources] (name to source) that allow another origin and name
/// no resource policy.
List<String> serversWithoutResourcePolicy(Map<String, String> sources) => [
  for (final MapEntry(key: name, value: source) in sources.entries)
    if (source.contains("'Access-Control-Allow-Origin'") &&
        !source.contains("'Cross-Origin-Resource-Policy'"))
      name,
];

void main() {
  test('every test server that allows another origin names its resource '
      'policy', () {
    final sources = {
      for (final f in Directory(
        'test/harness',
      ).listSync(recursive: true).whereType<File>())
        if (f.path.endsWith('.dart')) f.path: f.readAsStringSync(),
    };
    expect(sources, isNotEmpty);
    expect(serversWithoutResourcePolicy(sources), isEmpty);
  });

  test('the wall sees a server that sends CORS alone', () {
    expect(
      serversWithoutResourcePolicy({
        'bare.dart': "const h = {'Access-Control-Allow-Origin': '*'};",
        'whole.dart':
            "const h = {'Access-Control-Allow-Origin': '*', "
            "'Cross-Origin-Resource-Policy': 'cross-origin'};",
        'other.dart': 'const h = <String, String>{};',
      }),
      ['bare.dart'],
    );
  });
}
