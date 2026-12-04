// The save section: every fixture, saved in each way and compressed, keeps its
// text and its page count in the eyes of qpdf and poppler.

import 'dart:typed_data';

import 'package:pdf_manipulator/pdf_manipulator.dart';

import '../../../test/fixtures/handwritten.dart';
import '../gate.dart';
import '../support.dart';

const _table = 'tool/audit/tables/save.tsv';

final saveSection = Section(
  name: 'save',
  tools: const ['qpdf', 'pdftotext', 'pdfinfo'],
  table: _table,
  run: (r) => runCaseTable(r, _table, _cases),
);

/// The shared fixtures and the two this section adds.
final Map<String, Uint8List> _fixtures = {
  ...gateFixtures,
  'pageMarkersFivePdf': pageMarkersFivePdf,
  'sanitizeEverythingPdf': sanitizeEverythingPdf,
};

final _cases = [
  for (final fixture in _fixtures.keys) ...[
    Case('save-full-$fixture', (ctx) => _save(ctx, fixture, 'full')),
    Case('save-packed-$fixture', (ctx) => _save(ctx, fixture, 'packed')),
    Case(
      'save-incremental-$fixture',
      (ctx) => _save(ctx, fixture, 'incremental'),
    ),
    Case('compress-$fixture', (ctx) => _save(ctx, fixture, 'compress')),
  ],
];

/// The WARNING lines of `qpdf --check` on [path].
Future<List<String>> _qpdfWarnings(String path) async {
  final r = await qpdf(['--check', path]);
  return [
    for (final line in (r.out + r.err).split('\n'))
      if (line.startsWith('WARNING')) line.trim(),
  ];
}

Future<void> _save(Ctx ctx, String fixture, String kind) async {
  final source = _fixtures[fixture]!;
  final sourceFile = ctx.output('source.pdf', source);
  Uint8List out;
  if (kind == 'compress') {
    final sink = MemorySink();
    await ctx.pdf.compress(input(source), sink);
    out = sink.takeBytes();
  } else {
    try {
      out = await rewrite(
        ctx,
        source,
        (e) => e.setMetadata(const PdfMetadata(title: 'AUDIT')),
        save: switch (kind) {
          'full' => const PdfSave.full(),
          'packed' => const PdfSave.full(
            deflate: PdfDeflate.best,
            garbageCollect: true,
            useObjectStreams: true,
          ),
          _ => const PdfSave.incremental(),
        },
      );
    } on PdfIncrementalRefused catch (e) {
      ctx.expect('incremental-save', false, 'PdfIncrementalRefused: $e');
      return;
    }
  }
  final file = await ctx.checked(
    'out.pdf',
    out,
    sources: [CheckSource(source)],
  );
  if (kind == 'full' || kind == 'packed') {
    // A full save repairs this one defect: a page with no /Resources, which
    // qpdf repairs with a warning, leaves a full save with an empty one.
    // `compress` is left out: its doc says "when the result is not smaller
    // than [input], [output] receives the bytes of [input] unchanged", and
    // the empty dictionary makes a page-sized fixture a few bytes larger.
    final sourceWarnings = await _qpdfWarnings(sourceFile);
    if (sourceWarnings.every((w) => w.contains('Resources is missing'))) {
      final outWarnings = await _qpdfWarnings(file);
      ctx.expect(
        'qpdf-no-warning-after-full-save',
        outWarnings.isEmpty,
        outWarnings.join('; '),
      );
    }
  }
  final before = await pdftotext(sourceFile, layout: true);
  if (before.exitCode != 0) {
    ctx.notes.add('source-unreadable: pdftotext exit ${before.exitCode}');
  } else {
    final after = await pdftotext(file, layout: true);
    ctx.expect(
      'pdftotext-equals-source',
      after.exitCode == 0 && after.out == before.out,
      'exit ${after.exitCode}, '
          '${after.out.length} chars against ${before.out.length}',
    );
  }
  final sourceInfo = await pdfinfo(sourceFile);
  final info = await pdfinfo(file);
  if (sourceInfo.exitCode == 0) {
    ctx.expect(
      'pdfinfo-pages',
      pageCount(info.out) == pageCount(sourceInfo.out),
      'Pages ${pageCount(info.out)} against ${pageCount(sourceInfo.out)}',
    );
  }
  if (kind != 'compress') {
    ctx.expect(
      'pdfinfo-title',
      infoField(info.out, 'Title') == 'AUDIT',
      'Title: ${infoField(info.out, 'Title')}',
    );
  }
}
