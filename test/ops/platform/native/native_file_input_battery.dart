// CHARTER — this battery alone proves what a file that cannot be opened looks
// like to the caller: a PdfFile ends its operation with PdfIoFailed, whose
// cause is the FileSystemException.
//
// io-exempt: native-only; it names a file that is missing from a real folder.

import 'dart:io';

import 'package:pdf_manipulator/io.dart';
import 'package:pdf_manipulator/pdf_manipulator.dart';
import 'package:test/test.dart';

import '../../../harness/test_source_sink.dart';
import '../../../harness/timeouts.dart';

void registerNativeFileInputTests(Pdf Function() createPdf) {
  test('a PdfFile that is missing fails with PdfIoFailed', () async {
    final pdf = createPdf();
    final dir = Directory.systemTemp.createTempSync('pdf_file_missing_');
    addTearDown(() => dir.deleteSync(recursive: true));
    PdfInput missing() => PdfFile(File('${dir.path}/absent.pdf'));
    final calls = <String, Future<void> Function()>{
      'readOnce': () => pdf.readOnce(missing()).text(),
      'open': () async => (await pdf.open(missing())).dispose(),
      'merge': () => pdf.merge([missing()], TestSink()),
    };
    for (final MapEntry(key: call, value: run) in calls.entries) {
      await expectLater(
        run(),
        throwsA(
          isA<PdfIoFailed>().having(
            (e) => e.cause,
            'cause',
            isA<PathNotFoundException>(),
          ),
        ),
        reason: call,
      );
    }
  }, timeout: t(10));
}
