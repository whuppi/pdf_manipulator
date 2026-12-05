// The one who holds an input's source closes it. A door under lib/src/ops
// opens a PdfInput in exactly two ways and writes no close of its own:
//
// 1. A job door (`_withInput` in pdf_jobs.dart) opens the input for the
//    length of the task and closes it after: the only close of an opened
//    input under lib/src/ops.
// 2. A handle door (`Pdf.open`, `Pdf.edit`, `PdfEditor.appendPages`) opens
//    the input and gives it to the bridge, whose handle closes it when it is
//    disposed.
//
// So `.opened` appears in four places, and `opened.close` in one. The
// lifetime battery has one row per door, and the rows are the doors of
// open_value_test.
//
// io-exempt: the source-scan wall reads lib/src/ops from disk.

@TestOn('vm')
library;

import 'dart:io';

import 'package:test/test.dart';

import '../ops/core/pdf_input_lifetime_battery.dart' show inputLifetimeRowNames;
import 'open_value_test.dart' show doors;
import 'source_scan.dart';

/// Files under lib/src/ops that may read `PdfInput.opened`, each with how
/// many times: the two handle doors, the append and `_withInput`.
const _openedSites = <String, int>{
  'lib/src/ops/pdf.dart': 2,
  'lib/src/ops/pdf_editor.dart': 1,
  'lib/src/ops/pdf_jobs.dart': 1,
};

/// The one file that closes an opened input, with how many times.
const _closeSites = <String, int>{'lib/src/ops/pdf_jobs.dart': 1};

final _opened = RegExp(r'\.opened\b');
final _openedClose = RegExp(r'\bopened\.close\b');

/// `file:line` of each match of [pattern] in [files] (name to source) beyond
/// the count [allowed] gives its file.
List<String> strays(
  Map<String, String> files,
  RegExp pattern,
  Map<String, int> allowed,
) {
  final found = <String>[];
  for (final MapEntry(key: name, value: raw) in files.entries) {
    final text = stripComments(raw);
    var seen = 0;
    for (final m in pattern.allMatches(text)) {
      if (++seen > (allowed[name] ?? 0)) {
        found.add('$name:${lineOf(text, m.start)}');
      }
    }
  }
  return found;
}

Map<String, String> _opsSources() => {
  for (final f in Directory('lib/src/ops').listSync().whereType<File>())
    if (f.path.endsWith('.dart')) f.path: f.readAsStringSync(),
};

void main() {
  test('`.opened` is read only in the four places', () {
    expect(strays(_opsSources(), _opened, _openedSites), isEmpty);
  });

  test('every place that may read `.opened` still does', () {
    final sources = _opsSources();
    for (final MapEntry(key: name, value: count) in _openedSites.entries) {
      expect(
        _opened.allMatches(stripComments(sources[name]!)),
        hasLength(count),
        reason: 'stale site $name',
      );
    }
  });

  test('an opened input is closed only in `_withInput`', () {
    final sources = _opsSources();
    expect(strays(sources, _openedClose, _closeSites), isEmpty);
    for (final MapEntry(key: name, value: count) in _closeSites.entries) {
      expect(
        _openedClose.allMatches(stripComments(sources[name]!)),
        hasLength(count),
        reason: 'stale site $name',
      );
    }
  });

  test('the lifetime battery has one row per door', () {
    expect(inputLifetimeRowNames, doors);
  });

  group('the wall sees a violation', () {
    test('a fifth `.opened`', () {
      expect(
        strays(
          {
            'lib/src/ops/pdf_jobs.dart':
                'a() => input.opened;\n'
                'b() => input.opened;\n',
          },
          _opened,
          _openedSites,
        ),
        ['lib/src/ops/pdf_jobs.dart:2'],
      );
    });

    test('`.opened` in a file with no site', () {
      expect(
        strays(
          {'lib/src/ops/pdf_reads.dart': '\nfinal o = input.opened;\n'},
          _opened,
          _openedSites,
        ),
        ['lib/src/ops/pdf_reads.dart:2'],
      );
    });

    test('a second close, and a close outside `_withInput`', () {
      expect(
        strays(
          {
            'lib/src/ops/pdf_jobs.dart':
                'a() => opened.close();\n'
                'b() => opened.close();\n',
            'lib/src/ops/pdf.dart': 'c() => opened.close();\n',
          },
          _openedClose,
          _closeSites,
        ),
        ['lib/src/ops/pdf_jobs.dart:2', 'lib/src/ops/pdf.dart:1'],
      );
    });

    test('a comment passes', () {
      expect(
        strays(
          {'lib/src/ops/pdf_reads.dart': '// input.opened, opened.close()\n'},
          _opened,
          _openedSites,
        ),
        isEmpty,
      );
    });
  });
}
