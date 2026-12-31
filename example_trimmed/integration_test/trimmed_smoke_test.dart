// The trimmed contract, asserted end to end on a real trimmed engine:
//   1. core ops work (parse, build, edit, forms)
//   2. the KEPT capability works (render)
//   3. every public API member of every capability (the catalog,
//      PdfCapability.apiMembers) is probed: a member of a kept capability
//      runs, a member of an excluded one answers the typed not-enabled
//      error, PdfUnsupported — never a crash, never a silent no-op
//
// This is the only suite that runs against a trimmed binary; the full
// example's suites cover the full binary. Keep the keep-list here in
// lockstep with ../pubspec.yaml's `keep:` user_define; test/keep/
// trimmed_probes_test.dart fails when they differ, and when `probes` below
// stops matching the catalog's member keys.

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:pdf_manipulator/pdf_manipulator.dart';
import 'package:pdf_manipulator/src/keep/capabilities.dart';

/// What the refusal of a capability left out of the build says.
const _leftOut = 'under `keep:`';

/// An operation excluded from this build must answer [PdfUnsupported] that
/// says so — the fail-closed contract consumers rely on.
final Matcher throwsNotEnabled = throwsA(
  isA<PdfUnsupported>().having((e) => e.message, 'message', contains(_leftOut)),
);

/// The `keep:` list this app is built with: the one copy in the test, equal
/// to `../pubspec.yaml` (checked on the host, since a device cannot read it).
const keepList = ['render'];

const _page = PdfRect(x: 0, y: 0, width: 612, height: 792);

final pdf = Pdf();
late Uint8List onePage;

Future<void> _withDoc(Future<void> Function(PdfDocument doc) body) async {
  final doc = await pdf.open(PdfInput(MemorySource(onePage)));
  try {
    await body(doc);
  } finally {
    await doc.dispose();
  }
}

Future<void> _withEditor(Future<void> Function(PdfEditor e) body) async {
  final e = await pdf.edit(PdfInput(MemorySource(onePage)));
  try {
    await body(e);
  } finally {
    await e.dispose();
  }
}

/// One call per `PdfCapability.apiMembers` key, on the one-page PDF. The
/// key list is checked against the catalog on the host, and each closure
/// must call its key's member name. A bare one-shot key calls the same
/// one-shot as its `Pdf.` form.
final probes = <String, Future<void> Function()>{
  'PdfDocument.render': () => _withDoc((d) async {
    await d.render((page) => MemorySink(), pages: const PdfPages.single(0));
  }),
  'PdfDocument.bitmap': () => _withDoc((d) async {
    await d.bitmap(0);
  }),
  'PdfDocument.extractImages': () => _withDoc((d) async {
    await d.extractImages(
      (image) => MemorySink(),
      pages: const PdfPages.single(0),
    );
  }),
  'PdfEdits.reduceImages': () => _withEditor((e) async {
    await e.reduceImages(PdfImagePolicy.lossless);
  }),
  'compress': () => pdf.compress(PdfInput(MemorySource(onePage)), MemorySink()),
  'PdfEdits.redact': () => _withEditor((e) async {
    await e.redact(0, const [_page]);
  }),
  'PdfEditor.markRedaction': () => _withEditor((e) async {
    await e.markRedaction(0, const [_page]);
  }),
  'PdfEditor.applyRedactions': () => _withEditor((e) async {
    await e.markRedaction(0, const [_page]);
    await e.applyRedactions();
  }),
  'Pdf.sign': _sign,
  'sign': _sign,
  'PdfDocument.signatures': () => _withDoc((d) async {
    await d.signatures();
  }),
  'PdfDocument.verifySignatures': () => _withDoc((d) async {
    await d.verifySignatures();
  }),
  'PdfDocument.validatePdfA': () => _withDoc((d) async {
    await d.validatePdfA();
  }),
  'PdfDocument.validatePdfUa': () => _withDoc((d) async {
    await d.validatePdfUa();
  }),
  'PdfEdits.convertToPdfA': () => _withEditor((e) async {
    await e.convertToPdfA();
  }),
  'Pdf.convertToOffice': _convertToOffice,
  'convertToOffice': _convertToOffice,
  'Pdf.convertFromOffice': _convertFromOffice,
  'convertFromOffice': _convertFromOffice,
  'PdfDocument.extractText': () => _withDoc((d) async {
    await d.extractText(MemorySink(), pages: const PdfPages.single(0));
  }),
  'PdfDocument.text': () => _withDoc((d) async {
    await d.text(pages: const PdfPages.single(0));
  }),
  'PdfDocument.search': () => _withDoc((d) async {
    await d.search('trimmed');
  }),
  'PdfDocument.classifyPages': () => _withDoc((d) async {
    await d.classifyPages();
  }),
  'PdfDocument.classifyDocument': () => _withDoc((d) async {
    await d.classifyDocument();
  }),
};

// Placeholder credentials: a trimmed engine refuses the op before it reads
// them.
Future<void> _sign() => pdf.sign(
  PdfInput(MemorySource(onePage)),
  MemorySink(),
  credentials: const PdfSigningCredentials.pem('cert', 'key'),
);

Future<void> _convertToOffice() => pdf.convertToOffice(
  PdfInput(MemorySource(onePage)),
  MemorySink(),
  format: PdfOfficeFormat.docx,
);

// The one-page PDF is not an Office file: when office is kept the engine
// rejects it with a typed error instead of converting.
Future<void> _convertFromOffice() => pdf.convertFromOffice(
  MemorySource(onePage),
  MemorySink(),
  format: PdfOfficeFormat.docx,
);

/// Members that cannot succeed on the probe's input even when kept: the
/// placeholder credentials and the non-Office document. Kept, they must
/// still answer a typed [PdfError] that is not the not-enabled one.
const _needsRealInput = {
  'Pdf.sign',
  'sign',
  'Pdf.convertFromOffice',
  'convertFromOffice',
};

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  final kept = KeepConfig.parse(keepList).keep!;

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

  for (final entry in PdfCapability.apiMembers.entries) {
    final member = entry.key;
    final capability = entry.value;
    if (kept.contains(capability)) {
      testWidgets('kept ${capability.wire}: $member runs', (t) async {
        final probe = probes[member]!;
        if (_needsRealInput.contains(member)) {
          await expectLater(
            probe,
            throwsA(
              isA<PdfError>().having(
                (e) => e is PdfUnsupported && e.message.contains(_leftOut),
                'is the not-enabled error',
                isFalse,
              ),
            ),
          );
        } else {
          await probe();
        }
      });
    } else {
      testWidgets('excluded ${capability.wire}: $member answers the typed '
          'error', (t) async {
        await expectLater(probes[member]!, throwsNotEnabled);
      });
    }
  }
}
