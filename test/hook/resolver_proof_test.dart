// The resolver puts a binary into an app. A release asset is used only when it
// matches the pinned hash, on every path: the download, and the file a
// download left behind.
//
// io-exempt: the resolver reads and writes files, and downloads from a server.

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:pdf_manipulator/src/hook/resolver.dart';
import 'package:test/test.dart';

const _served = 'the bytes the release serves';

/// A stderr that keeps what is written to it.
final class _Stderr implements Stdout {
  final text = StringBuffer();

  @override
  void writeln([Object? object = '']) => text.writeln(object);

  @override
  Future<void> close() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  late HttpServer server;
  late Directory dir;
  late File dest;

  setUp(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      request.response.add(utf8.encode(_served));
      await request.response.close();
    });
    dir = Directory.systemTemp.createTempSync('resolver');
    dest = File('${dir.path}/out/libasset');
  });

  tearDown(() async {
    await server.close(force: true);
    dir.deleteSync(recursive: true);
  });

  /// A release build of a package with no vendor source to compile.
  ResolveRequest request(
    String? hash, {
    int maxBytes = maxAssetBytes,
    Duration attemptTime = maxAttemptTime,
  }) => ResolveRequest(
    assetName: 'libasset',
    downloadUrl: 'http://127.0.0.1:${server.port}/libasset',
    dest: dest,
    version: '7.0.0',
    packageRoot: dir.uri,
    expectedHash: hash,
    maxBytes: maxBytes,
    attemptTime: attemptTime,
    compile: (_, _) async => fail('there is no source'),
  );

  test('a download that matches its pinned hash is used', () async {
    final hash = sha256.convert(utf8.encode(_served)).toString();
    expect(await resolveAsset(request(hash)), isTrue);
    expect(dest.readAsStringSync(), _served);
  });

  test('a download with no pinned hash is refused', () async {
    await expectLater(resolveAsset(request(null)), throwsStateError);
    expect(dest.existsSync(), isFalse);
  });

  test('a file left behind with no pinned hash is not used', () async {
    dest.createSync(recursive: true);
    dest.writeAsStringSync('planted');
    await expectLater(resolveAsset(request(null)), throwsStateError);
  });

  test('a download past the size bound stops and is not used', () async {
    final hash = sha256.convert(utf8.encode(_served)).toString();
    await expectLater(
      resolveAsset(request(hash, maxBytes: 4)),
      throwsStateError,
    );
    expect(dest.existsSync(), isFalse);
    expect(File('${dest.path}.partial').existsSync(), isFalse);
  });

  test('a server that never ends a download does not hold the build', () async {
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
    final slow = ResolveRequest(
      assetName: 'libasset',
      downloadUrl: 'http://127.0.0.1:${drip.port}/libasset',
      dest: dest,
      version: '7.0.0',
      packageRoot: dir.uri,
      expectedHash: '0' * 64,
      attemptTime: const Duration(milliseconds: 300),
      compile: (_, _) async => fail('there is no source'),
    );
    await expectLater(resolveAsset(slow), throwsStateError);
    expect(dest.existsSync(), isFalse);
  });

  test(
    'a refused download is named in the error that ends the build',
    () async {
      await expectLater(
        resolveAsset(request('0' * 64)),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('does not match the pinned hash'),
          ),
        ),
      );
    },
  );

  test('a download that differs from its pinned hash is refused and said '
      'on stderr', () async {
    final said = _Stderr();
    addTearDown(said.close);
    await IOOverrides.runZoned(
      () => expectLater(resolveAsset(request('0' * 64)), throwsStateError),
      stderr: () => said,
    );
    expect(dest.existsSync(), isFalse);
    expect(said.text.toString(), contains('does not match the pinned hash'));
  });
}
