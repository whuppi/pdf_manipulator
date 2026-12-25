// accept.dart — a user's build, from the package as pub.dev would hold it, with
// no Rust: every file of the release a build asks for must be downloaded.
//
//   dart tool/accept.dart pack <out.tar.gz>
//       the archive `dart pub publish` would upload from this tree
//   dart tool/accept.dart digest <tar.gz>
//       one SHA-256 over the sorted files of an archive: two archives of one
//       tree hold one digest, though their bytes differ
//   dart tool/accept.dart run <row> [--archive=<tar.gz>] [--work=<dir>]
//       [--release-dir=<dir>] [--no-receipts] [--receipts=<dir>]
//       without --archive, packs this tree; without --work, works in a new
//       temporary folder and prints it
//
// Rows: android, ios, ios-sim, macos, linux, windows, dart (a Dart program
// that writes and reads a document, no Flutter), web (the setup command, with
// and without Asyncify, then a web build).
//
// The row unpacks the archive under <work>, outside the checkout, builds its
// example (or a small program) against it, and holds the receipts to the files
// that build asks for. How Rust is kept out of reach: tool/accept/toolchain.dart.
// The smoke launch of a desktop build runs on CI only.
//
// --release-dir serves the files of <dir> over loopback as the release. It is
// for a desk, where the release does not exist yet: it stamps a version and the
// files' hashes into the unpacked copy and points its download URL at this
// process, one line that the published archive does not have. The release
// workflow never passes it.
//
// --receipts=<dir> is where a row's receipts are copied for the check over all
// rows; <work>/receipts without it.
//
// --no-receipts builds without holding receipts, for a package that writes
// none (a release older than the receipts).

import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:pdf_manipulator/src/hook/receipt.dart';

import 'accept/rows.dart';
import 'accept/toolchain.dart';
import 'check_receipts.dart';
import 'release_table.dart';

/// The line of build_constants.dart that --release-dir replaces.
const _github = r'https://github.com/$repo/releases/download';

Future<void> main(List<String> args) async {
  switch (args.isEmpty ? '' : args.first) {
    case 'pack' when args.length == 2:
      await _pack(p.absolute(args[1]));
    case 'digest' when args.length == 2:
      stdout.writeln(await _digest(p.absolute(args[1])));
    case 'run' when args.length > 1:
      await _run(args[1], args.sublist(2));
    default:
      stderr.writeln(
        'usage: dart tool/accept.dart pack <out.tar.gz> | digest <tar.gz> | '
        'run <row> [--archive=<tar.gz>] [--work=<dir>] [--release-dir=<dir>] '
        '[--no-receipts] [--receipts=<dir>]',
      );
      exit(64);
  }
}

String get _dart => Platform.resolvedExecutable;

/// The flutter of the SDK whose Dart runs this.
String get _flutter => p.join(
  p.dirname(p.dirname(p.dirname(p.dirname(p.dirname(_dart))))),
  'bin',
  Platform.isWindows ? 'flutter.bat' : 'flutter',
);

Future<void> _must(
  String executable,
  List<String> args, {
  required String from,
  Map<String, String>? env,
}) async {
  stdout.writeln('\$ ${p.basename(executable)} ${args.join(' ')}');
  final process = await Process.start(
    executable,
    args,
    workingDirectory: from,
    environment: env,
    includeParentEnvironment: env == null,
    runInShell: Platform.isWindows,
    mode: ProcessStartMode.inheritStdio,
  );
  final code = await process.exitCode;
  if (code != 0) {
    throw StateError('${p.basename(executable)} ${args.join(' ')}: exit $code');
  }
}

/// The archive is made by pub itself, from the files publish would upload.
Future<void> _pack(String out) async {
  if (File(out).existsSync()) File(out).deleteSync();
  await _must(_dart, ['pub', 'publish', '--to-archive=$out'], from: '.');
  if (!File(out).existsSync()) throw StateError('pub wrote no archive at $out');
  stdout.writeln('digest ${await _digest(out)}');
}

/// Quiet, so that `digest` prints the digest alone.
Future<void> _extract(String archive, Directory into) async {
  into.createSync(recursive: true);
  final tar = await Process.run('tar', [
    '-xzf',
    archive,
  ], workingDirectory: into.path);
  if (tar.exitCode != 0) {
    throw StateError('tar could not extract $archive: ${tar.stderr}');
  }
}

Future<String> _digest(String archive) async {
  final temp = Directory.systemTemp.createTempSync('accept_digest_');
  try {
    await _extract(archive, temp);
    final files = [
      for (final f in temp.listSync(recursive: true, followLinks: false))
        if (f is File) p.relative(f.path, from: temp.path),
    ]..sort();
    String line(String f) {
      final hash = sha256.convert(File(p.join(temp.path, f)).readAsBytesSync());
      return '$hash  ${f.replaceAll(r'\', '/')}';
    }

    final lines = [for (final f in files) line(f)];
    return sha256.convert(lines.join('\n').codeUnits).toString();
  } finally {
    temp.deleteSync(recursive: true);
  }
}

void _replace(File file, Pattern what, String by) {
  final text = file.readAsStringSync();
  if (!text.contains(what)) {
    throw StateError('${file.path} holds no "$what"');
  }
  file.writeAsStringSync(text.replaceFirst(what, by));
}

/// Serves [dir] as the release of [package], and points that copy at it.
Future<HttpServer> _standIn(Directory package, String dir) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    final file = File(p.join(dir, request.uri.pathSegments.last));
    if (file.existsSync()) {
      request.response.contentLength = file.lengthSync();
      await request.response.addStream(file.openRead());
    } else {
      request.response.statusCode = 404;
    }
    await request.response.close();
  });
  final pubspec = File(p.join(package.path, 'pubspec.yaml'));
  _replace(
    pubspec,
    RegExp(r'^version: 0\.0\.0$', multiLine: true),
    'version: 7.0.0-dev.0',
  );
  final hashes = [
    for (final f in Directory(dir).listSync().whereType<File>())
      "  '${p.basename(f.path)}': '${sha256.convert(f.readAsBytesSync())}',",
  ];
  File(
    p.join(package.path, 'lib', 'src', 'hook', 'asset_hashes.dart'),
  ).writeAsStringSync(
    'const Map<String, String> assetHashes = {\n${hashes.join('\n')}\n};\n',
  );
  final base = 'http://127.0.0.1:${server.port}';
  _replace(
    File(p.join(package.path, 'lib', 'src', 'hook', 'build_constants.dart')),
    _github,
    base,
  );
  stdout.writeln(
    'stand-in release: the unpacked copy is patched, unlike the archive: '
    'version and hashes stamped, download URL $base in place of GitHub',
  );
  return server;
}

/// The example of the unpacked package, or a small program, as the app to
/// build. It gets a build hook that fails when Rust is found.
Directory _consumer(Directory package, Directory work, AcceptRow row) {
  final Directory app;
  if (row.dartProgram) {
    app = Directory(p.join(work.path, 'program'))..createSync();
    File(p.join(app.path, 'pubspec.yaml')).writeAsStringSync(
      'name: accept_program\n'
      'environment:\n  sdk: ">=3.10.0 <4.0.0"\n'
      'dependencies:\n'
      '  pdf_manipulator:\n    path: ../pkg\n'
      '  hooks: ^2.0.0\n',
    );
    File(p.join(app.path, 'bin', 'open.dart'))
      ..createSync(recursive: true)
      ..writeAsStringSync(_program);
  } else {
    app = Directory(p.join(package.path, 'example'));
    _replace(
      File(p.join(app.path, 'pubspec.yaml')),
      RegExp(r'^dependencies:$', multiLine: true),
      'dependencies:\n  hooks: ^2.0.0',
    );
  }
  File(p.join(app.path, 'hook', 'build.dart'))
    ..createSync(recursive: true)
    ..writeAsStringSync(absenceHook);
  return app;
}

const _program = r"""
import 'package:pdf_manipulator/pdf_manipulator.dart';

Future<void> main() async {
  final pdf = Pdf();
  final out = MemorySink();
  await pdf.buildTo(out, (builder) async {
    final page = await builder.addPage();
    await page.paragraph('accepted');
  });
  final input = PdfInput(MemorySource(out.takeBytes()));
  final text = await pdf.readOnce(input).text();
  await pdf.dispose();
  if (!text.contains('accepted')) throw StateError('read back: $text');
  print('wrote and read a document');
}
""";

/// Holds the receipts under [app] to [expected], and keeps a copy of them in
/// [keep] for the check over all rows.
void _hold(
  Directory app,
  Set<String> expected,
  Directory keep, {
  required bool web,
}) {
  final asks = [
    for (final ask in readReceipts([Directory(p.join(app.path, '.dart_tool'))]))
      // The setup command runs through `dart run`, whose hooks ask for the
      // host's own library too.
      if ((ask['os'] == 'web') == web) ask,
  ];
  keep.createSync(recursive: true);
  File(
    p.join(keep.path, receiptFileName),
  ).writeAsStringSync('${jsonEncode({'asks': asks})}\n');
  final problems = receiptProblems(asks, expected);
  if (problems.isNotEmpty) {
    throw StateError('receipts fail:\n  ${problems.join('\n  ')}');
  }
  stdout.writeln(
    'receipts: ${asks.length} asks, every one a verified download',
  );
}

bool _ran(Directory app) => Directory(p.join(app.path, '.dart_tool'))
    .listSync(recursive: true, followLinks: false)
    .any((f) => p.basename(f.path) == 'rust_absent.txt');

Future<void> _run(String name, List<String> args) async {
  String? value(String key) {
    for (final a in args) {
      if (a.startsWith('--$key=')) return a.substring(key.length + 3);
    }
    return null;
  }

  final os = Platform.operatingSystem;
  final arch = hostArch(Abi.current().toString());
  final row = acceptRow(name, os: os, arch: arch);
  if (row == null) {
    stderr.writeln('no row "$name"');
    exit(64);
  }
  final workPath = value('work');
  final work = workPath == null
      ? Directory.systemTemp.createTempSync('pdf_manipulator_accept_')
      : Directory(p.absolute(workPath));
  if (work.existsSync() && work.listSync().isNotEmpty) {
    throw StateError('${work.path} is not empty');
  }
  work.createSync(recursive: true);
  stdout.writeln('working in ${work.path}');
  var archive = value('archive');
  if (archive == null) {
    archive = p.join(work.path, 'pdf_manipulator.tar.gz');
    await _pack(archive);
  }
  final package = Directory(p.join(work.path, 'pkg'));
  await _extract(p.absolute(archive), package);
  stdout.writeln('digest ${await _digest(p.absolute(archive))}');

  final releaseDir = value('release-dir');
  final server = releaseDir == null
      ? null
      : await _standIn(package, p.absolute(releaseDir));
  final rows = readReleaseTable();
  final receipts = !args.contains('--no-receipts');
  final onCi = (Platform.environment['CI'] ?? '').isNotEmpty;

  void Function() restore = () {};
  final signals = <StreamSubscription<ProcessSignal>>[];
  try {
    final Map<String, String> env;
    if (onCi) {
      restore = moveToolchains(Platform.environment);
      signals.add(
        ProcessSignal.sigint.watch().listen((_) {
          restore();
          exit(130);
        }),
      );
      env = {...Platform.environment};
    } else {
      env = deskEnvironment(Platform.environment, work, [
        p.dirname(_flutter),
        p.dirname(_dart),
        '/usr/bin',
        '/bin',
        '/usr/sbin',
        '/sbin',
      ]);
    }
    final found = foundTools(env);
    if (found.isNotEmpty) {
      throw StateError('Rust must be absent, but the build finds $found');
    }
    stdout.writeln(
      'Rust is ${onCi ? 'moved away' : 'out of the environment'}: no cargo, '
      'rustc or rustup on its PATH or in its home folders',
    );
    final keep = Directory(
      p.absolute(value('receipts') ?? p.join(work.path, 'receipts')),
    );
    await _build(row, name, package, work, keep, env, rows, receipts, onCi);
  } finally {
    restore();
    for (final s in signals) {
      await s.cancel();
    }
    await server?.close(force: true);
  }
  stdout.writeln('row $name: passed');
}

Future<void> _build(
  AcceptRow row,
  String name,
  Directory package,
  Directory work,
  Directory keep,
  Map<String, String> env,
  List<ReleaseRow> rows,
  bool receipts,
  bool onCi,
) async {
  final app = _consumer(package, work, row);
  if (row.dartProgram) {
    await _must(_dart, ['pub', 'get'], from: app.path, env: env);
    await _must(_dart, ['run', 'bin/open.dart'], from: app.path, env: env);
  } else {
    await _must(_flutter, ['pub', 'get'], from: app.path, env: env);
    if (row.webSetup) {
      final pubspec = File(p.join(app.path, 'pubspec.yaml'));
      // Without receipts, the one setting the package's example ships with.
      for (final asyncify in receipts ? [false, true] : [true]) {
        if (receipts) {
          _replace(
            pubspec,
            RegExp('asyncify: (true|false)'),
            'asyncify: $asyncify',
          );
        }
        await _must(
          _dart,
          ['run', 'pdf_manipulator:setup', '--force', 'web'],
          from: app.path,
          env: env,
        );
        if (receipts) {
          _hold(
            app,
            expectedAssets(rows, row, asyncify: asyncify),
            Directory(p.join(keep.path, 'web-asyncify-$asyncify')),
            web: true,
          );
        }
      }
    }
    await _must(_flutter, row.build, from: app.path, env: env);
  }
  if (!_ran(app)) {
    throw StateError('no build hook ran, so nothing proved Rust absent');
  }
  if (receipts && !row.webSetup) {
    _hold(
      app,
      expectedAssets(rows, row),
      Directory(p.join(keep.path, name)),
      web: false,
    );
  }
  if (onCi) await _smoke(row, package, app, env);
}

Future<void> _smoke(
  AcceptRow row,
  Directory package,
  Directory app,
  Map<String, String> env,
) async {
  final smoke = row.smoke;
  if (smoke != null) {
    if (Platform.isLinux) {
      await _must(
        'xvfb-run',
        ['-a', _flutter, ...smoke],
        from: app.path,
        env: env,
      );
    } else {
      await _must(_flutter, smoke, from: app.path, env: env);
    }
  }
  if (row.webSetup) {
    await _must(
      'bash',
      ['tool/run_web_test.sh', 'opfs', _flutter],
      from: package.path,
      env: env,
    );
  }
}
