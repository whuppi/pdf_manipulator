// CHARTER — this battery alone proves what a failing DataSource looks like to
// the caller: a read the source throws on ends the operation with
// PdfIoFailed, at open and in the middle of an op, however few reads fail and
// however the engine could have gone on without it; and a file that is
// corrupt, with a source that reads fine, still ends in PdfCorrupted.

import 'dart:async';
import 'dart:typed_data';

import 'package:pdf_manipulator/pdf_manipulator.dart';
import 'package:test/test.dart';

import '../../fixtures/handwritten.dart';
import '../../harness/cancel_pages.dart';
import '../../harness/test_source_sink.dart';
import '../../harness/timeouts.dart';

/// The page the mid-op tests read: far from the end the open reads.
const _midPage = 50;

/// A document larger than the blocks the engine keeps of a source, so an op
/// on a page the open did not read asks the source again.
Future<Uint8List> _bulky(Pdf pdf) =>
    buildBulkyTextPages(pdf, count: 200, label: 'source failure');

/// A source whose [failing] reads (1-based, counted from the first) throw.
class _FlakySource extends TestSource {
  _FlakySource(super.data, {this.failing = const {}});

  Set<int> failing;
  int reads = 0;

  /// Whether a read threw.
  bool failed = false;

  @override
  Uint8List readAt(int offset, int count) {
    if (failing.contains(++reads)) {
      failed = true;
      throw StateError('the source failed at read $reads');
    }
    return super.readAt(offset, count);
  }
}

/// A source that answers [delta] bytes more or fewer than the contract names.
class _WrongLengthSource extends TestSource {
  _WrongLengthSource(super.data, this.delta);

  final int delta;

  @override
  Uint8List readAt(int offset, int count) {
    final bytes = super.readAt(offset, count);
    final length = (bytes.length + delta).clamp(0, 1 << 30);
    return Uint8List(length)
      ..setRange(0, length < bytes.length ? length : bytes.length, bytes);
  }
}

class _DiskFull implements Exception {
  const _DiskFull();

  @override
  String toString() => 'disk full';
}

class _DiskFullSink extends TestSink {
  @override
  Future<void> write(Uint8List chunk) async => throw const _DiskFull();
}

class _BrokenSource extends TestSource {
  _BrokenSource(super.data);

  @override
  Uint8List readAt(int offset, int count) => throw const _DiskFull();
}

/// A source whose next read, once [park] is set, waits until [fail].
class _LateSource implements DataSource {
  _LateSource(Uint8List data) : _data = TestSource(data);

  final TestSource _data;
  bool park = false;
  final parked = Completer<void>();
  final _answer = Completer<Uint8List>();

  void fail() => _answer.completeError(const _DiskFull());

  @override
  int get length => _data.length;

  @override
  FutureOr<Uint8List> readAt(int offset, int count) {
    if (!park || parked.isCompleted) return _data.readAt(offset, count);
    parked.complete();
    return _answer.future;
  }

  @override
  void close() {}
}

/// A source whose `length` cannot be asked.
class _NoLengthSource extends TestSource {
  _NoLengthSource(super.data);

  @override
  int get length => throw const _DiskFull();
}

/// A source that fails to close.
class _NoCloseSource extends TestSource {
  _NoCloseSource(super.data);

  @override
  void close() => throw const _DiskFull();
}

/// Every door that opens an input, writing into the sink when it writes.
Map<String, Future<void> Function(PdfInput input, DataSink sink)> _doors(
  Pdf pdf,
) => {
  'readOnce': (input, _) => pdf.readOnce(input).text(),
  'open': (input, _) async => (await pdf.open(input)).dispose(),
  'editOnce': (input, sink) => pdf.editOnce(input, sink).addWatermark('x'),
  'rewrite': (input, sink) => pdf.rewrite(input, sink, (editor) async {}),
  'merge': (input, sink) =>
      pdf.merge([PdfInput(TestSource(minimalPdf)), input], sink),
  'compress': (input, sink) => pdf.compress(input, sink),
  'split': (input, _) =>
      pdf.split(input, (_) => TestSink(), by: const PdfSplitRule.every(1)),
  'convertToOffice': (input, sink) =>
      pdf.convertToOffice(input, sink, format: PdfOfficeFormat.docx),
};

/// A [PdfIoFailed] that carries [cause] and names it in its message.
Matcher _failedWith(Object cause) => isA<PdfIoFailed>()
    .having((e) => e.cause, 'cause', cause)
    .having((e) => e.message, 'message', contains('$cause'));

void registerSourceFailureTests(Pdf Function() createPdf, {String? skipMidOp}) {
  group('source failure', () {
    for (final (label, input) in <(String, PdfInput Function())>[
      (
        'the input cannot open',
        () => PdfInput.owning(() => throw const _DiskFull()),
      ),
      ('the source has no length', () => PdfInput(_NoLengthSource(minimalPdf))),
      (
        'the owned source cannot close',
        () => PdfInput.owning(() => _NoCloseSource(minimalPdf)),
      ),
    ]) {
      test('$label: every door fails with PdfIoFailed', () async {
        final pdf = createPdf();
        for (final MapEntry(key: door, value: run) in _doors(pdf).entries) {
          await expectLater(
            Future(() => run(input(), TestSink())),
            throwsA(_failedWith(const _DiskFull())),
            reason: door,
          );
        }
      }, timeout: t(20));
    }

    test(
      'a source with no length fails the calls that take one bare',
      () async {
        final pdf = createPdf();
        DataSource bare() => _NoLengthSource(minimalPdf);
        final calls = <String, Future<void> Function()>{
          'convertFromOffice': () => pdf.convertFromOffice(
            bare(),
            TestSink(),
            format: PdfOfficeFormat.docx,
          ),
          'imagesToPdf': () => pdf.imagesToPdf([bare()], TestSink()),
          'sign, its certificate': () => pdf.sign(
            PdfInput(TestSource(minimalPdf)),
            TestSink(),
            credentials: PdfSigningCredentials.pkcs12(bare(), 'password'),
          ),
        };
        final editor = await pdf.edit(PdfInput(TestSource(minimalPdf)));
        addTearDown(editor.dispose);
        final builder = await pdf.build();
        addTearDown(builder.dispose);
        final page = await builder.addPage();
        const box = PdfRect(x: 72, y: 72, width: 72, height: 72);
        calls.addAll({
          'addImageStamp': () => editor.addImageStamp(bare(), bounds: box),
          'addAttachment': () => editor.addAttachment('a.txt', bare()),
          'addImagePage': () => builder.addImagePage(bare()),
          'a page image': () => page.image(bare(), box),
        });
        for (final MapEntry(key: call, value: run) in calls.entries) {
          // Called outside the future: the call itself must not throw.
          await expectLater(
            run(),
            throwsA(_failedWith(const _DiskFull())),
            reason: call,
          );
        }
      },
      timeout: t(10),
    );

    test(
      'a source whose first read fails makes open fail with PdfIoFailed',
      () async {
        final pdf = createPdf();
        final source = _FlakySource(minimalPdf, failing: {1});
        await expectLater(
          pdf.open(PdfInput(source)),
          throwsA(isA<PdfIoFailed>()),
          reason: 'a broken source is not a broken file',
        );
      },
      timeout: t(2),
    );

    test(
      'a source that fails once after the first read fails open too',
      () async {
        // The engine reads the file again to rebuild its xref after a parse
        // error; a source error is not a parse error and ends the open.
        final pdf = createPdf();
        final bytes = await _bulky(pdf);
        final probe = _FlakySource(bytes);
        await (await pdf.open(PdfInput(probe))).dispose();
        expect(probe.reads, greaterThan(1));

        for (var read = 2; read <= probe.reads; read++) {
          final source = _FlakySource(bytes, failing: {read});
          await expectLater(
            pdf.open(PdfInput(source)),
            throwsA(isA<PdfIoFailed>()),
            reason: 'the source threw on read $read of ${probe.reads}',
          );
        }
      },
      timeout: t(20),
    );

    test(
      'a source whose read fails once mid-op fails that op with PdfIoFailed',
      skip: skipMidOp,
      () async {
        final pdf = createPdf();
        final bytes = await _bulky(pdf);
        // The failing read is counted from the end of the open, on the
        // operation's own document: how often an open reads depends on what
        // the executor holds, so a count from another run can fall inside it.
        var met = 0;
        for (var read = 1; ; read++) {
          final source = _FlakySource(bytes);
          final doc = await pdf.open(PdfInput(source));
          addTearDown(doc.dispose);
          source.failing = {source.reads + read};
          final outcome = await doc
              .text(pages: const PdfPages.single(_midPage))
              .then<Object?>((_) => null, onError: (Object e) => e);
          await doc.dispose();
          if (!source.failed) {
            expect(outcome, isNull, reason: 'no read threw');
            break;
          }
          // Awaited, so each read is progress the time limit counts from.
          await expectLater(
            Future.value(outcome),
            completion(isA<PdfIoFailed>()),
            reason: 'the source threw on read $read of the op',
          );
          met++;
        }
        expect(met, greaterThan(0), reason: 'the op must read the source');
      },
      timeout: t(20),
    );

    test(
      'an append whose source fails on any read leaves the editor as it was',
      () async {
        final pdf = createPdf();
        var met = 0;
        for (var read = 1; ; read++) {
          final editor = await pdf.edit(PdfInput(TestSource(minimalPdf)));
          addTearDown(editor.dispose);
          final source = _FlakySource(spreadPagesPdf, failing: {read});
          final outcome = await editor
              .appendPages(PdfInput(source), pages: const PdfPages.all())
              .then<Object?>((_) => null, onError: (Object e) => e);
          if (!source.failed) {
            expect(outcome, isNull, reason: 'no read threw');
            await editor.dispose();
            break;
          }
          // Awaited, so each read is progress the time limit counts from.
          await expectLater(
            Future.value(outcome),
            completion(isA<PdfIoFailed>()),
            reason: 'the source threw on read $read of the append',
          );
          final sink = TestSink();
          await editor.save(sink);
          await editor.dispose();
          final saved = await pdf.open(PdfInput(TestSource(sink.takeBytes())));
          addTearDown(saved.dispose);
          expect(saved.pageCount, 1, reason: 'nothing of read $read stayed');
          await saved.dispose();
          met++;
        }
        expect(met, greaterThan(0), reason: 'the append must read the source');
      },
      timeout: t(60),
    );

    for (final (label, delta) in [('short', -1), ('long', 1)]) {
      test(
        'a source that answers $label fails open with PdfIoFailed',
        () async {
          final pdf = createPdf();
          await expectLater(
            pdf.open(PdfInput(_WrongLengthSource(minimalPdf, delta))),
            throwsA(isA<PdfIoFailed>()),
          );
        },
        timeout: t(2),
      );
    }

    group('the exception that failed it is the cause', () {
      test('of a sink that throws in a save', () async {
        final pdf = createPdf();
        final editor = await pdf.edit(PdfInput(src(minimalPdf)));
        addTearDown(editor.dispose);
        await expectLater(
          editor.save(_DiskFullSink()),
          throwsA(_failedWith(const _DiskFull())),
        );
        await editor.dispose();
      }, timeout: t(2));

      test('of a sink that throws in a one-shot', () async {
        final pdf = createPdf();
        await expectLater(
          pdf.merge([
            PdfInput(src(minimalPdf)),
            PdfInput(src(minimalPdf)),
          ], _DiskFullSink()),
          throwsA(_failedWith(const _DiskFull())),
        );
      }, timeout: t(2));

      test('of a source that throws on a later read', () async {
        final pdf = createPdf();
        await expectLater(
          pdf.open(PdfInput(_BrokenSource(minimalPdf))),
          throwsA(_failedWith(const _DiskFull())),
        );
      }, timeout: t(2));
    });

    test(
      "a read that fails after its job was cancelled fails no other job",
      () async {
        final pdf = createPdf();
        final source = _LateSource(await _bulky(pdf));
        final doc = await pdf.open(PdfInput(source));
        addTearDown(doc.dispose);
        source.park = true;
        final render = doc.render(
          (_) => TestSink(),
          pages: const PdfPages.single(_midPage),
        );
        await source.parked.future;
        render.cancel();
        await expectLater(render, throwsA(isA<PdfCancelled>()));
        source.fail();
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await expectLater(
          doc.extractText(TestSink(), pages: const PdfPages.single(999)),
          throwsA(isA<PdfPageOutOfRange>()),
        );
      },
      timeout: t(10),
      skip: skipMidOp,
    );

    test(
      'a corrupt file read by a sound source is still PdfCorrupted',
      () async {
        final pdf = createPdf();
        for (final bytes in [garbageBytes, emptyBytes, brokenPdf]) {
          final source = _FlakySource(bytes);
          await expectLater(
            pdf.open(PdfInput(source)),
            throwsA(isA<PdfCorrupted>()),
          );
        }
      },
      timeout: t(5),
    );
  });
}
