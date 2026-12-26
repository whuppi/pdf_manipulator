// What a refused release file leaves behind: its reason in the receipt, and in
// the error that ends the build.
//
// io-exempt: serves a release file and reads the receipt the hook writes.

@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';
import 'package:pdf_manipulator/src/hook/engine_compiler.dart';
import 'package:pdf_manipulator/src/hook/receipt.dart';
import 'package:pdf_manipulator/src/hook/resolver.dart';
import 'package:test/test.dart';

void main() {
  late HttpServer server;
  late Directory dir;

  setUp(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      request.response.add(utf8.encode('the bytes the release serves'));
      await request.response.close();
    });
    dir = Directory.systemTemp.createTempSync('refused');
    // A vendor source, so a refused file leads to the source build.
    File('${dir.path}/vendor/pdf_oxide/Cargo.toml').createSync(recursive: true);
  });

  tearDown(() async {
    await server.close(force: true);
    dir.deleteSync(recursive: true);
  });

  ResolveRequest request({
    String? hash,
    int maxBytes = maxAssetBytes,
    Duration attemptTime = maxAttemptTime,
    required void Function(DownloadFailure?) compiled,
  }) => ResolveRequest(
    assetName: 'libasset',
    downloadUrl: 'http://127.0.0.1:${server.port}/libasset',
    dest: File('${dir.path}/out/libasset'),
    version: '7.0.0',
    packageRoot: dir.uri,
    expectedHash: hash,
    maxBytes: maxBytes,
    attemptTime: attemptTime,
    onRung: (rung, {required verified, refused}) =>
        writeReceipt(Directory('${dir.path}/receipt'), [
          (
            asset: 'libasset',
            target: const {
              'os': 'linux',
              'arch': 'x64',
              'sdk': '-',
              'link': 'dynamic',
            },
            rung: rung,
            verified: verified,
            refused: refused,
          ),
        ]),
    compile: (dest, failure) async {
      compiled(failure);
      dest.writeAsStringSync('built');
    },
  );

  Map<String, Object?> receipt() {
    final json =
        jsonDecode(
              File('${dir.path}/receipt/$receiptFileName').readAsStringSync(),
            )
            as Map<String, Object?>;
    return (json['asks']! as List).single as Map<String, Object?>;
  }

  test('a file with no pinned hash leaves a receipt that names why', () async {
    DownloadFailure? seen;
    await resolveAsset(request(compiled: (f) => seen = f));
    final ask = receipt();
    expect(ask['rung'], 'compile');
    expect(ask['verified'], isFalse);
    expect(ask['refused'], contains('no hash is pinned'));
    expect(seen!.unpinned, isTrue);
  });

  test('the error without Rust says what was asked, the refusal, and only '
      'then the toolchain', () async {
    DownloadFailure? seen;
    await resolveAsset(request(compiled: (f) => seen = f));
    final input = BuildInputBuilder()
      ..setupShared(
        packageRoot: dir.uri,
        packageName: 'pdf_manipulator',
        outputDirectoryShared: dir.uri.resolve('shared/'),
        outputFile: dir.uri.resolve('output.json'),
      )
      ..addExtension(
        CodeAssetExtension(
          targetArchitecture: Architecture.x64,
          targetOS: OS.linux,
          linkModePreference: LinkModePreference.dynamic,
        ),
      );
    final message = missingRustMessage(
      Directory.current.uri,
      because: sourceBuildReason(
        BuildInput(input.json).config.code,
        assetName: 'libasset',
        version: '7.0.0',
        custom: false,
        missing: seen!.missing,
        unpinned: seen!.unpinned,
        failure: seen!.reason,
      ),
    );
    final asked = message.indexOf('linux x64, link mode dynamic');
    final refused = message.indexOf('was refused: no hash is pinned for it');
    final rust = message.indexOf('must be compiled from source');
    expect(asked, isNonNegative, reason: message);
    expect(refused, greaterThan(asked), reason: message);
    expect(rust, greaterThan(refused), reason: message);
    expect(message, isNot(contains('holds no')));
    expect(message, isNot(contains('download of')));
  });

  test('a download past the size limit says which limit', () async {
    DownloadFailure? seen;
    await resolveAsset(
      request(hash: '0' * 64, maxBytes: 4, compiled: (f) => seen = f),
    );
    expect(seen!.refused, isTrue);
    expect(seen!.reason, contains('size limit of 4 bytes'));
    expect(receipt()['refused'], contains('size limit'));
  });

  test('a download past the time limit says which limit', () async {
    var sending = true;
    addTearDown(() => sending = false);
    final drip = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => drip.close(force: true));
    drip.listen((request) async {
      request.response.bufferOutput = false;
      while (sending) {
        request.response.add([0]);
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    });
    DownloadFailure? seen;
    await resolveAsset(
      ResolveRequest(
        assetName: 'libasset',
        downloadUrl: 'http://127.0.0.1:${drip.port}/libasset',
        dest: File('${dir.path}/out/libasset'),
        version: '7.0.0',
        packageRoot: dir.uri,
        expectedHash: '0' * 64,
        attemptTime: const Duration(seconds: 1),
        compile: (dest, failure) async {
          seen = failure;
          dest.writeAsStringSync('built');
        },
      ),
    );
    expect(seen!.refused, isTrue);
    expect(seen!.reason, contains('time limit of 1 seconds'));
  });
}
