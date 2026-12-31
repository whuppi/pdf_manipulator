// Setup script for pdf_manipulator.
//
//   dart run pdf_manipulator:setup                         # web (default)
//   dart run pdf_manipulator:setup web                     # the same
//   flutter pub run pdf_manipulator:setup <target>         # android|ios|macos|linux|windows
//   dart run pdf_manipulator:setup --force web             # re-resolve (debugging)
//   dart run pdf_manipulator:setup --check                 # web set current?
//
// Web: resolves WASM + JS into <app>/web/pdf_manipulator/, from any folder of
//   the app. Hash-verified — stale files from a previous version are replaced,
//   all together, and files an earlier setup wrote are removed.
// Native: runs `flutter build <target> --debug` which triggers the build
//   hook and caches the binary in Flutter's shared cache.
// --force: web skips hash check and re-downloads. Native runs
//   `flutter clean` first then rebuilds.
//
// There are no config flags. Engine config (keep, build) lives in the
// app's pubspec under `hooks: user_defines: pdf_manipulator:` — the SAME
// block the native build hook reads. Web reads it here too, so the command
// never changes and there is one place to configure both.
//
// Native targets subprocess `flutter build`, so run them with
// `flutter pub run`. The web target needs no Flutter: a plain Dart web app
// runs `dart run pdf_manipulator:setup`.

import 'dart:io';
import 'dart:isolate';

import 'package:package_config/package_config.dart';
import 'package:path/path.dart' as p;

import '../hook/build.dart' as build;
import 'package:pdf_manipulator/src/hook/app_root.dart';
import 'package:pdf_manipulator/src/hook/build_constants.dart';
import 'package:pdf_manipulator/src/hook/keep_plan.dart';
import 'package:pdf_manipulator/src/hook/log_sink.dart';
import 'package:pdf_manipulator/src/hook/pdf_config.dart';
import 'package:pdf_manipulator/src/hook/resolver.dart';
import 'package:pdf_manipulator/src/hook/user_defines.dart';
import 'package:pdf_manipulator/src/hook/web_set.dart';
import 'package:pdf_manipulator/src/keep/capabilities.dart' show PdfConfigError;
import 'package:pdf_manipulator/src/setup_command.dart';

const _help =
    '''
Usage: $setupCommand [--force | --check] [target]

Targets:
  (default)        web
  web              Download/compile WASM + JS (auto stale detection)
  android          Build + cache native binary for Android
  ios              Build + cache native binary for iOS
  macos            Build + cache native binary for macOS
  linux            Build + cache native binary for Linux
  windows          Build + cache native binary for Windows

A native target runs a flutter build: $setupFallbackCommand <target>

Options:
  --force          Re-resolve target (ignore cache / clean rebuild)
  --check          Web only, writes nothing: exit 1 unless the installed web
                   assets are what this version and pubspec would install
  -h, --help       Show this help

Engine config is read from your pubspec.yaml — the same keys for web and
native, so this command never needs flags:

  hooks:
    user_defines:
      pdf_manipulator:
        keep: [render]   # or `keep: auto` to scan your app's source;
                         # absent = every capability
        build: speed     # speed (default) | size | debug
        asyncify: false  # true also provides the Asyncify engine (web only)

Native targets pick this block up automatically during `flutter build`.
''';

const Map<String, List<String>> _nativeBuildArgs = {
  'android': ['apk', '--debug'],
  'ios': ['ios', '--debug', '--no-codesign'],
  'macos': ['macos', '--debug'],
  'linux': ['linux', '--debug'],
  'windows': ['windows', '--debug'],
};

const _flags = ['--force', '--check', '-h', '--help'];

void main(List<String> args) async {
  // A mistyped flag that was skipped would install where it meant to look.
  final unknown = args.where(
    (a) => a.startsWith('-') && a != '--' && !_flags.contains(a),
  );
  if (unknown.isNotEmpty) {
    stderr.writeln('Error: unknown flag "${unknown.first}".');
    stderr.writeln('Valid: ${_flags.join(', ')}');
    exit(1);
  }

  if (args.contains('-h') || args.contains('--help')) {
    stdout.writeln(_help);
    return;
  }

  writeWarningsToStderr();
  final force = args.contains('--force');
  final check = args.contains('--check');
  final targets = args.where((a) => !a.startsWith('-')).toList();

  if (targets.isEmpty) {
    targets.add('web');
  }

  for (final target in targets) {
    if (target != 'web' && !_nativeBuildArgs.containsKey(target)) {
      stderr.writeln('Error: unknown target "$target".');
      stderr.writeln('Valid: web, ${_nativeBuildArgs.keys.join(', ')}');
      exit(1);
    }
    if (check && (target != 'web' || force)) {
      stderr.writeln(
        'Error: --check reads the web assets only; it takes no '
        'other target and no --force.',
      );
      exit(1);
    }
  }

  for (final target in targets) {
    if (target == 'web') {
      await _setupWeb(force: force, check: check);
    } else {
      await _setupNative(target, force);
    }
  }
}

// ── Web ───────────────────────────────────────────────────────────

Future<void> _setupWeb({required bool force, required bool check}) async {
  // The VM knows whose package resolution is running this command, and that
  // answer sits inside the app's own `.dart_tool/` — the same anchor the build
  // hook derives from, so web and native read one pubspec. NOT
  // Directory.current: run from a subfolder, the app's pubspec is not there,
  // which silently reads as "no config at all".
  final packageConfigUri = await Isolate.packageConfig;
  final resolutionRoot = packageConfigUri == null
      ? null
      : appRootFromDartTool(packageConfigUri);
  if (packageConfigUri == null || resolutionRoot == null) {
    stderr.writeln(
      'Error: could not locate your app from this command. Run it from '
      'inside your project ($setupCommand).',
    );
    exit(1);
  }

  final config = await loadPackageConfigUri(packageConfigUri);
  final pkg = config.packages
      .where((p) => p.name == 'pdf_manipulator')
      .firstOrNull;
  if (pkg == null) {
    stderr.writeln('Error: pdf_manipulator not in pubspec.yaml.');
    exit(1);
  }

  final appDir = appDirHolding(
    'web',
    from: Directory.current.path,
    resolutionRoot: resolutionRoot,
  );
  if (appDir == null) {
    stderr.writeln(
      'Error: $resolutionRoot has no web/ folder, so there is no web app to '
      'set up. Create one with `flutter create --platforms web .`, or run '
      'this command from the folder of your web app.',
    );
    exit(1);
  }

  final packageRoot = pkg.root;
  final version = readVersion(packageRoot);
  final constants = BuildConstants.load(packageRoot);

  // Read + validate the app's `hooks: user_defines: pdf_manipulator:` block
  // through the SAME parser the native hook uses — keep/detector/build are
  // honored identically for web and native. Web reads the pubspec directly,
  // so it also rejects unknown keys (a typo, a stranded option).
  final PdfManipulatorConfig cfg;
  try {
    cfg = PdfManipulatorConfig.parse(
      readPdfManipulatorUserDefines(resolutionRoot),
    );
  } on PdfConfigError catch (e) {
    stderr.writeln('Error: ${e.message}');
    exit(1);
  }

  // `keep: [...]` (explicit) or `keep: auto` (scan this app's source) —
  // resolveKeepPlan runs the SAME logic the native hook does, failing closed
  // to the full binary when the source can't be resolved.
  final plan = await resolveKeepPlan(
    keep: cfg.keep,
    detector: cfg.detector,
    defaultFeatures: constants.wasmFeatures,
    appRootCandidate: resolutionRoot,
    scanDirs: cfg.scanDirs,
  );

  final destDir = Directory(p.join(appDir, 'web', 'pdf_manipulator'));
  if (check) {
    final problems = await webSetProblems(
      dir: destDir,
      want: WebSetRecord(
        version: version,
        features: plan.features,
        build: cfg.build.wire,
        asyncify: cfg.asyncify,
      ),
      custom: plan.isCustom || !cfg.build.isDefault,
      constants: constants,
      packageRoot: packageRoot,
    );
    if (problems.isEmpty) {
      stdout.writeln('Web assets in ${destDir.path} are current (v$version).');
      return;
    }
    for (final problem in problems) {
      stderr.writeln(problem);
    }
    stderr.writeln('Run: $setupCommand');
    exit(1);
  }

  stdout.writeln('=== Web assets (v$version) ===');
  if (plan.deferToLink) {
    // record-use trims in the native link hook, which web has no equivalent
    // of — so web stays on the full binary. Explicit `keep: [...]` works on web.
    stdout.writeln(
      'detector record-use is native-only; web keeps the FULL binary. '
      'Use `keep: [...]` to shrink the web engine.',
    );
  }
  if (!cfg.build.isDefault) {
    stdout.writeln('build: ${cfg.build.wire} (compiles from source)');
  }
  if (plan.isCustom) {
    stdout.writeln('keep: features [${plan.features}]');
  }
  if (cfg.asyncify) {
    stdout.writeln('asyncify: also providing the Asyncify engine');
  }
  final int count;
  try {
    count = await build.resolveWeb(
      wasmFeaturesOverride: plan.isCustom ? plan.features : null,
      packageRoot: packageRoot,
      version: version,
      destDir: destDir,
      buildDir: Directory(
        p.join(resolutionRoot, '.dart_tool', 'pdf_manipulator'),
      ),
      force: force,
      engineBuild: cfg.build,
      asyncify: cfg.asyncify,
    );
  } on StateError catch (e) {
    stderr.writeln('Error: ${e.message}');
    exit(1);
  }
  stdout.writeln(
    count > 0
        ? '$count file(s) installed to ${destDir.path}/'
        : 'All web assets up to date.',
  );
}

// ── Native ────────────────────────────────────────────────────────

// 'flutter' on PATH is safe here — this script runs via
// `flutter pub run`, so the invoking flutter (bare or FVM)
// adds itself to PATH for child processes.
Future<void> _setupNative(String target, bool force) async {
  final buildArgs = _nativeBuildArgs[target]!;
  // `flutter build` and `flutter clean` belong to the app, not to whatever
  // folder of it the user stands in.
  final uri = await Isolate.packageConfig;
  final resolutionRoot = uri == null ? null : appRootFromDartTool(uri);
  final appDir =
      (resolutionRoot == null
          ? null
          : appDirHolding(
              target,
              from: Directory.current.path,
              resolutionRoot: resolutionRoot,
            )) ??
      Directory.current.path;

  stdout.writeln('=== Native ($target) ===');

  if (force) {
    stdout.writeln('  flutter clean');
    final clean = await _flutter(['clean'], appDir);
    if (clean != 0) {
      stderr.writeln('  Clean failed (exit $clean).');
      exit(clean);
    }
  }

  stdout.writeln('  flutter build ${buildArgs.join(' ')}');
  final exitCode = await _flutter(['build', ...buildArgs], appDir);
  if (exitCode != 0) {
    stderr.writeln('  Build failed (exit $exitCode).');
    exit(exitCode);
  }
  stdout.writeln('  Native binary cached for $target.');
}

/// Runs flutter in [dir]. On Windows `flutter` is a batch file, which only a
/// shell starts.
Future<int> _flutter(List<String> args, String dir) async {
  final process = await Process.start(
    'flutter',
    args,
    workingDirectory: dir,
    runInShell: Platform.isWindows,
    mode: ProcessStartMode.inheritStdio,
  );
  return process.exitCode;
}
