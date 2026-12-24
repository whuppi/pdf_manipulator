// The floor finder's reading and rewriting of pubspec.yaml: what it takes for
// a lower bound and what it writes back.

// io-exempt: imports the tool, which runs processes; the floor-pubspec test
// runs tool/floor_pubspec.sh from the package root.
@TestOn('vm')
library;

import 'package:test/test.dart';

import '../../tool/floor_finder.dart';

const _pubspec = '''
name: sample
environment:
  sdk: ">=3.10.0 <4.0.0"

hooks:
  build: true

dependencies:
  # a comment
  code_assets: ">=1.2.0 <3.0.0"
  hooks: ^2.0.2
  matcher: ^0.12.16+1
  local:
    path: ../local
  meta: '>=1.16.0 <2.0.0' # trailing

dev_dependencies:
  test: ^1.31.1
''';

void main() {
  test('a caret and a range are read, a path and a dev dependency are not', () {
    final deps = {for (final d in readDependencies(_pubspec)) d.name: d};
    expect(deps.keys, ['code_assets', 'hooks', 'matcher', 'meta']);
    expect(deps['code_assets']!.lower.toString(), '1.2.0');
    expect(deps['code_assets']!.upper.toString(), '3.0.0');
    expect(deps['hooks']!.upper.toString(), '3.0.0');
    expect(deps['matcher']!.lower.toString(), '0.12.16+1');
    expect(deps['matcher']!.upper.toString(), '0.13.0');
    expect(deps['meta']!.upper.toString(), '2.0.0');
  });

  test('only the named dependency line changes', () {
    final deps = {for (final d in readDependencies(_pubspec)) d.name: d};
    final changed = withConstraint(
      _pubspec,
      'hooks',
      deps['hooks']!.constraint(Version.tryParse('1.0.3')!),
    );
    expect(changed, contains('  hooks: ">=1.0.3 <3.0.0"'));
    expect(
      changed.replaceFirst('  hooks: ">=1.0.3 <3.0.0"', '  hooks: ^2.0.2'),
      _pubspec,
    );
  });

  test('a line that is not a dependency is refused', () {
    expect(
      () => withConstraint(_pubspec, 'nothing', '^1.0.0'),
      throwsStateError,
    );
  });

  test('versions order by number, a pre-release is not a version', () {
    expect(
      Version.tryParse('1.10.0')!.compareTo(Version.tryParse('1.9.9')!),
      1,
    );
    expect(
      Version.tryParse('0.12.16+1')!.compareTo(Version.tryParse('0.12.16')!),
      1,
    );
    expect(Version.tryParse('2.0.0-dev.1'), isNull);
  });

  test('a resolved version is read from the lock, and only the named one', () {
    const lock = '''
packages:
  hooks:
    dependency: "direct main"
    description:
      name: hooks
      url: "https://pub.dev"
    source: hosted
    version: "1.0.3"
  hooks_runner:
    dependency: transitive
    source: hosted
    version: "9.9.9"
''';
    expect(resolvedVersion(lock, 'hooks'), '1.0.3');
    expect(resolvedVersion(lock, 'hooks_runner'), '9.9.9');
    expect(resolvedVersion(lock, 'nothing'), isNull);
  });

  test('a floor check keeps the test runner and lints, drops other dev '
      'dependencies, and leaves the rest of the file alone', () async {
    final staged = await floorPubspec(_pubspec);
    expect(staged, contains('  test: ^1.31.1'));
    expect(staged, contains('  hooks: ^2.0.2'));
    final extended = _pubspec.replaceFirst(
      '  test: ^1.31.1',
      '  test: ^1.31.1\n  analyzer: ^14.4.0\n  lints: ^6.1.0',
    );
    final cut = await floorPubspec(extended);
    expect(cut, isNot(contains('analyzer')));
    expect(cut, contains('  lints: ^6.1.0'));
    expect(cut.replaceFirst('  lints: ^6.1.0\n', ''), _pubspec);
    // The floor tools run on Linux in CI and on a maintainer's Mac; on
    // Windows `bash` can be the launcher of WSL, which has no system here.
  }, testOn: '!windows');
}
