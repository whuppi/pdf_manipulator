// The example's smoke test compiled by dart2wasm, run in headless Chrome in
// every mode such an app can reach: a browser with WasmGC can lack JSPI, and
// an isolated page runs JSPI too.
//
// `flutter drive` cannot do this: it serves a dart2wasm build with the
// isolation headers whatever it is told, so no other mode would ever run on
// the page an app without them has. This serves the built app itself, with the
// headers only where a run says so, and reads the test's result from the
// page's console.
//
//   dart tool/web_wasm_smoke.dart <flutter command...>
//
// Run from the package root. CHROME_EXECUTABLE names a Chrome that is not in
// the usual place; WEB_TEST_DEADLINE is each run's limit in seconds.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// A name that is not this machine's to the browser, so a page served under it
/// over plain http is not a secure context, in the page and in the worker.
const _insecureHost = 'insecure.test';

/// Each run's mode, whether its page is served isolated, and under which name.
/// `auto` forces no mode: the engine picks one from what the page has.
const _runs = [
  ('atomics', true, '127.0.0.1'),
  ('jspi', false, '127.0.0.1'),
  ('jspi', true, '127.0.0.1'),
  ('opfs', false, '127.0.0.1'),
  ('asyncify', false, '127.0.0.1'),
  ('auto', false, _insecureHost),
];

const _types = {
  'html': 'text/html',
  'js': 'text/javascript',
  'mjs': 'text/javascript',
  'json': 'application/json',
  'wasm': 'application/wasm',
};

Future<void> main(List<String> flutter) async {
  if (flutter.isEmpty) {
    stderr.writeln('usage: dart tool/web_wasm_smoke.dart <flutter command...>');
    exit(64);
  }
  final failed = <String>[];
  for (final (mode, isolated, host) in _runs) {
    final name =
        '$mode${isolated ? ', isolated page' : ''}'
        '${host == _insecureHost ? ', not a secure context' : ''}';
    stdout.writeln('=== Example web dart2wasm: $name ===');
    final passed = await _run(flutter, mode, isolated, host);
    stdout.writeln(
      '=== Example web dart2wasm: $name: '
      '${passed ? 'All tests passed' : 'FAILED'} ===',
    );
    if (!passed) failed.add(name);
  }
  if (failed.isNotEmpty) {
    stderr.writeln('dart2wasm smoke test failed: ${failed.join('; ')}');
    exit(1);
  }
}

Future<bool> _run(
  List<String> flutter,
  String mode,
  bool isolated,
  String host,
) async {
  final build = await Process.start(
    flutter.first,
    [
      ...flutter.skip(1),
      'build',
      'web',
      '--wasm',
      '--no-wasm-dry-run',
      '--target=integration_test/pdf_smoke_test.dart',
      '--dart-define=PDF_IO_MODE=$mode',
      '--dart-define=PDF_PAGE_ISOLATED=$isolated',
    ],
    workingDirectory: 'example',
    mode: ProcessStartMode.inheritStdio,
  );
  if (await build.exitCode != 0) return false;
  final server = await _serve(Directory('example/build/web'), isolated);
  final profile = await Directory.systemTemp.createTemp('pdf_wasm_smoke');
  Process? chrome;
  try {
    chrome = await Process.start(_chrome(), [
      '--headless',
      '--disable-gpu',
      '--no-sandbox',
      '--no-first-run',
      '--remote-debugging-port=0',
      '--host-resolver-rules=MAP $_insecureHost 127.0.0.1',
      '--user-data-dir=${profile.path}',
      'about:blank',
    ]);
    return await _result(
      await _page(chrome),
      Uri.parse('http://$host:${server.port}/'),
      secure: host != _insecureHost,
    );
  } finally {
    chrome?.kill();
    await chrome?.exitCode;
    await server.close(force: true);
    await _remove(profile);
  }
}

/// Deletes a browser's profile. The browser's own processes may still write to
/// it for a moment after the one that was started has exited; a profile that
/// stays is left for the system's temporary folder cleanup, never a failed run.
Future<void> _remove(Directory profile) async {
  for (var attempt = 0; attempt < 20; attempt++) {
    try {
      await profile.delete(recursive: true);
      return;
    } on FileSystemException {
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
  }
  stderr.writeln('could not remove ${profile.path}');
}

String _chrome() {
  final named = Platform.environment['CHROME_EXECUTABLE'];
  if (named != null && named.isNotEmpty) return named;
  if (Platform.isMacOS) {
    return '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
  }
  if (Platform.isWindows) {
    return '${Platform.environment['PROGRAMFILES']}'
        r'\Google\Chrome\Application\chrome.exe';
  }
  return 'google-chrome';
}

Future<HttpServer> _serve(Directory root, bool isolated) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    final segments = request.uri.pathSegments.where((s) => s.isNotEmpty);
    final path = segments.isEmpty ? 'index.html' : segments.join('/');
    final file = File('${root.path}/$path');
    final response = request.response;
    if (segments.contains('..') || !file.existsSync()) {
      response.statusCode = HttpStatus.notFound;
    } else {
      response.headers.set(
        HttpHeaders.contentTypeHeader,
        _types[path.split('.').last] ?? 'application/octet-stream',
      );
      if (isolated) {
        response.headers
          ..set('cross-origin-opener-policy', 'same-origin')
          ..set('cross-origin-embedder-policy', 'credentialless');
      }
      await response.addStream(file.openRead());
    }
    await response.close();
  });
  return server;
}

/// A DevTools connection to the page [chrome] opened.
Future<WebSocket> _page(Process chrome) async {
  final port = Completer<int>();
  chrome.stderr.transform(utf8.decoder).transform(const LineSplitter()).listen((
    line,
  ) {
    final match = RegExp(
      r'DevTools listening on ws://[^:]+:(\d+)/',
    ).firstMatch(line);
    if (match != null && !port.isCompleted) port.complete(int.parse(match[1]!));
  });
  unawaited(chrome.stdout.drain<void>());
  final client = HttpClient();
  try {
    final request = await client.getUrl(
      Uri.parse(
        'http://127.0.0.1:'
        '${await port.future.timeout(const Duration(seconds: 30))}/json',
      ),
    );
    final targets =
        jsonDecode(await utf8.decodeStream(await request.close()))
            as List<Object?>;
    final page = targets.cast<Map<String, Object?>>().firstWhere(
      (t) => t['type'] == 'page',
    );
    return await WebSocket.connect(page['webSocketDebuggerUrl']! as String);
  } finally {
    client.close();
  }
}

/// Opens [url] and prints its console until the test reports, true when every
/// test passed. A run that never reports fails at its deadline.
Future<bool> _result(WebSocket page, Uri url, {required bool secure}) async {
  final limit = Duration(
    seconds: int.parse(Platform.environment['WEB_TEST_DEADLINE'] ?? '600'),
  );
  final outcome = Completer<bool>();
  var asked = false;
  bool? isSecure;
  page.listen((message) {
    final event = jsonDecode(message as String) as Map<String, Object?>;
    if (event['id'] == 3) {
      final result = event['result']! as Map<String, Object?>;
      isSecure = (result['result']! as Map<String, Object?>)['value']! as bool;
      stdout.writeln('isSecureContext=$isSecure');
    }
    if (event['method'] != 'Runtime.consoleAPICalled') return;
    // Asked once the page runs, so the answer is that page's.
    if (!asked) {
      asked = true;
      page.add(
        jsonEncode({
          'id': 3,
          'method': 'Runtime.evaluate',
          'params': {'expression': 'isSecureContext', 'returnByValue': true},
        }),
      );
    }
    final args =
        (event['params']! as Map<String, Object?>)['args']! as List<Object?>;
    final line = [
      for (final a in args.cast<Map<String, Object?>>())
        a['value'] ?? a['description'],
    ].join(' ');
    stdout.writeln(line);
    if (outcome.isCompleted) return;
    if (line.contains('All tests passed!')) outcome.complete(true);
    if (line.contains('Some tests failed')) outcome.complete(false);
  });
  page
    ..add(jsonEncode({'id': 1, 'method': 'Runtime.enable'}))
    ..add(
      jsonEncode({
        'id': 2,
        'method': 'Page.navigate',
        'params': {'url': '$url'},
      }),
    );
  try {
    final passed = await outcome.future.timeout(limit, onTimeout: () => false);
    return passed && isSecure == secure;
  } finally {
    await page.close();
  }
}
