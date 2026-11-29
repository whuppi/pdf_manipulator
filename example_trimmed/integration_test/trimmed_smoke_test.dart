// The trimmed contract, asserted end to end on a real trimmed engine:
//   1. core ops work (parse, build, edit, forms)
//   2. the KEPT capability works (render)
//   3. every EXCLUDED capability (extract, pdfa, office, signatures)
//      answers the typed not-enabled error, PdfUnsupported —
//      never a crash, never a silent no-op
//
// This is the only suite that runs against a trimmed binary; the full
// example's suites cover the full binary. Keep the keep-list here in
// lockstep with ../pubspec.yaml's `keep:` user_define.

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:pdf_manipulator/pdf_manipulator.dart';

/// An operation excluded from this build must answer [PdfUnsupported] that
/// says so — the fail-closed contract consumers rely on.
final Matcher throwsNotEnabled = throwsA(
  isA<PdfUnsupported>().having(
    (e) => e.message.toLowerCase(),
    'message',
    contains('not enabled'),
  ),
);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  final pdf = Pdf();
  late Uint8List onePage;

  setUpAll(() async {
    final b = await pdf.build();
    final page = await b.addPage();
    await page.text('trimmed build smoke');
    await page.textField(
      'note',
      const PdfRect(x: 100, y: 680, width: 200, height: 20),
    );
    final sink = MemorySink();
    await b.save(sink);
    await b.dispose();
    onePage = sink.takeBytes();
  });

  tearDownAll(() async {
    await pdf.dispose();
  });

  testWidgets('core works: open, edit, fill, flatten', (t) async {
    final doc = await pdf.open(PdfInput(MemorySource(onePage)));
    expect(doc.pageCount, 1);
    await doc.dispose();

    final e = await pdf.edit(PdfInput(MemorySource(onePage)));
    await e.field('note').setValue(const PdfTextValue('still here'));
    await e.flattenForms();
    final sink = MemorySink();
    await e.save(sink);
    await e.dispose();
    expect(sink.takeBytes(), isNotEmpty);
  });

  testWidgets('kept capability works: render', (t) async {
    final doc = await pdf.open(PdfInput(MemorySource(onePage)));
    final sink = MemorySink();
    final pages = await doc.render(
      (page) => sink,
      pages: const PdfPages.single(0),
    );
    expect(pages, hasLength(1));
    expect(sink.takeBytes(), isNotEmpty);
    await doc.dispose();
  });

  testWidgets('kept capability works: redaction (part of render)', (t) async {
    final e = await pdf.edit(PdfInput(MemorySource(onePage)));
    final report = await e.redact(0, const [
      PdfRect(x: 0, y: 0, width: 612, height: 792),
    ]);
    expect(report, isNotNull);
    final sink = MemorySink();
    await e.save(sink);
    await e.dispose();
    expect(sink.takeBytes(), isNotEmpty);
  });

  testWidgets('excluded: extract answers the typed error', (t) async {
    final doc = await pdf.open(PdfInput(MemorySource(onePage)));
    await expectLater(
      () => doc.extractText(MemorySink(), pages: const PdfPages.single(0)),
      throwsNotEnabled,
    );
    await doc.dispose();
  });

  testWidgets('excluded: pdfa validation answers the typed error', (t) async {
    final doc = await pdf.open(PdfInput(MemorySource(onePage)));
    await expectLater(() => doc.validatePdfA(), throwsNotEnabled);
    await doc.dispose();
  });

  testWidgets('excluded: office conversion answers the typed error', (t) async {
    final sink = MemorySink();
    await expectLater(
      () => pdf.convertToOffice(
        PdfInput(MemorySource(onePage)),
        sink,
        format: PdfOfficeFormat.docx,
      ),
      throwsNotEnabled,
    );
  });

  testWidgets('excluded: signing answers the typed error', (t) async {
    // Placeholder credentials: a trimmed engine refuses the op before it
    // reads them.
    await expectLater(
      () => pdf.sign(
        PdfInput(MemorySource(onePage)),
        MemorySink(),
        credentials: const PdfSigningCredentials.pem('cert', 'key'),
      ),
      throwsNotEnabled,
    );
  });
}
