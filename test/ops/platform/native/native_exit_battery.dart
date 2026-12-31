// Native-only: a program that ends while the engine works exits 0.
//
// The engine's threads outlive the Dart program for a moment at its end. A
// thread that then calls into Dart, or hands it a buffer to free, aborts the
// process. Run many times, since it is a race; in processes of their own,
// since an abort cannot be caught.
//
// The `exit()` variant never failed, the engine before the fix included:
// `exit()` leaves the process without shutting the VM down (`_Exit`, no
// `Dart_Cleanup`, in the SDK's `runtime/bin/process.cc` at 3.14.0), so no
// thread finds a VM that is gone. It stays as a guard.

// io-exempt: spawns subprocesses and writes the input they read.
import 'dart:convert';
import 'dart:io';

import 'package:pdf_manipulator/pdf_manipulator.dart';
import 'package:test/test.dart';

import '../../../harness/cancel_pages.dart';
import '../../../harness/timeouts.dart';

/// Runs of each way to end. The race was seen in more than half the runs
/// before its fix.
const _runs = 30;

void registerNativeExitTests() {
  late Directory folder;
  late String input;
  setUpAll(() async {
    folder = Directory.systemTemp.createTempSync('pdf_exit_test');
    input = '${folder.path}/input.pdf';
    final pdf = Pdf();
    File(input).writeAsBytesSync(
      await buildBulkyTextPages(pdf, count: 200, label: 'exit'),
    );
    await pdf.dispose();
  });
  tearDownAll(() => folder.deleteSync(recursive: true));

  for (final (name, mode) in const [
    ('exit() while a save runs', 'exit'),
    ('a return from main while isolates work', 'return'),
  ]) {
    test('$name ends the process cleanly, $_runs times', () async {
      // Not `dart run`, which runs the build hooks over the library this
      // process has loaded; see the finalizer battery.
      final program = File(
        'test/harness/exit_while_working.dart',
      ).absolute.path;
      for (var run = 0; run < _runs; run++) {
        final process = await Process.start(Platform.resolvedExecutable, [
          program,
          mode,
          input,
        ]);
        final stderr = process.stderr.transform(utf8.decoder).join();
        process.stdout.drain<void>().ignore();
        final code = await process.exitCode.timeout(
          const Duration(seconds: 30),
          onTimeout: () {
            process.kill(ProcessSignal.sigkill);
            return -1;
          },
        );
        expect(
          (code, await stderr),
          (0, ''),
          reason: 'run $run; -1 is a process that never ended',
        );
      }
    }, timeout: t(180));
  }
}
