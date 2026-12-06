// Every check this repo has is run by CI, so none can rot between local runs:
//
//   - every Makefile target named test-*, verify-*, check-* or compile-* is
//     reached from a workflow: named as a `make-target:` (matrix values
//     substituted), run as `make <target>`, or a prerequisite or recursive
//     `$(MAKE)` of a reached target. A target with no recipe is reached when
//     every checked target among its prerequisites is;
//   - every integration_test/*.dart outside vendor/ is named by a recipe;
//   - every job of ci.yml is in the CI Gate's `needs`, and the gate reads its
//     result.
//
// A target that has a reason to stay local goes in [_localOnly] with it.
//
// io-exempt: reads the Makefile and the workflows from disk and runs
// `git ls-files`.

@TestOn('vm')
library;

import 'dart:io';

import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

/// Check targets no workflow runs, each with the reason it stays local.
const _localOnly = {
  'compile-natives':
      'a local convenience: CI builds each platform in its own compile-* row',
  'test-example-device': 'needs a DEVICE the developer supplies',
  'test-pdfa-corpus':
      'a measurement a developer runs by hand; no workflow runs it yet',
  'verify-readme-sizes':
      'reads a local shake-audit record leniently; CI runs the strict '
      'sizes-verify',
};

/// ci.yml jobs whose result the gate need not read.
const _gateExempt = {
  'inputs':
      'every job needs it: when it fails, changes is skipped and the gate '
      'fails on that',
};

final _checked = RegExp(r'^(test|verify|check|compile)-');

class _Makefile {
  _Makefile(String text) {
    final lines = text.replaceAll('\\\n', ' ').split('\n');
    String? current;
    var inDefine = false;
    for (final line in lines) {
      if (line.startsWith('define ')) inDefine = true;
      if (inDefine) {
        if (line.startsWith('endef')) inDefine = false;
        continue;
      }
      if (line.startsWith('\t')) {
        if (current != null) {
          recipes.putIfAbsent(current, () => []).add(line);
        }
        continue;
      }
      final rule = RegExp(
        r'^([A-Za-z0-9_-][A-Za-z0-9_ -]*?)\s*:(?![=:])(.*)$',
      ).firstMatch(line);
      if (rule == null) {
        if (line.trim().isNotEmpty && !line.startsWith('#')) current = null;
        continue;
      }
      final names = rule.group(1)!.split(RegExp(r'\s+'));
      final prereqs =
          rule.group(2)!.split('#').first.trim().split(RegExp(r'\s+'))
            ..removeWhere((p) => p.isEmpty || p.startsWith(r'$'));
      for (final name in names) {
        targets.add(name);
        this.prereqs.putIfAbsent(name, () => []).addAll(prereqs);
      }
      current = names.length == 1 ? names.single : null;
    }
  }

  final targets = <String>{};
  final prereqs = <String, List<String>>{};
  final recipes = <String, List<String>>{};

  /// The targets [target] runs: its prerequisites and the targets a
  /// recursive `$(MAKE)` in its recipe names.
  Iterable<String> edges(String target) sync* {
    yield* prereqs[target] ?? const [];
    for (final line in recipes[target] ?? const <String>[]) {
      if (!line.contains(r'$(MAKE)')) continue;
      yield* RegExp(
        r'[A-Za-z0-9_-]+',
      ).allMatches(line).map((m) => m[0]!).where(targets.contains);
    }
  }
}

/// [template] with each `${{ … }}` expression replaced by every value it can
/// take: each value of a `matrix.<key>` it reads, and each quoted literal in
/// it (`inputs.x == 'a' && 'b' || matrix.make` takes 'a', 'b' and every
/// make). A value that is not a target name is dropped later.
Iterable<String> _expand(String template, Map<String, Set<String>> matrix) {
  final m = RegExp(r'\$\{\{(.*?)\}\}').firstMatch(template);
  if (m == null) return [template];
  final expr = m[1]!;
  final values = {
    for (final key in RegExp(r'matrix\.([\w-]+)').allMatches(expr))
      ...?matrix[key[1]],
    for (final literal in RegExp(r"'([^']*)'").allMatches(expr)) literal[1]!,
  };
  return [
    for (final value in values)
      ..._expand(template.replaceRange(m.start, m.end, value), matrix),
  ];
}

Map<String, Set<String>> _matrixOf(YamlMap job) {
  final out = <String, Set<String>>{};
  final matrix = (job['strategy'] as YamlMap?)?['matrix'];
  if (matrix is! YamlMap) return out;
  for (final entry in matrix.entries) {
    final key = entry.key as String;
    if (key == 'include' && entry.value is YamlList) {
      for (final row in entry.value as YamlList) {
        for (final cell in (row as YamlMap).entries) {
          out.putIfAbsent(cell.key as String, () => {}).add('${cell.value}');
        }
      }
    } else if (entry.value is YamlList) {
      out.putIfAbsent(key, () => {}).addAll([
        for (final v in entry.value as YamlList) '$v',
      ]);
    }
  }
  return out;
}

/// The make targets [node] names, under [matrix].
Iterable<String> _namedTargets(
  Object? node,
  Map<String, Set<String>> matrix,
  Set<String> known,
) sync* {
  if (node is YamlMap) {
    for (final entry in node.entries) {
      if (entry.key == 'make-target' && entry.value is String) {
        yield* _expand(entry.value as String, matrix);
      } else if (entry.key == 'run' && entry.value is String) {
        for (final command in _expand(entry.value as String, matrix)) {
          yield* RegExp(
            r'\bmake\s+([A-Za-z0-9_-]+)',
          ).allMatches(command).map((m) => m[1]!).where(known.contains);
        }
      } else {
        yield* _namedTargets(entry.value, matrix, known);
      }
    }
  } else if (node is YamlList) {
    for (final item in node) {
      yield* _namedTargets(item, matrix, known);
    }
  }
}

List<String> _tracked(String pattern) {
  final result = Process.runSync('git', ['ls-files', '--', pattern]);
  expect(result.exitCode, 0, reason: result.stderr as String);
  return (result.stdout as String)
      .split('\n')
      .where((p) => p.isNotEmpty && !p.startsWith('vendor/'))
      .toList();
}

void main() {
  final makefileText = File('Makefile').readAsStringSync();
  final make = _Makefile(makefileText);

  test('every check target of the Makefile is run by a workflow', () {
    final roots = <String>{};
    for (final path in _tracked(':(glob).github/**/*.yml')) {
      final doc = loadYaml(File(path).readAsStringSync());
      if (doc is! YamlMap) continue;
      final jobs = doc['jobs'];
      if (jobs is YamlMap) {
        for (final job in jobs.values) {
          if (job is! YamlMap) continue;
          roots.addAll(_namedTargets(job, _matrixOf(job), make.targets));
        }
      } else {
        roots.addAll(_namedTargets(doc, const {}, make.targets));
      }
    }

    final reached = <String>{};
    final pending = [...roots.where(make.targets.contains)];
    while (pending.isNotEmpty) {
      final target = pending.removeLast();
      if (reached.add(target)) pending.addAll(make.edges(target));
    }
    // A target with no recipe is an aggregate: reached when its parts are.
    bool isReached(String target, [Set<String> seen = const {}]) {
      if (reached.contains(target)) return true;
      if (make.recipes.containsKey(target) || seen.contains(target)) {
        return false;
      }
      final parts = make.prereqs[target]!.where(_checked.hasMatch).toList();
      return parts.isNotEmpty &&
          parts.every((p) => isReached(p, {...seen, target}));
    }

    final unreached = [
      for (final target in make.targets)
        if (_checked.hasMatch(target) &&
            !_localOnly.containsKey(target) &&
            !isReached(target))
          target,
    ]..sort();
    expect(
      unreached,
      isEmpty,
      reason:
          'no workflow runs these targets, so they can break unnoticed: run '
          'each from a ci.yml job or a full-test.yml row, or add it to '
          '_localOnly with the reason it stays local',
    );
    final stale = _localOnly.keys.where((t) => !make.targets.contains(t));
    expect(stale, isEmpty, reason: '_localOnly names a target that is gone');
  });

  test('every integration test is named by a Makefile recipe', () {
    final unnamed = [
      for (final path in _tracked(':(glob)**/integration_test/*.dart'))
        if (!makefileText.contains('integration_test/${path.split('/').last}'))
          path,
    ];
    expect(
      unnamed,
      isEmpty,
      reason: 'add a Makefile target that runs it, and run that target in CI',
    );
  });

  test('the CI Gate needs and reads every ci.yml job', () {
    final jobs =
        (loadYaml(File('.github/workflows/ci.yml').readAsStringSync())
                as YamlMap)['jobs']
            as YamlMap;
    final gate = jobs['gate'] as YamlMap;
    final needs = {for (final n in gate['needs'] as YamlList) n as String};
    final reads = gate.toString();
    final missing = [
      for (final name in jobs.keys.cast<String>())
        if (name != 'gate' &&
            !_gateExempt.containsKey(name) &&
            (!needs.contains(name) || !reads.contains('needs.$name.result')))
          name,
    ];
    expect(
      missing,
      isEmpty,
      reason:
          'a job the gate does not need, or whose result it does not read, '
          'blocks nothing',
    );
  });
}
