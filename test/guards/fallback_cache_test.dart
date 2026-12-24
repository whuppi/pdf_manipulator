// A fallback cache restore never serves a stale build of a path package.
//
// CI restores a cargo target built from another engine revision when the
// exact one is missing, then pins every vendor source's mtime to one past
// instant, which makes cargo trust restored units of path packages. What
// stands between that and a stale binary is the shared rust capability
// (whuppi/ci), which drops what a fallback restore brought before it pins.
// This test runs the capability's own two phases, as CI does, on a small
// cargo workspace laid out like vendor/: it builds version 1, keeps the
// target the way the cache does, moves the sources to version 2, restores,
// runs the phases, and runs the tool. It must print version 2 for the tool and
// for its path dependency. Without the drop the same sequence prints version
// 1, which the test checks too, so the scenario is proven to reproduce the bug
// it guards. It reads nothing cargo keeps in the target folder: only what the
// built program prints.
//
// io-exempt: builds a cargo workspace in a temp folder and runs bash, cargo
// and the shared capability's script.

@TestOn('vm')
library;

import 'dart:io';

import 'package:test/test.dart';

import '../harness/timeouts.dart';

/// The shared capability's script, from the release the workflows pin.
String _rustScript() {
  final root = Process.runSync('bash', ['tool/ci_tool.sh', '--root']);
  if (root.exitCode != 0) fail('tool/ci_tool.sh --root: ${root.stderr}');
  return '${(root.stdout as String).trim()}'
      '/actions/capabilities/rust/rust.sh';
}

/// The vendored forks, as the rows name them.
const _forks =
    'vendor/pdf_oxide vendor/office_oxide vendor/tiny_skia vendor/ttf_parser';

void _write(Directory root, String path, String text) =>
    File('${root.path}/$path')
      ..createSync(recursive: true)
      ..writeAsStringSync(text);

// Like the real bindgen_runner, the tool depends on no other vendored
// crate, so nothing rebuilds it but its own fingerprint being dropped.
String _tool(String version) => 'fn main() { println!("tool $version"); }\n';

String _skia(String version) =>
    'pub fn v() -> &\'static str { "skia $version" }\n';

ProcessResult _run(
  Directory dir,
  String exe,
  List<String> args, {
  Map<String, String>? environment,
}) {
  final r = Process.runSync(
    exe,
    args,
    workingDirectory: dir.path,
    environment: environment,
  );
  if (r.exitCode != 0) {
    fail('$exe ${args.join(' ')} failed in ${dir.path}:\n${r.stderr}');
  }
  return r;
}

void main() {
  test('a fallback restore rebuilds every path package', () {
    final root = Directory.systemTemp.createTempSync('fallback_cache_');
    try {
      _write(root, 'vendor/pdf_oxide/Cargo.toml', '''
[workspace]
members = [".", "tool"]
[package]
name = "pdf_oxide"
version = "0.1.0"
edition = "2021"
[dependencies]
tiny-skia = { path = "../tiny_skia" }
''');
      _write(
        root,
        'vendor/pdf_oxide/src/lib.rs',
        'pub fn v() -> &\'static str { tiny_skia::v() }\n',
      );
      // The engine's own binary covers the path-dependency chain.
      _write(
        root,
        'vendor/pdf_oxide/src/main.rs',
        'fn main() { println!("engine, {}", pdf_oxide::v()); }\n',
      );
      _write(root, 'vendor/pdf_oxide/tool/Cargo.toml', '''
[package]
name = "bindgen_runner"
version = "0.1.0"
edition = "2021"
''');
      _write(root, 'vendor/pdf_oxide/tool/src/main.rs', _tool('v1'));
      _write(root, 'vendor/office_oxide/Cargo.toml', '''
[workspace]
[package]
name = "office_oxide"
version = "0.1.0"
edition = "2021"
''');
      _write(root, 'vendor/office_oxide/src/lib.rs', '');
      _write(root, 'vendor/tiny_skia/Cargo.toml', '''
[workspace]
[package]
name = "tiny-skia"
version = "0.1.0"
edition = "2021"
''');
      _write(root, 'vendor/tiny_skia/src/lib.rs', _skia('v1'));
      _write(root, 'vendor/ttf_parser/Cargo.toml', '''
[workspace]
[package]
name = "ttf-parser"
version = "0.1.0"
edition = "2021"
''');
      _write(root, 'vendor/ttf_parser/src/lib.rs', '');

      final engine = Directory('${root.path}/vendor/pdf_oxide');
      final target = Directory('${engine.path}/target');
      final saved = '${root.path}/saved.tar';
      _run(engine, 'cargo', ['generate-lockfile', '-q', '--offline']);
      _run(engine, 'cargo', ['build', '-q', '--workspace', '--offline']);
      // The cache archive keeps the mtimes it was saved with.
      _run(root, 'tar', ['-cf', saved, 'vendor/pdf_oxide/target']);
      sleep(const Duration(seconds: 1));
      _write(root, 'vendor/pdf_oxide/tool/src/main.rs', _tool('v2'));
      _write(root, 'vendor/tiny_skia/src/lib.rs', _skia('v2'));

      void restore() {
        target.deleteSync(recursive: true);
        _run(root, 'tar', ['-xf', saved]);
      }

      final script = _rustScript();
      void phase(String name) => _run(
        root,
        'bash',
        [script, name],
        environment: {
          'INPUTS_VENDOR_PATHS': _forks,
          'INPUTS_VENDOR_ROOT': 'vendor',
        },
      );

      String run(String package) =>
          (_run(engine, 'cargo', [
                    'run',
                    '-q',
                    '--offline',
                    '-p',
                    package,
                  ]).stdout
                  as String)
              .trim();
      String both() => '${run('bindgen_runner')} | ${run('pdf_oxide')}';

      restore();
      phase('pin-mtimes');
      expect(
        both(),
        'tool v1 | engine, skia v1',
        reason: 'without the drop the scenario serves the stale build',
      );

      restore();
      phase('drop-path-packages');
      phase('pin-mtimes');
      expect(both(), 'tool v2 | engine, skia v2');
    } finally {
      root.deleteSync(recursive: true);
    }
  }, timeout: t(8));
}
