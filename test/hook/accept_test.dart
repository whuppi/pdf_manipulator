// The acceptance run's pieces: each row asks for the files of its target, and
// Rust is found wherever it is installed and put back after a move.
//
// io-exempt: builds throwaway folders and homes on disk.

@TestOn('vm && !windows')
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../../tool/accept/rows.dart';
import '../../tool/accept/toolchain.dart';
import '../../tool/release_table.dart';

Directory _temp() {
  final dir = Directory.systemTemp.createTempSync('pdfm_accept_');
  addTearDown(() => dir.deleteSync(recursive: true));
  return dir;
}

void _tool(Directory home, String path) => File(p.join(home.path, path))
  ..createSync(recursive: true)
  ..writeAsStringSync('');

void main() {
  group('rows', () {
    final rows = readReleaseTable();
    Set<String> asks(String name, {bool asyncify = true}) => expectedAssets(
      rows,
      acceptRow(name, os: 'macos', arch: 'arm64')!,
      asyncify: asyncify,
    );

    test('each row asks for the files of its target', () {
      expect(asks('android'), hasLength(3));
      expect(asks('ios'), {'ios-arm64-libpdf_manipulator_engine.dylib'});
      expect(asks('ios-sim'), {
        'ios-sim-arm64-libpdf_manipulator_engine.dylib',
        'ios-sim-x64-libpdf_manipulator_engine.dylib',
      });
      expect(asks('macos'), {
        'macos-arm64-libpdf_manipulator_engine.dylib',
        'macos-x64-libpdf_manipulator_engine.dylib',
      });
      expect(asks('dart'), {'macos-arm64-libpdf_manipulator_engine.dylib'});
      expect(asks('linux'), {'linux-arm64-libpdf_manipulator_engine.so'});
      expect(asks('windows'), {'windows-arm64-pdf_manipulator_engine.dll'});
    });

    test('the web row leaves the Asyncify parts out without Asyncify', () {
      final full = asks('web');
      final base = asks('web', asyncify: false);
      expect(full.difference(base), {
        'wasm-pdf_manipulator_engine_asyncify_bg.0.wasm',
        'wasm-pdf_manipulator_engine_asyncify_bg.1.wasm',
      });
    });

    test('the rows together ask for every file a build can', () {
      final union = {
        for (final os in ['macos', 'linux', 'windows'])
          for (final arch in ['arm64', 'x64'])
            for (final name in [
              'android',
              'ios',
              'ios-sim',
              'macos',
              'linux',
              'windows',
              'web',
            ])
              ...expectedAssets(rows, acceptRow(name, os: os, arch: arch)!),
      };
      expect(union, askedFiles(rows));
    });

    test('a row nobody knows is none', () {
      expect(acceptRow('beos', os: 'macos', arch: 'arm64'), isNull);
    });
  });

  group('Rust', () {
    test('is found on the PATH, in CARGO_HOME and in the home folder', () {
      final root = _temp();
      _tool(root, 'bin/rustc');
      _tool(root, 'cargo-home/bin/cargo');
      _tool(root, 'home/.cargo/bin/rustup');
      final path = p.join(root.path, 'bin');
      final home = p.join(root.path, 'home');
      final cargoHome = p.join(root.path, 'cargo-home');
      expect(foundTools({'PATH': path, 'HOME': home}).map(p.basename), {
        'rustc',
        'rustup',
      });
      // CARGO_HOME takes the home folder's place, as it does in a build.
      expect(
        foundTools({
          'PATH': path,
          'HOME': home,
          'CARGO_HOME': cargoHome,
        }).map(p.basename),
        {'rustc', 'cargo'},
      );
    });

    test('is not found in a desk environment', () {
      final root = _temp();
      _tool(root, 'home/.cargo/bin/cargo');
      final env = deskEnvironment(
        {'HOME': p.join(root.path, 'home'), 'PATH': '/nowhere'},
        Directory(p.join(root.path, 'work')),
        ['/usr/bin', '/bin'],
      );
      expect(foundTools(env), isEmpty);
      expect(env['PUB_CACHE'], p.join(root.path, 'home', '.pub-cache'));
    });

    test('moves aside on CI and comes back', () {
      final root = _temp();
      _tool(root, 'home/.cargo/bin/cargo');
      _tool(root, 'home/.rustup/settings.toml');
      final env = {'HOME': p.join(root.path, 'home'), 'PATH': ''};
      final restore = moveToolchains(env);
      expect(foundTools(env), isEmpty);
      expect(toolchainFolders(env), isEmpty);
      restore();
      expect(toolchainFolders(env), hasLength(2));
      expect(foundTools(env).map(p.basename), ['cargo']);
    });
  });
}
