// Every check this repo has is run by CI, so none can rot between local runs:
//
//   - every Makefile target named test-*, verify-*, check-* or compile-* is
//     reached from a workflow: named as a row's `make:` (a matrix row of
//     checks.yml, or the `make` of a `row:` handed to actions/row, matrix
//     values substituted), run as `make <target>`, or a prerequisite or
//     recursive `$(MAKE)` of a reached target. A target with no recipe is
//     reached when every checked target among its prerequisites is;
//   - every gate of `make check` (its prerequisites) is reached the same way,
//     whatever its name, or is run by a reusable workflow of whuppi/ci that a
//     job here calls (see [_byReusableWorkflow]);
//   - every tool/ci/*_test.sh is named by the recipe of a reached target;
//   - every integration_test/*.dart outside vendor/ is named by a recipe.
//
// And a job that runs a row through actions/row has a longer limit than the
// row: the action ends its target at the row's limit and reports it, and a job
// cut at the same minute dies without a word.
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
  'check-linux-glibc':
      'checks a folder of release libraries; release.yml runs the same script '
      'on its own, through release_check_assets.sh, before it uploads',
  'check-linux-unwind':
      'needs a Linux host and a build of its own, and changes only with the '
      'toolchain: run by hand on a change of zig, cargo-zigbuild or the Rust '
      'pin until it has a row of its own',
  'compile-natives':
      'a local convenience: CI builds each platform in its own compile-* row',
  'test-example-device': 'needs a DEVICE the developer supplies',
  'verify-readme-sizes':
      'reads a local shake-audit record leniently; CI runs the strict '
      'sizes-verify',
};

/// Gates of `make check` that a reusable workflow of whuppi/ci runs itself,
/// not through make: the workflow, and the input that turns the gate off.
const _byReusableWorkflow = {
  // Its "Workflow lint" job runs tool/lint_shell.sh, as `make lint-shell` does.
  'lint-shell': (workflow: 'pr-checks.yml', offInput: 'shell-lint'),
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
      if (entry.key == 'make' && entry.value is String) {
        yield* _expand(entry.value as String, matrix);
      } else if (entry.key == 'row' && entry.value is String) {
        for (final make in RegExp(
          r'"make":"([^"]*)"',
        ).allMatches(entry.value as String)) {
          yield* _expand(make[1]!, matrix);
        }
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

/// The jobs of [jobs] whose own limit does not outlast the limit of the row
/// they hand to actions/row, each as `name: job N, row M`. A row is the JSON
/// text of `row:`, or the matrix rows where the job passes its matrix.
List<String> _jobsCutBeforeTheirRow(YamlMap jobs) {
  final out = <String>[];
  for (final MapEntry(key: name, value: job) in jobs.entries) {
    if (job is! YamlMap) continue;
    for (final step in job['steps'] as YamlList? ?? const <Object>[]) {
      if (step is! YamlMap) continue;
      if (!'${step['uses']}'.startsWith('whuppi/ci/actions/row@')) continue;
      final row = '${(step['with'] as YamlMap?)?['row']}';
      final limit = job['timeout-minutes'];
      if (row.contains('toJSON(matrix)')) {
        final matrix = (job['strategy'] as YamlMap)['matrix'] as YamlMap;
        for (final cells
            in matrix['include'] as YamlList? ?? const <Object>[]) {
          final inner = (cells as YamlMap)['timeout_minutes'] as int?;
          final outer = cells['job_timeout_minutes'] as int?;
          if (inner != null && (outer == null || outer <= inner)) {
            out.add('${cells['name']}: job $outer, row $inner');
          }
        }
        continue;
      }
      final inner = RegExp(r'"timeout_minutes": *(\d+)').firstMatch(row);
      if (inner == null) continue;
      if (limit is! int || limit <= int.parse(inner[1]!)) {
        out.add('$name: job $limit, row ${inner[1]}');
      }
    }
  }
  return out;
}

List<String> _tracked(String pattern) {
  final result = Process.runSync('git', ['ls-files', '--', pattern]);
  // Not an `expect`: the workflows are read once, outside any test.
  if (result.exitCode != 0) throw StateError('git ls-files: ${result.stderr}');
  return (result.stdout as String)
      .split('\n')
      .where((p) => p.isNotEmpty && !p.startsWith('vendor/'))
      .toList();
}

void main() {
  final makefileText = File('Makefile').readAsStringSync();
  final make = _Makefile(makefileText);

  final jobs = <YamlMap>[];
  final cut = <String>[];
  final roots = <String>{};
  for (final path in _tracked(':(glob).github/**/*.yml')) {
    final doc = loadYaml(File(path).readAsStringSync());
    if (doc is! YamlMap) continue;
    final docJobs = doc['jobs'];
    if (docJobs is YamlMap) {
      cut.addAll([
        for (final job in _jobsCutBeforeTheirRow(docJobs)) '$path $job',
      ]);
      for (final job in docJobs.values) {
        if (job is! YamlMap) continue;
        jobs.add(job);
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

  // A target with no recipe is an aggregate: reached when its [parts] are.
  bool isReached(
    String target,
    bool Function(String) parts, [
    Set<String> seen = const {},
  ]) {
    if (reached.contains(target)) return true;
    if (make.recipes.containsKey(target) || seen.contains(target)) return false;
    final wanted = (make.prereqs[target] ?? const []).where(parts).toList();
    return wanted.isNotEmpty &&
        wanted.every((p) => isReached(p, parts, {...seen, target}));
  }

  test('every check target of the Makefile is run by a workflow', () {
    final unreached = [
      for (final target in make.targets)
        if (_checked.hasMatch(target) &&
            !_localOnly.containsKey(target) &&
            !isReached(target, _checked.hasMatch))
          target,
    ]..sort();
    expect(
      unreached,
      isEmpty,
      reason:
          'no workflow runs these targets, so they can break unnoticed: run '
          'each from a row (tool/support.yaml) or a workflow, or add it to '
          '_localOnly with the reason it stays local',
    );
    final stale = _localOnly.keys.where((t) => !make.targets.contains(t));
    expect(stale, isEmpty, reason: '_localOnly names a target that is gone');
  });

  test('every gate of `make check` is run by a workflow', () {
    final gates = make.prereqs['check'] ?? const <String>[];
    expect(gates, isNotEmpty, reason: 'the Makefile has no `check` target');
    bool called(({String workflow, String offInput}) by) => jobs.any(
      (job) =>
          '${job['uses']}'.contains('.github/workflows/${by.workflow}@') &&
          '${(job['with'] as YamlMap?)?[by.offInput]}' != 'false',
    );
    final unreached = [
      for (final gate in gates)
        if (!isReached(gate, (_) => true) &&
            !(_byReusableWorkflow[gate] != null &&
                called(_byReusableWorkflow[gate]!)))
          gate,
    ];
    expect(
      unreached,
      isEmpty,
      reason: '`make check` runs these gates and no workflow does',
    );
  });

  test('a job with actions/row runs longer than its row', () {
    expect(
      cut,
      isEmpty,
      reason: 'give the job four minutes more than the row it runs',
    );
  });

  test('a job cut at or before the minute of its row is named', () {
    final jobs =
        loadYaml(r'''
same:
  timeout-minutes: 45
  steps:
    - uses: whuppi/ci/actions/row@v1
      with:
        row: '{"make":"test-a","timeout_minutes":45}'
longer:
  timeout-minutes: 49
  steps:
    - uses: whuppi/ci/actions/row@v1
      with:
        row: '{"make":"test-a","timeout_minutes":45}'
rows:
  strategy:
    matrix:
      include:
        - { name: short, timeout_minutes: 15, job_timeout_minutes: 10 }
        - { name: fine, timeout_minutes: 15, job_timeout_minutes: 19 }
  timeout-minutes: ${{ matrix.job_timeout_minutes }}
  steps:
    - uses: whuppi/ci/actions/row@v1
      with:
        row: ${{ toJSON(matrix) }}
''')
            as YamlMap;
    expect(_jobsCutBeforeTheirRow(jobs), [
      'same: job 45, row 45',
      'short: job 10, row 15',
    ]);
  });

  test('every shell test of tool/ci is run by a reached target', () {
    final recipes = [
      for (final target in reached) ...?make.recipes[target],
    ].join('\n');
    final unrun = [
      for (final path in _tracked(':(glob)tool/ci/*_test.sh'))
        if (!recipes.contains(path)) path,
    ];
    expect(
      unrun,
      isEmpty,
      reason: 'name it in the recipe of a target CI runs, as test-guards does',
    );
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
}
