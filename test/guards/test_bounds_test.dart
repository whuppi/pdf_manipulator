// Every test is bounded by a factor, never by a fixed duration:
//
//   - no test file builds a `Timeout` from a `Duration`, since the runner
//     multiplies factors by CI's `--timeout=30x` and leaves a duration as it
//     is;
//   - the default bound in dart_test.yaml and the `defaultSeconds` that `t`
//     divides by are one number.
//
// io-exempt: reads test sources and dart_test.yaml from disk.

@TestOn('vm')
library;

import 'dart:io';

import 'package:test/test.dart';

/// A pattern, so this file does not contain the text it looks for.
final _fixed = RegExp('Timeout\\((const )?Duration');

const _harness = 'test/harness/timeouts.dart';

void main() {
  test('no test has a fixed Timeout of a Duration', () {
    final found = <String>[];
    for (final f in Directory('test').listSync(recursive: true)) {
      // One separator on every platform: Windows lists with `\`.
      final path = f.path.replaceAll(r'\', '/');
      if (f is! File || !path.endsWith('.dart') || path == _harness) {
        continue;
      }
      for (final (index, line) in f.readAsLinesSync().indexed) {
        if (_fixed.hasMatch(line)) found.add('$path:${index + 1}');
      }
    }
    expect(
      found,
      isEmpty,
      reason:
          "CI's --timeout=30x does not reach a fixed duration; "
          'use t(N) from $_harness',
    );
  });

  test('the default bound is one number in two files', () {
    expect(
      File('dart_test.yaml').readAsLinesSync(),
      contains('timeout: 0.1666x'),
    );
    expect(
      File(_harness).readAsLinesSync(),
      contains('const int defaultSeconds = 5;'),
    );
  });
}
