// The rows of the acceptance run: what each builds, and which files of the
// release table that build asks for.

import '../release_table.dart';

/// One app build from the unpacked archive.
class AcceptRow {
  const AcceptRow({
    required this.build,
    required this.asks,
    this.smoke,
    this.webSetup = false,
    this.dartProgram = false,
  });

  /// The `flutter` arguments that build the example; empty for a Dart program.
  final List<String> build;

  /// Which rows of the table this build asks for.
  final bool Function(ReleaseRow row) asks;

  /// The `flutter` arguments that launch what was built, run on CI only:
  /// they open a window on a desk.
  final List<String>? smoke;

  /// Whether the setup command installs the web files first.
  final bool webSetup;

  /// Whether a plain Dart program opens a document, with no Flutter.
  final bool dartProgram;
}

/// The architecture word of the table for a host's [abi], such as `arm64`.
String hostArch(String abi) => abi.split('_').last;

/// The row named [name] on a host of [os] and [arch].
AcceptRow? acceptRow(String name, {required String os, required String arch}) {
  bool native(ReleaseRow r, String target) =>
      r.asker == 'build hook' && r.asset != '-' && r.os == target;
  const test = ['test', 'integration_test/pdf_smoke_test.dart', '-d'];
  return switch (name) {
    'android' => AcceptRow(
      build: const ['build', 'apk', '--release'],
      asks: (r) => native(r, 'android'),
    ),
    'ios' => AcceptRow(
      build: const ['build', 'ios', '--release', '--no-codesign'],
      asks: (r) => native(r, 'ios') && r.sdk == 'iphoneos',
    ),
    'ios-sim' => AcceptRow(
      build: const ['build', 'ios', '--debug', '--simulator'],
      asks: (r) => native(r, 'ios') && r.sdk == 'iphonesimulator',
    ),
    'macos' => AcceptRow(
      build: const ['build', 'macos', '--release'],
      asks: (r) => native(r, 'macos'),
      smoke: const [...test, 'macos'],
    ),
    'linux' => AcceptRow(
      build: const ['build', 'linux', '--release'],
      asks: (r) => native(r, 'linux') && r.arch == arch,
      smoke: const [...test, 'linux'],
    ),
    'windows' => AcceptRow(
      build: const ['build', 'windows', '--release'],
      asks: (r) => native(r, 'windows') && r.arch == arch,
      smoke: const [...test, 'windows'],
    ),
    'dart' => AcceptRow(
      build: const [],
      asks: (r) => native(r, os) && r.arch == arch,
      dartProgram: true,
    ),
    'web' => AcceptRow(
      build: const ['build', 'web'],
      asks: (r) => r.os == 'web' && r.asker != '-',
      webSetup: true,
    ),
    _ => null,
  };
}

/// The files of [rows] that [row] asks for, without the Asyncify parts when
/// [asyncify] is false.
Set<String> expectedAssets(
  List<ReleaseRow> rows,
  AcceptRow row, {
  bool asyncify = true,
}) => {
  for (final r in rows)
    if (row.asks(r) && (asyncify || r.asker != 'setup, asyncify: true'))
      r.asset,
};
