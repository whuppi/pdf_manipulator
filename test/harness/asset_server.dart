// Hybrid isolate asset server for web tests.
//
// dart test -p chrome serves test code but NOT the package root.
// This server makes web_assets/ (executor_worker.js, *.wasm, glue JS)
// fetchable from the browser test via http://localhost:<port>/web_assets/...
//
// Usage:
//   final channel = spawnHybridUri('/test/harness/asset_server.dart', stayAlive: true);
//   final port = (await channel.stream.first as double).toInt();

// io-exempt: hybrid-isolate harness; runs an HttpServer so chrome tests can
// fetch web_assets/.
import 'dart:async';
import 'dart:io';

import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as io;
import 'package:shelf_static/shelf_static.dart';
import 'package:stream_channel/stream_channel.dart';

Middleware _cors() => createMiddleware(
  requestHandler: (req) =>
      req.method == 'OPTIONS' ? Response.ok(null, headers: _headers) : null,
  responseHandler: (res) => res.change(headers: _headers),
);

// A host of these files sends both: an isolated page's browser may ask for the
// second (Firefox before 120 does, of every module a worker imports).
const _headers = {
  'Access-Control-Allow-Origin': '*',
  'Cross-Origin-Resource-Policy': 'cross-origin',
};

/// The marks by which the worker says what its engine can do.
const _marks = [', tellsHeld: true', ', heldApart: engineHasDoor()'];

/// The engine's door as this version's worker asks for it.
const _door = "return typeof wasm.execute_own_sources === 'function';";

/// The argument by which the worker tells the engine how many sinks it has.
const _sinks = 'heldCount, sinkCount);';

/// [files], and sets of the web assets with an altered worker. `silent_assets/`
/// is as of 6.0.9, whose worker says nothing about held sources, and never
/// answers for the setup record, as a host that cannot be reached for it.
/// `old_engine_assets/` is this worker beside an engine without the door.
/// `no_sink_assets/` tells the engine of no sink, as a worker and an engine of
/// different versions can.
Handler _withAlteredWorkers(Handler files) => (request) async {
  final parts = request.url.pathSegments;
  final set = parts.isEmpty ? '' : parts.first;
  const sets = ['silent_assets', 'old_engine_assets', 'no_sink_assets'];
  if (!sets.contains(set)) return files(request);
  final name = parts.skip(1).join('/');
  if (set == 'silent_assets' && name == 'pdf_manipulator_setup.json') {
    return Completer<Response>().future;
  }
  if (name != 'executor_worker.js') {
    return files(
      Request(
        request.method,
        request.requestedUri.replace(path: '/web_assets/$name'),
      ),
    );
  }
  var source = await File('web_assets/$name').readAsString();
  final cuts = switch (set) {
    'silent_assets' => [for (final mark in _marks) (mark, '')],
    'old_engine_assets' => [(_door, 'return false;')],
    _ => [(_sinks, 'heldCount, 0);')],
  };
  for (final (from, to) in cuts) {
    if (!source.contains(from)) {
      return Response.internalServerError(body: 'the worker has no $from');
    }
    source = source.replaceFirst(from, to);
  }
  return Response.ok(source, headers: {'Content-Type': 'text/javascript'});
};

Future<void> hybridMain(StreamChannel<Object?> channel) async {
  final server = await HttpServer.bind('localhost', 0);
  io.serveRequests(
    server,
    const Pipeline()
        .addMiddleware(_cors())
        .addHandler(_withAlteredWorkers(createStaticHandler('.'))),
  );
  channel.sink.add(server.port);
  await channel.stream
      .listen(null)
      .asFuture<void>()
      .then<void>((_) => server.close());
}
