// io-exempt: the samples open and write files on disk, as the README shows.

import 'dart:io';
import 'dart:typed_data';

import 'package:pdf_manipulator/pdf_manipulator.dart';
import 'package:pdf_manipulator/io.dart';

/// Stands for Flutter's `rootBundle`: this package has no Flutter.
abstract interface class AssetBytes {
  Future<ByteData> load(String key);
}

Future<void> oneShots(Pdf pdf) async {
  // dart format off
  // #region one_shots
  print(await pdf.readOnce(PdfFile(File('bank-statement.pdf'))).text());

  final output = await FileSink.open(File('statement-copy.pdf'));
  // mark the statement as a copy before it goes out
  await pdf
      .editOnce(PdfFile(File('bank-statement.pdf')), output)
      .addWatermark('COPY');
  await output.close();
  // #endregion
  // dart format on
}

Future<void> keepOnePage(Pdf pdf, PdfInput input, MemorySink output) async {
  // dart format off
  // #region keep_one_page
  await pdf.editOnce(input, output).keepPages(PdfPages.single(3));
  // #endregion
  // dart format on
}

Future<void> awaitTask(
  Pdf pdf,
  PdfInput idScan,
  PdfInput addressProof,
  MemorySink output,
) async {
  // dart format off
  // #region await_task
  // run it and await it — your normal code
  // starts running
  final task = pdf.merge([idScan, addressProof], output);
  try {
    await task;
    // success
    print(output.takeBytes().length);
  } on PdfCancelled {
    // cancelled — the Pdf and everything else keep working
  }
  // #endregion
  // dart format on
}

void cancelTask(PdfTask<void> task) {
  // dart format off
  // #region cancel_task
  // stop it — from a Cancel button, or your widget's dispose()
  // the await above now throws PdfCancelled
  task.cancel();
  // #endregion
  // dart format on
}

Pdf withConcurrency() {
  // dart format off
  // #region concurrency
  // default: max(2, cores ÷ 2)
  final pdf = Pdf(config: PdfConfig(concurrency: 8));
  // #endregion
  // dart format on
  return pdf;
}

Future<(String, PdfBitmap)> threeStyles(
  Pdf pdf,
  PdfInput input,
  DataSink output,
) async {
  // dart format off
  // #region three_styles
  // one call: closed after the call
  final text = await pdf.readOnce(input).text();
  await pdf.editOnce(input, output).addWatermark('DRAFT');

  // a function: one open for several calls, closed when the function returns
  await pdf.rewrite(input, output, (editor) async {
    await editor.removePages(PdfPages.single(0));
    await editor.addWatermark('DRAFT');
  });

  // a handle: open as long as you need, closed by you
  final doc = await pdf.open(input);
  final cover = await doc.bitmap(0);
  await doc.dispose();
  // #endregion
  // dart format on
  return (text, cover);
}

Future<PdfSearchResults> readDocument(Pdf pdf, PdfInput input) async {
  // dart format off
  // #region read_document
  final hits = await pdf.read(input, (doc) async {
    print('${doc.pageCount} pages · encrypted: ${doc.encryption != null}');

    print(await doc.text());
    for (final field in await doc.formFields()) {
      print('${field.name}: ${field.kind.name} = ${field.value}');
    }

    // every page as a PNG, each to the sink you return for it
    await doc.render(
      (page) => FileSink.open(File('page-${page.page}.png')),
      size: PdfRenderSize.fit(maxWidth: 200, maxHeight: 200),
    );

    return doc.search('rent');
  });
  // #endregion
  // dart format on
  return hits;
}

Future<void> editDocument(
  Pdf pdf,
  PdfInput input,
  DataSink output,
  DataSource appendix,
) async {
  // dart format off
  // #region edit_document
  await pdf.rewrite(input, output, (editor) async {
    await editor.setMetadata(const PdfMetadata(title: 'Rental application'));
    await editor.appendPages(PdfInput(appendix));
    await editor.removePages(PdfPages.single(4));
    await editor.addWatermark(
      'FINAL',
      pages: PdfPages.single(0),
      style: PdfWatermarkStyle(opacity: 0.15),
    );
    // 150 ppi, JPEG q75
    final report = await editor.reduceImages(PdfImagePolicy.ebook);
    print(
      '${report.changed} images, '
      '${report.bytesBefore} → ${report.bytesAfter} bytes',
    );
  });
  // #endregion
  // dart format on
}

Future<void> formValues(PdfEditor editor) async {
  // dart format off
  // #region form_values
  await editor.field('name').setValue(const PdfFormFieldValue.text('Ada'));
  await editor.field('agree').setValue(const PdfFormFieldValue.checked(true));
  await editor.field('country').setValue(const PdfFormFieldValue.choice('DE'));
  // a multi-select list
  await editor
      .field('tags')
      .setValue(const PdfFormFieldValue.choices(['a', 'c']));
  // clear it
  await editor.field('name').setValue(const PdfFormFieldValue.none());
  // #endregion
  // dart format on
}

Future<void> redaction(PdfEditor editor) async {
  // dart format off
  // #region redaction
  // the account number: removed, not only hidden
  await editor.redact(0, [PdfRect(x: 72, y: 700, width: 200, height: 20)]);

  await editor.markRedaction(0, [
    PdfRect(x: 72, y: 650, width: 200, height: 20),
  ]);
  // pending marks on this page
  print(await editor.redactionCount(0));
  final report = await editor.applyRedactions();
  print(
    '${report.removedGlyphCount} glyphs and '
    '${report.removedImageCount} images removed',
  );
  // #endregion
  // dart format on
}

Future<void> build(Pdf pdf, DataSink output) async {
  // dart format off
  // #region build
  await pdf.buildTo(output, (builder) async {
    await builder.setMetadata(
      const PdfMetadata(title: 'Receipts for the deposit'),
    );

    // A4
    final page = await builder.addPage();
    await page.heading(1, 'Receipts');
    await page.paragraph('Paid in March.');
    await page.table(
      const [
        PdfTableColumn('Item', width: 300),
        PdfTableColumn('Amount', width: 100, align: PdfAlignment.right),
      ],
      const [
        [PdfTableCell('Deposit'), PdfTableCell('1200')],
      ],
    );
    await page.textField(
      'notes',
      PdfRect(x: 50, y: 400, width: 300, height: 100),
    );
    await page.text(
      'example.com',
      link: const PdfLink.url('https://example.com'),
    );
  });
  // #endregion
  // dart format on
}

Future<(List<PdfSplitPart>, PdfDocumentInfo)> wholeFiles(
  Pdf pdf,
  PdfInput input,
  DataSink output,
  DataSource source,
  DataSource certificate,
  DataSource docx,
) async {
  // dart format off
  // #region whole_files
  // smaller: streams deflated, unused objects dropped, no image pixel changed
  await pdf.compress(input, output);
  // images to 150 ppi
  await pdf.compress(input, output, images: PdfImagePolicy.ebook);

  // encrypt, or decrypt, with no other change
  await pdf.resave(
    input,
    output,
    save: PdfSave.full(
      encryption: PdfEncryption.password(
        ownerPassword: 'secret',
        algorithm: PdfEncryptionAlgorithm.aesKey256,
      ),
    ),
  );
  await pdf.resave(
    PdfInput(source, password: 'secret'),
    output,
    save: PdfSave.full(encryption: PdfEncryption.remove()),
  );

  // one file per 5 pages; or .maxBytes(5000000), or .bookmarks()
  final parts = await pdf.split(
    input,
    (part) => FileSink.open(File('part-${part.index}.pdf')),
    by: PdfSplitRule.every(5),
  );

  // the application form still needs a signature
  await pdf.sign(
    input,
    output,
    credentials: PdfSigningCredentials.pkcs12(certificate, 'p12-password'),
  );

  // or .pptx, .xlsx
  await pdf.convertToOffice(input, output, format: .docx);
  await pdf.convertFromOffice(docx, output, format: .docx);

  // page count, version, metadata, encryption
  final info = await pdf.info(input);
  // #endregion
  // dart format on
  return (parts, info);
}

Future<Pdf> fallbackFonts(AssetBytes rootBundle) async {
  // dart format off
  // #region fallback_fonts
  final fontBytes = await rootBundle.load(
    'assets/fonts/NotoSansSC-Regular.ttf',
  );
  final pdf = Pdf(
    config: PdfConfig(
      fonts: PdfFonts(
        fallbacks: [PdfFont(MemorySource(fontBytes.buffer.asUint8List()))],
      ),
    ),
  );
  // #endregion
  // dart format on
  return pdf;
}

Future<void> errors(Pdf pdf, PdfInput input) async {
  // dart format off
  // #region errors
  try {
    await pdf.read(input, (doc) async {
      // ... use the document
    });
  } on PdfPasswordRequired {
    // encrypted — retry with PdfInput(source, password: '...')
  } on PdfWrongPassword {
    // wrong password — ask the user again
  } on PdfCorrupted catch (e) {
    print('Not a valid PDF: ${e.message}');
  } on PdfError catch (e) {
    // anything else — I/O failure, unsupported feature, page out of range...
    print(e.message);
  }
  // #endregion
  // dart format on
}

Future<(Pdf, PdfIoMode)> webMode() async {
  // dart format off
  // #region web_mode
  // pin a mode
  final pdf = Pdf(config: PdfConfig(webIoMode: PdfIoMode.atomics));
  // or just check
  final mode = await pdf.ensureInitialized();
  // #endregion
  // dart format on
  return (pdf, mode);
}
