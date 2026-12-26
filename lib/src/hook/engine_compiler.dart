// Everything needed to turn a hook's CodeConfig into a compiled engine:
// the CodeConfig → target mappings and the cargo invocation itself.
// Shared by hook/build.dart (default + scan-trimmed builds) and
// hook/link.dart (RecordUse-trimmed release builds) — ONE compile path,
// two callers. Change compile behavior here, never in a hook.

import 'dart:convert';
import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import 'package:pdf_manipulator/src/hook/asyncify_list.dart';
import 'package:pdf_manipulator/src/hook/engine_build.dart';
import 'package:pdf_manipulator/src/hook/wasm_parts.dart';

final _log = Logger('pdf_manipulator:engine_compiler');

/// Rust target triple for [code]'s OS + architecture.
String targetTripleFor(CodeConfig code) {
  if (code.targetOS == OS.iOS &&
      code.targetArchitecture == Architecture.arm64 &&
      code.iOS.targetSdk == IOSSdk.iPhoneSimulator) {
    return 'aarch64-apple-ios-sim';
  }
  return switch ((code.targetOS, code.targetArchitecture)) {
    (OS.android, Architecture.arm) => 'armv7-linux-androideabi',
    (OS.android, Architecture.arm64) => 'aarch64-linux-android',
    (OS.android, Architecture.ia32) => 'i686-linux-android',
    (OS.android, Architecture.x64) => 'x86_64-linux-android',
    (OS.iOS, Architecture.arm64) => 'aarch64-apple-ios',
    (OS.iOS, Architecture.x64) => 'x86_64-apple-ios',
    (OS.linux, Architecture.arm64) => 'aarch64-unknown-linux-gnu',
    (OS.linux, Architecture.x64) => 'x86_64-unknown-linux-gnu',
    (OS.macOS, Architecture.arm64) => 'aarch64-apple-darwin',
    (OS.macOS, Architecture.x64) => 'x86_64-apple-darwin',
    (OS.windows, Architecture.arm64) => 'aarch64-pc-windows-msvc',
    (OS.windows, Architecture.x64) => 'x86_64-pc-windows-msvc',
    (_, _) => throw UnsupportedError(
      'Unsupported: ${code.targetOS} ${code.targetArchitecture}',
    ),
  };
}

/// GitHub Release asset key for [code]'s OS + architecture.
String targetKeyFor(CodeConfig code) {
  if (code.targetOS == OS.iOS &&
      code.targetArchitecture == Architecture.arm64 &&
      code.iOS.targetSdk == IOSSdk.iPhoneSimulator) {
    return 'ios-sim-arm64';
  }
  return switch ((code.targetOS, code.targetArchitecture)) {
    (OS.android, Architecture.arm) => 'android-arm',
    (OS.android, Architecture.arm64) => 'android-arm64',
    (OS.android, Architecture.ia32) => 'android-x86',
    (OS.android, Architecture.x64) => 'android-x64',
    (OS.iOS, Architecture.arm64) => 'ios-arm64',
    (OS.iOS, Architecture.x64) => 'ios-sim-x64',
    (OS.linux, Architecture.arm64) => 'linux-arm64',
    (OS.linux, Architecture.x64) => 'linux-x64',
    (OS.macOS, Architecture.arm64) => 'macos-arm64',
    (OS.macOS, Architecture.x64) => 'macos-x64',
    (OS.windows, Architecture.arm64) => 'windows-arm64',
    (OS.windows, Architecture.x64) => 'windows-x64',
    (_, _) => throw UnsupportedError(
      'Unsupported: ${code.targetOS} ${code.targetArchitecture}',
    ),
  };
}

/// The release asset the hook downloads for [targetKey]'s [libFileName].
String releaseAssetName(String targetKey, String libFileName) =>
    '$targetKey-$libFileName';

/// The [LinkMode] to give Flutter. A release holds dynamic libraries only, so
/// a mere preference for a static one is met with the dynamic library when the
/// [defaultEngine] is asked for: a static one would be built from source.
LinkMode linkModeFor(CodeConfig code, {bool defaultEngine = true}) {
  return switch (code.linkModePreference) {
    LinkModePreference.static => StaticLinking(),
    LinkModePreference.preferStatic when !defaultEngine => StaticLinking(),
    _ => DynamicLoadingBundled(),
  };
}

/// What the hook makes of [code]: the link mode it gives Flutter, the file it
/// writes for that, and the release asset it asks for.
({LinkMode linkMode, String libFileName, String assetName}) releaseAssetFor(
  CodeConfig code, {
  required String crate,
  bool defaultEngine = true,
}) {
  final linkMode = linkModeFor(code, defaultEngine: defaultEngine);
  final libFileName = code.targetOS.libraryFileName(crate, linkMode);
  return (
    linkMode: linkMode,
    libFileName: libFileName,
    assetName: releaseAssetName(targetKeyFor(code), libFileName),
  );
}

/// Cargo environment for Android cross-compiles: points cargo's linker at
/// the NDK clang driver Flutter provides. Empty for every other target.
Map<String, String> androidLinkerEnv(CodeConfig code, String targetTriple) {
  if (code.targetOS != OS.android) return const {};
  final cc = code.cCompiler;
  if (cc == null) return const {};

  final compilerDir = p.dirname(p.fromUri(cc.compiler));
  final ndkTriple = targetTriple == 'armv7-linux-androideabi'
      ? 'armv7a-linux-androideabi'
      : targetTriple;
  // The NDK per-API clang driver is a `.cmd` batch wrapper on Windows
  // hosts (e.g. aarch64-linux-android21-clang.cmd); passing the bare name
  // makes cargo fail with "could not exec the linker ... program not
  // found". Append the host executable extension so Android cross-compiles
  // link from a Windows host as well as Linux/macOS. Platform.isWindows
  // here is the BUILD host (which runs cargo), not the Android target.
  final clangExt = Platform.isWindows ? '.cmd' : '';
  final linker = p.join(compilerDir, '${ndkTriple}21-clang$clangExt');
  final ar = p.join(compilerDir, 'llvm-ar');
  final envKey =
      'CARGO_TARGET_${targetTriple.toUpperCase().replaceAll('-', '_')}';
  _log.info('NDK linker: $linker');
  return {'${envKey}_LINKER': linker, '${envKey}_AR': ar};
}

/// Cargo environment for an iOS dylib, device or simulator: it runs on the
/// oldest iOS the package supports, names itself `@rpath/...`, and leaves room
/// in its header for the longer name Flutter gives it with
/// `install_name_tool`. Empty for every other target.
Map<String, String> iosLinkerEnv(String targetTriple) {
  if (!targetTriple.contains('-apple-ios')) return const {};
  final envKey = targetTriple.toUpperCase().replaceAll('-', '_');
  return {
    'IPHONEOS_DEPLOYMENT_TARGET': '13.0',
    'CARGO_TARGET_${envKey}_RUSTFLAGS':
        '-C link-arg=-Wl,-headerpad_max_install_names '
        '-C link-arg=-Wl,-install_name,@rpath/libpdf_manipulator_engine.dylib',
  };
}

/// [base], this process's environment by default, with rustup's `bin` folder
/// added to `PATH` when no cargo is on it: a build that Xcode or Android
/// Studio starts has a short `PATH` that leaves out the folder rustup installs
/// into.
Map<String, String> rustEnvironment([Map<String, String>? base]) {
  final env = <String, String>{...base ?? Platform.environment};
  if (_onPath('cargo', env) != null) return env;
  final home = env[Platform.isWindows ? 'USERPROFILE' : 'HOME'];
  final cargoHome =
      env['CARGO_HOME'] ?? (home == null ? null : p.join(home, '.cargo'));
  if (cargoHome == null) return env;
  final key = _pathKey(env);
  final bin = p.join(cargoHome, 'bin');
  final path = env[key];
  env[key] = path == null ? bin : '$path${Platform.isWindows ? ';' : ':'}$bin';
  return env;
}

/// The full path of [tool] on [env]'s `PATH`, else its bare name: a child
/// process is looked up on this process's `PATH`, not on [env]'s.
String rustTool(String tool, Map<String, String> env) =>
    _onPath(tool, env) ?? tool;

/// Windows spells the variable `Path`.
String _pathKey(Map<String, String> env) =>
    env.keys.firstWhere((k) => k.toUpperCase() == 'PATH', orElse: () => 'PATH');

String? _onPath(String tool, Map<String, String> env) {
  final name = Platform.isWindows ? '$tool.exe' : tool;
  final separator = Platform.isWindows ? ';' : ':';
  for (final dir in (env[_pathKey(env)] ?? '').split(separator)) {
    if (dir.isEmpty) continue;
    final file = p.join(dir, name);
    if (File(file).existsSync()) return file;
  }
  return null;
}

/// The toolchain a source build needs, named with the pinned version when
/// there is one.
String _rustNeeded(Uri packageRoot) {
  final version = requiredRustVersion(packageRoot);
  return version == null ? 'Rust' : 'Rust $version or newer';
}

/// What the hook says before it compiles a release, which happens only when
/// the prebuilt [assetName] of [version] is not used. [missing] says the
/// release holds none; otherwise the download failed, and the line before this
/// one says why.
String sourceBuildNotice(
  Uri packageRoot,
  String assetName,
  String version, {
  required bool missing,
}) =>
    '${missing ? 'pdf_manipulator: no prebuilt $assetName for v$version, so it is' : 'pdf_manipulator: without the prebuilt $assetName of v$version, the engine is'} '
    'compiled from source now, which takes several minutes and needs '
    '${_rustNeeded(packageRoot)} (https://rustup.rs).';

/// What [code] asked for, in words: `ios arm64 iphoneos, link mode dynamic`.
String askWords(CodeConfig code) =>
    '${code.targetOS.name} ${code.targetArchitecture.name}'
    '${code.targetOS == OS.iOS ? ' ${code.iOS.targetSdk.type}' : ''}, '
    'link mode ${code.linkModePreference.name}';

/// Why the build of [code] compiles: the release holds no file for it
/// ([missing]), the release's file was refused for having no pinned hash
/// ([unpinned]), the download of [assetName] failed for [failure], the app asks
/// for a library of its own ([custom]), or [version] is a source checkout.
String sourceBuildReason(
  CodeConfig code, {
  required String assetName,
  required String version,
  required bool custom,
  bool missing = false,
  bool unpinned = false,
  String? failure,
}) {
  final why = custom
      ? 'This app sets `keep` or `build` in its pubspec, which asks for a '
            'library of its own: no release holds one.'
      : version == '0.0.0'
      ? 'This is a source checkout (version 0.0.0), which has no release to '
            'download from.'
      : missing
      ? 'The release v$version holds no $assetName.'
      : unpinned
      ? 'The file $assetName of release v$version was refused: no hash is '
            'pinned for it.'
      : 'The download of $assetName from release v$version failed: $failure.';
  return 'Asked for ${askWords(code)}. $why';
}

/// What the build says when it must compile and no cargo is found, after
/// [because], which says why it must compile.
String missingRustMessage(Uri packageRoot, {String? because}) {
  final install = Platform.isWindows
      ? 'winget install Rustlang.Rustup'
      : "curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh";
  return '${because == null ? '' : '$because\n\nSo '}'
      "pdf_manipulator's PDF engine must be compiled from source, which "
      'needs ${_rustNeeded(packageRoot)}, but no cargo '
      'was found, neither on PATH nor in the rustup folder.\n'
      '\n'
      'Install it, then build again:\n'
      '    $install';
}

/// Ensures the Rust target [targetTriple] is installed. Probes rustc's
/// target-libdir first — a target installed by ANY toolchain manager
/// (rustup, distro package, nix) has one — and only falls back to
/// rustup when it exists; a rustup-less toolchain missing the target
/// gets instructions instead of "rustup: command not found".
void ensureRustTarget(String targetTriple) {
  try {
    // target-libdir prints the WOULD-BE path (exit 0) even for
    // uninstalled targets — only the directory existing proves it.
    final env = rustEnvironment();
    final probe = Process.runSync(rustTool('rustc', env), [
      '--print',
      'target-libdir',
      '--target',
      targetTriple,
    ], environment: env);
    final libdir = (probe.stdout as String).trim();
    if (probe.exitCode == 0 &&
        libdir.isNotEmpty &&
        Directory(libdir).existsSync()) {
      return;
    }
  } on ProcessException {
    // rustc missing entirely — the cargo probe above (or below at the
    // call site) already produced the install-Rust instruction.
  }
  final ProcessResult add;
  try {
    _log.info('installing Rust target: $targetTriple');
    final env = rustEnvironment();
    add = Process.runSync(rustTool('rustup', env), [
      'target',
      'add',
      targetTriple,
    ], environment: env);
  } on ProcessException {
    throw StateError(
      'Rust target $targetTriple is not installed and rustup is not '
      'available to add it. Install the target through your Rust '
      "toolchain's own manager, or install rustup: https://rustup.rs",
    );
  }
  if (add.exitCode != 0) {
    throw StateError(
      'rustup target add $targetTriple failed (exit ${add.exitCode}).\n'
      'stderr: ${add.stderr}',
    );
  }
}

/// Strips Xcode Developer PATH injections that break cargo on macOS.
/// Mutates [env]; a no-op on other platforms. Every cargo invocation in
/// the hooks routes its environment through here.
void stripXcodeFromPath(Map<String, String> env) {
  // Prefer a caller-supplied PATH — filtering must not clobber it with
  // the host's.
  final hostPath = env['PATH'] ?? Platform.environment['PATH'];
  if (Platform.isMacOS && hostPath != null) {
    env['PATH'] = hostPath
        .split(':')
        .where((e) => !e.contains('Contents/Developer/'))
        .join(':');
  }
}

/// The engine's pinned Rust version, read from the single source of
/// truth for every version pin: `tool/versions.env`'s `RUST_VERSION`.
/// CI installs exactly this and the gate below enforces it, so one line
/// drives both. Returns null if the file or key is absent (the caller
/// keeps going rather than block on a parse quirk).
String? requiredRustVersion(Uri packageRoot) {
  final env = File.fromUri(packageRoot.resolve('tool/versions.env'));
  if (!env.existsSync()) return null;
  final m = RegExp(
    r'^\s*RUST_VERSION\s*=\s*"?([^"\s]+)"?',
    multiLine: true,
  ).firstMatch(env.readAsStringSync());
  return m?.group(1);
}

/// Checks the installed cargo against the pinned [requiredRustVersion]:
///   below → throw (a too-old cargo can't even parse the engine's
///     manifests — the failure would otherwise be a cryptic
///     `feature edition2024 is required` from deep in cargo; issue #183);
///   equal → proceed silently (the pinned, CI-tested version);
///   above → proceed with a warning (newer Rust almost always works, but
///     this build isn't the pinned config, so a surprising Rust change
///     has an explanation).
/// No-op if cargo or the pin can't be read — those are handled at the
/// compile call itself.
void ensureCargoVersion(Uri packageRoot, {Map<String, String>? environment}) {
  final required = requiredRustVersion(packageRoot);
  if (required == null) return;

  final env = rustEnvironment(environment);
  final cargo = rustTool('cargo', env);
  final ProcessResult probe;
  try {
    probe = Process.runSync(cargo, ['--version'], environment: env);
  } on ProcessException {
    return; // absence is reported by the compile step's own check
  }
  if (probe.exitCode != 0) return;

  // "cargo 1.84.0 (66221abde 2024-11-19)" → 1.84.0. Match the "cargo <semver>"
  // token directly rather than a fixed word index, so a prefix line (e.g. a
  // cargo deprecation warning ahead of the version) can't shift the parse.
  final versionMatch = RegExp(
    r'cargo\s+(\d+\.\d+\.\d+)',
  ).firstMatch(probe.stdout as String);
  if (versionMatch == null) return;
  final detected = versionMatch.group(1)!;
  final cmp = compareRustToPin(detected, required);
  if (cmp == null) return;
  if (cmp < 0) {
    throw StateError(
      "pdf_manipulator's PDF engine needs Rust $required or newer, but "
      '$cargo is $detected.\n'
      '\n'
      'Run this, then build again:\n'
      '    rustup default $required',
    );
  }
  if (cmp > 0) {
    _log.warning(
      'Rust $detected is newer than $required, the version this engine is '
      'built and tested with — it should work. If a Rust change ever breaks '
      'the build, switch to the tested version and build again:\n'
      '    rustup toolchain install $required && rustup default $required',
    );
  }
}

/// Below zero when the Rust [detected] is older than the [pin], zero when it
/// is the pin's release, above zero when newer; null when either does not
/// parse. The pin names a release, `1.93`, and every patch of it, `1.93.1`,
/// is that release, so only as many fields as the pin has are compared.
int? compareRustToPin(String detected, String pin) {
  final have = _semver(detected);
  final want = _semver(pin);
  if (have == null || want == null) return null;
  return _cmpSemver(have.take(want.length).toList(), want);
}

List<int>? _semver(String v) {
  final parts = v.split('.');
  final out = <int>[];
  for (final p in parts) {
    final n = int.tryParse(RegExp(r'^\d+').firstMatch(p)?.group(0) ?? '');
    if (n == null) return null;
    out.add(n);
  }
  return out.isEmpty ? null : out;
}

int _cmpSemver(List<int> a, List<int> b) {
  for (var i = 0; i < a.length || i < b.length; i++) {
    final x = i < a.length ? a[i] : 0;
    final y = i < b.length ? b[i] : 0;
    if (x != y) return x - y;
  }
  return 0;
}

/// Android cross-compile linker env resolved from `ANDROID_NDK_HOME` (or
/// the newest NDK an Android Studio install left under macOS's default
/// path) — for callers WITHOUT a Flutter `BuildInput` (the standalone CI
/// compile driver). The consumer build hook uses [androidLinkerEnv]
/// instead, which reads the exact NDK path Flutter provides. Both produce
/// the same `CARGO_TARGET_<triple>_LINKER` shape, so they feed the one
/// [compileEngineForTarget] core identically. Returns empty when no NDK
/// is found (the cargo build then fails with a clear linker error).
Map<String, String> androidLinkerEnvFromNdkHome(String targetTriple) {
  final ndkHome =
      Platform.environment['ANDROID_NDK_HOME'] ??
      _latestVersionSubdir(
        '${Platform.environment['HOME']}/Library/Android/sdk/ndk',
      );
  if (ndkHome == null) return const {};

  final prebuilt = p.join(ndkHome, 'toolchains', 'llvm', 'prebuilt');
  String? hostDir;
  for (final h in ['darwin-x86_64', 'linux-x86_64']) {
    if (Directory(p.join(prebuilt, h)).existsSync()) {
      hostDir = p.join(prebuilt, h);
      break;
    }
  }
  if (hostDir == null) return const {};

  final clangPrefix = targetTriple == 'armv7-linux-androideabi'
      ? 'armv7a-linux-androideabi'
      : targetTriple;
  final base =
      'CARGO_TARGET_${targetTriple.toUpperCase().replaceAll('-', '_')}';
  return {
    '${base}_LINKER': p.join(hostDir, 'bin', '${clangPrefix}21-clang'),
    // Point cargo's archiver at the NDK's llvm-ar (same bin/ as the linker),
    // matching androidLinkerEnv. Without it, cargo falls back to the host ar
    // for intermediate .rlib archives, which need not be Android-compatible.
    '${base}_AR': p.join(hostDir, 'bin', 'llvm-ar'),
  };
}

/// Newest version-named subdirectory of [base] (e.g. an NDK dir), or null.
/// Sorts by dotted numeric fields so 25.1.2 beats 9.0.0.
String? _latestVersionSubdir(String base) {
  final dir = Directory(base);
  if (!dir.existsSync()) return null;
  final names = dir
      .listSync()
      .whereType<Directory>()
      .map((d) => p.basename(d.path))
      .where((n) => RegExp(r'^\d').hasMatch(n))
      .toList();
  if (names.isEmpty) return null;
  names.sort((a, b) {
    final av = _semver(a) ?? const [0];
    final bv = _semver(b) ?? const [0];
    return _cmpSemver(av, bv);
  });
  return p.join(base, names.last);
}

/// Builds the web assets of the engine into [outDir]: `pdf_manipulator_engine.js`, and the
/// parts and manifest of the normal wasm, with [asyncify] those of the
/// Asyncify wasm too, and the shipped faces in `fonts/`. The whole modules exist only in a temp folder for the
/// time of the build. Any Asyncify module [outDir] held is gone unless
/// [asyncify] builds it again, because it is a function of the normal one.
Future<void> buildWasmParts({
  required Uri packageRoot,
  required String features,
  required Directory outDir,
  EngineBuild build = EngineBuild.speed,
  bool asyncify = false,
  String? targetDir,
}) async {
  final whole = Directory.systemTemp.createTempSync('pdf_manipulator_wasm_');
  try {
    await compileWasmEngine(
      packageRoot: packageRoot,
      features: features,
      outDir: whole,
      build: build,
      asyncify: asyncify,
      targetDir: targetDir,
    );
    outDir.createSync(recursive: true);
    File(
      p.join(whole.path, 'pdf_manipulator_engine.js'),
    ).copySync(p.join(outDir.path, 'pdf_manipulator_engine.js'));
    removeWasmModule(outDir, asyncifyWasmModule);
    writeWasmParts(
      wasm: File(p.join(whole.path, '$normalWasmModule.wasm')),
      module: normalWasmModule,
      outDir: outDir,
    );
    writeShippedFaces(packageRoot: packageRoot, outDir: outDir);
    if (asyncify) {
      writeWasmParts(
        wasm: File(p.join(whole.path, '$asyncifyWasmModule.wasm')),
        module: asyncifyWasmModule,
        outDir: outDir,
      );
    }
  } finally {
    whole.deleteSync(recursive: true);
  }
}

/// Builds the Asyncify module from the normal one the parts in [dir] hold and
/// cuts it into [dir] beside them. Returns the Asyncify module's entry.
Future<WasmModule> buildAsyncifyParts({
  required Uri packageRoot,
  required Directory dir,
  EngineBuild build = EngineBuild.speed,
  String? targetDir,
}) async {
  final normal = WasmManifest.load(dir).modules[normalWasmModule];
  if (normal == null) {
    throw StateError('${dir.path} holds no $normalWasmModule to instrument');
  }
  final whole = Directory.systemTemp.createTempSync('pdf_manipulator_wasm_');
  try {
    final input = File(p.join(whole.path, '$normalWasmModule.wasm'))
      ..writeAsBytesSync(joinWasmParts(dir, normal));
    final out = File(p.join(whole.path, '$asyncifyWasmModule.wasm'));
    await buildAsyncifyWasm(
      packageRoot: packageRoot,
      wasm: input,
      out: out,
      build: build,
      targetDir: targetDir,
    );
    return writeWasmParts(
      wasm: out,
      module: asyncifyWasmModule,
      outDir: dir,
    ).modules[asyncifyWasmModule]!;
  } finally {
    whole.deleteSync(recursive: true);
  }
}

/// The manifest of the crate the shipped library is built from. It depends on
/// the vendored fork by path.
const engineManifest = 'engine/Cargo.toml';

/// The cargo target folder of a build of a checkout outside the hook: the
/// fork's, so its tests, tools and CI caches share one tree with the engine.
/// `setup` builds under the app instead, since the package is the pub cache.
const engineTargetDir = 'vendor/pdf_oxide/target';

/// Cargo arguments that keep the folders of the machine that builds the engine
/// out of it: panic messages would name them otherwise. rustc applies the last
/// prefix that matches, so the broad folders come first. They go through
/// `--config` so that a folder with a space in its name stays one flag and the
/// per-target flags [iosLinkerEnv] sets still apply.
List<String> remapPathArgs({
  required Uri packageRoot,
  required String targetDir,
  required Map<String, String> environment,
}) {
  final home = environment[Platform.isWindows ? 'USERPROFILE' : 'HOME'];
  final cargoHome =
      environment['CARGO_HOME'] ??
      (home == null ? null : p.join(home, '.cargo'));
  final root = p.normalize(p.fromUri(packageRoot));
  final flags = [
    for (final (from, to) in [
      if (home != null) (home, 'home'),
      if (cargoHome != null) (cargoHome, 'cargo'),
      (targetDir, 'target'),
      (root, 'pdf_manipulator'),
      (p.join(root, 'vendor'), ''),
    ])
      '--remap-path-prefix=$from=$to',
  ];
  return ['--config', "target.'cfg(all())'.rustflags=${jsonEncode(flags)}"];
}

/// Compiles the engine to wasm32 and post-processes it (wasm-bindgen +
/// wasm-opt) via the workspace's `bindgen_runner` crate, writing
/// `pdf_manipulator_engine.js` + `pdf_manipulator_engine_bg.wasm` into [outDir], and with [asyncify]
/// also `pdf_manipulator_engine_asyncify_bg.wasm` ([buildAsyncifyWasm]). [build] sets
/// cargo's release profile and wasm-opt's level for both. These are whole
/// modules, the input of the cut ([buildWasmParts]); never a web asset.
Future<void> compileWasmEngine({
  required Uri packageRoot,
  required String features,
  required Directory outDir,
  EngineBuild build = EngineBuild.speed,
  bool asyncify = false,
  String? targetDir,
}) async {
  ensureCargoVersion(packageRoot);
  final manifest = p.fromUri(packageRoot.resolve(engineManifest));
  // bindgen_runner is a member of the fork's workspace, not of the engine's.
  final forkManifest = p.fromUri(
    packageRoot.resolve('vendor/pdf_oxide/Cargo.toml'),
  );
  final env = <String, String>{...rustEnvironment(), ...build.cargoEnv};
  stripXcodeFromPath(env);
  final cargo = rustTool('cargo', env);

  try {
    Process.runSync(cargo, ['--version'], environment: env);
  } on ProcessException {
    throw StateError(missingRustMessage(packageRoot));
  }
  ensureRustTarget('wasm32-unknown-unknown');
  outDir.createSync(recursive: true);

  _log.info('compiling WASM from source (features: $features)');
  final target = targetDir ?? p.fromUri(packageRoot.resolve(engineTargetDir));
  final compile = await Process.run(cargo, [
    'build',
    '--locked',
    '--manifest-path',
    manifest,
    '--lib',
    '--release',
    '--target',
    'wasm32-unknown-unknown',
    '--target-dir',
    target,
    '--no-default-features',
    '--features',
    features,
    ...remapPathArgs(
      packageRoot: packageRoot,
      targetDir: target,
      environment: env,
    ),
  ], environment: env);
  if (compile.exitCode != 0) {
    throw StateError(
      'WASM engine compile failed (exit ${compile.exitCode}).\n'
      'stderr: ${compile.stderr}',
    );
  }

  // First run also compiles the runner itself (binaryen builds from
  // source — a few minutes once; cargo caches it after).
  final rawWasm = p.join(
    target,
    'wasm32-unknown-unknown',
    'release',
    'pdf_manipulator_engine.wasm',
  );
  final bindgen = await Process.run(cargo, [
    'run',
    '--locked',
    '--manifest-path',
    forkManifest,
    '--target-dir',
    target,
    '--release',
    '-p',
    'bindgen_runner',
    '--',
    ...build.binaryenArgs,
    rawWasm,
    outDir.path,
  ], environment: env);
  if (bindgen.exitCode != 0) {
    throw StateError(
      'WASM post-processing (wasm-bindgen + wasm-opt) failed '
      '(exit ${bindgen.exitCode}).\n'
      'stderr: ${bindgen.stderr}',
    );
  }

  if (asyncify) {
    await buildAsyncifyWasm(
      packageRoot: packageRoot,
      wasm: File(p.join(outDir.path, 'pdf_manipulator_engine_bg.wasm')),
      out: File(p.join(outDir.path, 'pdf_manipulator_engine_asyncify_bg.wasm')),
      build: build,
      targetDir: target,
    );
  }
}

/// Writes to [out] the Asyncify twin of [wasm], the engine wasm
/// `compileWasmEngine` produced: the same module, instrumented to pause at
/// the source read and the sink write and resume later.
///
/// Only the functions that can be on the stack at a pause are instrumented.
/// The list is recomputed from [wasm] here, written to a file beside [out] and
/// checked back against [wasm] before binaryen reads it, so a list that does not
/// belong to this wasm, or that misses a function, stops the build.
Future<void> buildAsyncifyWasm({
  required Uri packageRoot,
  required File wasm,
  required File out,
  EngineBuild build = EngineBuild.speed,
  String? targetDir,
}) async {
  final bytes = wasm.readAsBytesSync();
  final listFile = File('${out.path}.list')
    ..writeAsStringSync(asyncifyList(bytes));
  try {
    verifyAsyncifyList(bytes, listFile.readAsStringSync());
    final env = <String, String>{...rustEnvironment(), ...build.cargoEnv};
    stripXcodeFromPath(env);
    _log.info('instrumenting the pausing call stack (binaryen asyncify)');
    final run = await Process.run(rustTool('cargo', env), [
      'run',
      '--locked',
      '--manifest-path',
      p.fromUri(packageRoot.resolve('vendor/pdf_oxide/Cargo.toml')),
      '--target-dir',
      targetDir ?? p.fromUri(packageRoot.resolve(engineTargetDir)),
      '--release',
      '-p',
      'bindgen_runner',
      '--',
      ...build.binaryenArgs,
      '--asyncify',
      wasm.path,
      out.path,
      listFile.path,
      asyncifyImports(bytes),
    ], environment: env);
    if (run.exitCode != 0) {
      throw StateError(
        'WASM asyncify pass failed (exit ${run.exitCode}).\n'
        'stderr: ${run.stderr}',
      );
    }
  } finally {
    if (listFile.existsSync()) listFile.deleteSync();
  }
}

/// Where the build hook's cargo invocation puts its `target/` dir.
///
/// Default: `<hook output dir>/cargo_target`. The hook must never write
/// into the package root by default — for a pub.dev consumer that root is
/// the pub cache, and a `target/` tree there is both a pollution and, on a
/// read-only cache, a build failure.
///
/// CI overrides this through the file `~/.pdf_manipulator/cargo-target-dir`
/// (one absolute path). Why a file and not an env var: `hooks_runner`
/// strips the environment down to a fixed allowlist before spawning the
/// hook, so no variable of ours reaches this code — but `HOME` /
/// `USERPROFILE` do, and a file under them does. CI points every build
/// path (hook, `tool/compile.dart`, `cargo test`) at ONE directory so
/// cargo's fingerprint — the only thing that can reuse the fat-LTO cdylib —
/// survives across jobs through the cache. The file never exists on a
/// developer or consumer machine; do not create one to "speed up" a local
/// build, the default already reuses artifacts across runs.
String hookCargoTargetDir(
  Uri outputDirectory, {
  Map<String, String>? environment,
}) {
  final env = environment ?? Platform.environment;
  final home = Platform.isWindows ? env['USERPROFILE'] : env['HOME'];
  if (home != null && home.isNotEmpty) {
    final marker = File(p.join(home, '.pdf_manipulator', 'cargo-target-dir'));
    if (marker.existsSync()) {
      final dir = marker.readAsStringSync().trim();
      if (dir.isNotEmpty && p.isAbsolute(dir)) {
        _log.info('cargo target dir overridden by ${marker.path}: $dir');
        // One spelling: the folder is part of the rustc flags, so another
        // spelling of it (`/` on Windows) makes cargo compile everything again.
        return p.normalize(dir);
      }
    }
  }
  return p.join(p.fromUri(outputDirectory), 'cargo_target');
}

/// Compiles the engine crate for [targetTriple] with [features] and copies
/// the produced library to [outFile]. Installs the Rust target when it's
/// missing (fresh CI or formatted laptop).
Future<void> compileEngineForTarget({
  required Uri packageRoot,
  required String crateName,
  required String targetTriple,
  required String features,
  required String targetDir,
  required String libFileName,
  required File outFile,
  Map<String, String> environment = const {},
  // Links with zig against this glibc, the oldest the library then loads on.
  // Needs cargo-zigbuild on `PATH` and zig named by `CARGO_ZIGBUILD_ZIG_PATH`.
  String? glibc,
  // Said when no cargo is found: why this build compiles.
  String? because,
}) async {
  final manifestPath = p.fromUri(packageRoot.resolve(engineManifest));

  _log.info('compiling from source for $targetTriple (features: $features)');

  final env = <String, String>{
    ...rustEnvironment(),
    ...iosLinkerEnv(targetTriple),
    ...environment,
  };
  stripXcodeFromPath(env);
  final cargo = rustTool('cargo', env);

  // A missing toolchain must be a clear instruction, not a raw
  // ProcessException from the first rustup/cargo call.
  try {
    Process.runSync(cargo, ['--version'], environment: env);
  } on ProcessException {
    throw StateError(missingRustMessage(packageRoot, because: because));
  }

  // A too-old cargo can't parse the engine's manifests — fail with an
  // actionable line, not cargo's cryptic edition error (issue #183).
  ensureCargoVersion(packageRoot);

  ensureRustTarget(targetTriple);

  final result = await Process.run(cargo, [
    glibc == null ? 'build' : 'zigbuild',
    // The lock the notices were made from, and never a new one written into the
    // package.
    '--locked',
    '--manifest-path',
    manifestPath,
    '--lib',
    '--release',
    '--target',
    // Cargo drops the suffix from the output folder.
    glibc == null ? targetTriple : '$targetTriple.$glibc',
    '--target-dir',
    targetDir,
    // Symmetric with the WASM path: the features string is authoritative,
    // never cargo's [features] default. Safe because the native features
    // string always seeds from build.json's `native` set, which carries the
    // crate defaults (icc, legacy-crypto) — they are not capabilities, so the
    // keep plan never drops them.
    '--no-default-features',
    '--features',
    features,
    ...remapPathArgs(
      packageRoot: packageRoot,
      targetDir: targetDir,
      environment: env,
    ),
  ], environment: env);

  if (result.exitCode != 0) {
    throw StateError(
      'cargo build failed (exit ${result.exitCode}).\n'
      'stderr: ${result.stderr}\n\n'
      'Ensure Rust is installed: https://rustup.rs\n'
      'Then: rustup target add $targetTriple',
    );
  }

  // Cargo reports on stderr what it rebuilt (and, under CARGO_LOG, why).
  // A silent success hides a cold rebuild behind a warm cache; CI's
  // compile rows are diagnosed from these lines.
  final report = (result.stderr as String).trim();
  if (report.isNotEmpty) {
    _log.info(report);
  }

  final compiled = p.join(
    targetDir,
    targetTriple,
    'release',
    libFileName.replaceAll('-', '_'),
  );

  if (!File(compiled).existsSync()) {
    throw StateError('Compiled library not found at $compiled.');
  }

  outFile.parent.createSync(recursive: true);
  File(compiled).copySync(outFile.path);
  _log.info('compiled → ${outFile.path}');
}
