// A page that is not a secure context (plain http on another host than
// localhost) has no `navigator.locks` and no `navigator.storage`. A Pdf there
// constructs and runs its jobs.
//
// A test page is served from localhost, which is secure, so both are removed
// from the page's navigator before the first Pdf of this file: the session
// starts once per page, and this file is a page of its own.

@TestOn('browser')
library;

import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:pdf_manipulator/pdf_manipulator.dart';
import 'package:test/test.dart';
import 'package:web/web.dart' as web;

import '../../fixtures/handwritten.dart';
import '../../harness/extract_text.dart';
import '../../harness/test_source_sink.dart';
import '../../harness/timeouts.dart';

@JS('Object.defineProperty')
external void _defineProperty(
  JSObject target,
  String name,
  JSObject descriptor,
);

void _hide(String name) {
  _defineProperty(
    web.window.navigator as JSObject,
    name,
    JSObject()
      ..['value'] = null
      ..['configurable'] = true.toJS,
  );
}

void main() {
  late int port;

  test('asset server', () async {
    final channel = spawnHybridUri(
      '/test/harness/asset_server.dart',
      stayAlive: true,
    );
    port = (await channel.stream.first as double).toInt();
    _hide('locks');
    _hide('storage');
  });

  final hasJspi = (globalContext['WebAssembly']! as JSObject)
      .hasProperty('Suspending'.toJS)
      .toDart;

  for (final mode in [PdfIoMode.jspi, PdfIoMode.asyncify]) {
    test('the first Pdf of the page runs a job in ${mode.name}, or says why it '
        'cannot', () async {
      final pdf = Pdf(
        config: PdfConfig(
          webWorkerUrl: 'http://localhost:$port/web_assets/executor_worker.js',
          webIoMode: mode,
        ),
      );
      addTearDown(pdf.dispose);
      if (mode == PdfIoMode.jspi && !hasJspi) {
        await expectLater(
          pdf.ensureInitialized(),
          throwsA(
            isA<PdfUnsupported>().having(
              (e) => e.message,
              'message',
              contains('JSPI'),
            ),
          ),
        );
        return;
      }
      final doc = await pdf.open(PdfInput(src(standard14TextPdf)));
      addTearDown(doc.dispose);
      expect(await extractTextToString(doc), isNotEmpty);
    }, timeout: t(20));
  }
}
