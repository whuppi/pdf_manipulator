// Native-only: the contract of `convertToPdfA`, proved over every PDF/A
// fixture the suite holds. A conversion either returns a file the editor then
// saves with the PDF/A identification, or throws; it never returns a file it
// has not claimed, which a caller could not tell from a converted one.
//
// The fixtures are the registry of test/fixtures/pdfa_fixtures.dart, which a
// guard keeps complete, so a fixture added tomorrow is held to the contract.
// The conversion is the same code on the web; this battery walks all of them
// natively, where a pass takes seconds.

import 'dart:convert';

import 'package:pdf_manipulator/pdf_manipulator.dart';
import 'package:test/test.dart';

import '../../../fixtures/pdfa_fixtures.dart';
import '../../../harness/test_source_sink.dart';
import '../../../harness/timeouts.dart';

void registerNativePdfaContractTests(Pdf Function() createPdf) {
  group('convertToPdfA contract', () {
    test('there are fixtures to hold to it', () {
      expect(pdfaFixtures.length, greaterThan(80));
    });

    test('a conversion returns a marked file or throws, for every fixture at '
        'every level', () async {
      final pdf = createPdf();
      final returned = <String>[];
      final unmarked = <String>[];
      var threw = 0;
      for (final MapEntry(key: name, value: bytes) in pdfaFixtures.entries) {
        for (final level in PdfALevel.values) {
          final editor = await pdf.edit(PdfInput(src(bytes)));
          try {
            try {
              await editor.convertToPdfA(level: level);
            } on PdfError {
              threw++;
              continue;
            }
            returned.add('$name ${level.wire}');
            final sink = TestSink();
            await editor.save(
              sink,
              save: const PdfSave.full(
                deflate: PdfDeflate.none,
                garbageCollect: false,
                useObjectStreams: false,
              ),
            );
            // The identification is an attribute or an element of the XMP
            // packet, which a plain save leaves as bytes, under whatever
            // prefix the file binds to the PDF/A namespace.
            final text = latin1.decode(sink.takeBytes());
            final identified =
                text.contains('http://www.aiim.org/pdfa/ns/id/') &&
                RegExp(r'(?<!/)\w+:part[=>]').hasMatch(text);
            if (!identified) {
              unmarked.add('$name ${level.wire}');
            }
          } finally {
            await editor.dispose();
          }
        }
      }
      expect(
        unmarked,
        isEmpty,
        reason: 'returned from convertToPdfA without the identification',
      );
      expect(returned, isNotEmpty, reason: 'no conversion succeeded');
      expect(threw, greaterThan(0), reason: 'no conversion was refused');
    }, timeout: t(60));
  });
}
