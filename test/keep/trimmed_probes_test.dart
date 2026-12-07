// The trimmed smoke test (example_trimmed/integration_test) runs on a device
// and cannot read files or be imported here, so this host-side guard reads it
// as text: its keep-list equals the pubspec's, its probes are exactly the
// catalog's API members, and every capability owns at least one member — a new
// capability or member that goes unprobed fails here.

// io-exempt: reads the example's pubspec and smoke test from disk; the
// guard is build-time tooling and never runs in a browser.
import 'dart:io';

import 'package:pdf_manipulator/src/keep/capabilities.dart';
import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

import '../harness/timeouts.dart';

void main() {
  final smoke = File(
    'example_trimmed/integration_test/trimmed_smoke_test.dart',
  ).readAsStringSync().replaceAll('\r\n', '\n');

  test('the smoke test keep-list equals the example pubspec keep:', () {
    final pubspec = loadYaml(
      File('example_trimmed/pubspec.yaml').readAsStringSync(),
    );
    final fromPubspec =
        (pubspec['hooks']['user_defines']['pdf_manipulator']['keep']
                as YamlList)
            .map((e) => '$e')
            .toList();
    final match = RegExp(
      r"^const keepList = \[([^\]]*)\];",
      multiLine: true,
    ).firstMatch(smoke);
    expect(match, isNotNull, reason: 'no `const keepList = [...]` found');
    final fromTest = RegExp(
      r"'([^']+)'",
    ).allMatches(match!.group(1)!).map((m) => m.group(1)!).toList();
    expect(fromTest, fromPubspec);
  }, timeout: t(5));

  test('the probes are exactly the catalog API members', () {
    final start = smoke.indexOf('final probes = <String, ');
    expect(start, isNot(-1), reason: 'no `final probes = <String, ...>{`');
    final end = smoke.indexOf('\n};', start);
    expect(end, isNot(-1), reason: 'the probes map does not end with `};`');
    final keys = RegExp(
      r"^  '([\w.]+)':",
      multiLine: true,
    ).allMatches(smoke.substring(start, end)).map((m) => m.group(1)!).toList();
    expect(keys.toSet(), hasLength(keys.length), reason: 'a duplicate probe');
    expect(keys.toSet(), PdfCapability.apiMembers.keys.toSet());
  }, timeout: t(5));

  test('each probe calls the member its key names', () {
    final start = smoke.indexOf('final probes = <String, ');
    final end = smoke.indexOf('\n};', start);
    final block = smoke.substring(start, end);
    final entries = RegExp(
      r"^  '([\w.]+)':",
      multiLine: true,
    ).allMatches(block).toList();
    expect(entries, isNotEmpty);
    for (var i = 0; i < entries.length; i++) {
      final key = entries[i].group(1)!;
      var body = block.substring(
        entries[i].end,
        i + 1 < entries.length ? entries[i + 1].start : block.length,
      );
      // A tear-off such as `_sign,` stands for the helper's body.
      final helper = RegExp(r'^\s*(_\w+),\s*$').firstMatch(body);
      if (helper != null) {
        final name = helper.group(1)!;
        final at = smoke.indexOf(
          RegExp('^Future<void> $name\\(\\)', multiLine: true),
        );
        expect(at, isNot(-1), reason: '$key: no helper $name');
        body = smoke.substring(at, smoke.indexOf('\n\n', at));
      }
      final member = key.split('.').last;
      expect(
        RegExp('\\.$member\\(').hasMatch(body),
        isTrue,
        reason: '$key: its probe does not call .$member(',
      );
    }
  }, timeout: t(5));

  test('every capability owns at least one API member', () {
    final owned = PdfCapability.apiMembers.values.toSet();
    for (final c in PdfCapability.values) {
      expect(owned, contains(c), reason: '${c.wire} has no API member');
    }
  }, timeout: t(5));
}
