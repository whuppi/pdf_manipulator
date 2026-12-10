// CHARTER — this battery alone proves: a PDF name is a string of bytes that
// every read and every write keeps as it is. A font resource named with a
// byte above 0x7F, spelled raw or with `#` escapes and valid UTF-8 or not,
// has the same bytes after a full save, a merge and a PDF/A conversion, and
// the page still finds the font; two names that differ only in such a byte
// stay two names; a name holding a space or a delimiter is written again
// escaped by the content writers.
//
// Diet: handwritten pages whose only font is selected by the name under
// test. Presence proofs are SEMANTIC: the font maps `!` to `X` (or `Y`), so
// the text reads `X` only while the name finds the font. The bytes of the
// saved names are read from a plain rewrite, since a save packs them into
// object streams.

import 'dart:typed_data';

import 'package:pdf_manipulator/pdf_manipulator.dart';
import 'package:test/test.dart';

import '../../fixtures/handwritten.dart';
import '../../harness/extract_text.dart';
import '../../harness/plain_bytes.dart';
import '../../harness/test_source_sink.dart';
import '../../harness/timeouts.dart';

/// The bytes of [plain] as text, one character per byte.
String _written(Uint8List plain) =>
    String.fromCharCodes(plain); // bytegrep-exempt: names written

/// The names of the first /Font dictionary in [plain], each with its `#`
/// escapes resolved: one character per byte.
List<String> _fontNames(Uint8List plain) {
  final text = _written(plain);
  final dict = RegExp(
    r'/Font\s*<<((?:\s*/[^\s/<>\[\]()]*\s+\d+\s+\d+\s+R)+)\s*>>',
  ).firstMatch(text);
  expect(dict, isNotNull, reason: 'the page has a /Font dictionary');
  return [
    for (final entry in RegExp(
      r'/([^\s/<>\[\]()]*)\s+\d+\s+\d+\s+R',
    ).allMatches(dict!.group(1)!))
      entry
          .group(1)!
          .replaceAllMapped(
            RegExp('#([0-9A-Fa-f]{2})'),
            (m) => String.fromCharCode(int.parse(m.group(1)!, radix: 16)),
          ),
  ];
}

void registerNamesTests(Pdf Function() createPdf) {
  group('names', () {
    Future<String> textOf(Uint8List bytes) async {
      final doc = await createPdf().open(PdfInput(src(bytes)));
      try {
        final text = await extractTextToString(
          doc,
          pages: const PdfPages.all(),
        );
        return text.split('\n').where((l) => l.trim().isNotEmpty).join('\n');
      } finally {
        await doc.dispose();
      }
    }

    Future<Uint8List> fullSave(Uint8List bytes) async {
      final editor = await createPdf().edit(PdfInput(src(bytes)));
      addTearDown(editor.dispose);
      final sink = TestSink();
      await editor.save(sink, save: const PdfSave.full());
      await editor.dispose();
      return sink.takeBytes();
    }

    Future<Uint8List> merged(Uint8List bytes) async {
      final sink = TestSink();
      await createPdf().merge([
        PdfInput(src(bytes)),
        PdfInput(src(bytes)),
      ], sink);
      return sink.takeBytes();
    }

    Future<Uint8List> toPdfA(Uint8List bytes) async {
      final editor = await createPdf().edit(PdfInput(src(bytes)));
      addTearDown(editor.dispose);
      await editor.convertToPdfA();
      final sink = TestSink();
      await editor.save(sink, save: const PdfSave.full());
      await editor.dispose();
      return sink.takeBytes();
    }

    // The resource and the content spell the same name in several ways.
    // `names` is the name's bytes, one character per byte.
    final cases = <(String, String, String, String)>[
      ('an escaped Latin-1 byte', 'F#E9', 'F#E9', 'F\u00E9'),
      ('a raw Latin-1 byte', 'F\u00E9', 'F\u00E9', 'F\u00E9'),
      (
        'a raw UTF-8 sequence',
        'F\u00C3\u00A9',
        'F\u00C3\u00A9',
        'F\u00C3\u00A9',
      ),
      ('a raw byte that is no UTF-8', 'F\u00C3A', 'F\u00C3A', 'F\u00C3A'),
      (
        'an escape in the resource and the raw byte in the content',
        'F#E9',
        'F\u00E9',
        'F\u00E9',
      ),
      (
        'escaped UTF-8 bytes and the raw bytes in the content',
        'F#C3#A9',
        'F\u00C3\u00A9',
        'F\u00C3\u00A9',
      ),
      (
        'an escaped delimiter after an escaped byte',
        'F#C3#28',
        'F#C3#28',
        'F\u00C3(',
      ),
    ];
    for (final (label, resource, content, name) in cases) {
      test('$label keeps its bytes and its font through every write', () async {
        final source = nameBytesPdf(resource: resource, content: content);
        expect(await textOf(source), 'X', reason: 'the source');
        for (final (step, write) in [
          ('a full save', fullSave),
          ('a merge', merged),
          ('a PDF/A conversion', toPdfA),
        ]) {
          final saved = await write(source);
          final names = _fontNames(await plainBytes(createPdf(), saved));
          expect(names, [
            for (final _ in names) name,
          ], reason: '$step writes the name byte for byte');
          expect(
            await textOf(saved),
            step == 'a merge' ? 'X\nX' : 'X',
            reason: '$step: the page finds its font',
          );
        }
      }, timeout: t(1));
    }

    test(
      'two fonts whose names differ in one non-UTF-8 byte stay two',
      () async {
        final source = twoInvalidNamesPdf;
        expect(await textOf(source), 'X\nY', reason: 'the source');
        for (final (step, write) in [
          ('a full save', fullSave),
          ('a merge', merged),
          ('a PDF/A conversion', toPdfA),
        ]) {
          final saved = await write(source);
          final names = _fontNames(await plainBytes(createPdf(), saved));
          expect(
            names.toSet(),
            twoInvalidNames.toSet(),
            reason: '$step keeps both names, each as it was',
          );
          final text = await textOf(saved);
          expect(text, contains('X'), reason: '$step: the first font');
          expect(text, contains('Y'), reason: '$step: the second font');
          expect(text, isNot(contains('!')), reason: '$step: no font lost');
        }
      },
      timeout: t(1),
    );

    test(
      'a content writer escapes a space and a delimiter in a name',
      () async {
        final pdf = createPdf();
        expect(await textOf(escapedNamesPdf), 'X\nY', reason: 'the source');
        final editor = await pdf.edit(PdfInput(src(escapedNamesPdf)));
        addTearDown(editor.dispose);
        await editor.markRedaction(0, [
          const PdfRect(x: 60, y: 700, width: 100, height: 40),
        ]);
        final report = await editor.applyRedactions();
        expect(report.glyphsRemoved, greaterThan(0));
        final sink = TestSink();
        await editor.save(sink);
        await editor.dispose();
        final text = await textOf(sink.takeBytes());
        expect(text, isNot(contains('X')), reason: 'the redacted line');
        expect(text, contains('Y'), reason: 'the other line keeps its font');
        expect(text, isNot(contains('!')), reason: 'no font lost');
      },
      timeout: t(1),
    );

    test('a radio export value written as text is a UTF-8 name', () async {
      final pdf = createPdf();
      final builder = await pdf.build();
      addTearDown(builder.dispose);
      final page = await builder.addPage();
      await page.radioGroup('pick', const [
        PdfRadioOption('é', PdfRect(x: 50, y: 700, width: 14, height: 14)),
        PdfRadioOption('x', PdfRect(x: 50, y: 670, width: 14, height: 14)),
      ], selected: 'é');
      final sink = TestSink();
      await builder.save(sink);
      await builder.dispose();
      final saved = sink.takeBytes();
      final plain = _written(await plainBytes(pdf, saved));
      expect(plain, contains('/V /#C3#A9'));
      expect(plain, isNot(contains('#E9')));
      final doc = await pdf.open(PdfInput(src(saved)));
      addTearDown(doc.dispose);
      final fields = {for (final f in await doc.formFields()) f.name: f};
      expect(fields['pick']!.value, const PdfChoiceValue('é'));
      await doc.dispose();
    }, timeout: t(1));

    test('text that matches an existing Latin-1 state selects it', () async {
      final pdf = createPdf();
      final editor = await pdf.edit(PdfInput(src(latin1StateRadioPdf)));
      addTearDown(editor.dispose);
      await editor.field('r').setValue(const PdfFormFieldValue.choice('é'));
      final sink = TestSink();
      await editor.save(sink);
      await editor.dispose();
      final saved = sink.takeBytes();
      final plain = _written(await plainBytes(pdf, saved));
      expect(plain, contains('/V /#E9'));
      expect(plain, contains('/AS /#E9'));
      expect(plain, isNot(contains('#C3#A9')));
      final doc = await pdf.open(PdfInput(src(saved)));
      addTearDown(doc.dispose);
      final fields = {for (final f in await doc.formFields()) f.name: f};
      expect(fields['r']!.value, const PdfChoiceValue('é'));
      await doc.dispose();
    }, timeout: t(1));

    test(
      'an image name that is no UTF-8 round-trips through the editor',
      () async {
        final pdf = createPdf();
        final editor = await pdf.edit(PdfInput(src(imageNamePdf('Imé'))));
        addTearDown(editor.dispose);
        final before = (await editor.pageImages(0)).single;
        expect(before.name, 'Imé');
        await editor.setImageBounds(
          0,
          before.name,
          const PdfRect(x: 10, y: 20, width: 30, height: 40),
        );
        final sink = TestSink();
        await editor.save(sink);
        await editor.dispose();
        final reopened = await pdf.edit(PdfInput(src(sink.takeBytes())));
        addTearDown(reopened.dispose);
        final after = (await reopened.pageImages(0)).single;
        expect(after.name, before.name);
        expect(after.bounds.x, closeTo(10, 0.01));
        expect(after.bounds.y, closeTo(20, 0.01));
        expect(after.bounds.width, closeTo(30, 0.01));
        expect(after.bounds.height, closeTo(40, 0.01));
        await reopened.dispose();
      },
      timeout: t(1),
    );
  });
}
