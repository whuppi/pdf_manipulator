// `pdf_manipulator:setup` and the build hook as a user's build runs them: the
// real program in a process of its own, against a scratch app and a release
// served from this machine. The package it runs from is a copy of this one whose
// download address and pinned hashes point at that release.

// io-exempt: drives a command line program that writes files.
@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:crypto/crypto.dart';
import 'package:hooks/hooks.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'package:pdf_manipulator/src/hook/receipt.dart';
import 'package:pdf_manipulator/src/setup_command.dart';

import '../../tool/check_receipts.dart';
import '../harness/timeouts.dart';

const _parts = [
  'pdf_manipulator_engine_bg.0.wasm',
  'pdf_manipulator_engine_bg.1.wasm',
];
const _manifest = 'pdf_manipulator_engine_manifest.json';
final _faces = [
  for (final family in ['Mono', 'Sans', 'Serif'])
    for (final style in ['Bold', 'BoldItalic', 'Italic', 'Regular'])
      'fonts/Liberation$family-$style.face',
  'fonts/PdfManipulatorDingbats-Regular.face',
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
  final Set<String> forbidden = {};

  /// Served with bytes other than the release's.
  final Set<String> corrupted = {};
  String? stall;
  Completer<void> stalled = Completer<void>();
  late final HttpServer server;

  Future<void> start() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final segments = request.uri.pathSegments;
      final asset = segments.last.replaceFirst('wasm-', '');
      // A face is a release asset by its file name, installed under fonts/.
      final name = asset.endsWith('.face') ? 'fonts/$asset' : asset;
      var bytes = versions[segments.first.substring(1)]?[name];
      final response = request.response;
      if (bytes == null || missing.contains(name)) {
        response.statusCode = 404;
        await response.close();
        return;
      }
      if (forbidden.contains(name)) {
        response.statusCode = 403;
        await response.close();
        return;
      }
      if (corrupted.contains(name)) bytes = utf8.encode('not the release');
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

  /// [releaseBase] is where the copy downloads from, the server itself by
  /// default.
  static Future<_Scene> create({String? releaseBase}) async {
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
      source.replaceFirst(
        github,
        releaseBase ?? 'http://127.0.0.1:${releases.server.port}',
      ),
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
    for (final font in ['Liberation', 'Dingbats']) {
      File(
          p.join(
            scene.package.path,
            'vendor/pdf_oxide/src/compliance/fonts',
            'LICENSE-$font',
          ),
        )
        ..createSync(recursive: true)
        ..writeAsStringSync('The licence of $font.\n');
    }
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

  /// Adds [bytes] to the release as the library [asset] of 1.0.0, with its
  /// pinned hash.
  void publishNative(String asset, List<int> bytes) {
    releases.versions['1.0.0']![asset] = bytes;
    final hashes = File(
      p.join(package.path, 'lib', 'src', 'hook', 'asset_hashes.dart'),
    );
    hashes.writeAsStringSync(
      hashes.readAsStringSync().replaceFirst(
        '};',
        "  '$asset': '${_hash(bytes)}',\n};",
      ),
    );
  }

  Future<Process> start(
    List<String> args, {
    String? from,
    String? path,
    Map<String, String> env = const {},
  }) => Process.start(
    Platform.resolvedExecutable,
    [
      '--packages=${p.join(app.path, '.dart_tool', 'package_config.json')}',
      p.join(package.path, 'bin', 'setup.dart'),
      ...args,
    ],
    workingDirectory: from ?? app.path,
    // A home of the scene's own: the runner's may name where cargo builds.
    environment: {
      ..._noProxy,
      'PATH': ?path,
      Platform.isWindows ? 'USERPROFILE' : 'HOME': p.join(root.path, 'home'),
      ...env,
    },
  );

  Future<({int code, String out})> run(
    List<String> args, {
    String? from,
    String? path,
    Map<String, String> env = const {},
  }) async {
    final process = await start(args, from: from, path: path, env: env);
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
      {..._installed, 'fonts/OFL.txt', _record},
    );
  }
}

/// A proxy of the developer's machine must not carry a test's loopback calls.
const _noProxy = {'no_proxy': '127.0.0.1', 'NO_PROXY': '127.0.0.1'};

/// A port on this machine that nothing listens on.
Future<int> _closedPort() async {
  final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = socket.port;
  await socket.close();
  return port;
}

/// A `cargo` and `rustc` in [bin] that log every cargo call to [log]. `cargo
/// run` stands for bindgen_runner and writes the two files it would.
void _fakeRust(Directory bin, String log) {
  File(p.join(bin.path, 'cargo')).writeAsStringSync(
    '#!/bin/sh\n'
    '[ "\$1" = --version ] && echo "cargo 1.97.0" && exit 0\n'
    'echo "\$@" >> "$log"\n'
    '[ "\$1" = run ] || exit 0\n'
    'for last; do :; done\n'
    'mkdir -p "\$last"\n'
    'printf glue > "\$last/pdf_manipulator_engine.js"\n'
    'printf engine > "\$last/pdf_manipulator_engine_bg.wasm"\n',
  );
  File(
    p.join(bin.path, 'rustc'),
  ).writeAsStringSync('#!/bin/sh\necho "${bin.path}"\n');
  for (final tool in ['cargo', 'rustc']) {
    Process.runSync('chmod', ['+x', p.join(bin.path, tool)]);
  }
}

/// Runs the build hook of the scene's package for a Linux arm64 build, as the
/// hooks runner does, with no cargo to be found unless [cargoBin] holds one.
Future<({int code, String out})> _runHook(
  _Scene scene, {
  LinkModePreference linkMode = LinkModePreference.dynamic,
  Directory? cargoBin,
  Map<String, Object?> userDefines = const {},
}) async {
  // The hook only needs to see that the fork ships, not to build it.
  File(p.join(scene.package.path, 'vendor', 'pdf_oxide', 'Cargo.toml'))
    ..createSync(recursive: true)
    ..writeAsStringSync('');
  final work = Directory(p.join(scene.root.path, 'hook'))..createSync();
  Directory(p.join(work.path, 'shared')).createSync();
  final input = BuildInputBuilder()
    ..setupShared(
      packageRoot: scene.package.uri,
      packageName: 'pdf_manipulator',
      outputFile: work.uri.resolve('output.json'),
      outputDirectoryShared: work.uri.resolve('shared/'),
      userDefines: PackageUserDefines(
        workspacePubspec: PackageUserDefinesSource(
          defines: userDefines,
          basePath: scene.app.uri,
        ),
      ),
    )
    ..setupBuildInput()
    ..config.setupBuild(linkingEnabled: false);
  CodeAssetExtension(
    linkModePreference: linkMode,
    targetArchitecture: Architecture.arm64,
    targetOS: OS.linux,
  ).setupBuildInput(input);
  final file = File(p.join(work.path, 'input.json'))
    ..writeAsStringSync(jsonEncode(input.json));
  final home = Directory(p.join(work.path, 'home'))..createSync();
  final result = await Process.run(
    Platform.resolvedExecutable,
    [
      '--packages=${p.join(scene.app.path, '.dart_tool', 'package_config.json')}',
      p.join(scene.package.path, 'hook', 'build.dart'),
      '--config=${file.path}',
    ],
    workingDirectory: scene.package.path,
    environment: {
      ..._noProxy,
      'PATH': '${cargoBin == null ? '' : '${cargoBin.path}:'}/usr/bin:/bin',
      'HOME': home.path,
    },
    includeParentEnvironment: false,
  );
  return (code: result.exitCode, out: '${result.stdout}${result.stderr}');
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

  test('the licences of the faces are served beside them', () async {
    final scene = await _Scene.create();
    await scene.install();
    final text = File(
      p.join(scene.web.path, 'fonts', 'OFL.txt'),
    ).readAsStringSync();
    expect(text, contains('The licence of Liberation.'));
    expect(text, contains('The licence of Dingbats.'));
  }, timeout: timeout);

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

  group('a download that fails says which and why', () {
    test('nothing listens at the address', () async {
      final port = await _closedPort();
      final scene = await _Scene.create(releaseBase: 'http://127.0.0.1:$port');
      final result = await scene.run(const []);
      expect(result.code, isNot(0), reason: result.out);
      expect(
        result.out,
        matches(
          RegExp(
            'pdf_manipulator: could not download '
            'http://127\\.0\\.0\\.1:$port/v1\\.0\\.0/\\S+: '
            '.*(refused|SocketException)',
          ),
        ),
      );
    }, timeout: timeout);

    test('the server refuses with 403', () async {
      final scene = await _Scene.create();
      scene.releases.forbidden.add(_parts[0]);
      final result = await scene.run(const []);
      expect(result.code, isNot(0), reason: result.out);
      expect(
        result.out,
        matches(
          RegExp('could not download \\S+wasm-${_parts[0]}: HTTP 403\\b'),
        ),
      );
    }, timeout: timeout);

    test('the file served is not the release file', () async {
      final scene = await _Scene.create();
      scene.releases.corrupted.add(_parts[0]);
      final result = await scene.run(const []);
      expect(result.code, isNot(0), reason: result.out);
      expect(
        result.out,
        matches(
          RegExp(
            'could not download \\S+${_parts[0]}: the hash differs: '
            'got [0-9a-f]{64}, want [0-9a-f]{64}',
          ),
        ),
      );
      expect(scene.contents(), isEmpty);
    }, timeout: timeout);

    // These two pin what Dart's HTTP client already does with the environment;
    // the download leaves it on.
    test(
      'pins: a proxy named by the environment carries the download',
      () async {
        final scene = await _Scene.create(
          releaseBase: 'http://release.invalid',
        );
        final result = await scene.run(
          const [],
          env: {'http_proxy': 'http://127.0.0.1:${scene.releases.server.port}'},
        );
        expect(result.code, 0, reason: result.out);
        scene.expectVersion('1.0.0');
      },
      timeout: timeout,
    );

    test('pins: NO_PROXY goes around the proxy', () async {
      final scene = await _Scene.create();
      final dead = await _closedPort();
      final result = await scene.run(
        const [],
        env: {'http_proxy': 'http://127.0.0.1:$dead'},
      );
      expect(result.code, 0, reason: result.out);
      scene.expectVersion('1.0.0');
    }, timeout: timeout);
  });

  group('the build hook', () {
    test(
      'with no cargo, a failed download is named and not called missing',
      () async {
        final port = await _closedPort();
        final scene = await _Scene.create(
          releaseBase: 'http://127.0.0.1:$port',
        );
        final result = await _runHook(scene);
        expect(result.code, isNot(0), reason: result.out);
        expect(
          result.out,
          matches(
            RegExp(
              'could not download http://127\\.0\\.0\\.1:$port/v1\\.0\\.0/'
              'linux-arm64-libpdf_manipulator_engine\\.so: '
              '.*(refused|SocketException)',
            ),
          ),
        );
        expect(result.out, contains('no cargo was found'));
        expect(result.out, isNot(contains('no prebuilt')));
      },
      timeout: timeout,
      testOn: '!windows',
    );

    test(
      'a release that lacks the file is called missing',
      () async {
        final scene = await _Scene.create();
        final result = await _runHook(scene);
        expect(result.code, isNot(0), reason: result.out);
        expect(result.out, contains('HTTP 404'));
        expect(
          result.out,
          contains(
            'no prebuilt linux-arm64-libpdf_manipulator_engine.so '
            'for v1.0.0',
          ),
        );
      },
      timeout: timeout,
      testOn: '!windows',
    );
  });

  group('a build with no Rust says why it needs it', () {
    const asked = 'Asked for linux arm64, link mode dynamic';
    const library = 'linux-arm64-libpdf_manipulator_engine.so';

    /// The error the hook ends with: the text after the last unhandled
    /// exception.
    String errorOf(String out) =>
        out.substring(out.indexOf('Unhandled exception:'));

    test(
      'the release holds no file for the ask',
      () async {
        final result = await _runHook(await _Scene.create());
        expect(result.code, isNot(0), reason: result.out);
        final error = errorOf(result.out);
        expect(error, contains(asked));
        expect(error, contains('release v1.0.0 holds no $library'));
        expect(error, contains('needs Rust'));
        expect(error.indexOf(asked), lessThan(error.indexOf('needs Rust')));
        expect(error, isNot(contains('trimmed')));
        expect(error, isNot(contains('failed')));
      },
      timeout: timeout,
      testOn: '!windows',
    );

    test(
      'the download failed',
      () async {
        final port = await _closedPort();
        final scene = await _Scene.create(
          releaseBase: 'http://127.0.0.1:$port',
        );
        final result = await _runHook(scene);
        expect(result.code, isNot(0), reason: result.out);
        final error = errorOf(result.out);
        expect(error, contains(asked));
        expect(error, contains('The download of $library'));
        expect(error, contains('failed:'));
        expect(error, contains('needs Rust'));
        expect(error, isNot(contains('holds no')));
        expect(error, isNot(contains('trimmed')));
      },
      timeout: timeout,
      testOn: '!windows',
    );

    for (final (setting, userDefines) in [
      ('build', {'build': 'size'}),
      (
        'keep',
        {
          'keep': ['render'],
        },
      ),
    ]) {
      test(
        'the app sets $setting',
        () async {
          final result = await _runHook(
            await _Scene.create(),
            userDefines: userDefines,
          );
          expect(result.code, isNot(0), reason: result.out);
          final error = errorOf(result.out);
          expect(error, contains(asked));
          expect(error, contains('`keep` or `build`'));
          expect(error, contains('needs Rust'));
          expect(error, isNot(contains('release v')));
          expect(error, isNot(contains('download')));
        },
        timeout: timeout,
        testOn: '!windows',
      );
    }
  });

  group('the receipt', () {
    const library = 'linux-arm64-libpdf_manipulator_engine.so';

    /// Every entry of every receipt under [dir].
    List<Map<String, dynamic>> receipts(Directory dir) => [
      for (final file in dir.listSync(recursive: true).whereType<File>())
        if (p.basename(file.path) == receiptFileName)
          ...((jsonDecode(file.readAsStringSync()) as Map)['asks'] as List)
              .cast<Map<String, dynamic>>(),
    ];

    test(
      'a build hook says which rung answered, and where to read it',
      () async {
        final scene = await _Scene.create();
        scene.publishNative(library, utf8.encode('the library'));
        final work = Directory(p.join(scene.root.path, 'hook'));
        for (final rung in ['download', 'cache']) {
          final result = await _runHook(scene);
          expect(result.code, 0, reason: result.out);
          expect(receipts(work), [
            {
              'asset': library,
              'os': 'linux',
              'arch': 'arm64',
              'sdk': '-',
              'link': 'dynamic',
              'rung': rung,
              'verified': true,
            },
          ]);
          // The acceptance check takes a download alone: a file that was
          // already there says nothing about the release.
          expect(
            receiptProblems(receipts(work), {library}),
            rung == 'download'
                ? isEmpty
                : ['$library was answered by cache, not by a download'],
          );
        }
      },
      timeout: timeout,
      testOn: '!windows',
    );

    test(
      'a build that must compile says so, even when it cannot',
      () async {
        final scene = await _Scene.create();
        final result = await _runHook(scene);
        expect(result.code, isNot(0), reason: result.out);
        final entry = receipts(
          Directory(p.join(scene.root.path, 'hook')),
        ).single;
        expect((entry['asset'], entry['rung']), (library, 'compile'));
        expect(entry['verified'], isFalse);
      },
      timeout: timeout,
      testOn: '!windows',
    );

    test('the web setup lists every file and its rung', () async {
      final scene = await _Scene.create();
      final build = Directory(p.join(scene.app.path, '.dart_tool'));
      final names = {
        for (final name in _installed) 'wasm-${p.url.basename(name)}',
      };
      for (final rung in ['download', 'cache']) {
        await scene.install();
        final asks = receipts(build);
        expect({for (final ask in asks) ask['asset']}, names);
        expect({for (final ask in asks) ask['rung']}, {rung});
        // The kept manifest is rewritten without Asyncify, so it stands on
        // its parts and not on the pinned hash.
        if (rung == 'download') {
          expect({for (final ask in asks) ask['verified']}, {true});
        }
      }
    }, timeout: timeout);
  });

  group('a source build', () {
    Directory rust(_Scene scene) {
      final bin = Directory(p.join(scene.root.path, 'rust'))..createSync();
      _fakeRust(bin, p.join(scene.root.path, 'cargo.log'));
      return bin;
    }

    List<String> cargoCalls(_Scene scene) =>
        File(p.join(scene.root.path, 'cargo.log')).readAsLinesSync();

    test(
      'preferStatic asks for the prebuilt dynamic library',
      () async {
        final scene = await _Scene.create();
        final result = await _runHook(
          scene,
          linkMode: LinkModePreference.preferStatic,
        );
        expect(
          result.out,
          contains('linux-arm64-libpdf_manipulator_engine.so'),
        );
      },
      timeout: timeout,
      testOn: '!windows',
    );

    test(
      'a hard static asks for a static one',
      () async {
        final scene = await _Scene.create();
        final result = await _runHook(
          scene,
          linkMode: LinkModePreference.static,
        );
        expect(result.out, contains('linux-arm64-libpdf_manipulator_engine.a'));
      },
      timeout: timeout,
      testOn: '!windows',
    );

    test(
      'cargo builds with the lock file, the native way',
      () async {
        final scene = await _Scene.create();
        await _runHook(scene, cargoBin: rust(scene));
        expect(cargoCalls(scene).single, contains('build --locked'));
      },
      timeout: timeout,
      testOn: '!windows',
    );

    test(
      'a web set built from source never writes into the package, and builds '
      'under the app with the lock file',
      () async {
        final scene = await _Scene.create();
        // Nothing to download, so the set is built.
        scene.releases.versions.clear();
        // The stand-in engine is small enough to be cut into one part.
        final list = File(p.join(scene.package.path, 'build.json'));
        final json =
            jsonDecode(list.readAsStringSync()) as Map<String, dynamic>;
        (json['web'] as Map<String, dynamic>).remove(_parts[1]);
        list.writeAsStringSync(jsonEncode(json));
        final faces = p.join(
          scene.package.path,
          'vendor/pdf_oxide/src/compliance/fonts',
        );
        for (final face in _faces) {
          File(p.join(faces, p.basename(face)))
            ..createSync(recursive: true)
            ..writeAsStringSync(face);
        }
        File(
          p.join(scene.package.path, 'vendor', 'pdf_oxide', 'Cargo.toml'),
        ).writeAsStringSync('');
        Map<String, String> package() => {
          for (final file
              in scene.package.listSync(recursive: true).whereType<File>())
            file.path: _hash(file.readAsBytesSync()),
        };
        final before = package();
        final bin = rust(scene);

        final result = await scene.run(const [], path: _pathWith(bin));

        expect(result.code, 0, reason: result.out);
        expect(package(), before);
        final target = '--target-dir ${p.join(scene.app.path, '.dart_tool')}';
        expect(cargoCalls(scene), hasLength(2));
        for (final call in cargoCalls(scene)) {
          expect(call, contains('--locked'));
          expect(call, contains(target));
        }
      },
      timeout: timeout,
      testOn: '!windows',
    );
  });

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
      expect(result.out, contains('Usage: $setupCommand'));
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
