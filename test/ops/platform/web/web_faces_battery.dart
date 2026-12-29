// CHARTER — this battery alone proves how a page gets the faces a
// non-embedded standard font is drawn with: they are files beside the worker,
// never in the wasm, fetched when a font first needs one, once for the page's
// life of that worker, and each checked against the engine's catalogue. A file
// that is missing, corrupt, short or another face is never drawn with: the
// operation fails with PdfIoFailed naming the file, since a broken deployment
// is not a font the caller forgot.
//
// The wasm itself carrying none of them is the size wall's claim
// (test/guards/wasm_size_test.dart); that a render is drawn from them when
// they are served is the fonts battery's.

import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:pdf_manipulator/pdf_manipulator.dart';
import 'package:test/test.dart';
import 'package:web/web.dart' as web;

import '../../../fixtures/handwritten.dart';
import '../../../harness/audited_server.dart';
import '../../../harness/test_source_sink.dart';
import '../../../harness/timeouts.dart';
import '../../../harness/worker_prelude.dart';

String _facePath(String file) => 'web_assets/fonts/$file';

const _sans = 'LiberationSans-Regular.face';

/// A worker whose long waits for a synchronous request are cut to a second.
const _hurriedWaits = '''
const send = XMLHttpRequest.prototype.send;
XMLHttpRequest.prototype.send = function (body) {
  if (this.timeout > 1000) this.timeout = 1000;
  return send.call(this, body);
};
''';

/// [_hurriedWaits] in a browser whose synchronous `send` returns when it times
/// out, with no response, instead of throwing (Firefox 114).
const _silentTimeouts = '''
const send = XMLHttpRequest.prototype.send;
XMLHttpRequest.prototype.send = function (body) {
  if (this.timeout > 1000) this.timeout = 1000;
  try {
    return send.call(this, body);
  } catch (error) {
    if (error.name !== 'TimeoutError') throw error;
  }
};
''';

/// A worker that says so on a channel of the page when it stores a face. A face
/// that outran its wait is stored by the fetch that went on without the job, so
/// the message is that fetch's arrival.
const _saysWhenItHolds =
    '''
const store = Map.prototype.set;
Map.prototype.set = function (key, value) {
  store.call(this, key, value);
  if (typeof key === 'string' && key.endsWith('.face') &&
      value instanceof Uint8Array) {
    new BroadcastChannel('$_heldChannel').postMessage(key);
  }
  return this;
};
''';

const _heldChannel = 'pdf_manipulator_test_face_held';

void registerWebFacesTests({
  required String Function() workerUrl,
  required PdfIoMode mode,
}) {
  group('web faces (${mode.name})', () {
    // Instances here carry their own server's URL, which becomes the page's
    // inherited default; point it back at the suite's.
    Future<void> restoreSuiteConfig() async {
      final restored = Pdf(
        config: PdfConfig(webWorkerUrl: workerUrl(), webIoMode: mode),
      );
      final doc = await restored.open(PdfInput(src(minimalPdf)));
      await doc.dispose();
      await restored.dispose();
    }

    Pdf pdfOn(AuditedServer server) => Pdf(
      config: PdfConfig(webWorkerUrl: server.workerUrl, webIoMode: mode),
    );

    /// Renders the first page of [bytes] [times] times and returns the fonts
    /// the last render reports.
    Future<List<PdfSubstitutedFont>> render(
      Pdf pdf,
      List<int> bytes, {
      int times = 1,
    }) async {
      final doc = await pdf.open(PdfInput(src(Uint8List.fromList(bytes))));
      try {
        late List<PdfRenderedPage> pages;
        for (var i = 0; i < times; i++) {
          pages = await doc.render(
            (target) => TestSink(),
            pages: const PdfPages.single(0),
            size: const PdfRenderSize.fit(maxWidth: 200, maxHeight: 200),
          );
        }
        return pages.single.substitutedFonts;
      } finally {
        await doc.dispose();
      }
    }

    test(
      'one font fetches one face, once, however often it is drawn',
      () async {
        final server = await AuditedServer.start(const []);
        final pdf = pdfOn(server);
        final fonts = await render(pdf, standardEncodingQuotesPdf, times: 3);
        await pdf.dispose();
        await server.settle();

        expect(fonts.single.drawnWith, 'Liberation Sans');
        expect(server.asked('.face'), ['GET ${_facePath(_sans)}']);
        await restoreSuiteConfig();
      },
      timeout: t(8),
    );

    test('twelve fonts fetch twelve files, one each', () async {
      final server = await AuditedServer.start(const []);
      final pdf = pdfOn(server);
      final fonts = await render(pdf, standard14TextPdf);
      await pdf.dispose();
      await server.settle();

      expect(fonts, hasLength(12));
      expect(fonts.any((f) => f.isMissing), isFalse);
      final asked = server.asked('.face');
      expect(asked, hasLength(12));
      expect(asked.toSet(), hasLength(12), reason: 'no file twice');
      await restoreSuiteConfig();
    }, timeout: t(8));

    test('no face is fetched for a page with no unembedded font', () async {
      final server = await AuditedServer.start(const []);
      final pdf = pdfOn(server);
      final fonts = await render(pdf, minimalPdf);
      await pdf.dispose();
      await server.settle();

      expect(fonts, isEmpty);
      expect(server.asked('.face'), isEmpty);
      await restoreSuiteConfig();
    }, timeout: t(8));

    Future<void> expectRefused(AuditedServer server) async {
      final pdf = pdfOn(server);
      await expectLater(
        render(pdf, standardEncodingQuotesPdf),
        throwsA(
          isA<PdfIoFailed>().having(
            (e) => e.message,
            'message',
            contains(_sans),
          ),
        ),
      );
      await pdf.dispose();
      await server.settle();
      expect(server.asked(_sans), isNotEmpty, reason: 'it was asked for');
    }

    test(
      'a face file that is another valid face is refused by its hash',
      () async {
        // Courier's stored file under Helvetica's name decodes cleanly into a
        // face: only the catalogue's hash tells it is the wrong one.
        final server = await AuditedServer.start(
          const [],
          swap: {_facePath(_sans): _facePath('LiberationMono-Regular.face')},
        );
        await expectRefused(server);
        await restoreSuiteConfig();
      },
      timeout: t(8),
    );

    test('a face file that is never served fails the render, and does not '
        'hang it', () async {
      final server = await AuditedServer.start(const []);
      await server.begin(const [], stall: [_facePath(_sans)]);
      await withWorkerPrelude(_hurriedWaits, () => expectRefused(server));
      await restoreSuiteConfig();
    }, timeout: t(8));

    for (final (label, prelude) in [
      ('', _hurriedWaits),
      (', where a timed-out send returns', _silentTimeouts),
    ]) {
      test('a face file that outruns the wait is fetched on, so the next '
          'render has it$label', () async {
        final server = await AuditedServer.start(const []);
        await server.begin(const [], slow: [_facePath(_sans)]);
        final held = Completer<void>();
        final channel = web.BroadcastChannel(_heldChannel);
        addTearDown(() => channel.close());
        channel.onmessage = ((web.MessageEvent _) {
          if (!held.isCompleted) held.complete();
        }).toJS;
        await withWorkerPrelude('$prelude$_saysWhenItHolds', () async {
          final pdf = pdfOn(server);
          await expectLater(
            render(pdf, standardEncodingQuotesPdf),
            throwsA(isA<PdfIoFailed>()),
          );
          await held.future.timeout(
            const Duration(seconds: 12),
            onTimeout: () => fail(
              'no fetch delivered the face after the wait gave up: a face '
              'that outruns the wait must be fetched on, outside it',
            ),
          );
          await render(pdf, standardEncodingQuotesPdf);
          await pdf.dispose();
        });
        await server.settle();
        expect(
          server.asked(_sans),
          hasLength(2),
          reason: 'the refused wait and the fetch that outlived it',
        );
        await restoreSuiteConfig();
      }, timeout: t(20));
    }

    for (final (label, fault) in [
      ('is missing', 'hide'),
      ('is corrupt', 'corrupt'),
      ('is short', 'truncate'),
    ]) {
      test('a face file that $label fails the render with PdfIoFailed '
          'naming it', () async {
        final path = _facePath(_sans);
        final server = await AuditedServer.start(
          fault == 'hide' ? [path] : const [],
          corrupt: fault == 'corrupt' ? [path] : const [],
          truncate: fault == 'truncate' ? [path] : const [],
        );
        await expectRefused(server);
        await restoreSuiteConfig();
      }, timeout: t(8));
    }
  });
}
