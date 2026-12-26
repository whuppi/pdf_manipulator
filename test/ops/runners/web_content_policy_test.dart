// A page whose Content-Security-Policy has no `blob:` in connect-src, the
// common strict start. A worker inherits it through the blob bootstrap of a
// cross-origin worker, so the blob URL a job's cancel is read from is refused.
//
// The policy is added to this page's head, and a page's policy cannot be taken
// back: this file is a page of its own.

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
import '../../harness/worker_prelude.dart';

final bool _hasSharedArrayBuffer = globalContext
    .hasProperty('SharedArrayBuffer'.toJS)
    .toDart;

/// A worker in which every request for a blob URL fails once a job runs, as
/// one whose channel breaks under it.
const _blobFailsUnderAJob = '''
let running = false;
self.addEventListener('message', (e) => {
  if (e.data && e.data.type === 'exec') running = true;
});
const open = XMLHttpRequest.prototype.open;
const send = XMLHttpRequest.prototype.send;
XMLHttpRequest.prototype.open = function (method, url, ...rest) {
  this.blobUrl = String(url).startsWith('blob:');
  return open.call(this, method, url, ...rest);
};
XMLHttpRequest.prototype.send = function (body) {
  if (this.blobUrl && running) throw new DOMException('refused', 'NetworkError');
  return send.call(this, body);
};
''';

void main() {
  late int port;
  final skip = _hasSharedArrayBuffer
      ? 'a page with SharedArrayBuffer reads a cancel from it'
      : false;

  Pdf pdf(String query) => Pdf(
    config: PdfConfig(
      webWorkerUrl:
          'http://localhost:$port/web_assets/executor_worker.js?$query',
    ),
  );

  /// A job that asks whether it was cancelled: each chunk it writes does.
  Future<void> textOf(Pdf instance) async {
    final doc = await instance.open(PdfInput(src(standard14TextPdf)));
    addTearDown(doc.dispose);
    expect(await extractTextToString(doc), isNotEmpty);
  }

  test('asset server', () async {
    final channel = spawnHybridUri(
      '/test/harness/asset_server.dart',
      stayAlive: true,
    );
    port = (await channel.stream.first as double).toInt();
  });

  test(
    'a channel that breaks under a job is not a cancel',
    () async {
      final instance = pdf('broken-channel');
      addTearDown(instance.dispose);
      await withWorkerPrelude(_blobFailsUnderAJob, () async {
        await textOf(instance);
      });
    },
    skip: skip,
    timeout: t(20),
  );

  test(
    'a policy that blocks blob: URLs is told, never taken for a cancel',
    () async {
      final meta = web.document.createElement('meta') as web.HTMLMetaElement
        ..httpEquiv = 'Content-Security-Policy'
        ..content = "connect-src 'self' http://localhost:* ws://localhost:*";
      web.document.head!.append(meta);

      final instance = pdf('strict-policy');
      addTearDown(instance.dispose);
      await expectLater(
        textOf(instance),
        throwsA(
          isA<PdfUnsupported>().having(
            (e) => e.message,
            'message',
            allOf(
              contains('connect-src'),
              contains('blob:'),
              contains('Cross-Origin-Embedder-Policy'),
            ),
          ),
        ),
      );
    },
    skip: skip,
    timeout: t(20),
  );
}
