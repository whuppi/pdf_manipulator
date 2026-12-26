// An executor thread belongs to the isolate that booted it. An isolate that
// dies runs no Dart code, so the thread is ended by a native finalizer; and a
// boot that finds no thread free is refused, never left waiting.
//
// That the finalizer runs when the isolate ends, and not only when its group
// does, is what the VM does today, not what its API promises. A thread does not
// depend on it: a request to a gone isolate is refused and ends its read.
//
// io-exempt: isolates and the native thread count exist outside a browser only.

@TestOn('!browser')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:pdf_manipulator/pdf_manipulator.dart';
import 'package:pdf_manipulator/src/runtime/native/bindings.dart' as bindings;
import 'package:test/test.dart';

import '../../fixtures/handwritten.dart';
import '../../harness/test_source_sink.dart';
import '../../harness/timeouts.dart';

/// A source whose second read never answers, so the job reading it is still
/// running when its isolate ends.
class _StuckSource implements DataSource {
  _StuckSource(this.length);

  @override
  final int length;

  final reading = Completer<void>();

  @override
  Future<Uint8List> readAt(int offset, int count) {
    if (!reading.isCompleted) reading.complete();
    return Completer<Uint8List>().future;
  }

  @override
  void close() {}
}

Future<void> _useAndDispose() async {
  final pdf = Pdf();
  final doc = await pdf.open(PdfInput(src(minimalPdf)));
  await doc.dispose();
  await pdf.dispose();
}

/// Ends its isolate with a job outstanding: the warm executor and the one the
/// open leases are both left to the finalizer.
Future<void> _leaveWithAJobRunning() async {
  final pdf = Pdf();
  final source = _StuckSource(minimalPdf.length);
  unawaited(pdf.open(PdfInput(source)).then((_) {}, onError: (_) {}));
  await source.reading.future;
}

/// Waits for ended threads to exit, which they do on their own after the
/// finalizer's terminate.
Future<int> _liveOnceBelow(int limit) async {
  for (var i = 0; i < 500; i++) {
    if (bindings.executorLiveCount() < limit) break;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  return bindings.executorLiveCount();
}

void main() {
  test(
    'the executors of 200 isolates that ended are ended with them',
    () async {
      for (var i = 0; i < 200; i++) {
        await Isolate.run(_useAndDispose);
      }
      await _useAndDispose();
      expect(await _liveOnceBelow(10), lessThan(10));
    },
    timeout: t(120),
  );

  test('an isolate that ends with a job running leaves no thread', () async {
    for (var i = 0; i < 50; i++) {
      await Isolate.run(_leaveWithAJobRunning);
    }
    await _useAndDispose();
    expect(await _liveOnceBelow(10), lessThan(10));
  }, timeout: t(120));

  test('a boot that finds no thread free fails typed and says why', () async {
    // In a process of its own: it holds every thread of the budget, which
    // another suite of this run would share.
    // Not `dart run`, which starts the program in a child of its own that a
    // kill would miss, leaving 128 threads held for ever.
    final child = await Process.start(Platform.resolvedExecutable, [
      'test/harness/starved_boot.dart',
    ]);
    final stdout = child.stdout.transform(utf8.decoder).join();
    final stderr = child.stderr.transform(utf8.decoder).join();
    final exit = await child.exitCode.timeout(
      const Duration(seconds: 90),
      onTimeout: () {
        child.kill(ProcessSignal.sigkill);
        return -1;
      },
    );
    expect(exit, isNot(-1), reason: 'the child never ended');
    final out = await stdout;
    expect(out, contains('PdfEngineFailed'), reason: await stderr);
    expect(out, contains('no executor thread is free: 128 are in use'));
  }, timeout: t(120));
}
