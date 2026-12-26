// A build started by Xcode or Android Studio has a short PATH without the
// folder rustup installs into: the hook finds cargo there all the same, and
// what it says when it cannot build names the versions and the one command.
//
// io-exempt: the toolchain is files on disk.

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:pdf_manipulator/src/hook/engine_compiler.dart';
import 'package:test/test.dart';

const _shortPath = '/usr/bin:/bin:/usr/sbin:/sbin';

void main() {
  late Directory home;

  setUp(() => home = Directory.systemTemp.createTempSync('rust_home'));
  tearDown(() => home.deleteSync(recursive: true));

  File fakeCargo(String dir, String version) {
    final file = File(p.join(home.path, dir, 'cargo'));
    file.parent.createSync(recursive: true);
    file.writeAsStringSync('#!/bin/sh\necho "cargo $version (abc)"\n');
    Process.runSync('chmod', ['+x', file.path]);
    return file;
  }

  test("rustup's cargo is found when PATH does not hold it", () {
    final cargo = fakeCargo('.cargo/bin', '1.93.0');
    final env = rustEnvironment({'HOME': home.path, 'PATH': _shortPath});
    expect(rustTool('cargo', env), cargo.path);
    expect(env['PATH'], startsWith('$_shortPath:'));
  }, testOn: '!windows');

  test('CARGO_HOME moves the folder', () {
    final cargo = fakeCargo('tools/bin', '1.93.0');
    final env = rustEnvironment({
      'CARGO_HOME': p.join(home.path, 'tools'),
      'PATH': _shortPath,
    });
    expect(rustTool('cargo', env), cargo.path);
  }, testOn: '!windows');

  test('a cargo on PATH is left first', () {
    fakeCargo('.cargo/bin', '1.93.0');
    final own = fakeCargo('own', '1.93.0');
    final env = rustEnvironment({
      'HOME': home.path,
      'PATH': '${own.parent.path}:$_shortPath',
    });
    expect(rustTool('cargo', env), own.path);
    expect(env['PATH'], '${own.parent.path}:$_shortPath');
  }, testOn: '!windows');

  test('an old cargo is named with the pin and the command', () {
    final cargo = fakeCargo('.cargo/bin', '1.84.0');
    final root = Directory.current.uri;
    final needed = requiredRustVersion(root)!;
    expect(
      () => ensureCargoVersion(
        root,
        environment: {'HOME': home.path, 'PATH': _shortPath},
      ),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          allOf(
            contains('Rust $needed or newer'),
            contains('${cargo.path} is 1.84.0'),
            contains('rustup default $needed'),
          ),
        ),
      ),
    );
  }, testOn: '!windows');

  test('a missing cargo is told apart from an old one', () {
    final root = Directory.current.uri;
    expect(
      missingRustMessage(root),
      allOf(
        contains('Rust ${requiredRustVersion(root)} or newer'),
        contains('no cargo was found'),
      ),
    );
  });

  test('with no pinned version, neither message names one', () {
    for (final message in [
      missingRustMessage(home.uri),
      sourceBuildNotice(
        home.uri,
        'libpdf_manipulator_engine.so',
        '6.0.16',
        missing: true,
      ),
    ]) {
      expect(message, contains('needs Rust'));
      expect(message, isNot(contains('null')));
      expect(message, isNot(contains('or newer')));
    }
  });

  test('before it compiles a release, the hook names the file and Rust', () {
    final root = Directory.current.uri;
    expect(
      sourceBuildNotice(
        root,
        'libpdf_manipulator_engine.so',
        '6.0.16',
        missing: false,
      ),
      allOf(
        contains('libpdf_manipulator_engine.so'),
        contains('v6.0.16'),
        contains('Rust ${requiredRustVersion(root)} or newer'),
      ),
    );
  });
}
