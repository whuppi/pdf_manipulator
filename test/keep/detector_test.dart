// io-exempt: builds a throwaway fixture app on disk — the detector's
// contract IS filesystem scanning, so this test cannot be pure.
//
// The detector's one dangerous failure mode is a keep-set that misses a
// capability the app reaches: `keep: auto` would then strip code the
// app calls, and the user meets the typed not-enabled error at runtime.
// The text scan's contract: once any file of the app imports
// pdf_manipulator, a spelled member name in any file of the app keeps its
// capability (over-keep is allowed, under-keep is not), and an app that
// never imports the package keeps nothing.

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'package:pdf_manipulator/src/keep/capabilities.dart';
import 'package:pdf_manipulator/src/keep/detector.dart';

const _usesEverything = '''
import 'package:pdf_manipulator/pdf_manipulator.dart';

Future<void> use(Pdf pdf, DataSource src, DataSink out) async {
  await pdf.compress(src, out);                                  // render
  await pdf.sign(src, out,
      credentials: const PdfSigningCredentials.pem('c', 'k'));   // signatures
  await pdf.convertToOffice(src, out, format: PdfOfficeFormat.docx); // office
  final doc = await pdf.open(src);
  addTearDown(doc.dispose);
  await doc.extractText(out);                                       // extract
  await doc.dispose();
  final e = await pdf.edit(src);
  addTearDown(e.dispose);
  await e.convertToPdfA();                                       // pdfa
  await e.dispose();
}
''';

// Spells capability member names without importing pdf_manipulator: in an
// app that imports it nowhere, these keep nothing.
const _unrelated = '''
class Reporter {
  void sign(String name) {}
  void render(Object canvas) {}
  String extractText(String raw) => raw;
}
''';

const _coreOnly = '''
import 'package:pdf_manipulator/pdf_manipulator.dart';

Future<void> use(Pdf pdf, DataSource a, DataSource b, DataSink out) =>
    pdf.merge([a, b], out);
''';

Directory _fixture(Map<String, String> files) {
  final dir = Directory.systemTemp.createTempSync('trim_detector_fixture_');
  File('${dir.path}/pubspec.yaml').writeAsStringSync('name: fixture_app\n');
  for (final e in files.entries) {
    File('${dir.path}/lib/${e.key}')
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(e.value);
  }
  return dir;
}

void main() {
  test('every capability is found, through any call shape', () async {
    final dir = _fixture({'main.dart': _usesEverything});
    addTearDown(() => dir.deleteSync(recursive: true));

    final result = detectCapabilities(dir.path);
    expect(result.resolved, isTrue);
    expect(
      result.keep,
      PdfCapability.values.toSet(),
      reason:
          'a missing capability here means keep: auto would strip '
          'code the app calls — the runtime typed error a consumer '
          'was promised never to see',
    );
    expect(
      result.matchedMembers,
      containsAll(<String>{
        'compress',
        'sign',
        'convertToOffice',
        'extractText',
      }),
    );
  });

  test(
    'a read that is an app\'s only call keeps the capability it needs',
    () async {
      const reads = {
        'doc.bitmap(0)': PdfCapability.render,
        'doc.text()': PdfCapability.extract,
        'doc.extractImages((image) => sink)': PdfCapability.render,
      };
      for (final MapEntry(key: call, value: capability) in reads.entries) {
        final dir = _fixture({
          'main.dart':
              '''
import 'package:pdf_manipulator/pdf_manipulator.dart';

Future<void> use(PdfDocument doc, DataSink sink) async {
  await $call;
}
''',
        });
        addTearDown(() => dir.deleteSync(recursive: true));

        final result = detectCapabilities(dir.path);
        expect(result.resolved, isTrue);
        expect(result.keep, {capability}, reason: call);
      }
    },
  );

  test(
    'both office conversions keep office and the extract it needs',
    () async {
      const toOffice = '''
import 'package:pdf_manipulator/pdf_manipulator.dart';

Future<void> use(Pdf pdf, PdfInput src, DataSink out) =>
    pdf.convertToOffice(src, out, format: PdfOfficeFormat.docx);
''';
      const fromOffice = '''
import 'package:pdf_manipulator/pdf_manipulator.dart';

Future<void> use(Pdf pdf, DataSource doc, DataSink out) =>
    pdf.convertFromOffice(doc, out, format: PdfOfficeFormat.docx);
''';
      for (final source in [toOffice, fromOffice]) {
        final dir = _fixture({'main.dart': source});
        addTearDown(() => dir.deleteSync(recursive: true));

        final result = detectCapabilities(dir.path);
        expect(result.resolved, isTrue);
        expect(PdfCapability.expandRequires(result.keep), {
          PdfCapability.office,
          PdfCapability.extract,
          PdfCapability.render,
        }, reason: source);
      }
    },
  );

  test('core-only app trims every capability', () async {
    final dir = _fixture({'main.dart': _coreOnly});
    addTearDown(() => dir.deleteSync(recursive: true));

    final result = detectCapabilities(dir.path);
    expect(result.resolved, isTrue);
    expect(result.keep, isEmpty);
  });

  test('redaction alone keeps render', () async {
    // Redaction rewrites images and meshes, which a build without
    // rendering refuses, so every redaction member must keep it.
    const marks = '''
import 'package:pdf_manipulator/pdf_manipulator.dart';

Future<void> use(PdfEditor editor, PdfRect box) => editor.markRedaction(0, box);
''';
    const applies = '''
import 'package:pdf_manipulator/pdf_manipulator.dart';

Future<void> use(Pdf pdf, DataSource src, DataSink out) =>
    pdf.applyRedactions(src, out);
''';
    const composite = '''
import 'package:pdf_manipulator/pdf_manipulator.dart';

Future<void> use(PdfEdits edits, PdfRect box) => edits.redact(0, [box]);
''';
    for (final source in [marks, applies, composite]) {
      final dir = _fixture({'main.dart': source});
      addTearDown(() => dir.deleteSync(recursive: true));

      final result = detectCapabilities(dir.path);
      expect(result.resolved, isTrue);
      expect(result.keep, {PdfCapability.render});
    }
  });

  // Once one file imports the package, every file is scanned: a call can
  // stand in a file that no chain of imports leads to from the package.
  const imports =
      "import 'package:pdf_manipulator/pdf_manipulator.dart';\n\n"
      'Future<PdfDocument> openDoc(Pdf pdf, PdfInput input) =>\n'
      '    pdf.open(input);\n';
  for (final (what, files) in [
    (
      'a file that imports only a helper',
      {
        'open.dart': imports,
        'main.dart': '''
import 'open.dart';

Future<String> read(Pdf pdf, PdfInput input) async =>
    (await openDoc(pdf, input)).text();
''',
      },
    ),
    (
      'a file with no import at all, on a dynamic receiver',
      {
        'open.dart': imports,
        'read.dart': 'Future<String> read(dynamic d) => d.text();\n',
      },
    ),
    (
      'a part file',
      {
        'open.dart': "$imports\npart 'read.dart';\n",
        'read.dart':
            "part of 'open.dart';\n\n"
            'Future<String> read(PdfDocument d) => d.text();\n',
      },
    ),
    (
      'a file behind a barrel',
      {
        'barrel.dart':
            "export 'package:pdf_manipulator/pdf_manipulator.dart';\n",
        'deps.dart': "export 'barrel.dart';\n",
        'main.dart':
            "import 'deps.dart';\n\n"
            'Future<String> read(PdfDocument d) => d.text();\n',
      },
    ),
    (
      'a file behind a conditional import',
      {
        'stub.dart': '// inert stub\n',
        'main.dart':
            "import 'stub.dart'\n"
            "    if (dart.library.io) "
            "'package:pdf_manipulator/pdf_manipulator.dart';\n\n"
            'Future<String> read(dynamic d) => d.text();\n',
      },
    ),
  ]) {
    test('a call in $what is kept', () async {
      final dir = _fixture(files);
      addTearDown(() => dir.deleteSync(recursive: true));

      final result = detectCapabilities(dir.path);
      expect(result.resolved, isTrue);
      expect(result.keep, {PdfCapability.extract});
      expect(result.scannedFiles, hasLength(files.length));
    });
  }

  test('an app that never imports the package keeps nothing', () async {
    final dir = _fixture({
      'main.dart':
          "// import 'package:pdf_manipulator/pdf_manipulator.dart';\n"
          'Future<String> read(dynamic d) => d.text();\n',
      'reporter.dart': _unrelated,
    });
    addTearDown(() => dir.deleteSync(recursive: true));

    final result = detectCapabilities(dir.path);
    expect(result.resolved, isTrue);
    expect(result.keep, isEmpty);
  });

  test('an import under a scan dir opens lib/ to the scan', () async {
    final dir = _fixture({
      'read.dart': 'Future<String> read(dynamic d) => d.text();\n',
    });
    File('${dir.path}/shared/open.dart')
      ..parent.createSync()
      ..writeAsStringSync(imports);
    addTearDown(() => dir.deleteSync(recursive: true));

    final result = detectCapabilities(
      dir.path,
      extraDirs: ['${dir.path}/shared'],
    );
    expect(result.keep, {PdfCapability.extract});
  });

  group('what a call may need for some files', () {
    for (final (member, expected) in [
      (
        'convertToOffice',
        {PdfCapability.office, PdfCapability.extract, PdfCapability.render},
      ),
      ('convertToPdfA', {PdfCapability.pdfa, PdfCapability.render}),
    ]) {
      test('auto keeps it for $member', () async {
        final dir = _fixture({
          'main.dart':
              "import 'package:pdf_manipulator/pdf_manipulator.dart';\n\n"
              'Future<void> use(dynamic on) => on.$member();\n',
        });
        addTearDown(() => dir.deleteSync(recursive: true));

        final result = detectCapabilities(dir.path);
        expect(
          PdfCapability.expandRequires(result.keep),
          expected,
          reason: member,
        );
      });
    }

    test('the log names the capability that brought it', () async {
      final dir = _fixture({
        'main.dart':
            "import 'package:pdf_manipulator/pdf_manipulator.dart';\n\n"
            'Future<void> use(dynamic on) => on.convertToPdfA();\n',
      });
      addTearDown(() => dir.deleteSync(recursive: true));

      expect(
        describeMatches(detectCapabilities(dir.path)),
        'convertToPdfA (${p.join('lib', 'main.dart')}:3), '
        'render (pdfa may need it for some files)',
      );
    });

    test('a keep list is not widened', () {
      expect(KeepConfig.parse(['office']).keep, {
        PdfCapability.office,
        PdfCapability.extract,
      });
      expect(KeepConfig.parse(['pdfa']).keep, {PdfCapability.pdfa});
    });
  });

  test('member names in comments do not keep capabilities', () async {
    final dir = _fixture({
      // The issue-#175 shape: prose mentioning `render` next to a real
      // merge call — only merge's capability set may be kept.
      'main.dart': '''
import 'package:pdf_manipulator/pdf_manipulator.dart';

// Merge the pages, then render them.
/// Later we could render thumbnails here.
/* A block note: sign and extractText are not used.
   /* nested: convertToPdfA */ still inside: convertTo */
Future<void> use(Pdf pdf, DataSource a, DataSource b, DataSink out) =>
    pdf.merge([a, b], out);
''',
    });
    addTearDown(() => dir.deleteSync(recursive: true));

    final result = detectCapabilities(dir.path);
    expect(result.resolved, isTrue);
    expect(
      result.keep,
      isEmpty,
      reason:
          'comments are prose, not call sites — a doc line mentioning '
          'render must not keep the render capability',
    );
  });

  test('string contents still match — interpolated calls are real', () async {
    final dir = _fixture({
      'main.dart': '''
import 'package:pdf_manipulator/pdf_manipulator.dart';

String use(PdfDocument doc) =>
    'pages: \${doc.render((p) => MemorySink(), pages: const PdfPages.all())}';
''',
    });
    addTearDown(() => dir.deleteSync(recursive: true));

    final result = detectCapabilities(dir.path);
    expect(result.resolved, isTrue);
    expect(
      result.keep,
      contains(PdfCapability.render),
      reason:
          'a call inside a string interpolation is a real call site — '
          'blanking strings would under-keep it',
    );
  });

  test('// inside a string literal is not a comment', () async {
    final dir = _fixture({
      // If string tracking failed, the URL's `//` would blank the rest
      // of the line — including the real extract call after it.
      'main.dart': '''
import 'package:pdf_manipulator/pdf_manipulator.dart';

Future<void> use(PdfDocument doc, DataSink out) async { const u = 'http://x'; await doc.extractText(out); }
''',
    });
    addTearDown(() => dir.deleteSync(recursive: true));

    final result = detectCapabilities(dir.path);
    expect(result.resolved, isTrue);
    expect(
      result.keep,
      contains(PdfCapability.extract),
      reason:
          'treating the // inside a string as a comment would blank a '
          'real call on the same line — an under-keep',
    );
  });

  test('match sites point at the file and line of the first match', () async {
    final dir = _fixture({
      'main.dart': '''
import 'package:pdf_manipulator/pdf_manipulator.dart';

// A comment mentioning sign must not become the reported site.
Future<void> use(Pdf pdf, DataSource src, DataSink out) => pdf.sign(src, out,
    credentials: const PdfSigningCredentials.pem('c', 'k'));
''',
    });
    addTearDown(() => dir.deleteSync(recursive: true));

    final result = detectCapabilities(dir.path);
    expect(result.resolved, isTrue);
    expect(result.matchSites['sign'], '${p.join('lib', 'main.dart')}:4');
  });
}
