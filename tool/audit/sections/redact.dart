// The redaction section: redacted text must be gone from the text layer and
// from every decoded object, and a redacted page keeps one image.

import 'dart:convert';
import 'dart:typed_data';

import 'package:pdf_manipulator/pdf_manipulator.dart';

import '../../../test/fixtures/handwritten.dart';
import '../gate.dart';
import '../support.dart';

const _table = 'tool/audit/tables/redact.tsv';

final redactSection = Section(
  name: 'redact',
  tools: const ['qpdf', 'pdftotext', 'pdfimages'],
  table: _table,
  run: (r) => runCaseTable(r, _table, _cases),
);

/// The redaction box of the two redaction cases on `redactionCountsPdf`.
const _countsBox = PdfRect(x: 20, y: 20, width: 100, height: 100);

/// The redaction box over the marker line of `leakProbePdf`.
const _markerBox = PdfRect(x: 60, y: 705, width: 480, height: 40);

final _cases = [
  Case('redact-counts', (ctx) => _redactCounts(ctx, editor: false)),
  Case('redact-counts-editor', (ctx) => _redactCounts(ctx, editor: true)),
  const Case('redact-marker', _redactMarker),
  const Case('redact-incremental', _redactIncremental),
];

Future<void> _redactCounts(Ctx ctx, {required bool editor}) async {
  final out = await rewrite(ctx, redactionCountsPdf, (e) async {
    if (editor) {
      await e.markRedaction(0, [_countsBox]);
      await e.markRedaction(1, [_countsBox]);
      await e.applyRedactions();
    } else {
      await e.redact(0, [_countsBox]);
      await e.redact(1, [_countsBox]);
    }
  });
  final file = await ctx.checked(
    'out.pdf',
    out,
    sources: [CheckSource(redactionCountsPdf)],
  );
  final text = await pdftotext(file);
  ctx.expect('pdftotext-no-SECRET', !text.out.contains('SECRET'));
  final decoded = await dump(file);
  ctx.expect('dump-no-SECRET', decoded != null && !decoded.contains('SECRET'));
  final images = await runTool('pdfimages', ['-list', file]);
  final pages = [
    for (final line in images.out.split('\n').skip(2))
      if (line.trim().isNotEmpty) line.trim().split(RegExp(r'\s+')).first,
  ];
  ctx.expect(
    'one-image-per-page',
    pages.length == 2 && pages.contains('1') && pages.contains('2'),
    'pdfimages -list pages: ${pages.join(',')}',
  );
}

Future<void> _redactMarker(Ctx ctx) async {
  final out = await rewrite(
    ctx,
    leakProbePdf,
    (e) => e.redact(0, [_markerBox]),
  );
  final file = await ctx.checked(
    'out.pdf',
    out,
    sources: [CheckSource(leakProbePdf)],
  );
  final text = await pdftotext(file);
  ctx.expect('pdftotext-no-marker', !text.out.contains(leakProbeMarker));
  final decoded = await dump(file);
  ctx.expect(
    'dump-no-marker',
    decoded != null && !decoded.contains(leakProbeMarker),
  );
}

Future<void> _redactIncremental(Ctx ctx) async {
  final Uint8List out;
  try {
    out = await rewrite(
      ctx,
      leakProbePdf,
      (e) => e.redact(0, [_markerBox]),
      save: const PdfSave.incremental(),
    );
  } on PdfError catch (e) {
    ctx.notes.add('the incremental save threw ${e.runtimeType}');
    ctx.expect('save-refused-or-clean', true);
    return;
  }
  final file = await ctx.checked(
    'out.pdf',
    out,
    sources: [CheckSource(leakProbePdf)],
  );
  ctx.expect(
    'raw-bytes-no-marker',
    !latin1.decode(out).contains(leakProbeMarker),
    'the written file still holds the marker',
  );
  final decoded = await dump(file);
  ctx.expect(
    'dump-no-marker',
    decoded != null && !decoded.contains(leakProbeMarker),
  );
}
