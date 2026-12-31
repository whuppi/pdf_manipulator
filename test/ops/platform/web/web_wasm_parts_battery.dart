// CHARTER — this battery alone proves how a page gets its wasm: the manifest
// is fetched once and says which modules exist, a browser fetches the parts of
// exactly the module its mode runs and never a whole `.wasm`, a part that is
// corrupt or short fails initialization with an error that names it, on the
// host's compile and on the worker's own, and a host that answers every
// unknown path with an HTML page, or has no manifest, never gets a guess.

import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:pdf_manipulator/pdf_manipulator.dart';
import 'package:pdf_manipulator/src/runtime/web/lease.dart';
import 'package:pdf_manipulator/src/runtime/web/protocol.dart';
import 'package:test/test.dart';
import 'package:web/web.dart' as web;

import '../../../fixtures/handwritten.dart';
import '../../../harness/audited_server.dart';
import '../../../harness/provoked_slow_boots.dart';
import '../../../harness/test_source_sink.dart';
import '../../../harness/timeouts.dart';

const _manifestPath = 'web_assets/pdf_manipulator_engine_manifest.json';

const _resourcePolicy = 'Cross-Origin-Resource-Policy: cross-origin';

/// How long a raw worker's boot may stay without an answer before the test
/// says which stage it reached.
const _workerBootLimit = Duration(seconds: 60);

/// The module [mode] runs, and the file names of its parts that
/// `web_assets/` holds.
String _moduleOf(PdfIoMode mode) => mode == PdfIoMode.asyncify
    ? 'pdf_manipulator_engine_asyncify_bg'
    : 'pdf_manipulator_engine_bg';

String _partPath(String module, int n) => 'web_assets/$module.$n.wasm';

void registerWebWasmPartsTests({required PdfIoMode mode}) {
  final module = _moduleOf(mode);
  final other = mode == PdfIoMode.asyncify
      ? 'pdf_manipulator_engine_bg'
      : 'pdf_manipulator_engine_asyncify_bg';

  group('web wasm parts (${mode.name})', () {
    // One server serves the group, and each test gets a location of its own on
    // it (AuditedServer.begin), so the group needs nothing of the suite: it
    // runs alone as well as in the battery.
    late AuditedServer server;
    late ({String? workerUrl, PdfIoMode? mode}) suiteDefaults;
    setUpAll(() async {
      // Instances here carry this server's URL, which becomes the page's
      // inherited default; the suite's is put back after the group.
      suiteDefaults = WebExecutorBooter.pageDefaults;
      server = await AuditedServer.start(const []);
    });
    tearDownAll(() async {
      WebExecutorBooter.pageDefaults = suiteDefaults;
      await server.close();
    });

    // A module is compiled once per page by its content; these tests watch
    // its parts being fetched, so each starts with nothing compiled, and the
    // page's compiled modules are put back after it.
    late Map<String, JSObject> aside;
    setUp(() => aside = WebExecutorBooter.setCompiledModulesAside());
    tearDown(() => WebExecutorBooter.restoreCompiledModules(aside));

    /// An instance on the test's location, disposed when the test ends
    /// however it ends.
    Pdf pdfOn() {
      final pdf = Pdf(
        config: PdfConfig(webWorkerUrl: server.workerUrl, webIoMode: mode),
      );
      addTearDown(pdf.dispose);
      return pdf;
    }

    test('constructing a Pdf fetches nothing; ensureInitialized starts the '
        'engine', () async {
      await server.begin(const []);
      final pdf = pdfOn();
      await Future<void>.delayed(const Duration(seconds: 2));
      await server.settle();
      expect(server.requests, isEmpty, reason: 'Pdf() alone asks for nothing');
      await pdf.ensureInitialized();
      for (
        var i = 0;
        i < 200 && server.asked(_partPath(module, 0)).isEmpty;
        i++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        await server.settle();
      }
      expect(
        server.asked(_partPath(module, 0)),
        isNotEmpty,
        reason: 'the warm worker boots without an operation',
      );
    }, timeout: t(20));

    test('the manifest is fetched once, the parts of one module once each, and '
        'no whole wasm', () async {
      await server.begin(const []);
      final pdf = pdfOn();
      final doc = await pdf.open(PdfInput(src(minimalPdf)));
      expect(doc.pageCount, 1);
      expect(pdf.ioMode, mode);
      await doc.dispose();
      await pdf.dispose();
      await server.settle();

      expect(server.asked('pdf_manipulator_engine_manifest.json'), [
        'GET $_manifestPath',
      ]);
      final wasm = server.asked('.wasm');
      final pattern = RegExp('^GET web_assets/$module\\.(\\d+)\\.wasm\$');
      final numbers = [
        for (final r in wasm)
          int.parse(
            pattern.firstMatch(r)?.group(1) ??
                fail('a request outside the parts of $module: $r'),
          ),
      ]..sort();
      expect(numbers, isNotEmpty);
      expect(numbers, [
        for (var i = 0; i < numbers.length; i++) i,
      ], reason: 'every part once, from 0, and nothing else');
      expect(server.asked('$other.0.wasm'), isEmpty);
      expect(
        server.requests.where(
          (r) =>
              r.endsWith('/pdf_manipulator_engine_bg.wasm') ||
              r.endsWith('_bg.wasm'),
        ),
        isEmpty,
        reason: 'a whole wasm is never fetched',
      );
    }, timeout: t(4));

    // A compile still running when the modules are set aside must not fill the
    // page's cache when it ends: the boot after it would fetch no part.
    test('a compile that ends after the modules were set aside is not '
        'kept', () async {
      final part = _partPath(module, 0);
      await server.begin(const [], slow: [part]);
      // An open waits for its whole boot, so once it returns the compile has
      // ended; ensureInitialized only starts the warm-up.
      final opening = pdfOn().open(PdfInput(src(minimalPdf)));
      for (var i = 0; i < 200 && server.asked(part).isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await server.settle();
      }
      expect(server.asked(part), isNotEmpty, reason: 'the compile is running');
      WebExecutorBooter.setCompiledModulesAside();
      await (await opening).dispose();

      await server.begin(const []);
      final doc = await pdfOn().open(PdfInput(src(minimalPdf)));
      addTearDown(doc.dispose);
      await doc.dispose();
      await server.settle();
      expect(
        server.asked(part),
        isNotEmpty,
        reason: 'nothing compiled before the modules were set aside is used',
      );
    }, timeout: t(12));

    // The proof that "never asked" means never asked: a request the server
    // saw is in the log when settle returns, however late its event travels.
    // A timed wait would return first and let every "never asks" test below
    // pass on an empty log.
    test('settle returns after the events of a slow channel', () async {
      final slow = await AuditedServer.start(const [], eventDelayMs: 1000);
      addTearDown(slow.close);
      await slow.begin(const []);
      final manifest = slow.workerUrl.replaceFirst(
        'executor_worker.js',
        'pdf_manipulator_engine_manifest.json',
      );
      await web.window.fetch(manifest.toJS).toDart;
      await slow.settle();
      expect(slow.asked('pdf_manipulator_engine_manifest.json'), [
        'GET $_manifestPath',
      ]);
    }, timeout: t(12));

    // A host that lets a browser keep files for long must not make a page use
    // an old manifest or part: the names never change, the content does, so
    // each is asked of the host again before it is used.
    test('a cached manifest is asked of the host before it is used', () async {
      final cached = await AuditedServer.start(const [], maxAge: 3600);
      addTearDown(cached.close);
      await cached.begin(const []);
      final manifest = cached.workerUrl.replaceFirst(
        'executor_worker.js',
        'pdf_manipulator_engine_manifest.json',
      );
      final primed = await web.window.fetch(manifest.toJS).toDart;
      await primed.text().toDart;
      await cached.change(hide: [_manifestPath]);
      final pdf = Pdf(
        config: PdfConfig(webWorkerUrl: cached.workerUrl, webIoMode: mode),
      );
      addTearDown(pdf.dispose);
      await expectLater(
        pdf.ensureInitialized(),
        throwsA(isA<PdfUnsupported>()),
      );
    }, timeout: t(4));

    test('a cached part is asked of the host before it is used', () async {
      final cached = await AuditedServer.start(const [], maxAge: 3600);
      addTearDown(cached.close);
      await cached.begin(const []);
      for (var n = 0; n < 2; n++) {
        final url = cached.workerUrl.replaceFirst(
          'executor_worker.js',
          '$module.$n.wasm',
        );
        final primed = await web.window.fetch(url.toJS).toDart;
        await primed.arrayBuffer().toDart;
      }
      await cached.change(hide: [_partPath(module, 0)]);
      final pdf = Pdf(
        config: PdfConfig(webWorkerUrl: cached.workerUrl, webIoMode: mode),
      );
      addTearDown(pdf.dispose);
      await expectLater(
        pdf.open(PdfInput(src(minimalPdf))),
        throwsA(
          predicate(
            (e) => e.toString().contains('$module.0.wasm'),
            'an error naming $module.0.wasm',
          ),
        ),
      );
    }, timeout: t(12));

    test(
      'with no network to ask, a kept manifest and parts still serve',
      () async {
        final cached = await AuditedServer.start(const [], maxAge: 3600);
        addTearDown(cached.close);
        await cached.begin(const []);
        final names = [
          'pdf_manipulator_engine_manifest.json',
          '$module.0.wasm',
          '$module.1.wasm',
        ];
        for (final name in names) {
          final url = cached.workerUrl.replaceFirst('executor_worker.js', name);
          final primed = await web.window.fetch(url.toJS).toDart;
          await primed.arrayBuffer().toDart;
        }
        await cached.change(
          drop: [for (final name in names) 'web_assets/$name'],
        );
        final pdf = Pdf(
          config: PdfConfig(webWorkerUrl: cached.workerUrl, webIoMode: mode),
        );
        addTearDown(pdf.dispose);
        final doc = await pdf.open(PdfInput(src(minimalPdf)));
        addTearDown(doc.dispose);
        expect(doc.pageCount, 1);
        await doc.dispose();
      },
      timeout: t(12),
    );

    for (final (fault, label) in [
      ('corrupt', 'a corrupt part'),
      ('truncate', 'a short part'),
    ]) {
      test('$label fails initialization with an error naming it', () async {
        final part = _partPath(module, 0);
        await server.begin(
          const [],
          corrupt: fault == 'corrupt' ? [part] : const [],
          truncate: fault == 'truncate' ? [part] : const [],
        );
        final pdf = pdfOn();
        await expectLater(
          pdf.open(PdfInput(src(minimalPdf))),
          throwsA(
            predicate(
              (e) => e.toString().contains('$module.0.wasm'),
              'an error naming $module.0.wasm',
            ),
          ),
        );
        await pdf.dispose();
        await server.settle();
        // The host's error ends the boot: no worker fetches the part again.
        expect(server.asked('$module.0.wasm'), ['GET $part']);
      }, timeout: t(12));

      test(
        '$label fails initialization on a page without crypto.subtle',
        () async {
          // A page that is not a secure context has no crypto.subtle; the
          // part is still checked, by package:crypto's digest.
          final crypto = web.window.crypto as JSObject;
          globalContext
              .getProperty<JSObject>('Object'.toJS)
              .callMethod(
                'defineProperty'.toJS,
                crypto,
                'subtle'.toJS,
                {'value': null, 'configurable': true}.jsify(),
              );
          addTearDown(() => crypto.delete('subtle'.toJS));
          expect(crypto['subtle'], isNull);
          // Without crypto.subtle the part is hashed on the page's thread,
          // which on a slow phone outlasts the pool's cover: a slow boot this
          // test provokes.
          await provokedSlowBoots.during(() async {
            final part = _partPath(module, 0);
            await server.begin(
              const [],
              corrupt: fault == 'corrupt' ? [part] : const [],
              truncate: fault == 'truncate' ? [part] : const [],
            );
            final pdf = pdfOn();
            await expectLater(
              pdf.open(PdfInput(src(minimalPdf))),
              throwsA(
                predicate(
                  (e) => e.toString().contains('$module.0.wasm'),
                  'an error naming $module.0.wasm',
                ),
              ),
            );
            await pdf.dispose();
          });
          crypto.delete('subtle'.toJS);
        },
        timeout: t(12),
      );

      test(
        '$label fails the worker\'s own compile with an error naming it',
        () async {
          final part = _partPath(module, 0);
          await server.begin(
            const [],
            corrupt: fault == 'corrupt' ? [part] : const [],
            truncate: fault == 'truncate' ? [part] : const [],
          );
          addTearDown(() async {
            await server.settle();
            printOnFailure('server requests: ${server.requests}');
          });
          final outcome = await _bootWorker(server.workerUrl, module, mode);
          expect(outcome.type, 'error');
          expect(outcome.message, contains('$module.0.wasm'));
        },
        timeout: t(4),
      );
    }

    test(
      'the worker compiles its own module from the manifest entry',
      () async {
        await server.begin(const []);
        final outcome = await _bootWorker(server.workerUrl, module, mode);
        expect(outcome.type, 'ready', reason: outcome.message);
        await server.settle();
        expect(server.asked('$other.0.wasm'), isEmpty);
        expect(
          server.requests.where((r) => r.endsWith('_bg.wasm')),
          isEmpty,
          reason: 'a whole wasm is never fetched',
        );
      },
      timeout: t(4),
    );

    group('assets of another version than the package', () {
      // The page under test is a release, since a source checkout checks
      // nothing.
      setUp(() {
        WebExecutorBooter.assetVersion = '7.7.7';
        WebExecutorBooter.forgetAssetChecks();
        addTearDown(() {
          WebExecutorBooter.assetVersion = '0.0.0';
          WebExecutorBooter.forgetAssetChecks();
        });
      });

      Future<void> open(Pdf pdf) async {
        final doc = await pdf.open(PdfInput(src(minimalPdf)));
        addTearDown(doc.dispose);
        await doc.dispose();
      }

      Matcher refused(String found) => throwsA(
        isA<PdfUnsupported>().having(
          (e) => e.message,
          'message',
          allOf(
            contains(found),
            contains('7.7.7'),
            contains('pdf_manipulator:setup'),
          ),
        ),
      );

      test('a record of another version refuses the first operation', () async {
        await server.begin(const [], record: '{"version":"1.1.1"}');
        await expectLater(open(pdfOn()), refused('1.1.1'));
      }, timeout: t(12));

      test('no record refuses the first operation', () async {
        await server.begin(const []);
        await expectLater(open(pdfOn()), refused('answered HTTP 404'));
      }, timeout: t(12));

      test('a record of this version opens', () async {
        await server.begin(const [], record: '{"version":"7.7.7"}');
        await open(pdfOn());
      }, timeout: t(12));

      test('a source checkout checks nothing', () async {
        WebExecutorBooter.assetVersion = '0.0.0';
        await server.begin(const []);
        await open(pdfOn());
      }, timeout: t(12));

      test('a page that was refused opens once setup has run', () async {
        await server.begin(const []);
        final pdf = pdfOn();
        await expectLater(open(pdf), refused('answered HTTP 404'));
        await server.begin(const [], record: '{"version":"7.7.7"}');
        await open(pdf);
      }, timeout: t(12));

      // Nothing is known of the files of a host that never answers for the
      // record, so the boot goes on once the wait is over.
      test('a record that is never answered does not stop an open', () async {
        final wait = WebExecutorBooter.recordWait;
        WebExecutorBooter.recordWait = const Duration(milliseconds: 200);
        addTearDown(() => WebExecutorBooter.recordWait = wait);
        await server.begin(
          const [],
          stall: ['web_assets/pdf_manipulator_setup.json'],
        );
        await open(pdfOn());
      }, timeout: t(12));
    });

    for (final revised in [true, false]) {
      test(
        'a boot that fails ${revised ? 'after the server was updated says '
                  'to reload' : 'on an unchanged server does not say to reload'}',
        () async {
          await server.begin(const []);
          final pdf = pdfOn();
          await pdf.ensureInitialized();
          await server.change(
            hide: ['web_assets/pdf_manipulator_engine.js'],
            manifestRevised: revised,
          );
          await expectLater(
            pdf.open(PdfInput(src(minimalPdf))),
            throwsA(
              isA<PdfError>().having(
                (e) => e.message,
                'message',
                revised
                    ? contains('reload the page')
                    : isNot(contains('reload the page')),
              ),
            ),
          );
        },
        timeout: t(12),
      );
    }

    // A page with COOP and COEP loads a worker of another origin only as that
    // host allows, so the error says which header it takes. The page's own
    // word is set here: the runners' pages are not all isolated.
    for (final isolated in [true, false]) {
      test(
        'a worker of another origin that does not load on '
        '${isolated ? 'an isolated page names' : 'a page that is not isolated '
                  'does not name'} the header its host must send',
        () async {
          _sayIsolated(isolated);
          await server.begin(['web_assets/executor_worker.js']);
          await expectLater(
            pdfOn().open(PdfInput(src(minimalPdf))),
            throwsA(
              isA<PdfError>().having(
                (e) => e.message,
                'message',
                isolated
                    ? contains(_resourcePolicy)
                    : isNot(contains(_resourcePolicy)),
              ),
            ),
          );
        },
        timeout: t(12),
      );
    }

    // A browser that asks for the header (Firefox before 120, on an isolated
    // page) refuses the worker of a host that sends CORS alone; any other
    // opens.
    test('a host that sends CORS alone serves the page or is told the header '
        'to send', () async {
      final bare = await AuditedServer.start(const [], resourcePolicy: false);
      addTearDown(bare.close);
      final pdf = Pdf(
        config: PdfConfig(webWorkerUrl: bare.workerUrl, webIoMode: mode),
      );
      addTearDown(pdf.dispose);
      try {
        final doc = await pdf.open(PdfInput(src(minimalPdf)));
        addTearDown(doc.dispose);
        expect(doc.pageCount, 1);
        await doc.dispose();
      } on PdfError catch (e) {
        expect(e.message, contains(_resourcePolicy));
      }
    }, timeout: t(12));

    test('a host with no manifest is a typed error naming the file and '
        'the web setup', () async {
      await server.begin([_manifestPath]);
      final pdf = pdfOn();
      await expectLater(
        pdf.ensureInitialized(),
        throwsA(
          isA<PdfUnsupported>().having(
            (e) => e.message,
            'message',
            allOf(
              contains('pdf_manipulator_engine_manifest.json'),
              contains('pdf_manipulator:setup'),
            ),
          ),
        ),
      );
      await server.settle();
      expect(server.asked('.wasm'), isEmpty);
      await pdf.dispose();
    }, timeout: t(4));

    test('a single-page-app host that answers the manifest with its HTML page '
        'is the same typed error', () async {
      await server.begin([_manifestPath], spa: true);
      final pdf = pdfOn();
      await expectLater(
        pdf.ensureInitialized(),
        throwsA(
          isA<PdfUnsupported>().having(
            (e) => e.message,
            'message',
            contains('pdf_manipulator_engine_manifest.json'),
          ),
        ),
      );
      await server.settle();
      expect(server.asked('.wasm'), isEmpty);
      await pdf.dispose();
    }, timeout: t(4));

    if (mode == PdfIoMode.asyncify) {
      test(
        'a manifest without the Asyncify entry, on a host that answers every '
        'unknown path with HTML, is a typed error and no part is requested',
        () async {
          await server.begin(
            [
              _partPath('pdf_manipulator_engine_asyncify_bg', 0),
              _partPath('pdf_manipulator_engine_asyncify_bg', 1),
            ],
            spa: true,
            manifestWithout: const ['pdf_manipulator_engine_asyncify_bg'],
          );
          final pdf = pdfOn();
          await expectLater(
            pdf.ensureInitialized(),
            throwsA(
              isA<PdfUnsupported>().having(
                (e) => e.message,
                'message',
                allOf(
                  contains('asyncify'),
                  contains('pdf_manipulator_engine_manifest.json'),
                ),
              ),
            ),
          );
          await server.settle();
          expect(server.asked('.wasm'), isEmpty);
          await pdf.dispose();
        },
        timeout: t(4),
      );
    } else {
      test(
        'a manifest without the Asyncify entry, on a host that answers every '
        'unknown path with HTML, never requests an Asyncify part',
        () async {
          await server.begin(
            const [],
            spa: true,
            manifestWithout: const ['pdf_manipulator_engine_asyncify_bg'],
          );
          final pdf = pdfOn();
          final doc = await pdf.open(PdfInput(src(minimalPdf)));
          expect(doc.pageCount, 1);
          expect(pdf.ioMode, mode);
          await doc.dispose();
          await pdf.dispose();
          await server.settle();
          expect(
            server.asked('pdf_manipulator_engine_asyncify_bg.0.wasm'),
            isEmpty,
          );
          expect(
            server.asked('pdf_manipulator_engine_asyncify_bg.1.wasm'),
            isEmpty,
          );
        },
        timeout: t(4),
      );
    }
  });
}

/// How a raw worker's boot ended: `ready`, or `error` with its message.
typedef _BootOutcome = ({String type, String message});

/// Boots the executor script at [workerUrl] by itself, without a module the
/// host compiled, so the worker compiles from the manifest entry of [module]
/// the way it does when the host could not compile for a reason other than
/// a part at fault.
Future<_BootOutcome> _bootWorker(
  String workerUrl,
  String module,
  PdfIoMode mode,
) async {
  final base = workerUrl.substring(0, workerUrl.lastIndexOf('/') + 1);
  // What a boot that never answers got to, printed when its test fails.
  final clock = Stopwatch()..start();
  final stages = <String>[];
  void reached(String stage) =>
      stages.add('$stage at ${clock.elapsedMilliseconds} ms');
  addTearDown(() => printOnFailure('worker boot: ${stages.join(', ')}'));
  final response = await web.window
      .fetch('${base}pdf_manipulator_engine_manifest.json'.toJS)
      .toDart;
  final manifest =
      jsonDecode((await response.text().toDart).toDart) as Map<String, dynamic>;
  reached('manifest read');
  final blob = web.Blob(
    [
      "import('$workerUrl').catch((e) => postMessage({type: 'bootfailed', error: String(e)}));"
          .toJS,
    ].toJS,
    web.BlobPropertyBag(type: 'application/javascript'),
  );
  final worker = web.Worker(
    web.URL.createObjectURL(blob).toJS,
    web.WorkerOptions(type: 'module'),
  );
  reached('worker made');
  final outcome = Completer<_BootOutcome>();
  worker.onerror = ((web.Event event) {
    final message = ((event as JSObject)['message'] as JSString?)?.toDart;
    reached('worker error event: $message');
  }).toJS;
  worker.onmessageerror = ((web.Event _) {
    reached('a message the page could not read');
  }).toJS;
  worker.onmessage = ((web.MessageEvent event) {
    final data = event.data as JSObject?;
    final type = (data?['type'] as JSString?)?.toDart;
    reached('$type received');
    if (type == 'booted') {
      final init = JSObject()
        ..['type'] = 'init'.toJS
        ..['ioMode'] = mode.name.toJS
        ..['baseUrl'] = base.toJS
        ..['wasmEntry'] = (manifest[module] as Object?).jsify()
        ..['protocol'] = () {
          final p = JSObject();
          laneProtocolCodes().forEach((k, v) => p[k] = v.toJS);
          return p;
        }();
      worker.postMessage(init);
      reached('init posted');
    } else if (type == 'ready') {
      outcome.complete((type: 'ready', message: ''));
    } else if (type == 'error' || type == 'bootfailed') {
      outcome.complete((
        type: 'error',
        message: (data!['error'] as JSString?)?.toDart ?? '',
      ));
    }
  }).toJS;
  try {
    return await outcome.future.timeout(
      _workerBootLimit,
      onTimeout: () => fail(
        'the worker did not answer in $_workerBootLimit: ${stages.join(', ')}',
      ),
    );
  } finally {
    worker.terminate();
  }
}

/// Has the page say it is cross-origin isolated, or not, for the running test.
void _sayIsolated(bool isolated) {
  final window = globalContext;
  final said = (window['crossOriginIsolated'] as JSBoolean?)?.toDart ?? false;
  if (said == isolated) return;
  final object = window.getProperty<JSObject>('Object'.toJS);
  void define(JSAny? descriptor) => object.callMethod(
    'defineProperty'.toJS,
    window,
    'crossOriginIsolated'.toJS,
    descriptor,
  );
  // A browser may keep the property on the window itself, where deleting the
  // one set here would take the page's own answer with it.
  final own = object.callMethod<JSAny?>(
    'getOwnPropertyDescriptor'.toJS,
    window,
    'crossOriginIsolated'.toJS,
  );
  define({'value': isolated, 'configurable': true}.jsify());
  addTearDown(() {
    if (own == null) {
      window.delete('crossOriginIsolated'.toJS);
    } else {
      define(own);
    }
  });
}
