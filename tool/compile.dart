// compile.dart — compile pdf_oxide for any target (CI + local dev).
//
//   dart tool/compile.dart macos        macOS arm64 + x64
//   dart tool/compile.dart ios          iOS device + simulators
//   dart tool/compile.dart linux        Linux x64 + arm64 (zig, glibc floor)
//   dart tool/compile.dart android      Android arm64 + arm + x64
//   dart tool/compile.dart windows      Windows x64 (+ arm64 on MSVC)
//   dart tool/compile.dart wasm         WASM + bindgen_runner, cut into the parts
//                                       and manifest of web_assets/ (with
//                                       COMPILE_OUTPUT_DIR, the Asyncify wasm too)
//   dart tool/compile.dart wasm-asyncify  the Asyncify twin of web_assets/'s wasm,
//                                       cut the same way
//   dart tool/compile.dart native       Auto-detect what this host builds
//   dart tool/compile.dart all          native + wasm
//   dart tool/compile.dart --features [native|wasm]   print feature flags
//
// This drives the SAME compile core the consumer build hook uses —
// `compileEngineForTarget` / `compileWasmEngine` in engine_compiler.dart.
// The hook compiles the one target Flutter asks for; this loops the
// release matrix. One cargo path, two callers (issue #183 follow-up).
//
// Feature sets come from build.json; PDF_FEATURES_NATIVE / _WASM override
// them. Output goes to COMPILE_OUTPUT_DIR (release pipeline) or
// build_output/. Run from the package root.

import 'dart:io';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import 'package:pdf_manipulator/src/hook/build_constants.dart';
import 'package:pdf_manipulator/src/hook/engine_compiler.dart';
import 'package:pdf_manipulator/src/hook/wasm_parts.dart';

final Uri _pkgRoot = Directory.current.uri;

/// One native compile target: Rust triple, output subdir key, library file.
class CompileTarget {
  /// A target built to `<out>/<key>/<lib>`.
  const CompileTarget(this.triple, this.key, this.lib);
  final String triple;
  final String key;
  final String lib;
}

const _dylib = 'libpdf_manipulator_engine.dylib';
const _so = 'libpdf_manipulator_engine.so';
const _dll = 'pdf_manipulator_engine.dll';

const _macos = [
  CompileTarget('aarch64-apple-darwin', 'macos-arm64', _dylib),
  CompileTarget('x86_64-apple-darwin', 'macos-x64', _dylib),
];
const _ios = [
  CompileTarget('aarch64-apple-ios', 'ios-arm64', _dylib),
  CompileTarget('aarch64-apple-ios-sim', 'ios-sim-arm64', _dylib),
  CompileTarget('x86_64-apple-ios', 'ios-sim-x64', _dylib),
];
const _linuxX64 = CompileTarget('x86_64-unknown-linux-gnu', 'linux-x64', _so);
const _linuxArm64 = CompileTarget(
  'aarch64-unknown-linux-gnu',
  'linux-arm64',
  _so,
);
const _android = [
  CompileTarget('aarch64-linux-android', 'android-arm64', _so),
  CompileTarget('armv7-linux-androideabi', 'android-arm', _so),
  CompileTarget('x86_64-linux-android', 'android-x64', _so),
];

const _windows = [
  CompileTarget('x86_64-pc-windows-msvc', 'windows-x64', _dll),
  CompileTarget('aarch64-pc-windows-msvc', 'windows-arm64', _dll),
];

/// The x64 library of a Windows cross build from another host.
const _windowsGnu = CompileTarget('x86_64-pc-windows-gnu', 'windows-x64', _dll);

/// Every native library a release holds. tool/release_assets.tsv lists them.
const compileTargets = [
  ..._macos,
  ..._ios,
  _linuxX64,
  _linuxArm64,
  ..._android,
  ..._windows,
];

Future<void> main(List<String> args) async {
  // --features prints ONLY the feature string on stdout (the Makefile
  // captures it); keep logging off this path.
  if (args.isNotEmpty && args.first == '--features') {
    final c = BuildConstants.load(_pkgRoot);
    switch (args.length > 1 ? args[1] : 'all') {
      case 'native':
        stdout.writeln(_nativeFeatures(c));
      case 'wasm':
        stdout.writeln(_wasmFeatures(c));
      default:
        stdout.writeln('NATIVE=${_nativeFeatures(c)}');
        stdout.writeln('WASM=${_wasmFeatures(c)}');
    }
    return;
  }

  Logger.root.onRecord.listen((r) => stderr.writeln(r.message));

  final mode = args.isEmpty ? 'native' : args.first;
  switch (mode) {
    case 'macos':
      // One architecture where the second argument names it, else both.
      final only = args.length > 1 ? args[1] : '';
      final targets = _macos.where(
        (t) => only.isEmpty || t.key == 'macos-$only',
      );
      if (targets.isEmpty) throw ArgumentError('no macOS target macos-$only');
      await _compileAll(targets.toList());
    case 'ios':
      await _compileAll(_ios);
    case 'linux':
      await _doLinux();
    case 'linux-probe':
      await _doLinuxProbe(args.length > 1 ? args[1] : '');
    case 'android':
      await _doAndroid();
    case 'windows':
      await _doWindows();
    case 'wasm':
      await _doWasm();
    case 'web-whole':
      // Prints `whole` when web_assets/ holds the normal module and every part
      // its manifest lists, at the listed size and hash.
      _printWhole();
    case 'web-take':
      // Copies both modules of a set `setup` wrote (args[1]) into web_assets/,
      // and fails unless what arrived is whole.
      _takeWebModules(Directory(args[1]));
    case 'wasm-asyncify':
      await _doWasmAsyncify();
    case 'native':
      await _doNative();
    case 'all':
      await _doNative();
      await _doWasm();
    default:
      stderr.writeln(
        'usage: dart tool/compile.dart '
        '{macos|ios|linux|linux-probe <arm64|x64>|android|windows|wasm|'
        'wasm-asyncify|native|all|--features [native|wasm]}',
      );
      exit(1);
  }
}

String _nativeFeatures(BuildConstants c) =>
    Platform.environment['PDF_FEATURES_NATIVE'] ?? c.nativeFeatures;
String _wasmFeatures(BuildConstants c) =>
    Platform.environment['PDF_FEATURES_WASM'] ?? c.wasmFeatures;

/// Output base: COMPILE_OUTPUT_DIR (release pipeline) or build_output/.
String _outBase() {
  final env = Platform.environment['COMPILE_OUTPUT_DIR'];
  final base = (env != null && env.isNotEmpty)
      ? (p.isAbsolute(env) ? env : p.join(p.fromUri(_pkgRoot), env))
      : p.join(p.fromUri(_pkgRoot), 'build_output');
  Directory(base).createSync(recursive: true);
  return base;
}

/// Compiles one native target through the shared core and drops the
/// library under the output base as `<key>/<lib>`.
Future<void> _compileOne(
  CompileTarget t, {
  Map<String, String> environment = const {},
  String? glibc,
  // With test-support the engine also holds the op that panics it, for
  // tool/linux_unwind; such a library goes to a folder of its own.
  bool probe = false,
}) async {
  final c = BuildConstants.load(_pkgRoot);
  final key = probe ? '${t.key}-probe' : t.key;
  final outFile = File(p.join(_outBase(), key, t.lib));
  stderr.writeln('=== Native: ${t.triple} ===');
  await compileEngineForTarget(
    packageRoot: _pkgRoot,
    crateName: c.crate,
    targetTriple: t.triple,
    features: probe ? '${_nativeFeatures(c)},test-support' : _nativeFeatures(c),
    // One shared build dir so cargo caches across the whole matrix.
    targetDir: p.fromUri(_pkgRoot.resolve(engineTargetDir)),
    libFileName: t.lib,
    outFile: outFile,
    environment: environment,
    glibc: glibc,
  );
  // Print the produced size (the old bash driver did `du -h` per target) —
  // handy when eyeballing a release matrix for an unexpectedly large binary.
  stderr.writeln('  → ${outFile.path} (${outFile.lengthSync()} bytes)');
}

Future<void> _compileAll(List<CompileTarget> targets) async {
  for (final t in targets) {
    await _compileOne(t);
  }
}

/// Both Linux libraries, linked by zig against the glibc floor, so that they
/// load on systems older than the one that builds them.
Future<void> _doLinux() async {
  final toolchain = _zigToolchain();
  for (final t in const [_linuxX64, _linuxArm64]) {
    await _compileOne(
      t,
      environment: toolchain.environment,
      glibc: toolchain.glibc,
    );
  }
}

Future<void> _doLinuxProbe(String arch) async {
  final target = switch (arch) {
    'x64' => _linuxX64,
    'arm64' => _linuxArm64,
    _ => throw StateError('linux-probe needs x64 or arm64, got "$arch"'),
  };
  final toolchain = _zigToolchain();
  await _compileOne(
    target,
    environment: toolchain.environment,
    glibc: toolchain.glibc,
    probe: true,
  );
}

Future<void> _doAndroid() async {
  for (final t in _android) {
    final env = androidLinkerEnvFromNdkHome(t.triple);
    if (env.isEmpty) {
      // On CI a missing NDK must fail loudly — a silent skip ships zero
      // Android binaries while the job exits 0, leaving consumers with
      // download 404s.
      if (Platform.environment['CI'] != null) {
        throw StateError(
          'Android NDK not found (set ANDROID_NDK_HOME). Cannot compile '
          '${t.triple}.',
        );
      }
      stderr.writeln('  ⚠ Skipping ${t.triple} (no Android NDK found)');
      continue;
    }
    await _compileOne(t, environment: env);
  }
}

Future<void> _doWindows() async {
  if (Platform.isWindows) {
    await _compileAll(_windows);
  } else if (_has('x86_64-w64-mingw32-gcc')) {
    await _compileOne(_windowsGnu);
  } else {
    stderr.writeln('⚠ Windows cross-compile not available on this host');
  }
}

/// Auto-detect what this host can build. Local-dev convenience; CI calls
/// the explicit target commands.
Future<void> _doNative() async {
  if (Platform.isMacOS) {
    await _compileAll(_macos);
    await _compileAll(_ios);
  }
  if (Platform.isLinux) {
    await _doLinux();
  }
  if (_has('x86_64-w64-mingw32-gcc')) {
    await _compileOne(_windowsGnu);
  } else if (Platform.isWindows) {
    await _doWindows();
  }
  if (androidLinkerEnvFromNdkHome(_android.first.triple).isNotEmpty) {
    await _doAndroid();
  }
}

Future<void> _doWasm() async {
  final c = BuildConstants.load(_pkgRoot);
  final webAssets = Directory.fromUri(_pkgRoot.resolve('web_assets'));
  stderr.writeln('=== WASM: compile + bindgen + cut ===');
  await buildWasmParts(
    packageRoot: _pkgRoot,
    features: _wasmFeatures(c),
    outDir: webAssets,
  );
  _reportWasm(webAssets);

  // Release pipeline mirrors the outputs into COMPILE_OUTPUT_DIR/wasm, the
  // Asyncify module among them.
  final rel = Platform.environment['COMPILE_OUTPUT_DIR'];
  if (rel != null && rel.isNotEmpty) {
    await _doWasmAsyncify();
    final base = p.isAbsolute(rel) ? rel : p.join(p.fromUri(_pkgRoot), rel);
    final wasmOut = Directory(p.join(base, 'wasm'))
      ..createSync(recursive: true);
    final manifest = WasmManifest.load(webAssets);
    for (final f in [
      'pdf_manipulator_engine.js',
      wasmManifestFile,
      ...manifest.files,
    ]) {
      File(p.join(webAssets.path, f)).copySync(p.join(wasmOut.path, f));
    }
    // The shipped faces go flat: a release asset is a file name, and the
    // asset name in build.json says which web path it is installed to.
    for (final name in shippedFaceNames(c)) {
      File(
        p.join(webAssets.path, name),
      ).copySync(p.join(wasmOut.path, p.basename(name)));
    }
    _checkWasm(wasmOut, c);
    stderr.writeln('Copied to ${wasmOut.path}');
  }
}

/// Builds the Asyncify module from the normal one in `web_assets/` and cuts it
/// beside it.
Future<void> _doWasmAsyncify() async {
  final webAssets = Directory.fromUri(_pkgRoot.resolve('web_assets'));
  if (!WasmManifest.loadOrEmpty(
    webAssets,
  ).modules.containsKey(normalWasmModule)) {
    await _doWasm();
  }
  stderr.writeln('=== WASM: asyncify ===');
  await buildAsyncifyParts(packageRoot: _pkgRoot, dir: webAssets);
  _reportWasm(webAssets);
}

/// Whether [dir] holds the normal module and every part its manifest lists, at
/// the listed size and hash.
bool _isWhole(Directory dir) {
  final manifest = WasmManifest.loadOrEmpty(dir);
  return manifest.modules.containsKey(normalWasmModule) &&
      verifyWasmParts(dir, manifest).isEmpty;
}

void _printWhole() {
  if (_isWhole(Directory.fromUri(_pkgRoot.resolve('web_assets')))) {
    stdout.writeln('whole');
  }
}

void _takeWebModules(Directory from) {
  final webAssets = Directory.fromUri(_pkgRoot.resolve('web_assets'));
  final manifest = WasmManifest.load(from);
  if (!manifest.modules.containsKey(asyncifyWasmModule)) {
    throw StateError('${from.path} holds no $asyncifyWasmModule');
  }
  for (final name in [wasmManifestFile, ...manifest.files]) {
    File(p.join(from.path, name)).copySync(p.join(webAssets.path, name));
  }
  if (!_isWhole(webAssets)) {
    throw StateError('the modules copied from ${from.path} are not whole');
  }
  stderr.writeln('web_assets/ now holds the modules of ${from.path}');
}

/// Prints each module's parts, raw and gzip.
void _reportWasm(Directory dir) {
  final manifest = WasmManifest.load(dir);
  for (final MapEntry(:key, :value) in manifest.modules.entries) {
    stderr.writeln(
      '$key: ${value.bytes} bytes (gzip '
      '${gzipBytesOf(joinWasmParts(dir, value))}) in ${value.parts.length} '
      'parts: ${[for (final part in value.parts) part.bytes].join(', ')}',
    );
  }
}

/// The release wall: [dir], the wasm a release ships, passes every check of
/// [wasmWallProblems], and the parts it holds are the ones build.json lists
/// for the release.
void _checkWasm(Directory dir, BuildConstants c) {
  final problems = [
    ...wasmWallProblems(dir),
    ...buildJsonPartProblems(dir, c, complete: true),
    ...shippedFaceProblems(dir, c, flat: true),
  ];
  if (problems.isNotEmpty) {
    throw StateError(
      'the wasm of the release fails its wall:\n  ${problems.join('\n  ')}',
    );
  }
}

bool _has(String cmd) {
  try {
    final w = Platform.isWindows ? 'where' : 'which';
    return Process.runSync(w, [cmd]).exitCode == 0;
  } on ProcessException {
    return false;
  }
}

/// The pinned zig and cargo-zigbuild of tool/versions.env, as the environment
/// a build needs, with the glibc they link against. Installs them on CI (the
/// runner is disposable); locally the dev is told the command.
({Map<String, String> environment, String glibc}) _zigToolchain() {
  final versions = File.fromUri(
    _pkgRoot.resolve('tool/versions.env'),
  ).readAsStringSync();
  String pinned(String name) {
    final match = RegExp(
      '^$name="([^"]+)"',
      multiLine: true,
    ).firstMatch(versions);
    if (match == null) throw StateError('tool/versions.env has no $name');
    return match[1]!;
  }

  final tools = p.fromUri(_pkgRoot.resolve('target/tools'));
  final zig = p.join(tools, 'zig-${pinned('ZIG_VERSION')}', 'zig');
  final zigbuildDir = p.join(
    tools,
    'cargo-zigbuild-${pinned('CARGO_ZIGBUILD_VERSION')}',
  );
  if (!File(zig).existsSync() ||
      !File(p.join(zigbuildDir, 'cargo-zigbuild')).existsSync()) {
    if (Platform.environment['CI'] == null) {
      throw StateError(
        'The Linux libraries are linked with zig and cargo-zigbuild.\n'
        '  bash tool/zig/install.sh',
      );
    }
    final r = Process.runSync('bash', ['tool/zig/install.sh']);
    if (r.exitCode != 0) {
      throw StateError('tool/zig/install.sh failed:\n${r.stdout}${r.stderr}');
    }
  }
  final path = rustEnvironment()['PATH'];
  return (
    environment: {
      'PATH': path == null ? zigbuildDir : '$zigbuildDir:$path',
      'CARGO_ZIGBUILD_ZIG_PATH': zig,
    },
    glibc: pinned('LINUX_GLIBC_FLOOR'),
  );
}
