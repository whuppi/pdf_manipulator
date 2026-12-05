// The guards run before any fixture is generated (CI's Guards job never makes
// them; only the ops runs do), so no file a guard loads may import
// test/fixtures/generated/, directly or through another test file. A guard
// that does passes on a machine that happens to hold the fixtures and fails
// to load in CI.
//
// io-exempt: the import-graph wall reads test/ from disk.

@TestOn('vm')
library;

import 'dart:io';

import 'package:test/test.dart';

import 'source_scan.dart';

final _import = RegExp(
  r'''^\s*(?:import|export|part)\s+['"]([^'"]+)['"]''',
  multiLine: true,
);

/// The files [path] imports, exports or parts by a relative path, resolved
/// against its folder. `package:` and `dart:` imports are not followed: they
/// never reach test/.
List<String> relativeImports(String path, String source) => [
  for (final m in _import.allMatches(stripComments(source)))
    if (!m[1]!.contains(':')) File(path).parent.uri.resolve(m[1]!).toFilePath(),
];

/// Each chain of imports from a file in [roots] to a file under
/// [forbidden], read through [read], as `a -> b -> c`.
List<String> chainsInto(
  Iterable<String> roots,
  String forbidden,
  String? Function(String path) read,
) {
  final found = <String>[];
  for (final root in roots) {
    final from = <String, String?>{root: null};
    final queue = [root];
    while (queue.isNotEmpty) {
      final path = queue.removeAt(0);
      if (path.contains(forbidden)) {
        final chain = <String>[path];
        for (var at = from[path]; at != null; at = from[at]) {
          chain.insert(0, at);
        }
        found.add(chain.join(' -> '));
        break;
      }
      final source = read(path);
      if (source == null) continue;
      for (final next in relativeImports(path, source)) {
        if (from.containsKey(next)) continue;
        from[next] = path;
        queue.add(next);
      }
    }
  }
  return found;
}

String _relative(String path) => path.startsWith(Directory.current.path)
    ? path.substring(Directory.current.path.length + 1)
    : path;

void main() {
  test('no guard reaches test/fixtures/generated/', () {
    final roots = [
      for (final f in Directory('test/guards').listSync(recursive: true))
        if (f is File && f.path.endsWith('.dart')) f.absolute.path,
    ];
    final chains = chainsInto(roots, '/test/fixtures/generated/', (path) {
      final file = File(path);
      return file.existsSync() ? file.readAsStringSync() : null;
    });
    expect(
      [for (final c in chains) c.split(' -> ').map(_relative).join(' -> ')],
      isEmpty,
      reason:
          'the guards run without generated fixtures: move what the guard '
          'needs into a file that imports none',
    );
  });

  group('the wall sees a violation', () {
    final files = {
      '/r/test/guards/a_test.dart': "import '../ops/battery.dart';\n",
      '/r/test/ops/battery.dart':
          "import 'package:x/x.dart';\n"
          "import '../fixtures/generated/fixtures.dart';\n",
      '/r/test/guards/b_test.dart': "import 'source_scan.dart';\n",
      '/r/test/guards/source_scan.dart': '',
      '/r/test/guards/c_test.dart':
          "// import '../fixtures/generated/fixtures.dart';\n",
    };

    test('a guard that reaches the fixtures through another file', () {
      expect(
        chainsInto(
          ['/r/test/guards/a_test.dart'],
          '/test/fixtures/generated/',
          (p) => files[p],
        ),
        [
          [
            '/r/test/guards/a_test.dart',
            '/r/test/ops/battery.dart',
            '/r/test/fixtures/generated/fixtures.dart',
          ].join(' -> '),
        ],
      );
    });

    test('a guard that does not, and one that names them in a comment', () {
      expect(
        chainsInto(
          ['/r/test/guards/b_test.dart', '/r/test/guards/c_test.dart'],
          '/test/fixtures/generated/',
          (p) => files[p],
        ),
        isEmpty,
      );
    });
  });
}
