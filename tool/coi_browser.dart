// Runs a browser for `dart test` behind a proxy that adds the COOP and COEP
// headers, so the page is cross-origin isolated and Atomics mode runs under
// real headers. `dart test` serves its page itself and takes no headers.
//
// The tool/coi_*.sh scripts stand in for the browser program
// (dart_test.yaml). Firefox gets the test page's address in a redirect file
// among its arguments, safaridriver over its own HTTP protocol, and a phone's
// browser as an argument. Each way the address is rewritten to the proxy's.

//
// COI_BROWSER names the real program.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

const _headers = {
  'cross-origin-opener-policy': 'same-origin',
  'cross-origin-embedder-policy': 'require-corp',
  'cross-origin-resource-policy': 'cross-origin',
};

Future<void> main(List<String> args) async {
  final real = Platform.environment['COI_BROWSER'];
  if (real == null || real.isEmpty) {
    stderr.writeln('coi_browser: COI_BROWSER names no browser program');
    exit(64);
  }
  final port = args.indexOf('--port');
  final int code;
  if (port >= 0) {
    code = await _safari(real, args, int.parse(args[port + 1]));
  } else if (args.any((a) => a.endsWith('redirect.html'))) {
    code = await _firefox(real, args);
  } else {
    code = await _byArgument(real, args);
  }
  exit(code);
}

Future<int> _firefox(String real, List<String> args) async {
  final redirect = File(args.firstWhere((a) => a.endsWith('redirect.html')));
  final script = await redirect.readAsString();
  final address = RegExp('location = (".*")').firstMatch(script)![1]!;
  final url = Uri.parse(jsonDecode(address) as String);
  final proxied = await _proxy(url);
  await redirect.writeAsString(
    '<script>location = ${jsonEncode(proxied.toString())}</script>',
  );
  return _run(await Process.start(real, args));
}

/// A program that takes the page's address as an argument, such as the one
/// that opens it on a phone.
Future<int> _byArgument(String real, List<String> args) async {
  final rewritten = [
    for (final a in args)
      a.startsWith('http://') ? (await _proxy(Uri.parse(a))).toString() : a,
  ];
  return _run(await Process.start(real, rewritten));
}

Future<int> _safari(String real, List<String> args, int port) async {
  // The port opens first: `dart test` tries a refused one for little more than
  // a second and then ends the run, and a driver can take longer to start.
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
  final driverPort = await _freePort();
  final driver = await Process.start(real, [
    ...args.sublist(0, args.indexOf('--port')),
    '--port',
    '$driverPort',
  ]);
  // A request is held until the driver answers: one it could not forward yet
  // would end the run.
  final driverAnswers = _answers(driverPort);
  final client = HttpClient();
  server.listen((request) async {
    var body = await utf8.decodeStream(request);
    await driverAnswers;
    if (request.uri.path.endsWith('/url') && request.method == 'POST') {
      final json = jsonDecode(body) as Map<String, Object?>;
      json['url'] = (await _proxy(
        Uri.parse(json['url']! as String),
      )).toString();
      body = jsonEncode(json);
    }
    await _forward(
      client,
      request,
      Uri.parse('http://localhost:$driverPort${request.uri}'),
      utf8.encode(body),
    );
  });
  return _run(driver);
}

/// A server on loopback that serves [url]'s origin with the headers, and the
/// address of [url] on it.
///
/// The runner tells its page the address of each test page over the
/// websocket, so the websocket runs through the proxy too and the runner's
/// port in its messages becomes the proxy's. Without that the test frame is on
/// the runner's own port, where no header reaches it.
Future<Uri> _proxy(Uri url) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final client = HttpClient()..autoUncompress = false;
  String moved(String text) => text
      .replaceAll('localhost:${url.port}', 'localhost:${server.port}')
      .replaceAll('localhost%3A${url.port}', 'localhost%3A${server.port}');
  server.listen((request) async {
    final target = url.replace(
      path: request.uri.path,
      query: request.uri.query,
    );
    if (WebSocketTransformer.isUpgradeRequest(request)) {
      await _relay(request, target.replace(scheme: 'ws'), moved);
      return;
    }
    await _forward(
      client,
      request,
      target,
      await request.fold<List<int>>([], (all, chunk) => all..addAll(chunk)),
      extra: _headers,
    );
  });
  return Uri.parse(moved(url.toString()));
}

/// Joins the page's websocket to the runner's at [target], passing what the
/// runner says through [moved].
Future<void> _relay(
  HttpRequest request,
  Uri target,
  String Function(String) moved,
) async {
  final runner = await WebSocket.connect('$target');
  final page = await WebSocketTransformer.upgrade(request);
  runner.listen(
    (message) => page.add(message is String ? moved(message) : message),
    onDone: page.close,
  );
  page.listen(
    runner.add,
    onDone: () {
      // 1001 is a reload or another page; 1006 a page, network or browser
      // process that is gone. The runner gets the code and prints none.
      _say('the page closed its websocket with code ${page.closeCode}');
      unawaited(runner.close());
    },
  );
}

/// Says [what] on stderr, which `dart test` shows only for a browser that
/// failed, and in the file PHONE_LOG names, which make follows.
void _say(String what) {
  final now = DateTime.now().toUtc().toIso8601String().substring(11, 19);
  final line = '$now coi_browser: $what';
  stderr.writeln(line);
  final log = Platform.environment['PHONE_LOG'];
  if (log != null && log.isNotEmpty) {
    File(log).writeAsStringSync('$line\n', mode: FileMode.append);
  }
}

Future<void> _forward(
  HttpClient client,
  HttpRequest request,
  Uri target,
  List<int> body, {
  Map<String, String> extra = const {},
}) async {
  try {
    final outgoing = await client.openUrl(request.method, target);
    outgoing.followRedirects = false;
    request.headers.forEach((name, values) {
      if (name != 'host' && name != 'content-length') {
        outgoing.headers.set(name, values.join(', '));
      }
    });
    outgoing.contentLength = body.length;
    outgoing.add(body);
    final incoming = await outgoing.close();
    final response = request.response..statusCode = incoming.statusCode;
    response.contentLength = incoming.contentLength;
    incoming.headers.forEach((name, values) {
      if (name != 'content-length' && name != 'transfer-encoding') {
        response.headers.set(name, values.join(', '));
      }
    });
    extra.forEach(response.headers.set);
    await response.addStream(incoming);
    await response.close();
  } on Exception catch (error) {
    stderr.writeln('coi_browser: $target: $error');
    request.response.statusCode = HttpStatus.badGateway;
    await request.response.close();
  }
}

/// Waits for [child], and passes on the signal `dart test` stops a browser
/// with.
Future<int> _run(Process child) {
  // Added, never piped: a pipe binds the sink, and this program writes its own
  // errors to stderr while the browser runs.
  child.stdout.listen(stdout.add);
  child.stderr.listen(stderr.add);
  for (final signal in [ProcessSignal.sigterm, ProcessSignal.sigint]) {
    signal.watch().listen((_) => child.kill(signal));
  }
  return child.exitCode;
}

Future<int> _freePort() async {
  final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = socket.port;
  await socket.close();
  return port;
}

Future<void> _answers(int port) async {
  for (var attempt = 0; attempt < 100; attempt++) {
    try {
      final socket = await Socket.connect('localhost', port);
      socket.destroy();
      return;
    } on SocketException {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }
}
