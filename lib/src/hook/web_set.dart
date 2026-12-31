// The web asset set of one app, in the folder setup owns
// (`<app>/web/pdf_manipulator/`): staged beside the live files, switched in
// one run with the manifest last, and recorded in pdf_manipulator_setup.json.
//
// The record is what tells a second run that nothing changed, `--check` what
// is installed, and a later run which files setup wrote (so it can remove the
// ones it no longer writes, and say so when it replaces one that was edited).

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'asset_hashes.dart';
import 'build_constants.dart';
import 'resolver.dart';
import 'wasm_parts.dart';

/// The record beside the assets of what setup installed.
const setupRecordFile = 'pdf_manipulator_setup.json';

/// The ending of a file that is not switched in yet. A killed run leaves such
/// files behind; the next run removes them.
const _stagedSuffix = '.setup-tmp';

/// Names older versions of setup wrote into the folder that this one does not:
/// the engine under its earlier name, whole and cut into parts, and the earlier
/// workers. The list is exact, so no file of the app's own is ever taken for
/// one of them.
const _writtenByEarlierVersions = {
  // old web file names: start
  'pdf_oxide.js',
  'pdf_oxide_manifest.json',
  'pdf_oxide_bg.wasm',
  'pdf_oxide_bg.0.wasm',
  'pdf_oxide_bg.1.wasm',
  'pdf_oxide_asyncify_bg.0.wasm',
  'pdf_oxide_asyncify_bg.1.wasm',
  // old web file names: end
  'coordinator.js',
  'worker.js',
  'lane_worker.js',
};

/// What one setup run installed, and from which configuration.
class WebSetRecord {
  /// A record of [files] (name to SHA-256) built for this configuration.
  const WebSetRecord({
    required this.version,
    required this.features,
    required this.build,
    required this.asyncify,
    this.files = const {},
  });

  /// The record in [dir], or null when there is none or it cannot be read.
  static WebSetRecord? read(Directory dir) {
    try {
      final json =
          jsonDecode(File(p.join(dir.path, setupRecordFile)).readAsStringSync())
              as Map<String, dynamic>;
      return WebSetRecord(
        version: json['version'] as String,
        features: json['features'] as String,
        build: json['build'] as String,
        asyncify: json['asyncify'] as bool,
        files: Map<String, String>.from(json['files'] as Map),
      );
    } on Object {
      return null;
    }
  }

  /// The package version the files came from.
  final String version;

  /// The engine features the wasm was built with.
  final String features;

  /// The `build:` mode.
  final String build;

  /// Whether the Asyncify engine was asked for.
  final bool asyncify;

  /// File name (with `/` for a subfolder) to SHA-256.
  final Map<String, String> files;

  /// The same configuration with [files].
  WebSetRecord withFiles(Map<String, String> files) => WebSetRecord(
    version: version,
    features: features,
    build: build,
    asyncify: asyncify,
    files: files,
  );

  String _encode() =>
      '${const JsonEncoder.withIndent('  ').convert({'version': version, 'features': features, 'build': build, 'asyncify': asyncify, 'files': files})}\n';
}

/// The files of one run, staged beside the live ones until [commit].
class StagedWebSet {
  /// A set over [dir], created when missing. What a killed run staged and
  /// never switched in is removed.
  StagedWebSet(this.dir) {
    dir.createSync(recursive: true);
    for (final file
        in dir
            .listSync(recursive: true, followLinks: false)
            .whereType<File>()) {
      if (p.basename(file.path).contains(_stagedSuffix)) file.deleteSync();
    }
  }

  /// The folder the set lives in.
  final Directory dir;

  final _staged = <String>{};
  final _kept = <String>{};

  /// The file as the app has it now.
  File live(String name) => File(p.join(dir.path, name));

  /// Where to write the new [name]; it replaces the live file on [commit].
  File stage(String name) {
    final file = File('${live(name).path}$_stagedSuffix');
    file.parent.createSync(recursive: true);
    _staged.add(name);
    return file;
  }

  /// The live [name] is already what this run installs.
  void keep(String name) => _kept.add(name);

  /// Whether this run replaces any file.
  bool get replaces => _staged.isNotEmpty;

  /// The [name] as it will be after [commit].
  File upcoming(String name) => _staged.contains(name)
      ? File('${live(name).path}$_stagedSuffix')
      : live(name);

  /// Switches the staged files in, the manifest last; then removes the files
  /// setup wrote that this set does not have, and writes [record]. Returns the
  /// number of files that changed.
  Future<int> commit(
    WebSetRecord record, {
    required void Function(String) report,
  }) async {
    final previous = WebSetRecord.read(dir);
    final names = [
      ..._kept.where((n) => n != wasmManifestFile),
      ..._staged.where((n) => n != wasmManifestFile),
      if (_kept.contains(wasmManifestFile) ||
          _staged.contains(wasmManifestFile))
        wasmManifestFile,
    ];
    final hashes = <String, String>{};
    var changed = 0;
    for (final name in names) {
      final hash = await sha256Of(upcoming(name));
      hashes[name] = hash;
      if (!_staged.contains(name)) continue;
      final target = live(name);
      final staged = upcoming(name);
      if (target.existsSync()) {
        final now = await sha256Of(target);
        if (now == hash) {
          staged.deleteSync();
          continue;
        }
        final wrote = previous?.files[name];
        if (wrote != null && wrote != now) {
          report(
            '$name was changed since setup wrote it; replaced with the '
            'version of this package.',
          );
        }
      }
      staged.renameSync(target.path);
      changed++;
    }

    for (final file
        in dir
            .listSync(recursive: true, followLinks: false)
            .whereType<File>()) {
      final name = p.relative(file.path, from: dir.path).replaceAll(r'\', '/');
      if (name == setupRecordFile ||
          hashes.containsKey(name) ||
          p.basename(name).startsWith('.') ||
          p.basename(name).contains(_stagedSuffix)) {
        continue;
      }
      if ((previous?.files.containsKey(name) ?? false) ||
          _writtenByEarlierVersions.contains(name)) {
        file.deleteSync();
        report('removed $name, which an earlier setup wrote.');
      } else {
        report('$name is not a file of setup; left in place.');
      }
    }

    final text = record.withFiles(hashes)._encode();
    final recordFile = File(p.join(dir.path, setupRecordFile));
    if (!recordFile.existsSync() || recordFile.readAsStringSync() != text) {
      File('${recordFile.path}$_stagedSuffix')
        ..writeAsStringSync(text)
        ..renameSync(recordFile.path);
    }
    return changed;
  }

  /// Removes what is still staged: after a failure the live files are as they
  /// were.
  void discard() {
    for (final name in _staged) {
      final file = File('${live(name).path}$_stagedSuffix');
      if (file.existsSync()) file.deleteSync();
    }
  }
}

/// Every name the set of [manifest] holds: its parts and the manifest, the
/// other outputs of the wasm build, and the hand-written files.
List<String> webSetNames(BuildConstants constants, WasmManifest manifest) => [
  ...manifest.files,
  wasmManifestFile,
  for (final name in constants.webAssets.keys)
    if (!name.endsWith('.wasm') && name != wasmManifestFile) name,
];

/// Why the files in [dir] are not the set [want] describes, one line each;
/// empty when they are. Reads only.
///
/// [custom] is a set built from source, which no pinned hash covers. A version
/// of 0.0.0 is a source checkout, where a change of the engine's source
/// cannot be seen.
Future<List<String>> webSetProblems({
  required Directory dir,
  required WebSetRecord want,
  required bool custom,
  required BuildConstants constants,
  required Uri packageRoot,
}) async {
  final installed = WebSetRecord.read(dir);
  if (installed == null) {
    return ['${dir.path} holds no set installed by this version of setup.'];
  }
  final differs = <String, (Object, Object)>{
    'the package version': (installed.version, want.version),
    'the engine features': (installed.features, want.features),
    'build:': (installed.build, want.build),
    'asyncify:': (installed.asyncify, want.asyncify),
  };
  final problems = <String>[
    for (final MapEntry(:key, value: (had, asked)) in differs.entries)
      if (had != asked)
        'Installed with $key $had, the app now asks for $asked.',
  ];
  if (problems.isNotEmpty) return problems;

  final WasmManifest manifest;
  try {
    manifest = WasmManifest.load(dir);
  } on Object {
    return ['$wasmManifestFile is missing or not a manifest.'];
  }
  if (manifest.modules.containsKey(asyncifyWasmModule) != want.asyncify) {
    problems.add(
      '$wasmManifestFile does not match asyncify: ${want.asyncify}.',
    );
  }
  problems.addAll(verifyWasmParts(dir, manifest));
  for (final name in webSetNames(constants, manifest)) {
    final file = File(p.join(dir.path, name));
    if (!file.existsSync()) {
      problems.add('$name is missing.');
      continue;
    }
    final hash = await sha256Of(file);
    final pinned = custom || (!want.asyncify && name == wasmManifestFile)
        ? null
        : assetHashes[constants.webAssets[name]];
    final source = constants.wasmBuildOutputs.contains(name)
        ? null
        : File.fromUri(packageRoot.resolve('web_assets/$name'));
    if (hash != installed.files[name]) {
      problems.add('$name was changed since setup wrote it.');
    } else if ((pinned != null && hash != pinned) ||
        (source != null &&
            source.existsSync() &&
            hash != await sha256Of(source))) {
      problems.add('$name is not the file of this version.');
    }
  }
  for (final file
      in dir.listSync(recursive: true, followLinks: false).whereType<File>()) {
    final name = p.relative(file.path, from: dir.path).replaceAll(r'\', '/');
    if (_writtenByEarlierVersions.contains(name) &&
        !manifest.files.contains(name)) {
      problems.add('$name was left by an earlier setup.');
    }
  }
  return problems;
}
