// What ships is what is asked for. tool/release_assets.tsv lists every file a
// release holds with the ask it answers, and every ask it cannot answer with
// the reason. Held to it here: the name the build hook computes for every
// target and link mode an SDK can send, the targets tool/compile.dart builds
// and the files of build.json's web set. A name the release lacks is a 404,
// and every user on that target then needs Rust to build the app.
//
// io-exempt: reads the release table from disk.

import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';
import 'package:pdf_manipulator/src/hook/build_constants.dart';
import 'package:pdf_manipulator/src/hook/engine_compiler.dart';
import 'package:test/test.dart';

import '../../tool/compile.dart' show compileTargets;

/// Every target Flutter and Dart can ask a hook for, with the SDK of an iOS
/// one. Android x86 is in no Flutter, but the hook still maps it.
const _asks = [
  (OS.android, Architecture.arm, null),
  (OS.android, Architecture.arm64, null),
  (OS.android, Architecture.x64, null),
  (OS.android, Architecture.ia32, null),
  (OS.iOS, Architecture.arm64, IOSSdk.iPhoneOS),
  (OS.iOS, Architecture.arm64, IOSSdk.iPhoneSimulator),
  (OS.iOS, Architecture.x64, IOSSdk.iPhoneSimulator),
  (OS.linux, Architecture.arm64, null),
  (OS.linux, Architecture.x64, null),
  (OS.linux, Architecture.riscv64, null),
  (OS.macOS, Architecture.arm64, null),
  (OS.macOS, Architecture.x64, null),
  (OS.windows, Architecture.arm64, null),
  (OS.windows, Architecture.x64, null),
];

/// The link mode preferences an SDK can send, by the table's word.
const _links = {
  'dynamic': LinkModePreference.dynamic,
  'static': LinkModePreference.static,
  'prefer-dynamic': LinkModePreference.preferDynamic,
  'prefer-static': LinkModePreference.preferStatic,
};

typedef _Row = ({
  String asset,
  String os,
  String arch,
  String sdk,
  List<String> links,
  String asker,
  String note,
});

List<_Row> _table() => [
  for (final line in File('tool/release_assets.tsv').readAsLinesSync())
    if (line.isNotEmpty && !line.startsWith('#'))
      switch (line.split('\t')) {
        [
          final asset,
          final os,
          final arch,
          final sdk,
          final links,
          final asker,
          final note,
        ] =>
          (
            asset: asset,
            os: os,
            arch: arch,
            sdk: sdk,
            links: links.split(','),
            asker: asker,
            note: note,
          ),
        _ => throw FormatException('not seven columns: $line'),
      },
];

/// The name the build hook asks a release for, from the hook's own formula,
/// or null for a target the hook refuses.
Future<String?> _asked(
  OS os,
  Architecture arch,
  IOSSdk? sdk,
  LinkModePreference preference,
) async {
  String? name;
  await testCodeBuildHook(
    targetOS: os,
    targetArchitecture: arch,
    targetIOSSdk: sdk,
    linkModePreference: preference,
    mainMethod: (args) => build(args, (input, output) async {
      final crate = BuildConstants.load(Directory.current.uri).crate;
      try {
        name = releaseAssetFor(input.config.code, crate: crate).assetName;
      } on UnsupportedError {
        name = null;
      }
    }),
    check: (input, output) {},
  );
  return name;
}

/// The words the table uses for a target: os, arch and sdk.
(String, String, String) _words(OS os, Architecture arch, IOSSdk? sdk) =>
    (os.name, arch.name, sdk?.type ?? '-');

void main() {
  final rows = _table();
  final files = rows.where((r) => r.asset != '-').toList();

  test('each file has one row, and each row without one says why', () {
    final names = [for (final r in files) r.asset];
    expect(names.toSet(), hasLength(names.length));
    for (final row in rows) {
      if (row.asset == '-' || row.asker == '-') {
        expect(row.note, isNot('-'), reason: '${row.asset} ${row.os}');
      }
    }
  });

  test('every ask is answered by its file, or listed as unanswered', () async {
    for (final (os, arch, sdk) in _asks) {
      for (final MapEntry(key: word, value: preference) in _links.entries) {
        final (osWord, archWord, sdkWord) = _words(os, arch, sdk);
        final ask = '$osWord $archWord $sdkWord $word';
        final name = await _asked(os, arch, sdk, preference);
        final answers = files.where((r) => r.asset == name);
        if (answers.isNotEmpty) {
          final row = answers.single;
          expect(
            (row.os, row.arch, row.sdk),
            (osWord, archWord, sdkWord),
            reason: '$ask is answered by ${row.asset}',
          );
          expect(row.links, contains(word), reason: ask);
          continue;
        }
        expect(
          rows.where(
            (r) =>
                r.asset == '-' &&
                (r.os == 'any' || r.os == osWord) &&
                (r.arch == 'any' || r.arch == archWord) &&
                r.links.contains(word),
          ),
          isNotEmpty,
          reason: '$ask asks for ${name ?? 'nothing'}, which no release holds',
        );
      }
    }
  });

  test('every native file is one a target asks for', () async {
    final asked = {
      for (final (os, arch, sdk) in _asks)
        await _asked(os, arch, sdk, LinkModePreference.dynamic),
    };
    for (final row in files.where((r) => r.asker != '-' && r.os != 'web')) {
      expect(asked, contains(row.asset));
    }
  });

  test('tool/compile.dart builds exactly the native files of the table', () {
    expect(
      {for (final t in compileTargets) '${t.key}-${t.lib}'},
      {
        for (final r in files)
          if (r.asker == 'build hook') r.asset,
      },
    );
  });

  test('the web files of the table are the ones build.json lists', () {
    expect({
      for (final r in files)
        if (r.os == 'web') r.asset,
    }, BuildConstants.load(Directory.current.uri).webAssets.values.toSet());
  });
}
