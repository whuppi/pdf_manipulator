// The port `tool/coi_browser.dart` gives `dart test` in safaridriver's place
// opens at once, however long safaridriver takes to answer: `dart test` tries a
// refused port for little more than a second, and then fails the suite.
//
// io-exempt: runs the program with a stand-in driver and connects to it.

@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import '../harness/timeouts.dart';

/// How long the stand-in driver takes to listen. Far above the program's own
/// start, so that a port which waits for the driver is told apart.
const _driverStart = Duration(seconds: 8);

/// A driver that listens late and answers each request.
final _driver =
    '''
import 'dart:io';

Future<void> main(List<String> args) async {
  await Future<void>.delayed(const Duration(seconds: ${_driverStart.inSeconds}));
  final port = int.parse(args[args.indexOf('--port') + 1]);
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
  await for (final request in server) {
    request.response.write('the driver answers');
    await request.response.close();
  }
}
''';

void main() {
  test('the port in safaridriver\'s place opens before the driver answers, '
      'and passes the request on once it does', () async {
    final folder = Directory.systemTemp.createTempSync('coi_browser_test');
    addTearDown(() => folder.deleteSync(recursive: true));
    final driver = File('${folder.path}/driver.dart')
      ..writeAsStringSync(_driver);
    final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = probe.port;
    await probe.close();

    final clock = Stopwatch()..start();
    final program = await Process.start(
      Platform.resolvedExecutable,
      ['tool/coi_browser.dart', driver.path, '--port', '$port'],
      environment: {'COI_BROWSER': Platform.resolvedExecutable},
    );
    addTearDown(() async {
      program.kill();
      await program.exitCode;
    });

    while (true) {
      try {
        (await Socket.connect(InternetAddress.loopbackIPv4, port)).destroy();
        break;
      } on SocketException {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    }
    expect(
      clock.elapsed,
      lessThan(_driverStart),
      reason: 'the port waited for the driver',
    );

    final client = HttpClient();
    addTearDown(client.close);
    final request = await client.post('127.0.0.1', port, '/session');
    final response = await request.close();
    expect(await response.transform(utf8.decoder).join(), 'the driver answers');
  }, timeout: t(60));
}
