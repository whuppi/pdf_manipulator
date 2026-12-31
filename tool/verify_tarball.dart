// Asserts the pub tarball carries every file the compile-from-source
// waterfall needs. Pub's file filtering honors the VENDORED repos' own
// .gitignore files even for git-tracked paths, so an upstream ignore
// rule can silently strip a build-critical file from the published
// archive while the git tag keeps it (that is how 2.2.0 shipped without
// vendor/pdf_oxide/Cargo.lock — issue #171). The dry-run reproduces the
// release filtering locally, so this runs on every `make check`.

import 'dart:io';

/// Every file the tarball must carry for a consumer source build.
/// Grouped by what breaks when it goes missing.
const requiredFiles = [
  // The crate the library is built from, with its lock.
  'engine/Cargo.toml',
  'engine/Cargo.lock',
  'engine/build.rs',
  'engine/src/lib.rs',
  // Engine compile: cargo needs manifest + lock (exact pinned deps);
  // the lock also pins bindgen_runner's wasm-bindgen-cli-support +
  // wasm-opt to the wasm-bindgen version the engine compiles with.
  'vendor/pdf_oxide/Cargo.toml',
  'vendor/pdf_oxide/Cargo.lock',
  'vendor/office_oxide/Cargo.toml',
  'vendor/office_oxide/Cargo.lock',
  'vendor/tiny_skia/Cargo.toml',
  'vendor/tiny_skia/path/Cargo.toml',
  'vendor/ttf_parser/Cargo.toml',
  // Source sentinels — one per vendored crate tree, plus the wasm
  // post-processing runner the web compile `cargo run`s.
  'vendor/pdf_oxide/src/lib.rs',
  'vendor/office_oxide/src/lib.rs',
  'vendor/tiny_skia/src/lib.rs',
  'vendor/tiny_skia/path/src/lib.rs',
  'vendor/ttf_parser/src/lib.rs',
  'vendor/pdf_oxide/bindgen_runner/Cargo.toml',
  'vendor/pdf_oxide/bindgen_runner/src/main.rs',
  // Licences: the notices of everything the binaries are built from, and the
  // licence files of the vendored forks. An upstream ignore rule that strips
  // one would ship the engine source without its licence.
  'LICENSE',
  'NOTICES',
  'vendor/pdf_oxide/LICENSE-MIT',
  'vendor/pdf_oxide/LICENSE-APACHE',
  'vendor/pdf_oxide/NOTICE',
  'vendor/pdf_oxide/src/compliance/fonts/LICENSE-Dingbats',
  'vendor/pdf_oxide/src/compliance/fonts/LICENSE-Liberation',
  // The compressed fonts the engine compiles in, beside their licences.
  'vendor/pdf_oxide/src/compliance/fonts/LiberationMono-Bold.face',
  'vendor/pdf_oxide/src/compliance/fonts/LiberationMono-BoldItalic.face',
  'vendor/pdf_oxide/src/compliance/fonts/LiberationMono-Italic.face',
  'vendor/pdf_oxide/src/compliance/fonts/LiberationMono-Regular.face',
  'vendor/pdf_oxide/src/compliance/fonts/LiberationSans-Bold.face',
  'vendor/pdf_oxide/src/compliance/fonts/LiberationSans-BoldItalic.face',
  'vendor/pdf_oxide/src/compliance/fonts/LiberationSans-Italic.face',
  'vendor/pdf_oxide/src/compliance/fonts/LiberationSans-Regular.face',
  'vendor/pdf_oxide/src/compliance/fonts/LiberationSerif-Bold.face',
  'vendor/pdf_oxide/src/compliance/fonts/LiberationSerif-BoldItalic.face',
  'vendor/pdf_oxide/src/compliance/fonts/LiberationSerif-Italic.face',
  'vendor/pdf_oxide/src/compliance/fonts/LiberationSerif-Regular.face',
  'vendor/pdf_oxide/src/compliance/fonts/PdfManipulatorDingbats-Regular.face',
  'vendor/office_oxide/LICENSE-MIT',
  'vendor/office_oxide/LICENSE-APACHE',
  'vendor/office_oxide/NOTICE',
  'vendor/tiny_skia/LICENSE',
  'vendor/ttf_parser/LICENSE-MIT',
  'vendor/ttf_parser/LICENSE-APACHE',
  // Build config the hooks read.
  'build.json',
  // Hooks + the hand-written web assets.
  'hook/build.dart',
  'hook/link.dart',
  'web_assets/executor_worker.js',
];

/// Folders of the vendored forks no build reads: `.pubignore` leaves them out,
/// and one that comes back makes every consumer download it again.
const absentFolders = [
  'vendor/pdf_oxide/tests',
  'vendor/pdf_oxide/docs',
  'vendor/pdf_oxide/js',
  'vendor/pdf_oxide/csharp',
  'vendor/pdf_oxide/go',
  'vendor/pdf_oxide/php',
  'vendor/pdf_oxide/java',
  'vendor/pdf_oxide/r',
  'vendor/pdf_oxide/elixir',
  'vendor/pdf_oxide/dart',
  'vendor/pdf_oxide/ruby',
  'vendor/pdf_oxide/objc',
  'vendor/pdf_oxide/julia',
  'vendor/pdf_oxide/cpp',
  'vendor/pdf_oxide/zig',
  'vendor/pdf_oxide/swift',
  'vendor/pdf_oxide/python',
  'vendor/pdf_oxide/scala',
  'vendor/pdf_oxide/kotlin',
  'vendor/pdf_oxide/clojure',
  'vendor/pdf_oxide/wasm-pkg',
  'vendor/pdf_oxide/hooks',
  'vendor/pdf_oxide/fuzz',
  'vendor/pdf_oxide/scripts',
  'vendor/pdf_oxide/tools',
  'vendor/pdf_oxide/training',
  'vendor/pdf_oxide/models',
  'vendor/pdf_oxide/include',
  'vendor/office_oxide/tests',
  'vendor/office_oxide/docs',
  'vendor/office_oxide/js',
  'vendor/office_oxide/csharp',
  'vendor/office_oxide/go',
  'vendor/office_oxide/python',
  'vendor/office_oxide/bench_rust',
  'vendor/office_oxide/fuzz',
  'vendor/office_oxide/scripts',
  'vendor/office_oxide/wasm-pkg',
  'vendor/office_oxide/include',
  'vendor/tiny_skia/tests',
  'vendor/tiny_skia/testing-tools',
  'vendor/tiny_skia/examples',
  'vendor/tiny_skia/benches',
  'vendor/ttf_parser/benches',
  'vendor/ttf_parser/tests',
  'vendor/ttf_parser/testing-tools',
  'vendor/ttf_parser/c-api',
  'vendor/ttf_parser/examples',
];

/// The most the compressed archive may weigh, in MB.
const maxArchiveMegabytes = 15;

void main() {
  final result = Process.runSync('dart', ['pub', 'publish', '--dry-run']);
  final output = '${result.stdout}\n${result.stderr}';

  final files = _treeToPaths(output);
  if (files.length < 100) {
    stderr.writeln(
      'verify_tarball: dry-run listed only ${files.length} files — the '
      'listing parse or the dry-run itself failed.\n$output',
    );
    exit(1);
  }

  final missing = requiredFiles.where((f) => !files.contains(f)).toList();
  if (missing.isNotEmpty) {
    stderr.writeln(
      'TARBALL GATE FAIL — build-critical files missing from the pub '
      'archive:\n  ${missing.join('\n  ')}\n'
      'Check the vendored repos\' .gitignore files: pub honors them even '
      'for git-tracked paths.',
    );
    exit(1);
  }
  final present = [
    for (final folder in absentFolders)
      if (files.any((f) => f == folder || f.startsWith('$folder/'))) folder,
  ];
  final size = RegExp(
    r'Total compressed archive size: (<?\d+(?:\.\d+)?) (B|KB|MB|GB)',
  ).firstMatch(output);
  if (size == null) {
    stderr.writeln('verify_tarball: the dry run told no size.\n$output');
    exit(1);
  }
  final megabytes =
      double.parse(size[1]!.replaceFirst('<', '')) *
      switch (size[2]) {
        'GB' => 1024,
        'MB' => 1,
        'KB' => 1 / 1024,
        _ => 0,
      };
  if (present.isNotEmpty || megabytes > maxArchiveMegabytes) {
    stderr.writeln(
      'TARBALL GATE FAIL — the pub archive is ${size[1]} ${size[2]} '
      '(at most $maxArchiveMegabytes MB)'
      '${present.isEmpty ? '' : ' and holds folders no build reads:\n  '
                '${present.join('\n  ')}'}',
    );
    exit(1);
  }
  stdout.writeln(
    'tarball OK — ${files.length} files, all ${requiredFiles.length} '
    'build-critical paths present',
  );
}

/// Reconstructs full paths from `pub publish --dry-run`'s tree listing.
Set<String> _treeToPaths(String output) {
  final entry = RegExp(
    r'^([│ ]*)(?:├──|└──) (.+?)(?: \(<?\d+(?:\.\d+)? .?B\))?$',
  );
  final stack = <String>[];
  final paths = <String>{};
  for (final line in output.split('\n')) {
    final m = entry.firstMatch(line.trimRight());
    if (m == null) continue;
    final depth = m.group(1)!.length ~/ 4;
    if (depth > stack.length) {
      // A depth jump means the listing shape changed — growing a
      // non-nullable list throws anyway, so bail to empty and let the
      // caller's sanity check fail loudly with the raw output.
      return {};
    }
    stack.length = depth;
    stack.add(m.group(2)!);
    paths.add(stack.join('/'));
  }
  return paths;
}
