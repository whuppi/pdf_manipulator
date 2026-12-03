// The pages section: removing, keeping, reordering, splitting and merging
// pages leaves the right pages, in the right order, and no trace of the others.

import 'package:pdf_manipulator/pdf_manipulator.dart';

import '../../../test/fixtures/handwritten.dart';
import '../gate.dart';
import '../support.dart';

const _table = 'tool/audit/tables/pages.tsv';

final pagesSection = Section(
  name: 'pages',
  tools: const ['qpdf', 'pdftotext', 'pdfinfo'],
  table: _table,
  run: (r) => runCaseTable(r, _table, _cases),
);

final _cases = [
  Case(
    'remove-pages',
    (ctx) => _pages(
      ctx,
      (e) => e.removePages(PdfPages.list([1, 3])),
      expectMarkers: [1, 3, 5],
    ),
  ),
  Case(
    'keep-pages',
    (ctx) => _pages(
      ctx,
      (e) => e.keepPages(PdfPages.list([0, 4])),
      expectMarkers: [1, 5],
    ),
  ),
  Case(
    'reorder',
    (ctx) => _pages(
      ctx,
      (e) => e.reorderPages(PdfPageOrder([4, 3, 2, 1, 0])),
      expectMarkers: [5, 4, 3, 2, 1],
    ),
  ),
  const Case('split-every-2', _splitEvery2),
  const Case('merge', _merge),
];

Future<void> _checkPages(Ctx ctx, String file, List<int> markers) async {
  final text = await pdftotext(file);
  final found = markerOrder(text.out);
  ctx.expect(
    'pdftotext-markers',
    found.join(',') == markers.join(','),
    'found ${found.join(',')}, wanted ${markers.join(',')}',
  );
  final info = await pdfinfo(file);
  ctx.expect(
    'pdfinfo-pages',
    pageCount(info.out) == markers.length,
    'Pages: ${pageCount(info.out)}',
  );
  final decoded = await dump(file);
  for (var n = 1; n <= 5; n++) {
    if (markers.contains(n)) continue;
    ctx.expect(
      'dump-no-page-$n',
      decoded != null &&
          !decoded.contains('PAGE-MARK-$n') &&
          !decoded.contains('PAGE-IMG-$n'),
      'the dump still holds page $n',
    );
  }
}

Future<void> _pages(
  Ctx ctx,
  Future<void> Function(PdfEditor editor) edit, {
  required List<int> expectMarkers,
}) async {
  final out = await rewrite(ctx, pageMarkersFivePdf, edit);
  final file = await ctx.checked(
    'out.pdf',
    out,
    sources: [CheckSource(pageMarkersFivePdf)],
  );
  await _checkPages(ctx, file, expectMarkers);
}

Future<void> _splitEvery2(Ctx ctx) async {
  final sinks = <int, MemorySink>{};
  final parts = await ctx.pdf.split(
    input(pageMarkersFivePdf),
    (part) => sinks[part.index] = MemorySink(),
    by: const PdfSplitRule.every(2),
  );
  ctx.expect('three-parts', parts.length == 3, '${parts.length} parts');
  const wanted = [
    [1, 2],
    [3, 4],
    [5],
  ];
  for (var k = 0; k < parts.length && k < wanted.length; k++) {
    final bytes = sinks[parts[k].index]!.takeBytes();
    final file = await ctx.checked(
      'part-${k + 1}.pdf',
      bytes,
      sources: [CheckSource(pageMarkersFivePdf)],
    );
    await _checkPages(ctx, file, wanted[k]);
  }
}

Future<void> _merge(Ctx ctx) async {
  final sink = MemorySink();
  await ctx.pdf.merge([input(pageMarkersFivePdf), input(leakProbePdf)], sink);
  final file = await ctx.checked(
    'out.pdf',
    sink.takeBytes(),
    sources: [CheckSource(pageMarkersFivePdf), CheckSource(leakProbePdf)],
  );
  final info = await pdfinfo(file);
  ctx.expect(
    'pdfinfo-pages',
    pageCount(info.out) == 6,
    'Pages: ${pageCount(info.out)}',
  );
  final text = (await pdftotext(file)).out;
  final at = [
    for (var n = 1; n <= 5; n++) text.indexOf('PAGE-MARK-$n'),
    text.indexOf(leakProbeMarker),
  ];
  ctx.expect('pdftotext-order', _ascending(at), 'positions $at');
}

bool _ascending(List<int> v) {
  for (var i = 0; i < v.length; i++) {
    if (v[i] < 0 || (i > 0 && v[i] <= v[i - 1])) return false;
  }
  return true;
}
