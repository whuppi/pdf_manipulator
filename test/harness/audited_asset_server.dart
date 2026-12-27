// Hybrid isolate asset server that reports what the browser asks for, can hide
// files, and can serve a web host's faults.
//
// Same job as asset_server.dart. The spawn message is a map of the faults the
// server starts with; later messages from the test side change them and
// round-trip the log:
//
//   hide             paths (as requested, e.g.
//                    `web_assets/pdf_manipulator_engine_asyncify_bg.0.wasm`) the server
//                    answers with 404;
//   spa              true: a single-page-app host, which answers every path
//                    that is hidden or has no file with 200 and an HTML page;
//   manifestWithout  module names the served pdf_manipulator_engine_manifest.json leaves
//                    out, as the manifest of an app that did not ship them;
//   corrupt          paths whose served body has one byte changed;
//   truncate         paths whose served body lacks its last bytes;
//   record           the body served as web_assets/pdf_manipulator_setup.json;
//   manifestRevised  true: the served manifest lists another hash for each
//                    module, as a server updated since it was first read;
//   drop             paths whose connection closes with no answer, as a
//                    network that is gone;
//   stall            paths that are never answered;
//   slow             paths answered only after three seconds;
//   maxAge           seconds a browser may keep a file it was served, as a
//                    host with a long cache says;
//   noResourcePolicy true: no response carries Cross-Origin-Resource-Policy,
//                    as a host that sends CORS alone;
//   eventDelayMs     every message to the test side waits this long, in
//                    order: a slow channel, which the harness's own proof
//                    uses.
//   swap             a map from a path to the path whose file is served in its
//                    place: a valid file that is the wrong one;
//
// Messages from the test side:
//
//   {'faults': {...}}  replaces the faults above (eventDelayMs stays);
//   {'ping': n}        is answered with {'ack': n} on the channel the
//                      requests travel, so an ack arrives after every
//                      request the server had seen before the ping;
//   {'close': true}    ends the server.
//
// A request path may start with a scope segment `t<number>/`, which the
// server drops before it looks at the path: one server serves every test of
// a group, each from its own location. The channel carries the port first,
// then one string per request, `METHOD path` with the scope dropped, in the
// order the server saw them.
//
//   final channel = spawnHybridUri('/test/harness/audited_asset_server.dart',
//       message: {'hide': ['web_assets/pdf_manipulator_engine_asyncify_bg.0.wasm']},
//       stayAlive: true);
//   final events = StreamQueue(channel.stream);
//   final port = (await events.next as double).toInt();

// io-exempt: hybrid-isolate harness; runs an HttpServer so chrome tests can
// fetch web_assets/.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as io;
import 'package:shelf_static/shelf_static.dart';
import 'package:stream_channel/stream_channel.dart';

const _manifest = 'web_assets/pdf_manipulator_engine_manifest.json';
const _record = 'web_assets/pdf_manipulator_setup.json';
final _scope = RegExp(r'^t\d+$');

/// The faults the server serves right now.
class _Faults {
  _Faults(Map<Object?, Object?> options)
    : hidden = _paths(options, 'hide'),
      corrupt = _paths(options, 'corrupt'),
      truncate = _paths(options, 'truncate'),
      without = _paths(options, 'manifestWithout'),
      swap = {
        for (final e in ((options['swap'] as Map?) ?? const {}).entries)
          '${e.key}': '${e.value}',
      },
      dropped = _paths(options, 'drop'),
      stalled = _paths(options, 'stall'),
      slowed = _paths(options, 'slow'),
      record = options['record'] as String?,
      revised = options['manifestRevised'] == true,
      spa = options['spa'] == true;

  final Set<String> hidden;
  final Set<String> corrupt;
  final Set<String> truncate;
  final Set<String> without;
  final Map<String, String> swap;
  final Set<String> dropped;
  final Set<String> stalled;
  final Set<String> slowed;
  final String? record;
  final bool revised;
  final bool spa;

  static Set<String> _paths(Map<Object?, Object?> options, String key) => {
    for (final path in (options[key] as List?) ?? const []) '$path',
  };
}

Future<void> hybridMain(StreamChannel<Object?> channel, Object? message) async {
  final options = (message as Map?) ?? const {};
  var faults = _Faults(options);
  final delay = Duration(
    milliseconds: ((options['eventDelayMs'] as num?) ?? 0).toInt(),
  );

  // Every message to the test side leaves through here, in order, so a delay
  // slows the requests and the acks alike and never reorders them.
  var queue = Future<void>.value();
  void send(Object message) {
    if (delay == Duration.zero) {
      channel.sink.add(message);
      return;
    }
    queue = queue
        .then((_) => Future<void>.delayed(delay))
        .then((_) => channel.sink.add(message));
  }

  // A host of these files sends both: an isolated page's browser may ask for
  // the second (Firefox before 120 does, of every module a worker imports).
  final headers = {
    'Access-Control-Allow-Origin': '*',
    if (options['noResourcePolicy'] != true)
      'Cross-Origin-Resource-Policy': 'cross-origin',
  };
  final maxAge = options['maxAge'];
  final cache = <String, String>{
    if (maxAge != null) 'cache-control': 'public, max-age=$maxAge',
  };
  final server = await HttpServer.bind('localhost', 0);
  final files = createStaticHandler('.');
  Response page() => Response.ok(
    '<!doctype html><title>app</title>',
    headers: {...headers, 'content-type': 'text/html'},
  );
  io.serveRequests(server, (Request incoming) async {
    var request = incoming;
    final first = request.url.pathSegments.firstOrNull;
    if (first != null && _scope.hasMatch(first)) {
      request = request.change(path: first);
    }
    if (request.method == 'OPTIONS') {
      return Response.ok(null, headers: headers);
    }
    final path = request.url.path;
    send('${request.method} $path');
    final now = faults;
    if (now.stalled.contains(path)) return Completer<Response>().future;
    if (now.slowed.contains(path)) {
      await Future<void>.delayed(const Duration(seconds: 3));
    }
    if (now.dropped.contains(path)) {
      request.hijack((connection) => connection.sink.close());
    }
    if (path == _record && now.record != null) {
      return Response.ok(
        now.record,
        headers: {...headers, 'content-type': 'application/json'},
      );
    }
    if (now.hidden.contains(path)) {
      return now.spa ? page() : Response.notFound('hidden', headers: headers);
    }
    // A manifest the server rewrites is answered from its own bytes, so the
    // date of the file on disk cannot answer "not modified" for it.
    if (path == _manifest && (now.without.isNotEmpty || now.revised)) {
      final json = jsonDecode(File(path).readAsStringSync()) as Map;
      json.removeWhere((module, _) => now.without.contains(module));
      if (now.revised) {
        for (final module in json.values) {
          (module as Map)['sha256'] = 'f' * 64;
        }
      }
      return Response.ok(
        jsonEncode(json),
        headers: {...headers, 'content-type': 'application/json'},
      );
    }
    final served = now.swap[path];
    final response = (await files(
      served == null
          ? request
          : Request(
              request.method,
              request.requestedUri.replace(path: '/$served'),
            ),
    )).change(headers: {...headers, ...cache});
    if (response.statusCode == 404 && now.spa) return page();
    if (response.statusCode != 200 || request.method != 'GET') return response;
    if (now.corrupt.contains(path) || now.truncate.contains(path)) {
      // One copy into a byte buffer: a part is 16 MiB, and a list of ints
      // built byte by byte takes seconds on a slow runner.
      final builder = BytesBuilder(copy: false);
      await response.read().forEach(builder.add);
      var bytes = builder.takeBytes();
      if (now.corrupt.contains(path)) bytes[bytes.length ~/ 2] ^= 0xff;
      if (now.truncate.contains(path)) {
        bytes = Uint8List.sublistView(bytes, 0, bytes.length - 16);
      }
      return Response.ok(
        bytes,
        headers: {...headers, 'content-type': 'application/wasm'},
      );
    }
    return response;
  });
  channel.sink.add(server.port);

  final done = Completer<void>();
  channel.stream.listen(
    (Object? command) {
      final map = command as Map;
      if (map['faults'] != null) {
        faults = _Faults(map['faults'] as Map);
      } else if (map['ping'] != null) {
        send({'ack': map['ping']});
      } else if (map['close'] == true && !done.isCompleted) {
        done.complete();
      }
    },
    onDone: () {
      if (!done.isCompleted) done.complete();
    },
  );
  await done.future;
  await queue;
  await server.close(force: true);
}
