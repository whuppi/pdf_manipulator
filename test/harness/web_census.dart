// What a web run prints when the engine fails without saying why: a browser
// reports a trap as a bare `unreachable`, and a worker that cannot get its
// memory may not start at all. The counts say whether workers, their modules'
// memory or the jobs' shared buffers had piled up by then.

import 'package:pdf_manipulator/src/runtime/pool.dart' show ExecutorPool;
import 'package:pdf_manipulator/src/runtime/web/lease.dart' show WebCensus;
import 'package:test/test.dart';
import 'package:web/web.dart' as web;

String _counts() {
  final pool = ExecutorPool.census;
  String mib(int bytes) => (bytes / (1 << 20)).toStringAsFixed(1);
  return 'pools ${pool.pools} live ${pool.live} idle ${pool.idle} '
      'workers ${WebCensus.workers} booted ${ExecutorPool.totalBoots} '
      'modules ${mib(WebCensus.moduleBytes)} MiB '
      'shared made ${mib(WebCensus.sharedBytesMade)} MiB '
      'held ${mib(WebCensus.sharedBytesHeld)} MiB';
}

/// Call first in a web runner's `main`. After each test in which the count of
/// traps or of failed worker starts rose, it prints the counts; the line stands
/// in that test's own output. Some tests provoke a failed start on purpose, so
/// read the first such line under a test that does not. On Safari 15, which has
/// shown such a run, it prints them after every test, so that a climb can be
/// told from a jump.
void reportWebCensus() {
  var told = 0;
  final everyTest = web.window.navigator.userAgent.contains('OS 15_');
  tearDown(() {
    final failures = WebCensus.traps + WebCensus.failedStarts;
    if (failures > told) {
      told = failures;
      print(
        'census after a failure (${WebCensus.traps} traps, '
        '${WebCensus.failedStarts} failed starts): ${_counts()}',
      );
    } else if (everyTest) {
      print('census: ${_counts()}');
    }
  });
}
