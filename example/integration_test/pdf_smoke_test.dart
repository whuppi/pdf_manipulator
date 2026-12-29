// Integration smoke test — every API surface exercised with hardcoded data.
// Runs on real devices (Android/iOS) and desktop (macOS/Windows/Linux).
// No file picker needed — uses the same MemorySource/MemorySink from the app.

import 'package:pdf_manipulator_example/main.dart' as app;
import 'package:flutter/scheduler.dart';
import 'dart:ui' show FrameTiming;
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:pdf_manipulator/pdf_manipulator.dart';
import 'package:pdf_manipulator_example/main.dart'
    show minimalPdf, testCertPem, testKeyPem;

import 'package:pdf_manipulator_example_test_support/pdf_manipulator_example_test_support.dart';

DataSource _src(Uint8List bytes) => MemorySource(bytes);

/// The text of the pages named, as the engine wrote it: the library writes
/// text to a sink, so the test takes it from a MemorySink.
Future<String> _text(
  PdfDocument doc, {
  PdfPages pages = const PdfPages.all(),
  PdfExtractionFormat format = PdfExtractionFormat.auto,
}) =>
    doc.text(pages: pages, format: format);

// Optional: force a specific web I/O mode via --dart-define=PDF_IO_MODE=jspi|atomics|opfs|asyncify
const _modeOverride = String.fromEnvironment('PDF_IO_MODE');

/// Whether the runner served the page with the isolation headers, set with
/// PDF_IO_MODE.
const _pageIsolated = bool.fromEnvironment('PDF_PAGE_ISOLATED');
PdfIoMode? get _forceMode => switch (_modeOverride) {
      'jspi' => PdfIoMode.jspi,
      'atomics' => PdfIoMode.atomics,
      'opfs' => PdfIoMode.opfs,
      'asyncify' => PdfIoMode.asyncify,
      _ => null,
    };

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late Pdf pdf;
  setUp(() {
    final mode = _forceMode;
    pdf = mode != null ? Pdf(config: PdfConfig(webIoMode: mode)) : Pdf();
  });
  tearDown(() => pdf.dispose());

  // The page a real app has: Atomics runs only on a page its server isolated
  // with the COOP and COEP headers, and every other mode runs with or without
  // them. The runner script sets the headers and says which it did.
  testWidgets(
    'the page is isolated as the runner served it',
    (t) async {
      final mode = _forceMode!;
      final doc = await pdf.open(PdfInput(_src(minimalPdf)));
      await doc.dispose();
      debugPrint(
        'mode=${pdf.ioMode?.name} crossOriginIsolated=$crossOriginIsolated',
      );
      expect(pdf.ioMode, mode);
      expect(crossOriginIsolated, _pageIsolated);
      if (mode == PdfIoMode.atomics) expect(_pageIsolated, isTrue);
    },
    skip: _forceMode == null || crossOriginIsolated == null,
  );

  // ── PdfDocument — read-only queries ──────────────────────────────────

  testWidgets('open returns correct page count + metadata', (t) async {
    final doc = await pdf.open(PdfInput(_src(minimalPdf)));
    expect(doc.pageCount, 1);
    expect(doc.version, isNotEmpty);
    final pages = await doc.pageInfo();
    expect(pages, hasLength(1));
    expect(pages[0].width, closeTo(595, 1));
    expect(pages[0].height, closeTo(842, 1));
    await doc.dispose();
  });

  testWidgets('extract text (plain + markdown + html)', (t) async {
    final doc = await pdf.open(PdfInput(_src(minimalPdf)));
    // The fixture is one BLANK page — the only correct extraction is
    // emptiness. isA<String>() would have accepted mojibake.
    expect((await _text(doc, pages: const PdfPages.all())).trim(), isEmpty);
    expect((await _text(doc, pages: const PdfPages.single(0))).trim(), isEmpty);
    expect(
      (await _text(
        doc,
        pages: const PdfPages.all(),
        format: PdfExtractionFormat.markdown,
      ))
          .trim(),
      isEmpty,
    );
    final html = await _text(
      doc,
      pages: const PdfPages.single(0),
      format: PdfExtractionFormat.html,
    );
    expect(
      html.trim(),
      isEmpty,
      reason: 'a blank page yields empty output in every format',
    );
    await doc.dispose();
  });

  testWidgets('search returns results list', (t) async {
    final doc = await pdf.open(PdfInput(_src(minimalPdf)));
    final r = await doc.search('the', pages: const PdfPages.all());
    expect(
      r.hits,
      isEmpty,
      reason: 'a blank page cannot contain matches — any hit here '
          'is an engine hallucination',
    );
    await doc.dispose();
  });

  testWidgets('render writes pages to sinks', (t) async {
    final doc = await pdf.open(PdfInput(_src(minimalPdf)));
    final sink = MemorySink();
    final pages = await doc.render(
      (page) => sink,
      pages: const PdfPages.single(0),
    );
    expect(pages, hasLength(1));
    expect(pages.single.width, greaterThan(0));
    expect(sink.takeBytes(), isNotEmpty);
    await doc.dispose();
  });

  testWidgets('extractImages streams', (t) async {
    final doc = await pdf.open(PdfInput(_src(minimalPdf)));
    final images = await doc.extractImages(
      (image) => MemorySink(),
      pages: const PdfPages.single(0),
    );
    expect(images, isEmpty, reason: 'the blank fixture embeds no images');
    await doc.dispose();
  });

  testWidgets('signatures + verify', (t) async {
    final doc = await pdf.open(PdfInput(_src(minimalPdf)));
    expect(
      await doc.signatures(),
      isEmpty,
      reason: 'unsigned fixture — a phantom signature is worse '
          'than none',
    );
    // Null is the answer for a file with no signature.
    expect(await doc.verifySignatures(), isNull);
    await doc.dispose();
  });

  testWidgets('validatePdfA + validatePdfUa', (t) async {
    final doc = await pdf.open(PdfInput(_src(minimalPdf)));
    final a = await doc.validatePdfA();
    expect(
      a.isCompliant,
      isFalse,
      reason: 'the minimal fixture is NOT PDF/A — a pass means the '
          'validator is not validating',
    );
    expect(a.errorCount, greaterThan(0));
    expect((await doc.validatePdfUa()).isCompliant, isFalse);
    await doc.dispose();
  });

  testWidgets('classifyPages + classifyDocument', (t) async {
    final doc = await pdf.open(PdfInput(_src(minimalPdf)));
    final pages = await doc.classifyPages();
    expect(pages, hasLength(1));
    expect(pages.single.page, 0);
    expect(pages.single.kind, isA<PdfPageKind>());
    final whole = await doc.classifyDocument();
    expect(whole, isA<PdfDocumentKind>());
    await doc.dispose();
  });

  testWidgets('bookmarkRanges', (t) async {
    final doc = await pdf.open(PdfInput(_src(minimalPdf)));
    await expectLater(
      doc.bookmarkRanges(),
      throwsA(
        isA<PdfEngineFailed>().having(
          (e) => e.message,
          'message',
          contains('no bookmarks'),
        ),
      ),
      reason: 'the engine refuses with an actionable message — '
          'inventing chapter splits would be worse',
    );
    await doc.dispose();
  });

  // ── one-shot doors over several documents ─────────────────────────

  testWidgets('merge', (t) async {
    final sink = MemorySink();
    await pdf.merge([
      PdfInput(_src(minimalPdf)),
      PdfInput(_src(minimalPdf)),
    ], sink);
    final doc = await pdf.open(PdfInput(_src(sink.takeBytes())));
    expect(doc.pageCount, 2);
    await doc.dispose();
  });

  // Each input says which it is: web files older than the package could put
  // one in the place of another.
  testWidgets('merge of three keeps each file', (t) async {
    final inputs = <Uint8List>[];
    for (final word in ['FIRST', 'SECOND', 'THIRD']) {
      final sink = MemorySink();
      await pdf.buildTo(sink, (builder) async {
        final page = await builder.addPage();
        await page.text(word);
      });
      inputs.add(sink.takeBytes());
    }
    final sink = MemorySink();
    await pdf.merge([for (final bytes in inputs) PdfInput(_src(bytes))], sink);
    final doc = await pdf.open(PdfInput(_src(sink.takeBytes())));
    expect([
      for (var i = 0; i < doc.pageCount; i++)
        (await _text(doc, pages: PdfPages.single(i))).trim(),
    ], [
      'FIRST',
      'SECOND',
      'THIRD'
    ]);
    await doc.dispose();
  });

  testWidgets('split', (t) async {
    // Make a 2-page PDF first
    final mergeSink = MemorySink();
    await pdf.merge([
      PdfInput(_src(minimalPdf)),
      PdfInput(_src(minimalPdf)),
    ], mergeSink);
    final twoPage = mergeSink.takeBytes();

    final sinks = <MemorySink>[];
    final parts = await pdf.split(PdfInput(_src(twoPage)), (part) {
      final s = MemorySink();
      sinks.add(s);
      return s;
    }, by: const PdfSplitRule.every(1));
    expect(sinks.length, 2);
    expect(parts.map((p) => p.start), [0, 1]);
    for (final s in sinks) {
      final doc = await pdf.open(PdfInput(_src(s.takeBytes())));
      expect(doc.pageCount, 1);
      await doc.dispose();
    }
  });

  testWidgets('split by maxBytes', (t) async {
    final sinks = <MemorySink>[];
    await pdf.split(PdfInput(_src(minimalPdf)), (part) {
      final s = MemorySink();
      sinks.add(s);
      return s;
    }, by: const PdfSplitRule.maxBytes(500000));
    expect(
      sinks,
      hasLength(1),
      reason: 'the whole fixture fits the limit — one chunk',
    );
    final chunk = await pdf.open(PdfInput(_src(sinks.single.takeBytes())));
    expect(chunk.pageCount, 1);
    await chunk.dispose();
  });

  testWidgets('keepPages', (t) async {
    final sink = MemorySink();
    await pdf
        .editOnce(PdfInput(_src(minimalPdf)), sink)
        .keepPages(PdfPages.single(0));
    final doc = await pdf.open(PdfInput(_src(sink.takeBytes())));
    expect(doc.pageCount, 1);
    await doc.dispose();
  });

  testWidgets('removePages', (t) async {
    final mergeSink = MemorySink();
    await pdf.merge([
      PdfInput(_src(minimalPdf)),
      PdfInput(_src(minimalPdf)),
    ], mergeSink);
    final sink = MemorySink();
    await pdf
        .editOnce(PdfInput(_src(mergeSink.takeBytes())), sink)
        .removePages(const PdfPages.single(0));
    final doc = await pdf.open(PdfInput(_src(sink.takeBytes())));
    expect(doc.pageCount, 1);
    await doc.dispose();
  });

  testWidgets('keepPages in another order', (t) async {
    final mergeSink = MemorySink();
    await pdf.merge([
      PdfInput(_src(minimalPdf)),
      PdfInput(_src(minimalPdf)),
    ], mergeSink);
    final sink = MemorySink();
    await pdf
        .editOnce(PdfInput(_src(mergeSink.takeBytes())), sink)
        .reorderPages(PdfPageOrder([1, 0]));
    final doc = await pdf.open(PdfInput(_src(sink.takeBytes())));
    expect(
      doc.pageCount,
      2,
      reason: 'reorder must keep every page (both pages are '
          'identical here; order itself is proven in the batteries)',
    );
    await doc.dispose();
  });

  testWidgets('movePage', (t) async {
    final mergeSink = MemorySink();
    await pdf.merge([
      PdfInput(_src(minimalPdf)),
      PdfInput(_src(minimalPdf)),
    ], mergeSink);
    final sink = MemorySink();
    await pdf
        .editOnce(PdfInput(_src(mergeSink.takeBytes())), sink)
        .movePage(from: 0, to: 1);
    final doc = await pdf.open(PdfInput(_src(sink.takeBytes())));
    expect(doc.pageCount, 2);
    await doc.dispose();
  });

  testWidgets('rotatePages: every page, one page', (t) async {
    final s1 = MemorySink();
    await pdf
        .editOnce(PdfInput(_src(minimalPdf)), s1)
        .rotatePages(by: PdfRotation.r90, pages: const PdfPages.all());
    final doc1 = await pdf.open(PdfInput(_src(s1.takeBytes())));
    expect((await doc1.pageInfo())[0].rotation, PdfRotation.r90);
    await doc1.dispose();

    final s2 = MemorySink();
    await pdf
        .editOnce(PdfInput(_src(minimalPdf)), s2)
        .rotatePages(by: PdfRotation.r180, pages: const PdfPages.single(0));
    final doc2 = await pdf.open(PdfInput(_src(s2.takeBytes())));
    expect((await doc2.pageInfo())[0].rotation, PdfRotation.r180);
    await doc2.dispose();
  });

  testWidgets('compress', (t) async {
    final sink = MemorySink();
    await pdf.compress(PdfInput(_src(minimalPdf)), sink);
    final doc = await pdf.open(PdfInput(_src(sink.takeBytes())));
    expect(doc.pageCount, 1);
    await doc.dispose();
  });

  testWidgets('watermark (all positions + layers)', (t) async {
    for (final pos in [
      const PdfWatermarkPosition.center(),
      const PdfWatermarkPosition.corner(PdfCorner.topRight),
      const PdfWatermarkPosition.tiled(columns: 2, rows: 2),
    ]) {
      final sink = MemorySink();
      await pdf
          .editOnce(PdfInput(_src(minimalPdf)), sink)
          .addWatermark('TEST', position: pos);
      final out = sink.takeBytes();
      expect(
        String.fromCharCodes(out),
        contains('TEST'),
        reason: 'the watermark text must actually land in the output',
      );
      final doc = await pdf.open(PdfInput(_src(out)));
      expect(doc.pageCount, 1);
      await doc.dispose();
    }
    final bgSink = MemorySink();
    await pdf
        .editOnce(PdfInput(_src(minimalPdf)), bgSink)
        .addWatermark('BG', layer: PdfWatermarkLayer.background);
    expect(String.fromCharCodes(bgSink.takeBytes()), contains('BG'));
  });

  testWidgets('encrypt locks, correct password opens, decrypt unlocks', (
    t,
  ) async {
    final encSink = MemorySink();
    await pdf.resave(
      PdfInput(_src(minimalPdf)),
      encSink,
      save: const PdfSave.full(
        encryption: PdfEncryption.password(
          ownerPassword: 'owner-pw',
          userPassword: 'user-pw',
        ),
      ),
    );
    final encBytes = encSink.takeBytes();

    // The lock is real: no password / wrong password must refuse.
    await expectLater(
      pdf.open(PdfInput(_src(encBytes))),
      throwsA(isA<PdfPasswordRequired>()),
    );
    await expectLater(
      pdf.open(PdfInput(_src(encBytes), password: 'wrong')),
      throwsA(isA<PdfWrongPassword>()),
    );

    final doc1 = await pdf.open(PdfInput(_src(encBytes), password: 'user-pw'));
    expect(doc1.encryption, isNotNull);
    expect(doc1.pageCount, 1);
    await doc1.dispose();

    final decSink = MemorySink();
    await pdf.resave(
      PdfInput(_src(encBytes), password: 'owner-pw'),
      decSink,
      save: const PdfSave.full(encryption: PdfEncryption.remove()),
    );
    final doc2 = await pdf.open(PdfInput(_src(decSink.takeBytes())));
    expect(doc2.encryption, isNull);
    await doc2.dispose();
  });

  testWidgets('flattenForms', (t) async {
    final sink = MemorySink();
    await pdf.editOnce(PdfInput(_src(minimalPdf)), sink).flattenForms();
    final doc = await pdf.open(PdfInput(_src(sink.takeBytes())));
    expect(doc.pageCount, 1);
    await doc.dispose();
  });

  testWidgets('applyRedactions', (t) async {
    final sink = MemorySink();
    await pdf.rewrite(PdfInput(_src(minimalPdf)), sink, (e) async {
      await e.applyRedactions();
    });
    final doc = await pdf.open(PdfInput(_src(sink.takeBytes())));
    expect(doc.pageCount, 1);
    await doc.dispose();
  });

  testWidgets('addAttachment', (t) async {
    final sink = MemorySink();
    await pdf
        .editOnce(PdfInput(_src(minimalPdf)), sink)
        .addAttachment('test.txt', _src(Uint8List.fromList('hello'.codeUnits)));
    final doc = await pdf.open(PdfInput(_src(sink.takeBytes())));
    expect(doc.pageCount, 1);
    await doc.dispose();
  });

  testWidgets('two attachments keep their own bytes', (t) async {
    final files = {'one.txt': 'the first', 'two.txt': 'the second'};
    final sink = MemorySink();
    await pdf.rewrite(PdfInput(_src(minimalPdf)), sink, (editor) async {
      for (final MapEntry(key: name, value: text) in files.entries) {
        await editor.addAttachment(
            name, _src(Uint8List.fromList(text.codeUnits)));
      }
    });
    final doc = await pdf.open(PdfInput(_src(sink.takeBytes())));
    for (final MapEntry(key: name, value: text) in files.entries) {
      final out = MemorySink();
      await doc.extractAttachment(name, out);
      expect(out.takeString(), text, reason: name);
    }
    await doc.dispose();
  });

  testWidgets('redact with no overlay', (t) async {
    final sink = MemorySink();
    await pdf.editOnce(PdfInput(_src(minimalPdf)), sink).redact(
        0,
        [
          const PdfRect(x: 10, y: 10, width: 50, height: 50),
        ],
        overlay: const PdfRedactionOverlay.none());
    final doc = await pdf.open(PdfInput(_src(sink.takeBytes())));
    expect(doc.pageCount, 1);
    await doc.dispose();
  });

  testWidgets('addStamp', (t) async {
    final sink = MemorySink();
    await pdf.editOnce(PdfInput(_src(minimalPdf)), sink).addStamp(
          PdfStamp.approved,
          bounds: const PdfRect(x: 50, y: 50, width: 200, height: 60),
          pages: const PdfPages.single(0),
        );
    final doc = await pdf.open(PdfInput(_src(sink.takeBytes())));
    expect(doc.pageCount, 1);
    await doc.dispose();
  });

  testWidgets('convertToPdfA', (t) async {
    final sink = MemorySink();
    await pdf.editOnce(PdfInput(_src(minimalPdf)), sink).convertToPdfA();
    final doc = await pdf.open(PdfInput(_src(sink.takeBytes())));
    expect(doc.pageCount, 1);
    await doc.dispose();
  });

  // ── no handle ───────────────────────────────────────────────

  testWidgets('sign (PEM)', (t) async {
    final sink = MemorySink();
    await pdf.sign(
      PdfInput(_src(minimalPdf)),
      sink,
      credentials: const PdfSigningCredentials.pem(testCertPem, testKeyPem),
    );
    final doc = await pdf.open(PdfInput(_src(sink.takeBytes())));
    expect(
      await doc.signatures(),
      isNotEmpty,
      reason: 'a signed PDF with no retrievable signature is not '
          'signed',
    );
    await doc.dispose();
  });

  testWidgets('convertTo DOCX', (t) async {
    final sink = MemorySink();
    await pdf.convertToOffice(
      PdfInput(_src(minimalPdf)),
      sink,
      format: PdfOfficeFormat.docx,
    );
    final docx = sink.takeBytes();
    expect(
      docx.sublist(0, 2),
      [0x50, 0x4B],
      reason: 'DOCX is a ZIP — wrong magic means the converter '
          'wrote something else',
    );
  });

  testWidgets('convertFromOffice (DOCX round-trip)', (t) async {
    final docxSink = MemorySink();
    await pdf.convertToOffice(
      PdfInput(_src(minimalPdf)),
      docxSink,
      format: PdfOfficeFormat.docx,
    );
    final pdfSink = MemorySink();
    await pdf.convertFromOffice(
      _src(docxSink.takeBytes()),
      pdfSink,
      format: PdfOfficeFormat.docx,
    );
    final out = pdfSink.takeBytes();
    expect(String.fromCharCodes(out.sublist(0, 5)), '%PDF-');
    final doc = await pdf.open(PdfInput(_src(out)));
    expect(doc.pageCount, greaterThanOrEqualTo(1));
    await doc.dispose();
  });

  // ── PdfEditor — batch mutations ─────────────────────────────────

  testWidgets('editor metadata get/set + isModified', (t) async {
    final e = await pdf.edit(PdfInput(_src(minimalPdf)));
    await e.setMetadata(
      const PdfMetadata(title: 'T', author: 'A', subject: 'S', keywords: 'K'),
    );
    expect((await e.metadata()).title, 'T');
    expect((await e.metadata()).author, 'A');
    expect((await e.metadata()).subject, 'S');
    expect((await e.metadata()).keywords, 'K');
    expect(await e.isModified(), isTrue);
    expect(await e.pageCount(), 1);
    expect(await e.version(), isNotEmpty);
    final sink = MemorySink();
    await e.save(sink);
    await e.dispose();
    final saved = await pdf.open(PdfInput(_src(sink.takeBytes())));
    expect(
      saved.pageCount,
      1,
      reason: 'a save that cannot be re-opened saved nothing',
    );
    await saved.dispose();
  });

  testWidgets('editor page ops', (t) async {
    // Make 2-page PDF
    final mergeSink = MemorySink();
    await pdf.merge([
      PdfInput(_src(minimalPdf)),
      PdfInput(_src(minimalPdf)),
    ], mergeSink);
    final twoPage = mergeSink.takeBytes();

    final e = await pdf.edit(PdfInput(_src(twoPage)));
    await e.rotatePages(by: PdfRotation.r90, pages: PdfPages.single(0));
    await e.rotatePages(by: PdfRotation.r180, pages: const PdfPages.all());
    final mb = (await e.pageInfo(pages: PdfPages.single(0))).single.mediaBox;
    expect(mb.width, greaterThan(0));
    await e.movePage(from: 0, to: 1);
    await e.removePages(PdfPages.single(1));
    expect(await e.pageCount(), 1);
    final sink = MemorySink();
    await e.save(sink);
    await e.dispose();
    final doc = await pdf.open(PdfInput(_src(sink.takeBytes())));
    expect(
      (await doc.pageInfo())[0].rotation,
      PdfRotation.r180,
      reason: 'rotatePages(all, r180) must survive save',
    );
    await doc.dispose();
  });

  testWidgets('editor keepPages', (t) async {
    final mergeSink = MemorySink();
    await pdf.merge([
      PdfInput(_src(minimalPdf)),
      PdfInput(_src(minimalPdf)),
    ], mergeSink);
    final e = await pdf.edit(PdfInput(_src(mergeSink.takeBytes())));
    await e.keepPages(PdfPages.single(0));
    expect(await e.pageCount(), 1);
    final sink = MemorySink();
    await e.save(sink);
    await e.dispose();
    final saved = await pdf.open(PdfInput(_src(sink.takeBytes())));
    expect(
      saved.pageCount,
      1,
      reason: 'a save that cannot be re-opened saved nothing',
    );
    await saved.dispose();
  });

  testWidgets('editor appendPages', (t) async {
    final e = await pdf.edit(PdfInput(_src(minimalPdf)));
    await e.appendPages(PdfInput(_src(minimalPdf)));
    expect(await e.pageCount(), 2);
    final sink = MemorySink();
    await e.save(sink);
    await e.dispose();
    final saved = await pdf.open(PdfInput(_src(sink.takeBytes())));
    expect(saved.pageCount, 2);
    await saved.dispose();
  });

  testWidgets('editor reduceImages + unembedStandardFonts', (t) async {
    final e = await pdf.edit(PdfInput(_src(minimalPdf)));
    final report = await e.reduceImages(PdfImagePolicy.screen);
    expect(
      report.images,
      isEmpty,
      reason: 'no images in the fixture — a report row is invented work',
    );
    expect(await e.unembedStandardFonts(), 0);
    final sink = MemorySink();
    await e.save(sink);
    await e.dispose();
    final saved = await pdf.open(PdfInput(_src(sink.takeBytes())));
    expect(
      saved.pageCount,
      1,
      reason: 'a save that cannot be re-opened saved nothing',
    );
    await saved.dispose();
  });

  testWidgets('editor watermark survives save', (t) async {
    final e = await pdf.edit(PdfInput(_src(minimalPdf)));
    await e.addWatermark('WMTEXT', pages: PdfPages.single(0));
    final sink = MemorySink();
    await e.save(sink);
    await e.dispose();
    final out = sink.takeBytes();
    expect(
      String.fromCharCodes(out),
      contains('WMTEXT'),
      reason: 'the watermark text must land in the saved bytes',
    );
    final doc = await pdf.open(PdfInput(_src(out)));
    expect(doc.pageCount, 1);
    await doc.dispose();
  });

  testWidgets('editor stamp after watermark keeps both', (t) async {
    final e = await pdf.edit(PdfInput(_src(minimalPdf)));
    await e.addWatermark('WMTEXT', pages: PdfPages.single(0));
    await e.addStamp(
      PdfStamp.draft,
      bounds: const PdfRect(x: 50, y: 50, width: 200, height: 60),
      pages: PdfPages.single(0),
    );
    final sink = MemorySink();
    await e.save(sink);
    await e.dispose();
    final out = sink.takeBytes();
    expect(
      String.fromCharCodes(out),
      contains('WMTEXT'),
      reason: 'adding a stamp must never erase an earlier edit',
    );
    final doc = await pdf.open(PdfInput(_src(out)));
    expect(doc.pageCount, 1);
    await doc.dispose();
  });

  testWidgets('editor addAttachment + eraseRegions + cropMargins', (t) async {
    final e = await pdf.edit(PdfInput(_src(minimalPdf)));
    await e.addAttachment('test.txt', _src(Uint8List.fromList('hi'.codeUnits)));
    await e.redact(
        0,
        [
          const PdfRect(x: 10, y: 10, width: 50, height: 50),
        ],
        overlay: const PdfRedactionOverlay.none());
    await e.cropMargins(left: 10, right: 10, top: 10, bottom: 10);
    final sink = MemorySink();
    await e.save(sink);
    await e.dispose();
    final saved = await pdf.open(PdfInput(_src(sink.takeBytes())));
    expect(
      saved.pageCount,
      1,
      reason: 'a save that cannot be re-opened saved nothing',
    );
    await saved.dispose();
  });

  testWidgets('editor flatten forms + annotations', (t) async {
    final e = await pdf.edit(PdfInput(_src(minimalPdf)));
    await e.flattenForms();
    await e.flattenAnnotations();
    final sink = MemorySink();
    await e.save(sink);
    await e.dispose();
    final saved = await pdf.open(PdfInput(_src(sink.takeBytes())));
    expect(
      saved.pageCount,
      1,
      reason: 'a save that cannot be re-opened saved nothing',
    );
    await saved.dispose();
  });

  testWidgets('a configured fallback font bakes an emoji form value',
      (t) async {
    // Build a form with one text field.
    final b = await pdf.build();
    final page = await b.addPage();
    await page.textField(
      'note',
      const PdfRect(x: 100, y: 680, width: 200, height: 20),
    );
    final formSink = MemorySink();
    await b.save(formSink);
    await b.dispose();

    // An instance whose fonts hold the app's bundled emoji face; fill with a
    // value the field font cannot draw, flatten.
    final font = await rootBundle.load('assets/fonts/NotoEmoji-Regular.ttf');
    final fonted = Pdf(
      config: PdfConfig(
        webIoMode: _forceMode,
        fonts: PdfFonts(
          fallbacks: [PdfFont(_src(font.buffer.asUint8List()))],
        ),
      ),
    );
    addTearDown(fonted.dispose);

    final e = await fonted.edit(PdfInput(_src(formSink.takeBytes())));
    await e
        .field('note')
        .setValue(PdfFormFieldValue.text('Loved it \u{1F600}\u{1F389}'));
    await e.flattenForms();
    final sink = MemorySink();
    await e.save(sink);
    await e.dispose();

    final saved = await pdf.open(PdfInput(_src(sink.takeBytes())));
    expect(
      saved.pageCount,
      1,
      reason: 'a save that cannot be re-opened saved nothing',
    );
    await saved.dispose();
  });

  testWidgets('editor redaction lifecycle', (t) async {
    final e = await pdf.edit(PdfInput(_src(minimalPdf)));
    await e.markRedaction(0, const [
      PdfRect(x: 50, y: 50, width: 100, height: 20),
    ]);
    expect(await e.redactionCount(0), greaterThan(0));
    await e.applyRedactions();
    final sink = MemorySink();
    await e.save(sink);
    await e.dispose();
    final saved = await pdf.open(PdfInput(_src(sink.takeBytes())));
    expect(
      saved.pageCount,
      1,
      reason: 'a save that cannot be re-opened saved nothing',
    );
    await saved.dispose();
  });

  testWidgets('editor sanitize (metadata)', (t) async {
    final e = await pdf.edit(PdfInput(_src(minimalPdf)));
    await e.sanitize({PdfSanitizeCategory.metadata});
    final sink = MemorySink();
    await e.save(sink);
    await e.dispose();
    final saved = await pdf.open(PdfInput(_src(sink.takeBytes())));
    expect(
      saved.pageCount,
      1,
      reason: 'a save that cannot be re-opened saved nothing',
    );
    await saved.dispose();
  });

  testWidgets('editor convertToPdfA', (t) async {
    final e = await pdf.edit(PdfInput(_src(minimalPdf)));
    await e.convertToPdfA();
    final sink = MemorySink();
    await e.save(sink);
    await e.dispose();
    final saved = await pdf.open(PdfInput(_src(sink.takeBytes())));
    expect(
      saved.pageCount,
      1,
      reason: 'a save that cannot be re-opened saved nothing',
    );
    await saved.dispose();
  });

  testWidgets('editor save options (full/incremental/encrypted/remove)', (
    t,
  ) async {
    final e = await pdf.edit(PdfInput(_src(minimalPdf)));
    final s1 = MemorySink();
    await e.save(
      s1,
      save: const PdfSave.full(
        deflate: PdfDeflate.balanced,
        garbageCollect: true,
      ),
    );
    final full = await pdf.open(PdfInput(_src(s1.takeBytes())));
    expect(full.pageCount, 1);
    await full.dispose();

    await e.setMetadata(
      (await e.metadata()).copyWith(title: 'incremental edit'),
    );
    final s2 = MemorySink();
    await e.save(s2, save: const PdfSave.incremental());
    expect(
      s2.takeBytes().length,
      greaterThan(minimalPdf.length),
      reason: 'incremental save appends the modification after the '
          'original bytes — output must be strictly larger',
    );

    final s3 = MemorySink();
    await e.save(
      s3,
      save: const PdfSave.full(
        encryption: PdfEncryption.password(ownerPassword: 'pw'),
      ),
    );
    final enc = await pdf.open(PdfInput(_src(s3.takeBytes())));
    expect(
      enc.encryption,
      isNotNull,
      reason: 'the encrypted save mode must actually encrypt',
    );
    await enc.dispose();

    final s4 = MemorySink();
    await e.save(
      s4,
      save: const PdfSave.full(encryption: PdfEncryption.remove()),
    );
    final plain = await pdf.open(PdfInput(_src(s4.takeBytes())));
    expect(plain.encryption, isNull);
    await plain.dispose();

    await e.dispose();
  });

  // ── PdfBuilder — create from scratch ────────────────────────────

  testWidgets('builder text document (A4)', (t) async {
    final b = await pdf.build();
    await b.setMetadata(
      const PdfMetadata(title: 'T', author: 'A', subject: 'S', keywords: 'K'),
    );
    final p = await b.addPage();
    await p.setFont('Helvetica', 14);
    await p.heading(1, 'Title');
    await p.space(10);
    await p.paragraph('Paragraph text.');
    await p.text('Plain text.');
    await p.horizontalRule();
    await p.columns(2, 10, 'Column text flows here.');
    await p.footnote('1', 'Footnote text.');
    await p.watermark('DRAFT');
    await p.newline();
    final sink = MemorySink();
    await b.save(sink);
    await b.dispose();
    final doc = await pdf.open(PdfInput(_src(sink.takeBytes())));
    expect(doc.pageCount, 1);
    await doc.dispose();
  });

  testWidgets('builder Letter + custom size', (t) async {
    final b = await pdf.build();
    final p1 = await b.addPage(PdfPageSize.letter());
    await p1.text('Letter');
    final p2 = await b.addPage(PdfPageSize.points(400, 300));
    await p2.text('Custom');
    final sink = MemorySink();
    await b.save(sink);
    await b.dispose();
    final doc = await pdf.open(PdfInput(_src(sink.takeBytes())));
    expect(doc.pageCount, 2);
    await doc.dispose();
  });

  testWidgets('builder second page', (t) async {
    final b = await pdf.build();
    final p1 = await b.addPage();
    await p1.text('Page 1');
    final p2 = await b.addPage();
    await p2.text('Page 2');
    final sink = MemorySink();
    await b.save(sink);
    await b.dispose();
    final doc = await pdf.open(PdfInput(_src(sink.takeBytes())));
    expect(doc.pageCount, 2);
    await doc.dispose();
  });

  testWidgets('builder form fields (all types)', (t) async {
    final b = await pdf.build();
    final p = await b.addPage();
    await p.textField(
      'name',
      const PdfRect(x: 72, y: 700, width: 200, height: 20),
      value: 'John',
      scripts: const PdfFieldScripts(
        keystroke: 'AFNumber_Keystroke(2, 0, 0, 0, "", true)',
        format: 'AFNumber_Format(2, 0, 0, 0, "", true)',
        validate: 'AFRange_Validate(true, 0, true, 100)',
        calculate: 'AFSimple_Calculate("SUM", new Array("f1", "f2"))',
      ),
    );
    await p.checkbox(
      'agree',
      const PdfRect(x: 72, y: 660, width: 14, height: 14),
    );
    await p.comboBox(
      'country',
      const PdfRect(x: 72, y: 620, width: 150, height: 20),
      ['A', 'B'],
      selected: 'A',
    );
    await p.pushButton(
      'btn',
      const PdfRect(x: 72, y: 580, width: 80, height: 30),
      'Click',
    );
    await p.signatureField(
      'sig',
      const PdfRect(x: 72, y: 520, width: 200, height: 60),
    );
    // radioGroup — skipped: Rust handler not yet implemented (pre-existing gap)
    final sink = MemorySink();
    await b.save(sink);
    await b.dispose();
    final out = String.fromCharCodes(sink.takeBytes());
    for (final field in ['name', 'agree', 'country', 'btn', 'sig']) {
      expect(
        out,
        contains(field),
        reason: 'every declared form field must exist in the file',
      );
    }
  });

  testWidgets('builder links', (t) async {
    final b = await pdf.build();
    final p = await b.addPage();
    await p.text(
      'Visit the site',
      link: const PdfLink.url('https://example.com'),
    );
    await p.text('Back to page one', link: const PdfLink.page(0));
    final sink = MemorySink();
    await b.save(sink);
    await b.dispose();
    expect(String.fromCharCodes(sink.takeBytes()), contains('example.com'));
  });

  // ── Lifecycle ───────────────────────────────────────────────────

  testWidgets('dispose prevents further ops', (t) async {
    final p = Pdf();
    await p.dispose();
    expect(
      () => p.open(PdfInput(_src(minimalPdf))),
      throwsA(isA<StateError>()),
    );
  });

  testWidgets('doc dispose + editor dispose + builder dispose', (t) async {
    final doc = await pdf.open(PdfInput(_src(minimalPdf)));
    await doc.dispose();
    await doc.dispose(); // double dispose safe

    final e = await pdf.edit(PdfInput(_src(minimalPdf)));
    final sink = MemorySink();
    await e.save(sink);
    await e.dispose();
    await e.dispose();

    final b = await pdf.build();
    final p = await b.addPage();
    await p.text('x');
    final sink2 = MemorySink();
    await b.save(sink2);
    await b.dispose();
    await b.dispose();

    // Disposed means refusing, not just surviving.
    expect(() => doc.extractText(MemorySink()), throwsA(isA<StateError>()));
    expect(
      () => e.setMetadata(const PdfMetadata(title: 'x')),
      throwsA(isA<StateError>()),
    );
    expect(() => b.save(MemorySink()), throwsA(isA<StateError>()));
  });

  // ── Runtime — the lane architecture, proven on THIS device ──────

  testWidgets('task.cancel mid-op resolves PdfCancelled, instance survives', (
    t,
  ) async {
    final slow = _ParkedSource(minimalPdf);
    final task = pdf.open(PdfInput(slow));
    await slow.firstRead; // the engine is provably parked on the harness's read
    task.cancel();
    await expectLater(task, throwsA(isA<PdfCancelled>()));
    slow.release();
    // Only that job died — the instance keeps working.
    final doc = await pdf.open(PdfInput(_src(minimalPdf)));
    expect(doc.pageCount, 1);
    await doc.dispose();
  });

  testWidgets('cancel before the job starts resolves PdfCancelled', (t) async {
    final task = pdf.open(PdfInput(_src(minimalPdf)));
    task.cancel(); // same tick — the job never reaches a lane
    await expectLater(task, throwsA(isA<PdfCancelled>()));
    final doc = await pdf.open(PdfInput(_src(minimalPdf)));
    expect(doc.pageCount, 1);
    await doc.dispose();
  });

  testWidgets('cancel after completion is a no-op', (t) async {
    final task = pdf.open(PdfInput(_src(minimalPdf)));
    final doc = await task;
    task.cancel();
    task.cancel(); // idempotent
    expect(doc.pageCount, 1); // handle unaffected
    await doc.dispose();
  });

  testWidgets('parallel opens land on independent lanes', (t) async {
    final docs = await Future.wait(
      List.generate(4, (_) => pdf.open(PdfInput(_src(minimalPdf)))),
    );
    for (final doc in docs) {
      expect(doc.pageCount, 1);
      await doc.dispose();
    }
  });

  testWidgets('instant dispose: in-flight op resolves PdfCancelled', (t) async {
    final lab = Pdf();
    final slow = _ParkedSource(minimalPdf);
    final inflight = lab.open(PdfInput(slow));
    await slow.firstRead;
    final sw = Stopwatch()..start();
    await lab.dispose();
    sw.stop();
    slow.release();
    await expectLater(inflight, throwsA(isA<PdfCancelled>()));
    // "Instant" = same event-loop turn; generous bound for slow CI.
    expect(
      sw.elapsedMilliseconds,
      lessThan(500),
      reason: 'dispose must not wait for in-flight work',
    );
  });

  testWidgets('fresh instance works after an abrupt kill', (t) async {
    final lab = Pdf();
    unawaited(lab.open(PdfInput(_src(minimalPdf))));
    await lab.dispose(); // killed mid-open
    final lab2 = Pdf();
    final doc = await lab2.open(PdfInput(_src(minimalPdf)));
    expect(doc.pageCount, 1);
    await doc.dispose();
    await lab2.dispose();
  });

  // ── UI journeys — the example app driven like a real user ───────
  //
  // The Runtime tab needs no file picker (a native dialog WidgetTester
  // cannot touch), so these flows are fully drivable end to end.

  // These reuse the same harness robots as the host-VM device matrix
  // (test/journeys/), so the scroll-to-tab / scroll-to-demo quirks are
  // solved in ONE place. On a real device the screen is whatever the
  // device gives; the matrix is what proves every SIZE.

  testWidgets('UI: app boots and detects an I/O mode', (t) async {
    final clock = Stopwatch()..start();
    void say(String what) =>
        debugPrint('PROBE UI ${clock.elapsedMilliseconds} ms: $what');
    var frames = 0;
    void timed(List<FrameTiming> timings) {
      for (final f in timings) {
        frames++;
        say('frame $frames drawn: build ${f.buildDuration.inMilliseconds} ms, '
            'raster ${f.rasterDuration.inMilliseconds} ms');
      }
    }

    SchedulerBinding.instance.addTimingsCallback(timed);
    addTearDown(() => SchedulerBinding.instance.removeTimingsCallback(timed));
    say('start, frame scheduled ${SchedulerBinding.instance.hasScheduledFrame}');
    app.main();
    say('app.main returned');
    // settleWithoutHanging, one line a pump.
    for (var i = 0; i < 60; i++) {
      if (!SchedulerBinding.instance.hasScheduledFrame) {
        say('settle: idle after $i pumps');
        break;
      }
      say('settle: pump $i start');
      await t.pump(const Duration(milliseconds: 16));
      say('settle: pump $i done');
    }
    say('wait for the mode chip');
    final modes = ['NATIVE', 'JSPI', 'ATOMICS', 'OPFS', 'ASYNCIFY'];
    var n = 0;
    while (!modes.any((m) => t.any(find.text(m)))) {
      if (clock.elapsed > const Duration(minutes: 20)) fail('no mode chip');
      say('chip: pump $n start');
      await t.pump(const Duration(milliseconds: 50));
      say('chip: pump $n done');
      n++;
    }
    say('the chip is there, test ends');
  }, timeout: const Timeout(Duration(minutes: 25)));

  testWidgets('UI: cancel-before-start demo reports PdfCancelled', (t) async {
    await AppRobot(t).launch();
    final runtime = RuntimeTabRobot(t);
    await runtime.runDemo('Cancel before the job even starts');
    await runtime.expectStatusContains('PdfCancelled');
  });

  testWidgets('UI: parallel-opens demo reports 4 docs', (t) async {
    await AppRobot(t).launch();
    final runtime = RuntimeTabRobot(t);
    await runtime.runDemo('Open 4 documents in parallel');
    await runtime.expectStatusContains('4 docs open');
  });

  testWidgets('UI: instant-dispose demo reports a measured kill', (t) async {
    await AppRobot(t).launch();
    final runtime = RuntimeTabRobot(t);
    await runtime.runDemo('Dispose mid-flight — measure it');
    // Builds a 40-page sample first — give it room on slow devices.
    await pumpUntil(
      t,
      () => t.any(find.textContaining('dispose() returned')),
      timeout: const Duration(minutes: 3),
      describe: 'instant-dispose result',
    );
  });

  testWidgets('UI: tab navigation shows each surface', (t) async {
    final robot = AppRobot(t);
    await robot.launch();
    for (final tab in appTabs) {
      await robot.openTab(tab);
      expect(
        find.textContaining(tab.marker),
        findsOneWidget,
        reason: '${tab.label} body not shown',
      );
    }
  });
}

/// A DataSource whose first read parks until [release] — makes cancel
/// and dispose land deterministically mid-I/O (no timing luck).
class _ParkedSource implements DataSource {
  _ParkedSource(this._data);
  final Uint8List _data;
  final _firstRead = Completer<void>();
  final _gate = Completer<void>();

  Future<void> get firstRead => _firstRead.future;
  void release() {
    if (!_gate.isCompleted) _gate.complete();
  }

  @override
  int get length => _data.length;

  @override
  Future<Uint8List> readAt(int offset, int count) async {
    if (!_firstRead.isCompleted) _firstRead.complete();
    await _gate.future;
    if (offset >= _data.length) return Uint8List(0);
    final end = (offset + count).clamp(0, _data.length);
    return Uint8List.sublistView(_data, offset, end);
  }

  @override
  void close() {}
}
