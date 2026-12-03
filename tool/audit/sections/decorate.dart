// The decorate section: stamps, watermarks, attachments, metadata, boxes and
// rotation applied to fixtures, judged by qpdf, pdftotext, pdfimages,
// pdfdetach and pdfinfo.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:pdf_manipulator/pdf_manipulator.dart';

import '../../../test/fixtures/generated/fixtures.dart';
import '../../../test/fixtures/handwritten.dart';
import '../gate.dart';
import '../support.dart';

const _table = 'tool/audit/tables/decorate.tsv';

final decorateSection = Section(
  name: 'decorate',
  tools: const ['qpdf', 'pdfinfo', 'pdftotext', 'pdfimages', 'pdfdetach'],
  table: _table,
  run: (r) => runCaseTable(r, _table, _cases),
);

final _cases = [
  Case('decorate-stamp', _stamp),
  Case('decorate-watermark', _watermark),
  Case('decorate-image-stamp', _imageStamp),
  Case('decorate-attachment-add', _attachmentAdd),
  Case('decorate-attachment-extract', _attachmentExtract),
  Case('decorate-metadata-set', _metadataSet),
  Case('decorate-metadata-read', _metadataRead),
  Case('decorate-crop-box', _cropBox),
  Case('decorate-crop-margins', _cropMargins),
  Case('decorate-rotate', _rotate),
];

/// The pages of [fThreePageMarkers] the stamp cases target, zero-based.
const _targets = [0, 2];

Future<void> _stamp(Ctx ctx) async {
  final out = await rewrite(
    ctx,
    fThreePageMarkers,
    (e) => e.addStamp(
      PdfStamp.draft,
      bounds: const PdfRect(x: 200, y: 400, width: 200, height: 80),
      pages: PdfPages.list(_targets),
    ),
  );
  final file = await ctx.checked(
    'out.pdf',
    out,
    sources: [CheckSource(fThreePageMarkers)],
  );
  await _textOnPages(ctx, file, 'DRAFT', _targets, 3);
}

Future<void> _watermark(Ctx ctx) async {
  final out = await rewrite(
    ctx,
    fThreePageMarkers,
    (e) => e.addWatermark('AUDITMARK', pages: const PdfPages.single(1)),
  );
  final file = await ctx.checked(
    'out.pdf',
    out,
    sources: [CheckSource(fThreePageMarkers)],
  );
  await _textOnPages(ctx, file, 'AUDITMARK', const [1], 3, ignoreSpaces: true);
}

/// [needle] is in the text of exactly the zero-based [targets] among [count]
/// pages.
Future<void> _textOnPages(
  Ctx ctx,
  String file,
  String needle,
  List<int> targets,
  int count, {
  bool ignoreSpaces = false,
}) async {
  for (var page = 1; page <= count; page++) {
    final text = await pdftotext(file, page: page, encoding: utf8);
    // poppler splits rotated glyph runs with spaces.
    final seen = ignoreSpaces
        ? text.out.replaceAll(RegExp(r'\s'), '')
        : text.out;
    final has = seen.contains(needle);
    final want = targets.contains(page - 1);
    ctx.expect(
      'pdftotext-page-$page-${want ? 'has' : 'lacks'}-$needle',
      has == want,
      'page text: ${oneLine(text.out)}',
    );
  }
}

Future<void> _imageStamp(Ctx ctx) async {
  final sourceFile = ctx.output('source.pdf', fImages);
  final before = await pdfimagesList(sourceFile);
  final out = await rewrite(
    ctx,
    fImages,
    (e) => e.addImageStamp(
      MemorySource(photoPng),
      bounds: const PdfRect(x: 400, y: 600, width: 100, height: 100),
      pages: PdfPages.list(_targets),
    ),
  );
  final file = await ctx.checked(
    'out.pdf',
    out,
    sources: [CheckSource(fImages)],
  );
  final after = await pdfimagesList(file);
  int onPage(List<ImageRow>? rows, int page) =>
      rows?.where((i) => i.page == page && i.type == 'image').length ?? -1;
  for (var page = 1; page <= 3; page++) {
    final extra = _targets.contains(page - 1) ? 1 : 0;
    ctx.expect(
      'pdfimages-page-$page-has-$extra-more',
      onPage(after, page) == onPage(before, page) + extra,
      'before ${onPage(before, page)}, after ${onPage(after, page)}',
    );
  }
}

/// Bytes with every value of a byte, so a text-mode copy would show.
final Uint8List _payload = Uint8List.fromList([
  for (var i = 0; i < 600; i++) i % 256,
]);

Future<void> _attachmentAdd(Ctx ctx) async {
  final out = await rewrite(
    ctx,
    minimalPdf,
    (e) => e.addAttachment(
      'audit.bin',
      MemorySource(_payload),
      description: 'Audit payload',
      mimeType: 'application/octet-stream',
    ),
  );
  final file = await ctx.checked(
    'out.pdf',
    out,
    sources: [CheckSource(minimalPdf)],
  );
  final list = await runTool('pdfdetach', ['-list', file]);
  ctx.expect(
    'pdfdetach-lists-audit.bin',
    RegExp(r'^1:\s+audit\.bin\s*$', multiLine: true).hasMatch(list.out),
    firstLines(list.out + list.err, 3),
  );
  final saved = '${ctx.dir}/saved.bin';
  // By index, after -list showed index 1 is audit.bin: an older poppler's
  // -savefile compares the raw /UF bytes, so a UTF-16 name never matches.
  final r = await runTool('pdfdetach', ['-save', '1', '-o', saved, file]);
  ctx.expect(
    'pdfdetach-save-bytes-equal',
    r.exitCode == 0 &&
        File(saved).existsSync() &&
        _same(File(saved).readAsBytesSync(), _payload),
    'exit ${r.exitCode}: ${firstLines(r.err, 2)}',
  );
  // The name is a plain PDFDocEncoding string, so a reader that compares the
  // raw bytes (poppler's -savefile) finds it.
  final q = await runTool('qpdf', [
    '--qdf',
    '--object-streams=disable',
    file,
    '-',
  ]);
  ctx.expect(
    'qpdf-uf-is-a-plain-string',
    q.out.contains('/UF (audit.bin)'),
    firstLines(q.out.split('\n').where((l) => l.contains('/UF')).join('\n'), 3),
  );
}

Future<void> _attachmentExtract(Ctx ctx) async {
  final source = ctx.output('source.pdf', attachmentPdf);
  final saved = '${ctx.dir}/outside.bin';
  final list = await runTool('pdfdetach', ['-list', source]);
  final r = await runTool('pdfdetach', ['-save', '1', '-o', saved, source]);
  ctx.expect(
    'pdfdetach-saves-notes.txt',
    RegExp(r'^1:\s+notes\.txt\s*$', multiLine: true).hasMatch(list.out) &&
        r.exitCode == 0 &&
        File(saved).existsSync(),
    'exit ${r.exitCode}: ${firstLines(r.err, 2)}',
  );
  if (!File(saved).existsSync()) return;
  final sink = MemorySink();
  await ctx.pdf
      .readOnce(input(attachmentPdf))
      .extractAttachment('notes.txt', sink);
  final ours = sink.takeBytes();
  ctx.output('extracted.bin', ours);
  ctx.expect(
    'extract-equals-pdfdetach',
    _same(ours, File(saved).readAsBytesSync()),
    'ours ${ours.length} bytes, pdfdetach ${File(saved).lengthSync()}',
  );
}

bool _same(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

const _written = PdfMetadata(
  title: 'Tïtle — 東京 ✓',
  author: 'Zoë Müller',
  subject: 'Sübject: Ünïcode',
  keywords: 'alpha, бета, 日本語',
);

Future<void> _metadataSet(Ctx ctx) async {
  final out = await rewrite(ctx, minimalPdf, (e) => e.setMetadata(_written));
  final file = await ctx.checked(
    'out.pdf',
    out,
    sources: [CheckSource(minimalPdf)],
  );
  final info = await pdfinfo(file, encoding: utf8);
  void field(String name, String? want) => ctx.expect(
    'pdfinfo-$name',
    infoField(info.out, name) == want,
    'pdfinfo "${infoField(info.out, name)}", written "$want"',
  );
  field('Title', _written.title);
  field('Author', _written.author);
  field('Subject', _written.subject);
  field('Keywords', _written.keywords);
}

Future<void> _metadataRead(Ctx ctx) async {
  final fixtures = {
    'infoPdf': infoPdf,
    'sanitizeEverythingPdf': sanitizeEverythingPdf,
    'fThreePageMarkers': fThreePageMarkers,
    'fUnicode': fUnicode,
  };
  for (final entry in fixtures.entries) {
    final file = ctx.output('${entry.key}.pdf', entry.value);
    final info = await pdfinfo(file, encoding: utf8);
    late PdfMetadata read;
    await ctx.pdf.rewrite(
      input(entry.value),
      MemorySink(),
      (e) async => read = await e.metadata(),
    );
    final fields = {
      'Title': read.title,
      'Author': read.author,
      'Subject': read.subject,
      'Keywords': read.keywords,
      'Creator': read.creator,
      'Producer': read.producer,
    };
    for (final f in fields.entries) {
      ctx.expect(
        '${entry.key}-${f.key}',
        infoField(info.out, f.key) == f.value,
        'pdfinfo "${infoField(info.out, f.key)}", metadata() "${f.value}"',
      );
    }
  }
}

/// Whether the four numbers of [got] are the left, bottom, right and top
/// given.
bool _boxIs(List<double> got, double l, double b, double r, double t) =>
    got.length == 4 &&
    (got[0] - l).abs() < 0.01 &&
    (got[1] - b).abs() < 0.01 &&
    (got[2] - r).abs() < 0.01 &&
    (got[3] - t).abs() < 0.01;

Future<void> _expectBox(
  Ctx ctx,
  String file,
  int page,
  String box,
  List<double> want,
) async {
  final info = await pdfinfo(file, options: ['-box', '-f', '1', '-l', '3']);
  final got = pageNumbers(info.out, page, box);
  ctx.expect(
    'pdfinfo-page-$page-$box',
    _boxIs(got, want[0], want[1], want[2], want[3]),
    'pdfinfo $got, asked $want',
  );
}

Future<void> _cropBox(Ctx ctx) async {
  final out = await rewrite(
    ctx,
    fThreePageMarkers,
    (e) => e.setCropBox(
      const PdfRect(x: 50, y: 60, width: 300, height: 400),
      pages: PdfPages.list(_targets),
    ),
  );
  final file = await ctx.checked(
    'out.pdf',
    out,
    sources: [CheckSource(fThreePageMarkers)],
  );
  await _expectBox(ctx, file, 1, 'CropBox', [50, 60, 350, 460]);
  await _expectBox(ctx, file, 2, 'CropBox', [0, 0, 612, 792]);
  await _expectBox(ctx, file, 3, 'CropBox', [50, 60, 350, 460]);
}

Future<void> _cropMargins(Ctx ctx) async {
  final out = await rewrite(
    ctx,
    fThreePageMarkers,
    (e) => e.cropMargins(left: 10, right: 20, top: 30, bottom: 40),
  );
  final file = await ctx.checked(
    'out.pdf',
    out,
    sources: [CheckSource(fThreePageMarkers)],
  );
  for (var page = 1; page <= 3; page++) {
    await _expectBox(ctx, file, page, 'CropBox', [10, 40, 592, 762]);
  }
}

Future<void> _rotate(Ctx ctx) async {
  final out = await rewrite(
    ctx,
    fRotated,
    (e) => e.rotatePages(by: PdfRotation.r90, pages: const PdfPages.single(1)),
  );
  final file = await ctx.checked(
    'out.pdf',
    out,
    sources: [CheckSource(fRotated)],
  );
  final info = await pdfinfo(file, options: ['-box', '-f', '1', '-l', '2']);
  for (final (page, want) in [(1, 90.0), (2, 270.0)]) {
    final got = pageNumbers(info.out, page, 'rot');
    ctx.expect(
      'pdfinfo-page-$page-rot',
      got.isNotEmpty && got.first == want,
      'pdfinfo $got, asked $want',
    );
  }
}
