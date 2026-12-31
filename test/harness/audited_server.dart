// A running audited_asset_server.dart, from the test's side: its port and the
// requests it has seen.

import 'dart:async';

import 'package:stream_channel/stream_channel.dart';
import 'package:test/test.dart';

/// A server that hides some paths and lists every request it gets.
class AuditedServer {
  AuditedServer._(this.port, this._channel, this._events, this.requests);

  final int port;
  final StreamChannel<Object?> _channel;
  final StreamIterator<Object?> _events;
  final List<String> requests;

  final _acks = <int, Completer<void>>{};
  var _pings = 0;
  var _scopes = 0;
  var _scope = '';

  /// Starts the server. [hide] paths answer 404; [spa], [manifestWithout],
  /// [corrupt], [truncate] and [swap] are the faults audited_asset_server.dart
  /// lists. [eventDelayMs] slows every message the server sends back, in order.
  static Future<AuditedServer> start(
    List<String> hide, {
    bool spa = false,
    List<String> manifestWithout = const [],
    List<String> corrupt = const [],
    List<String> truncate = const [],
    int eventDelayMs = 0,
    int? maxAge,
    bool resourcePolicy = true,
    Map<String, String> swap = const {},
  }) async {
    final StreamChannel<Object?> channel = spawnHybridUri(
      '/test/harness/audited_asset_server.dart',
      message: {
        'hide': hide,
        'spa': spa,
        'manifestWithout': manifestWithout,
        'corrupt': corrupt,
        'truncate': truncate,
        'eventDelayMs': eventDelayMs,
        'maxAge': maxAge,
        'noResourcePolicy': !resourcePolicy,
        'swap': swap,
      },
      stayAlive: true,
    );
    final events = StreamIterator(channel.stream);
    await events.moveNext();
    final audit = AuditedServer._(
      (events.current as double).toInt(),
      channel,
      events,
      [],
    );
    unawaited(audit._collect());
    return audit;
  }

  Future<void> _collect() async {
    while (await _events.moveNext()) {
      final event = _events.current;
      if (event is Map) {
        _acks.remove((event['ack']! as num).toInt())?.complete();
      } else {
        requests.add(event! as String);
      }
    }
  }

  /// Starts a test's own view of the server: the faults it serves from now,
  /// an empty request log, and a location of its own, so nothing a page kept
  /// from an earlier test (a manifest, a failure) answers for this one.
  /// [workerUrl] points there. Returns after every request the server saw
  /// before has been read and dropped.
  Future<void> begin(
    List<String> hide, {
    bool spa = false,
    List<String> manifestWithout = const [],
    List<String> corrupt = const [],
    List<String> truncate = const [],
    String? record,
    List<String> stall = const [],
    List<String> slow = const [],
  }) async {
    _channel.sink.add({
      'faults': {
        'hide': hide,
        'spa': spa,
        'manifestWithout': manifestWithout,
        'corrupt': corrupt,
        'truncate': truncate,
        'record': record,
        'stall': stall,
        'slow': slow,
      },
    });
    _scope = 't${++_scopes}/';
    await settle();
    requests.clear();
  }

  /// Replaces the faults from now, at the current location.
  Future<void> change({
    List<String> hide = const [],
    List<String> drop = const [],
    bool manifestRevised = false,
  }) async {
    _channel.sink.add({
      'faults': {
        'hide': hide,
        'drop': drop,
        'manifestRevised': manifestRevised,
      },
    });
    await settle();
  }

  /// The worker script of the current location: this server's own, or the
  /// one [begin] gave the test.
  String get workerUrl =>
      'http://localhost:$port/${_scope}web_assets/executor_worker.js';

  /// The requests whose path ends in `file`, as `METHOD path`.
  List<String> asked(String file) => [
    for (final r in requests)
      if (r.endsWith(file)) r,
  ];

  /// Returns once every request the server had seen when this was called is
  /// in [requests]: a ping travels the channel the requests travel, so its
  /// ack comes after them.
  Future<void> settle() {
    final n = ++_pings;
    final acked = _acks[n] = Completer<void>();
    _channel.sink.add({'ping': n});
    return acked.future;
  }

  /// Stops the server.
  Future<void> close() async {
    _channel.sink.add({'close': true});
    await _channel.sink.close();
  }
}
