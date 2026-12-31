// Rust out of reach for one acceptance build.
//
// On CI (CI set) the toolchain folders are moved aside and moved back, also on
// failure: nothing on the machine can find cargo. On a desk they stay, since
// other work builds with them; the build gets an empty HOME and CARGO_HOME and
// a PATH without Rust instead. That form is weaker: a tool that knows an
// absolute path to cargo still finds it, and Xcode gives its build steps the
// real HOME (CARGO_HOME still holds). The receipts, which must all say
// "download", close that gap for the files of the package. On both, a build
// hook of the copied app asserts from inside the hook's own environment that
// cargo, rustc and rustup are not found.

import 'dart:io';

import 'package:path/path.dart' as p;

const _tools = ['cargo', 'rustc', 'rustup'];

/// The folders a toolchain sits in: the ones under the home folder, or where
/// CARGO_HOME and RUSTUP_HOME of [env] put them.
List<Directory> toolchainFolders(Map<String, String> env) {
  final home = env[Platform.isWindows ? 'USERPROFILE' : 'HOME'];
  return [
    for (final path in [
      env['CARGO_HOME'] ?? (home == null ? null : p.join(home, '.cargo')),
      env['RUSTUP_HOME'] ?? (home == null ? null : p.join(home, '.rustup')),
    ])
      if (path != null && Directory(path).existsSync()) Directory(path),
  ];
}

/// Where each of cargo, rustc and rustup is found in [env], by name: on its
/// PATH, and in CARGO_HOME, or the home folder's `.cargo` when that is unset,
/// the places the package's build looks.
List<String> foundTools(Map<String, String> env) {
  final home = env[Platform.isWindows ? 'USERPROFILE' : 'HOME'];
  final folders = [
    ...?env['PATH']?.split(Platform.isWindows ? ';' : ':'),
    if (env['CARGO_HOME'] case final cargo?)
      p.join(cargo, 'bin')
    else if (home != null)
      p.join(home, '.cargo', 'bin'),
  ];
  final suffixes = Platform.isWindows ? ['.exe', '.cmd', '.bat'] : [''];
  return [
    for (final folder in folders)
      for (final tool in _tools)
        for (final suffix in suffixes)
          if (folder.isNotEmpty &&
              File(p.join(folder, '$tool$suffix')).existsSync())
            p.join(folder, '$tool$suffix'),
  ];
}

/// The environment of an acceptance build on a desk: [parent] with an empty
/// HOME and Rust's homes under [work], and a PATH of [path] alone.
Map<String, String> deskEnvironment(
  Map<String, String> parent,
  Directory work,
  List<String> path,
) {
  String empty(String name) =>
      (Directory(p.join(work.path, name))..createSync(recursive: true)).path;
  final home = parent['HOME']!;
  return {
    ...parent,
    'HOME': empty('home'),
    'CARGO_HOME': empty('cargo-home'),
    'RUSTUP_HOME': empty('rustup-home'),
    'PATH': path.join(':'),
    // Flutter's setting of the SDK is in the home folder.
    if (parent['ANDROID_HOME'] == null)
      for (final sdk in ['Library/Android/sdk', 'Android/Sdk'])
        if (Directory(p.join(home, sdk)).existsSync())
          'ANDROID_HOME': p.join(home, sdk),
    // Real caches, so that the builds need no second download of them.
    'PUB_CACHE': parent['PUB_CACHE'] ?? p.join(home, '.pub-cache'),
    'GRADLE_USER_HOME': parent['GRADLE_USER_HOME'] ?? p.join(home, '.gradle'),
  };
}

/// Moves the toolchain folders aside, and returns what puts them back.
void Function() moveToolchains(Map<String, String> env) {
  final moved = <(Directory, String)>[];
  void restore() {
    for (final (folder, aside) in moved.reversed) {
      Directory(aside).renameSync(folder.path);
    }
    moved.clear();
  }

  try {
    for (final folder in toolchainFolders(env)) {
      final aside = '${folder.path}.accept-aside';
      folder.renameSync(aside);
      moved.add((folder, aside));
    }
  } on Object {
    restore();
    rethrow;
  }
  return restore;
}

/// The build hook the copy of the example gets: it fails the build when it
/// finds Rust, and leaves a proof that it ran.
const absenceHook = r"""
// Written by the acceptance run: Rust must not be found from inside a hook.
import 'dart:io';

import 'package:hooks/hooks.dart';

void main(List<String> args) => build(args, (input, output) async {
  final env = Platform.environment;
  final home = env[Platform.isWindows ? 'USERPROFILE' : 'HOME'];
  final folders = [
    ...?env['PATH']?.split(Platform.isWindows ? ';' : ':'),
    if (env['CARGO_HOME'] case final cargo?)
      '$cargo/bin'
    else if (home != null)
      '$home/.cargo/bin',
  ];
  final found = [
    for (final folder in folders)
      for (final tool in ['cargo', 'rustc', 'rustup'])
        for (final suffix in Platform.isWindows ? ['.exe', '.cmd', '.bat'] : [''])
          if (folder.isNotEmpty && File('$folder/$tool$suffix').existsSync())
            '$folder/$tool$suffix',
  ];
  if (found.isNotEmpty) {
    throw StateError('Rust must be absent, but a build hook finds $found');
  }
  File.fromUri(
    input.outputDirectoryShared.resolve('rust_absent.txt'),
  ).writeAsStringSync('cargo, rustc and rustup were not found\n');
});
""";
