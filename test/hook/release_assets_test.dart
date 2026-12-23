// Every file the build hook or the setup command can ask a release for is one
// the release uploads, and the release uploads nothing else: a name the list
// lacks is a 404, and every user on that target then needs Rust to build the
// app.
//
// io-exempt: the release's asset list is the script that checks the uploads.

import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';
import 'package:pdf_manipulator/src/hook/build_constants.dart';
import 'package:pdf_manipulator/src/hook/engine_compiler.dart';
import 'package:test/test.dart';

/// Every target Flutter builds native assets for, with the SDK of an iOS one.
const _targets = [
  (OS.android, Architecture.arm, null),
  (OS.android, Architecture.arm64, null),
  (OS.android, Architecture.x64, null),
  (OS.android, Architecture.ia32, null),
  (OS.iOS, Architecture.arm64, IOSSdk.iPhoneOS),
  (OS.iOS, Architecture.arm64, IOSSdk.iPhoneSimulator),
  (OS.iOS, Architecture.x64, IOSSdk.iPhoneSimulator),
  (OS.linux, Architecture.arm64, null),
  (OS.linux, Architecture.x64, null),
  (OS.macOS, Architecture.arm64, null),
  (OS.macOS, Architecture.x64, null),
  (OS.windows, Architecture.arm64, null),
  (OS.windows, Architecture.x64, null),
];

/// The names the release job requires and allows before it uploads.
Set<String> _releaseAssets() {
  final script = File('tool/ci/release_check_assets.sh').readAsStringSync();
  final list = RegExp(
    r'expected=\(\n(.*?)\n\s*\)',
    dotAll: true,
  ).firstMatch(script);
  if (list == null) fail('release_check_assets.sh holds no asset list');
  return {
    for (final line in list.group(1)!.split('\n'))
      if (line.trim().isNotEmpty) line.trim(),
  };
}

Future<String> _assetNameFor(OS os, Architecture arch, IOSSdk? sdk) async {
  String? name;
  await testCodeBuildHook(
    targetOS: os,
    targetArchitecture: arch,
    targetIOSSdk: sdk,
    // What flutter_tools passes for every target.
    linkModePreference: LinkModePreference.dynamic,
    mainMethod: (args) => build(args, (input, output) async {
      final code = input.config.code;
      final crate = BuildConstants.load(Directory.current.uri).crate;
      name = releaseAssetName(
        targetKeyFor(code),
        code.targetOS.libraryFileName(crate, linkModeFor(code)),
      );
    }),
    check: (input, output) {},
  );
  return name!;
}

void main() {
  test('the release uploads exactly the files that are asked for', () async {
    final asked = {
      for (final (os, arch, sdk) in _targets)
        await _assetNameFor(os, arch, sdk),
      ...BuildConstants.load(Directory.current.uri).webAssets.values,
    };
    // NOTICES.txt is the one asset no code asks for: the release carries the
    // licence notices of the binaries beside them.
    expect(_releaseAssets().difference({'NOTICES.txt'}), asked);
  });
}
