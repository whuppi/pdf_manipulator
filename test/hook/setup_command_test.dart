// `pdf_manipulator:setup` as a user runs it: the real command in a process of
// its own, against a scratch app and a release served from this machine. The
// package it runs from is a copy of this one whose download address and pinned
// hashes point at that release.

// io-exempt: drives a command line program that writes files.
@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../harness/timeouts.dart';

const _parts = [
  'pdf_manipulator_engine_bg.0.wasm',
  'pdf_manipulator_engine_bg.1.wasm',
];
const _manifest = 'pdf_manipulator_engine_manifest.json';
final _faces = [
  for (final family in ['Mono', 'Sans', 'Serif'])
    for (final style in ['Bold', 'BoldItalic', 'Italic', 'Regular'])
      'fonts/Liberation$family-$style.ttf.br',
  'fonts/PdfManipulatorDingbats-Regular.ttf.br',
];
final _installed = [
  ..._parts,
  _manifest,
  'pdf_manipulator_engine.js',
  'executor_worker.js',
  ..._faces,
];
const _record = 'pdf_manipulator_setup.json';

String _hash(List<int> bytes) => sha256.convert(bytes).toString();

/// The files of one release, by the local name setup installs them under.
Map<String, List<int>> _release(String version) {
  final parts = [
    utf8.encode('first part of the engine of $version'),
    utf8.encode('second part of $version'),
  ];
  Map<String, Object> entry(List<int> bytes, String file) => {
    'file': file,
    'bytes': bytes.length,
    'sha256': _hash(bytes),
  };
  final module = {
    'bytes': parts[0].length + parts[1].length,
    'sha256': _hash([...parts[0], ...parts[1]]),
    'parts': [entry(parts[0], _parts[0]), entry(parts[1], _parts[1])],
  };
  return {
    _parts[0]: parts[0],
    _parts[1]: parts[1],
    _manifest: utf8.encode(jsonEncode({'pdf_manipulator_engine_bg': module})),
    'pdf_manipulator_engine.js': utf8.encode('// glue $version'),
    'executor_worker.js': utf8.encode('// worker $version'),
    for (final face in _faces) face: utf8.encode('$face of $version'),
  };
}

/// Serves releases by the URL path `/v<version>/wasm-<name>`, and stalls or
/// refuses the assets a test names.
class _Releases {
  final Map<String, Map<String, List<int>>> versions = {};
  final Set<String> missing = {};
  String? stall;
  Completer<void> stalled = Completer<void>();
  late final HttpServer server;

  Future<void> start() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final segments = request.uri.pathSegments;
      final asset = segments.last.replaceFirst('wasm-', '');
      // A face is a release asset by its file name, installed under fonts/.
      final name = asset.endsWith('.ttf.br') ? 'fonts/$asset' : asset;
      final bytes = versions[segments.first.substring(1)]?[name];
      final response = request.response;
      if (bytes == null || missing.contains(name)) {
        response.statusCode = 404;
        await response.close();
        return;
      }
      response.contentLength = bytes.length;
      if (name == stall) {
        response.add(bytes.sublist(0, bytes.length ~/ 2));
        await response.flush();
        if (!stalled.isCompleted) stalled.complete();
        return;
      }
      response.add(bytes);
      await response.close();
    });
  }
}

void _copyTree(Directory from, Directory to) {
  for (final file in from.listSync(recursive: true).whereType<File>()) {
    final target = File(
      p.join(to.path, p.relative(file.path, from: from.path)),
    );
    target.parent.createSync(recursive: true);
    file.copySync(target.path);
  }
}

/// A copy of this package, an app that depends on it, and the releases.
class _Scene {
  _Scene(this.root, this.releases);

  final Directory root;
  final _Releases releases;

  Directory get package => Directory(p.join(root.path, 'package'));
  Directory get app => Directory(p.join(root.path, 'app'));
  Directory get web => Directory(p.join(app.path, 'web', 'pdf_manipulator'));

  static Future<_Scene> create() async {
    final temp = Directory.systemTemp.createTempSync('pdfm_setup_');
    final root = Directory(temp.resolveSymbolicLinksSync());
    final releases = _Releases();
    await releases.start();
    final scene = _Scene(root, releases);
    addTearDown(() async {
      await releases.server.close(force: true);
      root.deleteSync(recursive: true);
    });
    final here = Directory.current.path;
    for (final folder in ['lib', 'hook', 'bin']) {
      _copyTree(
        Directory(p.join(here, folder)),
        Directory(p.join(scene.package.path, folder)),
      );
    }
    File(
      p.join(here, 'build.json'),
    ).copySync(p.join(scene.package.path, 'build.json'));
    final constants = File(
      p.join(scene.package.path, 'lib', 'src', 'hook', 'build_constants.dart'),
    );
    const github = r'https://github.com/$repo/releases/download';
    final source = constants.readAsStringSync();
    expect(source, contains(github), reason: 'the copy must not reach GitHub');
    constants.writeAsStringSync(
      source.replaceFirst(github, 'http://127.0.0.1:${releases.server.port}'),
    );
    scene.app.createSync();
    Directory(p.join(scene.app.path, 'web')).createSync();
    Directory(p.join(scene.app.path, 'lib')).createSync();
    scene.pubspec('');
    final configFile = File(p.join(here, '.dart_tool', 'package_config.json'));
    final config =
        jsonDecode(configFile.readAsStringSync()) as Map<String, dynamic>;
    for (final package in config['packages'] as List) {
      final entry = package as Map<String, dynamic>;
      entry['rootUri'] = entry['name'] == 'pdf_manipulator'
          ? scene.package.uri.toString()
          : configFile.uri.resolve(entry['rootUri'] as String).toString();
    }
    File(p.join(scene.app.path, '.dart_tool', 'package_config.json'))
      ..createSync(recursive: true)
      ..writeAsStringSync(jsonEncode(config));
    scene.publish('1.0.0');
    return scene;
  }

  void pubspec(String userDefines) {
    File(
      p.join(app.path, 'pubspec.yaml'),
    ).writeAsStringSync('name: app\n$userDefines');
  }

  /// Makes [version] the package the app resolves.
  void publish(String version) {
    final release = _release(version);
    releases.versions[version] = release;
    File(
      p.join(package.path, 'pubspec.yaml'),
    ).writeAsStringSync('name: pdf_manipulator\nversion: $version\n');
    File(p.join(package.path, 'web_assets', 'executor_worker.js'))
      ..createSync(recursive: true)
      ..writeAsBytesSync(release['executor_worker.js']!);
    File(
      p.join(package.path, 'lib', 'src', 'hook', 'asset_hashes.dart'),
    ).writeAsStringSync(
      'const Map<String, String> assetHashes = {\n'
      '${[for (final e in release.entries) "  'wasm-${p.url.basename(e.key)}': '${_hash(e.value)}',\n"].join()}'
      '};\n',
    );
  }

  Future<Process> start(List<String> args, {String? from, String? path}) =>
      Process.start(
        Platform.resolvedExecutable,
        [
          '--packages=${p.join(app.path, '.dart_tool', 'package_config.json')}',
          p.join(package.path, 'bin', 'setup.dart'),
          ...args,
        ],
        workingDirectory: from ?? app.path,
        environment: path == null ? null : {'PATH': path},
      );

  Future<({int code, String out})> run(
    List<String> args, {
    String? from,
    String? path,
  }) async {
    final process = await start(args, from: from, path: path);
    final out = process.stdout.transform(utf8.decoder).join();
    final err = process.stderr.transform(utf8.decoder).join();
    final code = await process.exitCode;
    return (code: code, out: '${await out}${await err}');
  }

  Future<void> install() async {
    final result = await run(const []);
    expect(result.code, 0, reason: result.out);
  }

  /// Every file under web/ with its bytes and time of writing.
  Map<String, (String, DateTime)> snapshot() {
    final folder = Directory(p.join(app.path, 'web'));
    return {
      for (final file in folder.listSync(recursive: true).whereType<File>())
        p.relative(file.path, from: folder.path): (
          _hash(file.readAsBytesSync()),
          file.lastModifiedSync(),
        ),
    };
  }

  Map<String, String> contents() => {
    for (final entry in snapshot().entries) entry.key: entry.value.$1,
  };

  void expectVersion(String version) {
    final release = _release(version);
    for (final name in _installed) {
      final file = File(p.join(web.path, name));
      expect(file.existsSync(), isTrue, reason: '$name is missing');
      if (name == _manifest) {
        expect(
          jsonDecode(file.readAsStringSync()),
          jsonDecode(utf8.decode(release[name]!)),
          reason: name,
        );
      } else {
        expect(file.readAsBytesSync(), release[name], reason: name);
      }
    }
    expect(
      {
        for (final file in web.listSync(recursive: true).whereType<File>())
          p.relative(file.path, from: web.path).replaceAll(r'\', '/'),
      },
      {..._installed, _record},
    );
  }
}

/// A `flutter` in [bin] that logs where it ran and what with, and whose
/// `clean` ends with [cleanExit].
void _fakeFlutter(Directory bin, String log, {required int cleanExit}) {
  if (Platform.isWindows) {
    File(p.join(bin.path, 'flutter.bat')).writeAsStringSync(
      '@echo off\r\necho %CD% %*>>"$log"\r\n'
      'if "%1"=="clean" exit /b $cleanExit\r\n',
    );
    return;
  }
  final script = File(p.join(bin.path, 'flutter'))
    ..writeAsStringSync(
      '#!/bin/sh\necho "\$(pwd -P) \$*" >> "$log"\n'
      '[ "\$1" = clean ] && exit $cleanExit\nexit 0\n',
    );
  Process.runSync('chmod', ['+x', script.path]);
}

String _pathWith(Directory bin) =>
    '${bin.path}${Platform.isWindows ? ';' : ':'}'
    '${Platform.environment['PATH']}';

void main() {
  final timeout = t(60);

  test(
    'run from a subfolder, the files land in the app web folder only',
    () async {
      final scene = await _Scene.create();
      final lib = p.join(scene.app.path, 'lib');
      final result = await scene.run(const [], from: lib);
      expect(result.code, 0, reason: result.out);
      scene.expectVersion('1.0.0');
      expect(Directory(p.join(lib, 'web')).existsSync(), isFalse);
    },
    timeout: timeout,
  );

  test('a second run writes nothing', () async {
    final scene = await _Scene.create();
    await scene.install();
    final before = scene.snapshot();
    final result = await scene.run(const []);
    expect(result.code, 0, reason: result.out);
    expect(result.out, contains('All web assets up to date.'));
    expect(scene.snapshot(), before);
  }, timeout: timeout);

  test('an app with no web folder is refused and nothing is made', () async {
    final scene = await _Scene.create();
    Directory(p.join(scene.app.path, 'web')).deleteSync();
    final result = await scene.run(const []);
    expect(result.code, isNot(0), reason: result.out);
    expect(result.out, contains('flutter create --platforms web .'));
    expect(Directory(p.join(scene.app.path, 'web')).existsSync(), isFalse);
  }, timeout: timeout);

  test(
    'a killed run leaves the set as it was, and the next one finishes',
    () async {
      final scene = await _Scene.create();
      await scene.install();
      final before = scene.contents();
      scene.publish('2.0.0');
      scene.releases.stall = _parts[1];
      final process = await scene.start(const []);
      unawaited(process.stdout.drain<void>());
      unawaited(process.stderr.drain<void>());
      await scene.releases.stalled.future;
      process.kill(ProcessSignal.sigkill);
      await process.exitCode;
      final left = scene.contents()
        ..removeWhere((n, _) => n.contains('.setup-'));
      expect(left, before);

      scene.releases.stall = null;
      await scene.install();
      scene.expectVersion('2.0.0');
    },
    timeout: timeout,
  );

  test('a download that fails leaves the set as it was', () async {
    final scene = await _Scene.create();
    await scene.install();
    final before = scene.contents();
    scene.publish('2.0.0');
    scene.releases.missing.add(_parts[1]);
    final result = await scene.run(const []);
    expect(result.code, isNot(0), reason: result.out);
    expect(scene.contents(), before);
  }, timeout: timeout);

  test('one run after an upgrade gives the new set and removes what earlier '
      'setups wrote, and only that', () async {
    final scene = await _Scene.create();
    await scene.install();
    for (final name in [
      // old web file names: start
      'pdf_oxide_bg.wasm',
      // old web file names: end
      'coordinator.js',
      'mine.txt',
    ]) {
      File(p.join(scene.web.path, name)).writeAsStringSync('old');
    }
    scene.publish('2.0.0');
    final result = await scene.run(const []);
    expect(result.code, 0, reason: result.out);
    expect(File(p.join(scene.web.path, 'mine.txt')).existsSync(), isTrue);
    expect(result.out, contains('mine.txt is not a file of setup'));
    File(p.join(scene.web.path, 'mine.txt')).deleteSync();
    scene.expectVersion('2.0.0');
  }, timeout: timeout);

  test('setup over the folder of an earlier major removes its engine files by '
      'name, and no other', () async {
    final scene = await _Scene.create();
    const old = [
      // old web file names: start
      'pdf_oxide.js',
      'pdf_oxide_manifest.json',
      'pdf_oxide_bg.wasm',
      'pdf_oxide_bg.0.wasm',
      'pdf_oxide_bg.1.wasm',
      'pdf_oxide_asyncify_bg.0.wasm',
      'pdf_oxide_asyncify_bg.1.wasm',
      // old web file names: end
    ];
    const kept = [
      // old web file names: start
      'pdf_oxide_bg.2.wasm',
      'pdf_oxide.d.ts',
      // old web file names: end
      'mine.txt',
    ];
    scene.web.createSync(recursive: true);
    for (final name in [...old, ...kept]) {
      File(p.join(scene.web.path, name)).writeAsStringSync('old');
    }
    final result = await scene.run(const []);
    expect(result.code, 0, reason: result.out);
    for (final name in old) {
      expect(
        File(p.join(scene.web.path, name)).existsSync(),
        isFalse,
        reason: name,
      );
      expect(result.out, contains('removed $name'), reason: name);
    }
    for (final name in kept) {
      expect(
        File(p.join(scene.web.path, name)).existsSync(),
        isTrue,
        reason: name,
      );
    }
  }, timeout: timeout);

  test(
    'the manifest is resolved after the parts, wherever build.json lists it',
    () async {
      final scene = await _Scene.create();
      final file = File(p.join(scene.package.path, 'build.json'));
      final json = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      final web = json['web'] as Map<String, dynamic>;
      json['web'] = {_manifest: web[_manifest], ...web};
      file.writeAsStringSync(jsonEncode(json));
      await scene.install();
      scene.publish('2.0.0');
      await scene.install();
      scene.expectVersion('2.0.0');
    },
    timeout: timeout,
  );

  test('a file changed since setup wrote it is replaced with a word', () async {
    final scene = await _Scene.create();
    await scene.install();
    File(
      p.join(scene.web.path, 'executor_worker.js'),
    ).writeAsStringSync('patched');
    final result = await scene.run(const []);
    expect(result.code, 0, reason: result.out);
    expect(result.out, contains('executor_worker.js was changed since setup'));
    scene.expectVersion('1.0.0');
  }, timeout: timeout);

  test('--check says whether the set is current and writes nothing', () async {
    final scene = await _Scene.create();
    Future<int> check() async {
      final before = scene.snapshot();
      final result = await scene.run(const ['--check']);
      expect(scene.snapshot(), before, reason: 'it wrote: ${result.out}');
      return result.code;
    }

    expect(await check(), 1, reason: 'nothing installed');
    expect(scene.web.existsSync(), isFalse);
    await scene.install();
    expect(await check(), 0);

    final worker = File(p.join(scene.web.path, 'executor_worker.js'));
    final good = worker.readAsBytesSync();
    worker.writeAsStringSync('patched');
    expect(await check(), 1, reason: 'a changed file');
    worker.writeAsBytesSync(good);
    expect(await check(), 0);

    scene.pubspec(
      'hooks:\n  user_defines:\n    pdf_manipulator:\n      asyncify: true\n',
    );
    expect(await check(), 1, reason: 'the pubspec asks for more');
    scene.pubspec('');
    scene.publish('2.0.0');
    expect(await check(), 1, reason: 'an upgrade');
  }, timeout: timeout);

  test('a set built from source for this release is not built again', () async {
    final scene = await _Scene.create();
    await scene.install();
    scene.pubspec(
      'hooks:\n  user_defines:\n    pdf_manipulator:\n      build: size\n',
    );
    final record = File(p.join(scene.web.path, _record));
    final json = jsonDecode(record.readAsStringSync()) as Map<String, dynamic>;
    json['build'] = 'size';
    record.writeAsStringSync(jsonEncode(json));
    final before = scene.snapshot();
    final result = await scene.run(const []);
    expect(result.code, 0, reason: result.out);
    expect(result.out, contains('All web assets up to date.'));
    expect(scene.snapshot(), before);
  }, timeout: timeout);

  test(
    'a native target builds in the app folder, and a failed clean stops it',
    () async {
      final scene = await _Scene.create();
      final bin = Directory(p.join(scene.root.path, 'bin'))..createSync();
      final log = p.join(scene.root.path, 'flutter.log');
      _fakeFlutter(bin, log, cleanExit: 7);
      Directory(p.join(scene.app.path, 'macos')).createSync();
      final path = _pathWith(bin);
      final lib = p.join(scene.app.path, 'lib');

      final built = await scene.run(const ['macos'], from: lib, path: path);
      expect(built.code, 0, reason: built.out);
      expect(
        File(log).readAsStringSync().trim(),
        '${scene.app.path} build macos --debug',
      );

      File(log).deleteSync();
      final failed = await scene.run(
        const ['--force', 'macos'],
        from: lib,
        path: path,
      );
      expect(failed.code, 7, reason: failed.out);
      expect(File(log).readAsStringSync().trim(), '${scene.app.path} clean');
    },
    timeout: timeout,
  );

  test(
    'a pub workspace member gets the files, not the workspace root',
    () async {
      final scene = await _Scene.create();
      final member = Directory(p.join(scene.app.path, 'packages', 'site'));
      Directory(p.join(member.path, 'web')).createSync(recursive: true);
      File(
        p.join(member.path, 'pubspec.yaml'),
      ).writeAsStringSync('name: site\n');
      final result = await scene.run(const [], from: member.path);
      expect(result.code, 0, reason: result.out);
      expect(
        File(
          p.join(member.path, 'web', 'pdf_manipulator', _manifest),
        ).existsSync(),
        isTrue,
      );
      expect(scene.web.existsSync(), isFalse);
    },
    timeout: timeout,
  );

  test('an unknown flag is refused by name and nothing is written', () async {
    final scene = await _Scene.create();
    for (final args in const [
      ['--chek'],
      ['--force', '--verbose'],
      ['--help', '-x'],
    ]) {
      final result = await scene.run(args);
      expect(result.code, isNot(0), reason: '$args: ${result.out}');
      expect(result.out, contains('unknown flag "${args.last}"'));
      expect(result.out, contains('--force, --check, -h, --help'));
      expect(scene.web.existsSync(), isFalse, reason: '$args wrote');
    }
  }, timeout: timeout);

  // What 6.0.9 took: -h, --help, --force, the web target (also with no target)
  // and the five native ones below.
  test('every flag of 6.0.9 and its web target do what they did', () async {
    final scene = await _Scene.create();
    for (final help in const ['-h', '--help']) {
      final result = await scene.run([help]);
      expect(result.code, 0, reason: result.out);
      expect(result.out, contains('Usage: flutter pub run'));
      expect(scene.web.existsSync(), isFalse);
    }
    for (final args in const [
      <String>[],
      ['web'],
      ['--force'],
      ['--force', 'web'],
      ['web', '--force'],
    ]) {
      final result = await scene.run(args);
      expect(result.code, 0, reason: '$args: ${result.out}');
      scene.expectVersion('1.0.0');
    }
  }, timeout: timeout);

  test('every native target of 6.0.9 builds what it did', () async {
    final scene = await _Scene.create();
    final bin = Directory(p.join(scene.root.path, 'bin'))..createSync();
    final log = p.join(scene.root.path, 'flutter.log');
    _fakeFlutter(bin, log, cleanExit: 0);
    final path = _pathWith(bin);
    for (final (target, build) in const [
      ('android', 'apk --debug'),
      ('ios', 'ios --debug --no-codesign'),
      ('macos', 'macos --debug'),
      ('linux', 'linux --debug'),
      ('windows', 'windows --debug'),
    ]) {
      for (final force in const [false, true]) {
        File(log).writeAsStringSync('');
        final result = await scene.run([
          if (force) '--force',
          target,
        ], path: path);
        expect(result.code, 0, reason: result.out);
        final ran = [
          for (final line in File(log).readAsLinesSync())
            line.substring(line.indexOf(' ') + 1).trim(),
        ];
        expect(ran, [if (force) 'clean', 'build $build']);
      }
    }
    final unknown = await scene.run(const ['amiga']);
    expect(unknown.code, 1);
    expect(unknown.out, contains('unknown target "amiga"'));
  }, timeout: timeout);
}
