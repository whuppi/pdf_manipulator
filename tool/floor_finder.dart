// The floor finder: how low each lower bound of pubspec.yaml can honestly go.
//
//   dart tool/floor_finder.dart [--write] [--analyze-only] [name ...]
//   dart tool/floor_finder.dart --check
//   dart tool/floor_finder.dart --dart=PATH [--dart=PATH ...]
//
// Run it with a bare `dart`, never `dart run` or `dart test`: those run this
// package's native build hook first, which compiles the engine.
//
// For each direct dependency (all of them, or the names given) it steps the
// lower bound down one published release at a time, with every other bound
// where pubspec.yaml has it, and for each step runs what `make test-floor`
// runs: `pub downgrade`, `dart analyze --fatal-infos lib bin hook`, and the
// Dart-only tests (test/hook). The first release that fails ends the walk;
// the one before it is the lowest floor. The table printed at the end gives
// that floor per dependency and what broke at the release below it. With
// --write the lower bounds in pubspec.yaml become those floors, and the
// result is checked once more with every bound lowered together.
//
// With --dart the finder walks no dependencies. It runs the same check, on
// the current bounds, with each given Dart SDK (a path to its `dart`, newest
// first) and prints which pass: the Dart floor is the lowest passing SDK of
// an unbroken run from the newest. Flutter ships a Dart of its own, at
// <flutter>/bin/cache/dart-sdk/bin/dart.
//
// It edits pubspec.yaml and pubspec.lock while it runs and puts both back
// when it ends, however it ends (a signal included), except what --write
// keeps. Releases come from pub.dev, so it needs the network. It is run on
// demand, never from `make check`.
//
// io-exempt: runs processes and edits the pubspec on disk.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// A release number, ordered by its four numbers; a pre-release has none here.
class Version implements Comparable<Version> {
  Version(this.major, this.minor, this.patch, this.build);

  static final _pattern = RegExp(r'^(\d+)\.(\d+)\.(\d+)(?:\+(\d+))?$');

  /// The version in [text], or null for a pre-release or anything else.
  static Version? tryParse(String text) {
    final m = _pattern.firstMatch(text);
    if (m == null) return null;
    return Version(
      int.parse(m[1]!),
      int.parse(m[2]!),
      int.parse(m[3]!),
      int.tryParse(m[4] ?? '') ?? 0,
    );
  }

  final int major;
  final int minor;
  final int patch;
  final int build;

  @override
  int compareTo(Version other) {
    for (final (a, b) in [
      (major, other.major),
      (minor, other.minor),
      (patch, other.patch),
      (build, other.build),
    ]) {
      if (a != b) return a.compareTo(b);
    }
    return 0;
  }

  /// The first version a caret on this one excludes.
  Version get nextBreaking =>
      major > 0 ? Version(major + 1, 0, 0, 0) : Version(0, minor + 1, 0, 0);

  @override
  String toString() => '$major.$minor.$patch${build == 0 ? '' : '+$build'}';
}

/// One direct dependency as pubspec.yaml writes it: a lower bound and, when
/// the line has one, an upper.
class Dependency {
  Dependency(this.name, this.lower, this.upper, this.quoted);

  final String name;
  final Version lower;
  final Version? upper;

  /// Whether the line wrote its constraint in quotes.
  final bool quoted;

  /// The constraint text with [floor] as its lower bound.
  String constraint(Version floor) {
    final bound = upper;
    if (bound != null && bound.compareTo(floor.nextBreaking) == 0) {
      return '^$floor';
    }
    return '"${bound == null ? '>=$floor' : '>=$floor <$bound'}"';
  }
}

final _line = RegExp(
  r'^  ([a-z_][a-z0-9_]*):\s*(["\x27]?)([^"\x27\s#][^"\x27#]*?)\2\s*(?:#.*)?$',
);
final _caret = RegExp(r'^\^(\d+\.\d+\.\d+(?:\+\d+)?)$');
final _range = RegExp(
  r'^>=\s*(\d+\.\d+\.\d+(?:\+\d+)?)(?:\s+<\s*(\d+\.\d+\.\d+(?:\+\d+)?))?$',
);

/// The runtime dependencies of the pubspec in [text] (`dependencies:`; a
/// dev dependency never reaches a consumer), with a version constraint on
/// their line (a path or sdk dependency has none).
List<Dependency> readDependencies(String text) {
  final found = <Dependency>[];
  var inSection = false;
  for (final line in text.split('\n')) {
    if (RegExp(r'^\S').hasMatch(line)) {
      inSection = line.startsWith('dependencies:');
      continue;
    }
    if (!inSection) continue;
    final m = _line.firstMatch(line);
    if (m == null) continue;
    final body = m[3]!.trim();
    final caret = _caret.firstMatch(body);
    final range = _range.firstMatch(body);
    if (caret != null) {
      final lower = Version.tryParse(caret[1]!)!;
      found.add(Dependency(m[1]!, lower, lower.nextBreaking, m[2]!.isNotEmpty));
    } else if (range != null) {
      found.add(
        Dependency(
          m[1]!,
          Version.tryParse(range[1]!)!,
          range[2] == null ? null : Version.tryParse(range[2]!),
          m[2]!.isNotEmpty,
        ),
      );
    }
  }
  return found;
}

/// [text] with the constraint of [name] replaced by [constraint].
String withConstraint(String text, String name, String constraint) {
  final lines = text.split('\n');
  var inSection = false;
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    if (RegExp(r'^\S').hasMatch(line)) {
      inSection =
          line.startsWith('dependencies:') ||
          line.startsWith('dev_dependencies:');
      continue;
    }
    if (inSection && line.startsWith('  $name:')) {
      lines[i] = '  $name: $constraint';
      return lines.join('\n');
    }
  }
  throw StateError('$name is not a dependency line of the pubspec');
}

/// The published, non-retracted, non-pre-release versions of [name], newest
/// first.
Future<List<Version>> publishedVersions(String name) async {
  final client = HttpClient();
  try {
    final request = await client.getUrl(
      Uri.https('pub.dev', '/api/packages/$name'),
    );
    request.headers.set('accept', 'application/vnd.pub.v2+json');
    final response = await request.close();
    if (response.statusCode != 200) {
      throw StateError('pub.dev answered ${response.statusCode} for $name');
    }
    final body =
        jsonDecode(await utf8.decodeStream(response)) as Map<String, Object?>;
    final versions = <Version>[];
    for (final entry
        in (body['versions']! as List).cast<Map<String, Object?>>()) {
      if (entry['retracted'] == true) continue;
      final version = Version.tryParse(entry['version'] as String);
      if (version != null) versions.add(version);
    }
    return versions..sort((a, b) => b.compareTo(a));
  } finally {
    client.close();
  }
}

/// What a check found: null when it passed, the step that broke otherwise.
typedef Failure = String?;

/// Runs [executable] and returns its exit code, with the output kept for a
/// failure message.
Future<(int, String)> run(String executable, List<String> arguments) async {
  final result = await Process.run(executable, arguments);
  return (result.exitCode, '${result.stdout}${result.stderr}');
}

String _firstLines(String output) {
  final lines = output
      .split('\n')
      .where((l) => l.trim().isNotEmpty && !l.startsWith('Try `'))
      .toList();
  return lines.take(3).join(' / ');
}

/// The check on the current pubspec, with [dart]: resolve every bound at its
/// floor and analyze the shipped code; then resolve afresh, downgrade only
/// the runtime dependencies, and run the Dart-only tests. The tests keep the
/// newest dev tooling, since the floor of a test runner is not the
/// consumer's and a test runner from before the SDK in hand cannot start.
Future<Failure> check(String dart, {required bool tests}) async {
  var (code, out) = await run(dart, ['pub', 'downgrade', '--no-example']);
  if (code != 0) return 'pub downgrade: ${_firstLines(out)}';
  (code, out) = await run(dart, [
    'analyze',
    '--fatal-infos',
    'lib',
    'bin',
    'hook',
  ]);
  if (code != 0) return 'analyze: ${_firstLines(out)}';
  if (!tests) return null;
  final runtime = [
    for (final d in readDependencies(File('pubspec.yaml').readAsStringSync()))
      d.name,
  ];
  File('pubspec.lock').deleteSync();
  (code, out) = await run(dart, ['pub', 'get', '--no-example']);
  if (code != 0) return 'pub get: ${_firstLines(out)}';
  (code, out) = await run(dart, [
    'pub',
    'downgrade',
    '--no-example',
    ...runtime,
  ]);
  if (code != 0) return 'pub downgrade: ${_firstLines(out)}';
  (code, out) = await run(dart, [
    '--packages=.dart_tool/package_config.json',
    'package:test/src/executable.dart',
    '-p',
    'vm',
    'test/hook',
  ]);
  if (code != 0) {
    final failed = out
        .split('\n')
        .where((l) => l.contains('[E]') || l.contains('Failing tests'))
        .take(2)
        .join(' / ');
    return 'test/hook: ${failed.isEmpty ? _firstLines(out) : failed}';
  }
  return null;
}

/// The dev dependencies a floor check keeps: the test runner and the lint
/// set the analysis options include. Every other one (the guard tests'
/// analyzer, the fixture producers) can need a newer Dart than the floor
/// and never reaches a consumer.
const _keptDevDependencies = {'test', 'lints'};

/// [text] without the dev dependencies a floor check does not need.
String floorPubspec(String text) {
  final out = <String>[];
  var inDev = false;
  for (final line in text.split('\n')) {
    if (RegExp(r'^\S').hasMatch(line)) {
      inDev = line.startsWith('dev_dependencies:');
    }
    final m = inDev ? _line.firstMatch(line) : null;
    if (m != null && !_keptDevDependencies.contains(m[1])) continue;
    out.add(line);
  }
  return out.join('\n');
}

/// The version of [name] that [lockText] (a pubspec.lock) resolves, or null.
String? resolvedVersion(String lockText, String name) {
  final m = RegExp(
    '^  $name:\\n(?:    .*\\n)*?    version: "([^"]+)"',
    multiLine: true,
  ).firstMatch(lockText);
  return m?[1];
}

/// Why [candidate] was not the version a check ran on: another bound held
/// [name] higher, so a release below this one cannot be tried at all. Null
/// when the lock resolved exactly [candidate].
String? heldAbove(String name, Version candidate) {
  final resolved = resolvedVersion(
    File('pubspec.lock').readAsStringSync(),
    name,
  );
  return resolved == candidate.toString()
      ? null
      : 'held at $resolved by another bound';
}

class Result {
  Result(this.dependency, this.floor, this.brokeAt, this.why);

  final Dependency dependency;

  /// The lowest release that passed.
  final Version floor;

  /// The release below it that failed, or null at the oldest release there is.
  final Version? brokeAt;
  final String? why;
}

Future<void> main(List<String> args) async {
  final write = args.contains('--write');
  final tests = !args.contains('--analyze-only');
  final darts = [
    for (final a in args)
      if (a.startsWith('--dart=')) a.substring('--dart='.length),
  ];
  final names = [
    for (final a in args)
      if (!a.startsWith('--')) a,
  ];

  final dart = Platform.resolvedExecutable;
  final pubspec = File('pubspec.yaml');
  final lock = File('pubspec.lock');
  final originalPubspec = pubspec.readAsStringSync();
  final originalLock = lock.existsSync() ? lock.readAsStringSync() : null;
  var keep = false;

  Future<void> restore() async {
    if (!keep) pubspec.writeAsStringSync(originalPubspec);
    if (originalLock != null) lock.writeAsStringSync(originalLock);
    await run(dart, ['pub', 'get', '--no-example']);
  }

  final signals = [ProcessSignal.sigint, ProcessSignal.sigterm]
      .map(
        (s) => s.watch().listen((_) async {
          await restore();
          exit(130);
        }),
      )
      .toList();

  var failed = false;
  try {
    pubspec.writeAsStringSync(floorPubspec(originalPubspec));
    if (args.contains('--check')) {
      final why = await check(dart, tests: tests);
      stdout.writeln(why == null ? 'the floors hold' : 'FAIL $why');
      failed = why != null;
    } else if (darts.isNotEmpty) {
      var unbroken = true;
      String? lowest;
      for (final other in darts) {
        final why = await check(other, tests: tests);
        stdout.writeln(
          '${why == null ? 'pass' : 'FAIL'}  $other'
          '${why == null ? '' : '  ($why)'}',
        );
        if (why == null && unbroken) lowest = other;
        if (why != null) unbroken = false;
      }
      stdout.writeln(
        lowest == null
            ? 'no SDK passes'
            : 'lowest passing SDK of the unbroken run: $lowest',
      );
      failed = lowest == null;
    } else {
      final all = readDependencies(originalPubspec);
      final chosen = names.isEmpty
          ? all
          : [
              for (final d in all)
                if (names.contains(d.name)) d,
            ];
      final results = <Result>[];
      for (final dep in chosen) {
        final versions = await publishedVersions(dep.name);
        final below = [
          for (final v in versions)
            if (v.compareTo(dep.lower) < 0) v,
        ];
        var floor = dep.lower;
        final passed = <Version>[];
        Version? brokeAt;
        String? why;
        for (final candidate in below) {
          pubspec.writeAsStringSync(
            floorPubspec(
              withConstraint(
                originalPubspec,
                dep.name,
                dep.constraint(candidate),
              ),
            ),
          );
          lock.writeAsStringSync(originalLock ?? '');
          var failure = await check(dart, tests: false);
          failure ??= heldAbove(dep.name, candidate);
          stdout.writeln(
            '${dep.name} $candidate: ${failure == null ? 'pass' : 'FAIL $failure'}',
          );
          if (failure != null) {
            brokeAt = candidate;
            why = failure;
            break;
          }
          floor = candidate;
          passed.add(candidate);
        }
        // The walk analyzes only, which takes seconds a step; the tests run
        // on the lowest release that analyzed, then on each one above it
        // until a release passes them.
        if (tests && passed.isNotEmpty) {
          for (final candidate in [...passed.reversed, dep.lower]) {
            pubspec.writeAsStringSync(
              floorPubspec(
                withConstraint(
                  originalPubspec,
                  dep.name,
                  dep.constraint(candidate),
                ),
              ),
            );
            lock.writeAsStringSync(originalLock ?? '');
            final failure = await check(dart, tests: true);
            stdout.writeln(
              '${dep.name} $candidate with tests: '
              '${failure == null ? 'pass' : 'FAIL $failure'}',
            );
            if (failure == null) {
              floor = candidate;
              break;
            }
            brokeAt = candidate;
            why = failure;
          }
        }
        results.add(Result(dep, floor, brokeAt, why));
      }

      stdout.writeln(
        '\ndependency            floor now   lowest floor   breaks at',
      );
      for (final r in results) {
        stdout.writeln(
          '${r.dependency.name.padRight(22)}'
          '${r.dependency.lower.toString().padRight(12)}'
          '${r.floor.toString().padRight(15)}'
          '${r.brokeAt == null ? '(oldest release)' : '${r.brokeAt}: ${r.why}'}',
        );
      }

      if (write) {
        var text = originalPubspec;
        for (final r in results) {
          if (r.floor.compareTo(r.dependency.lower) == 0) continue;
          text = withConstraint(
            text,
            r.dependency.name,
            r.dependency.constraint(r.floor),
          );
        }
        pubspec.writeAsStringSync(floorPubspec(text));
        lock.writeAsStringSync(originalLock ?? '');
        final failure = await check(dart, tests: tests);
        if (failure == null) pubspec.writeAsStringSync(text);
        stdout.writeln(
          failure == null
              ? '\nwritten: every lowered floor together passes'
              : '\nnot written: lowered together they fail ($failure)',
        );
        keep = failure == null;
        failed = failure != null;
      }
    }
  } finally {
    await restore();
    for (final s in signals) {
      await s.cancel();
    }
  }
  if (failed) exitCode = 1;
}
