// Every file the build hook can ask a release for is one the release uploads:
// a name the list lacks is a 404, and every user on that target then needs
// Rust to build the app.
//
// io-exempt: the release's asset list is the workflow that uploads it.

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

/// The names the release workflow requires before it uploads.
Set<String> _releaseAssets() {
  final workflow = File('.github/workflows/release.yml').readAsStringSync();
  final list = RegExp(
    r'EXPECTED=\(\n(.*?)\n\s*\)',
    dotAll: true,
  ).firstMatch(workflow);
  if (list == null) fail('release.yml holds no EXPECTED asset list');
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
  test('the release uploads every file the hook asks for', () async {
    final uploaded = _releaseAssets();
    final missing = <String>[];
    for (final (os, arch, sdk) in _targets) {
      final name = await _assetNameFor(os, arch, sdk);
      if (!uploaded.contains(name)) missing.add(name);
    }
    expect(missing, isEmpty);
  });
}
