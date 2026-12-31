// The shipped library is built from the crate in engine/, which depends on the
// vendored fork by path:
//
//   - engine/Cargo.lock locks every crate at a version vendor/pdf_oxide's
//     lock has, so bindgen_runner, which runs in the fork's workspace, is the
//     wasm-bindgen the library was compiled with, and the notices and the
//     build see one set of crates;
//   - engine/Cargo.toml forwards every feature a build.json feature string or
//     a keep set names;
//   - the build keeps the building machine's folders out of the library.
//
// io-exempt: reads manifests and lockfiles from disk.

@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:pdf_manipulator/src/hook/build_constants.dart';
import 'package:pdf_manipulator/src/hook/engine_compiler.dart';
import 'package:pdf_manipulator/src/keep/capabilities.dart';
import 'package:test/test.dart';

/// name → versions locked in [path].
Map<String, Set<String>> _locked(String path) {
  final out = <String, Set<String>>{};
  String? name;
  for (final line in File(path).readAsLinesSync()) {
    final n = RegExp(r'^name = "(.+)"$').firstMatch(line);
    if (n != null) {
      name = n[1];
      continue;
    }
    final v = RegExp(r'^version = "(.+)"$').firstMatch(line);
    if (v != null && name != null) {
      out.putIfAbsent(name, () => {}).add(v[1]!);
      name = null;
    }
  }
  return out;
}

void main() {
  test("engine/Cargo.lock locks the fork's versions", () {
    final fork = _locked('vendor/pdf_oxide/Cargo.lock');
    final drift = [
      for (final MapEntry(key: crate, value: versions) in _locked(
        'engine/Cargo.lock',
      ).entries)
        if (crate != 'pdf_manipulator_engine' &&
            !versions.every((v) => fork[crate]?.contains(v) ?? false))
          [
            crate,
            versions.join(','),
            fork[crate]?.join(',') ?? 'none',
          ].join(' '),
    ];
    expect(
      drift,
      isEmpty,
      reason:
          'copy vendor/pdf_oxide/Cargo.lock over engine/Cargo.lock and run '
          'cargo metadata in engine/ to prune it',
    );
  });

  test('engine/Cargo.toml forwards every feature a build selects', () {
    final manifest = File('engine/Cargo.toml').readAsStringSync();
    final forwarded = {
      for (final m in RegExp(
        r'^([\w-]+) = \["pdf_oxide/([\w-]+)"\]$',
        multiLine: true,
      ).allMatches(manifest))
        if (m[1] == m[2]) m[1]!,
    };
    final constants = BuildConstants.load(Directory.current.uri);
    final selected = {
      ...constants.nativeFeatures.split(','),
      ...constants.wasmFeatures.split(','),
      for (final c in PdfCapability.values) c.cargoFeature,
      'test-support',
    };
    expect(selected.difference(forwarded), isEmpty);
  });

  test('the build remaps the folders of the building machine', () {
    // In the folders and the home variable of the system the test runs on.
    final home = p.normalize('/home/me');
    final root = p.join(home, '.pub-cache', 'pkg');
    final args = remapPathArgs(
      packageRoot: Uri.directory(root),
      targetDir: '/tmp/build/target',
      environment: {Platform.isWindows ? 'USERPROFILE' : 'HOME': home},
    );
    expect(args.first, '--config');
    final value = args.last;
    expect(value, startsWith("target.'cfg(all())'.rustflags="));
    final flags = (jsonDecode(value.substring(value.indexOf('=') + 1)) as List)
        .cast<String>();
    // rustc applies the last prefix that matches: the broad ones come first.
    expect(flags, [
      '--remap-path-prefix=$home=home',
      '--remap-path-prefix=${p.join(home, '.cargo')}=cargo',
      '--remap-path-prefix=/tmp/build/target=target',
      '--remap-path-prefix=$root=pdf_manipulator',
      '--remap-path-prefix=${p.join(root, 'vendor')}=',
    ]);
  });
}
