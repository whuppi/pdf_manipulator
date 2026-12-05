// CHARTER — this battery alone proves: every door that opens a PdfInput
// closes the source an owning input opened exactly once, never before the
// engine is done reading it, on success and on cancel. A job door closes it
// when the task completes; a handle door closes it when the handle is
// disposed. One row per door, the doors of the open-value guard.

import 'dart:typed_data';

import 'package:pdf_manipulator/pdf_manipulator.dart';
import 'package:test/test.dart';

import '../../fixtures/generated/fixtures.dart';
import '../../fixtures/handwritten.dart';
import '../../harness/cancel_pages.dart';
import '../../harness/test_source_sink.dart';
import '../../harness/timeouts.dart';

/// How long the engine reads a door's source.
enum _Lifetime {
  /// Until the task completes.
  call,

  /// Until the handle the door returns is disposed.
  handle,
}

/// What a door's closure reports back to the loop.
class _Run {
  PdfTask<Object?>? _task;

  /// Work to do after the door, in the order added.
  final cleanups = <Future<void> Function()>[];

  /// Marks [task] as the door's task: the one a cancel stops.
  PdfTask<T> watch<T>(PdfTask<T> task) {
    _task = task;
    return task;
  }

  void cancel() => _task?.cancel();

  /// Runs the cleanups once.
  Future<void> finish() async {
    final todo = [...cleanups];
    cleanups.clear();
    for (final cleanup in todo) {
      await cleanup();
    }
  }
}

/// A source that tells the test about every read before it is served.
class _ReadingSource extends ClosableSource {
  _ReadingSource(super.data, this._onReading);

  final void Function() _onReading;

  @override
  Uint8List readAt(int offset, int count) {
    _onReading();
    return super.readAt(offset, count);
  }
}

class _Row {
  const _Row(
    this.name,
    this.lifetime,
    this.fixture,
    this.run, {
    this.opens = 1,
  });

  final String name;
  final _Lifetime lifetime;
  final Future<Uint8List> Function(Pdf pdf) fixture;

  /// Runs the door on the input; a handle door returns its handle.
  final Future<Object?> Function(Pdf pdf, PdfInput input, _Run run) run;

  /// How many times the door opens its input.
  final int opens;
}

Future<Uint8List> _pages(Pdf pdf) =>
    buildTextPages(pdf, count: 60, label: 'lifetime');

Future<Uint8List> Function(Pdf) _bytes(Uint8List bytes) =>
    (_) async => bytes;

final _credentials = PdfSigningCredentials.pkcs12(src(testPkcs12), 'changeit');

final _rows = <_Row>[
  _Row(
    'Pdf.open',
    _Lifetime.handle,
    _pages,
    (pdf, input, run) => run.watch(pdf.open(input)),
  ),
  _Row(
    'Pdf.edit',
    _Lifetime.handle,
    _pages,
    (pdf, input, run) => run.watch(pdf.edit(input)),
  ),
  _Row('Pdf.read', _Lifetime.call, _pages, (pdf, input, run) {
    return run.watch(pdf.read(input, (doc) => doc.text()));
  }),
  _Row('Pdf.rewrite', _Lifetime.call, _pages, (pdf, input, run) {
    return run.watch(
      pdf.rewrite(input, TestSink(), (editor) async {
        await editor.rotatePages(by: PdfRotation.r90);
      }),
    );
  }),
  _Row(
    'Pdf.readOnce',
    _Lifetime.call,
    _pages,
    (pdf, input, run) => run.watch(pdf.readOnce(input).text()),
  ),
  _Row(
    'Pdf.editOnce',
    _Lifetime.call,
    _pages,
    (pdf, input, run) => run.watch(
      pdf.editOnce(input, TestSink()).rotatePages(by: PdfRotation.r90),
    ),
  ),
  _Row(
    'Pdf.info',
    _Lifetime.call,
    _pages,
    (pdf, input, run) => run.watch(pdf.info(input)),
  ),
  _Row(
    'Pdf.resave',
    _Lifetime.call,
    _pages,
    (pdf, input, run) => run.watch(pdf.resave(input, TestSink())),
  ),
  _Row(
    'Pdf.merge',
    _Lifetime.call,
    _pages,
    (pdf, input, run) => run.watch(pdf.merge([input, input], TestSink())),
    opens: 2,
  ),
  _Row(
    'Pdf.split',
    _Lifetime.call,
    _bytes(fOutlineChapters),
    (pdf, input, run) => run.watch(
      pdf.split(
        input,
        (part) => TestSink(),
        by: const PdfSplitRule.bookmarks(),
      ),
    ),
    opens: 2,
  ),
  _Row(
    'Pdf.compress',
    _Lifetime.call,
    _pages,
    (pdf, input, run) => run.watch(pdf.compress(input, TestSink())),
  ),
  _Row(
    'Pdf.sign',
    _Lifetime.call,
    _pages,
    (pdf, input, run) =>
        run.watch(pdf.sign(input, TestSink(), credentials: _credentials)),
  ),
  _Row(
    'Pdf.convertToOffice',
    _Lifetime.call,
    _bytes(minimalPdf),
    (pdf, input, run) => run.watch(
      pdf.convertToOffice(input, TestSink(), format: PdfOfficeFormat.docx),
    ),
  ),
  _Row(
    'Pdf.convertXfaToAcroForm',
    _Lifetime.call,
    _bytes(xfaFormPdf),
    (pdf, input, run) => run.watch(pdf.convertXfaToAcroForm(input, TestSink())),
  ),
  _Row('PdfEditor.appendPages', _Lifetime.handle, _pages, (
    pdf,
    input,
    run,
  ) async {
    final editor = await pdf.edit(PdfInput(src(minimalPdf)));
    run.cleanups.add(editor.dispose);
    await run.watch(editor.appendPages(input));
    return editor;
  }),
];

/// The doors the battery has a row for.
final inputLifetimeRowNames = {for (final row in _rows) row.name};

Future<void> _readAgain(Object? handle) => switch (handle) {
  PdfDocumentHandle() => handle.extractText(MemorySink()),
  PdfEditorHandle() => handle.save(TestSink()),
  _ => throw StateError('not a handle: $handle'),
};

Future<void> _dispose(Object? handle) => switch (handle) {
  PdfDocumentHandle() => handle.dispose(),
  PdfEditorHandle() => handle.dispose(),
  _ => throw StateError('not a handle: $handle'),
};

/// [skipCancel] is a reason when the runner's engine makes no source read
/// inside the door to cancel from (OPFS pre-copies its sources).
void registerInputLifetimeTests(
  Pdf Function() createPdf, {
  String? skipCancel,
}) {
  group('input lifetime', () {
    for (final row in _rows) {
      group(row.name, () {
        late Pdf pdf;
        late Uint8List bytes;
        late List<ClosableSource> made;
        late _Run run;
        late PdfInput input;
        void Function() onReading = () {};

        setUp(() async {
          pdf = createPdf();
          bytes = await row.fixture(pdf);
          made = [];
          run = _Run();
          onReading = () {};
          input = PdfInput.owning(() {
            final source = _ReadingSource(bytes, () => onReading());
            made.add(source);
            return source;
          });
        });

        tearDown(() async {
          await run.finish();
          await pdf.dispose();
        });

        test('closes each source once, when its holder is done', () async {
          final result = await row.run(pdf, input, run);
          expect(made, hasLength(row.opens));
          switch (row.lifetime) {
            case _Lifetime.call:
              break;
            case _Lifetime.handle:
              expect(
                made.map((s) => s.closes),
                everyElement(0),
                reason: 'the handle still reads the source',
              );
              await _readAgain(result);
              expect(made.map((s) => s.closes), everyElement(0));
              await _dispose(result);
              expect(made.map((s) => s.closes), everyElement(1));
              await _dispose(result);
          }
          expect(
            made.map((s) => s.closes),
            everyElement(1),
            reason: 'once, and only after the holder is done',
          );
          expect(made.map((s) => s.readsAfterClose), everyElement(0));
        }, timeout: t(10));

        test(
          'closes each source once when the task is cancelled',
          () async {
            onReading = run.cancel;
            Object? result;
            Object? failure;
            try {
              result = await row.run(pdf, input, run);
            } catch (error) {
              failure = error;
            }
            if (row.lifetime == _Lifetime.handle) {
              expect(failure, isA<PdfCancelled>());
            }
            onReading = () {};
            if (failure == null && row.lifetime == _Lifetime.handle) {
              await _dispose(result);
            }
            await run.finish();
            expect(made, isNotEmpty);
            expect(
              made.map((s) => s.closes),
              everyElement(1),
              reason: 'a cancelled door leaves no source open',
            );
            expect(made.map((s) => s.readsAfterClose), everyElement(0));
          },
          timeout: t(10),
          skip: skipCancel,
        );
      });
    }
  });
}
