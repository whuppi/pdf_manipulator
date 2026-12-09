// The build section: each builder feature writes one document, and qpdf,
// pdfinfo, pdftotext and pdffonts judge it: the page count and sizes asked
// for, every string written in the order written, every font embedded with a
// ToUnicode map, and every form widget under the name it was given.

import 'dart:convert';
import 'dart:typed_data';

import 'package:pdf_manipulator/pdf_manipulator.dart';

import '../../../test/fixtures/generated/fixtures.dart';
import '../../../test/fixtures/handwritten.dart';
import '../../../test/fixtures/subset_fallback_font.dart';
import '../gate.dart';
import '../support.dart';

const _table = 'tool/audit/tables/build.tsv';

final buildSection = Section(
  name: 'build',
  tools: const ['qpdf', 'pdfinfo', 'pdftotext', 'pdffonts', 'pdfimages'],
  table: _table,
  run: (r) => runCaseTable(r, _table, _cases),
);

typedef _Draw = Future<void> Function(PdfPageBuilder page);

/// One page of a built document: its size and what is drawn on it.
class _PageSpec {
  const _PageSpec(this.size, this.draw);

  final PdfPageSize size;
  final _Draw draw;
}

const _box = PdfRect(x: 72, y: 600, width: 160, height: 24);
const _lowerBox = PdfRect(x: 72, y: 560, width: 160, height: 24);

final _cases = [
  Case('build-paragraph', _paragraph),
  Case('build-heading', _heading),
  Case('build-columns', _columns),
  Case('build-footnote', _footnote),
  Case('build-horizontal-rule', _horizontalRule),
  Case('build-image', _image),
  Case('build-images-to-pdf', _imagesToPdf),
  Case('build-checkbox', _checkbox),
  Case('build-combo-box', _comboBox),
  Case('build-push-button', _pushButton),
  Case('build-radio-group', _radioGroup),
  Case('build-fallback-font', _fallbackFont),
];

Future<void> _paragraph(Ctx ctx) async {
  const texts = [
    'First paragraph of the build audit.',
    'Second paragraph follows the first.',
    'Third paragraph sits on a Letter page.',
  ];
  await _buildAndJudge(ctx, ctx.pdf, [
    _PageSpec(const PdfPageSize.a4(), (p) async {
      await p.paragraph(texts[0]);
      await p.paragraph(texts[1]);
    }),
    _PageSpec(const PdfPageSize.letter(), (p) => p.paragraph(texts[2])),
  ], texts: texts);
}

Future<void> _heading(Ctx ctx) async {
  const texts = [
    'Heading Level One',
    'Body under heading one.',
    'Heading Level Two',
    'Body under heading two.',
  ];
  await _buildAndJudge(ctx, ctx.pdf, [
    _PageSpec(const PdfPageSize.a5(), (p) async {
      await p.heading(1, texts[0]);
      await p.paragraph(texts[1]);
      await p.heading(2, texts[2]);
      await p.paragraph(texts[3]);
    }),
  ], texts: texts);
}

Future<void> _columns(Ctx ctx) async {
  final text = [
    for (var i = 1; i <= 60; i++) 'word${i.toString().padLeft(2, '0')}',
  ].join(' ');
  await _buildAndJudge(
    ctx,
    ctx.pdf,
    [_PageSpec(const PdfPageSize.a4(), (p) => p.columns(2, 18, text))],
    texts: [text],
  );
}

Future<void> _footnote(Ctx ctx) async {
  const texts = [
    'A sentence that carries a footnote mark.',
    'The footnote note text itself.',
  ];
  await _buildAndJudge(ctx, ctx.pdf, [
    _PageSpec(const PdfPageSize.legal(), (p) async {
      await p.paragraph(texts[0]);
      await p.footnote('1', texts[1]);
    }),
  ], texts: texts);
}

Future<void> _horizontalRule(Ctx ctx) async {
  const texts = ['Text above the rule.', 'Text below the rule.'];
  await _buildAndJudge(ctx, ctx.pdf, [
    _PageSpec(const PdfPageSize.points(400, 300), (p) async {
      await p.paragraph(texts[0]);
      await p.horizontalRule();
      await p.paragraph(texts[1]);
    }),
  ], texts: texts);
}

Future<void> _image(Ctx ctx) async {
  const texts = ['Caption above the picture.'];
  final file = await _buildAndJudge(ctx, ctx.pdf, [
    _PageSpec(const PdfPageSize.a4(), (p) async {
      await p.paragraph(texts[0]);
      await p.image(
        MemorySource(photoPng),
        const PdfRect(x: 72, y: 400, width: 200, height: 200),
        altText: 'A noisy photo',
      );
    }),
  ], texts: texts);
  if (file == null) return;
  final images = await pdfimagesList(file);
  final onPage = images?.where((i) => i.type == 'image').toList();
  ctx.expect(
    'pdfimages-one-128x128-on-page-1',
    onPage != null &&
        onPage.length == 1 &&
        onPage.single.page == 1 &&
        onPage.single.width == 128 &&
        onPage.single.height == 128,
    'rows: ${images?.map((i) => '${i.page}:${i.type}:${i.width}x${i.height}').join(',')}',
  );
}

Future<void> _imagesToPdf(Ctx ctx) async {
  final images = [photoPng, transparentPng, minimalPng];
  final sink = MemorySink();
  await ctx.pdf.imagesToPdf([for (final i in images) MemorySource(i)], sink);
  final file = await ctx.checked('out.pdf', sink.takeBytes());
  final sizes = [
    for (final i in images)
      PdfPageSize.points(_pngWidth(i).toDouble(), _pngHeight(i).toDouble()),
  ];
  await _judgePages(ctx, file, sizes);
  final rows = await pdfimagesList(file);
  final mine = rows?.where((i) => i.type == 'image').toList();
  ctx.expect(
    'pdfimages-one-image-per-page',
    mine != null &&
        mine.length == images.length &&
        [for (final i in mine) i.page].join(',') == '1,2,3' &&
        [
          for (var n = 0; n < mine.length; n++)
            mine[n].width == _pngWidth(images[n]) &&
                mine[n].height == _pngHeight(images[n]),
        ].every((ok) => ok),
    'rows: ${rows?.map((i) => '${i.page}:${i.type}:${i.width}x${i.height}').join(',')}',
  );
}

Future<void> _checkbox(Ctx ctx) async {
  await _buildAndJudge(
    ctx,
    ctx.pdf,
    [
      _PageSpec(const PdfPageSize.letter(), (p) async {
        await p.paragraph('Tick the box to agree.');
        await p.checkbox('agree', _box, isChecked: true);
        await p.checkbox('newsletter', _lowerBox);
      }),
    ],
    texts: const ['Tick the box to agree.'],
    fields: const ['agree', 'newsletter'],
  );
}

Future<void> _comboBox(Ctx ctx) async {
  await _buildAndJudge(
    ctx,
    ctx.pdf,
    [
      _PageSpec(const PdfPageSize.a4(), (p) async {
        await p.paragraph('Choose a country.');
        await p.comboBox('country', _box, const [
          'India',
          'France',
          'Japan',
        ], selected: 'France');
      }),
    ],
    texts: const ['Choose a country.'],
    fields: const ['country'],
  );
}

Future<void> _pushButton(Ctx ctx) async {
  await _buildAndJudge(
    ctx,
    ctx.pdf,
    [
      _PageSpec(const PdfPageSize.a4(), (p) async {
        await p.paragraph('Press the button to send.');
        await p.pushButton('send', _box, 'Send now');
      }),
    ],
    texts: const ['Press the button to send.'],
    fields: const ['send'],
  );
}

Future<void> _radioGroup(Ctx ctx) async {
  await _buildAndJudge(
    ctx,
    ctx.pdf,
    [
      _PageSpec(const PdfPageSize.a4(), (p) async {
        await p.paragraph('Pick one size.');
        await p.radioGroup('size', [
          PdfRadioOption('small', _box),
          PdfRadioOption('large', _lowerBox),
        ], selected: 'small');
      }),
    ],
    texts: const ['Pick one size.'],
    fields: const ['size'],
  );
}

Future<void> _fallbackFont(Ctx ctx) async {
  const texts = ['Latin line before.', '東京都渋谷区やあ', 'Latin line after.'];
  final pdf = Pdf(
    config: PdfConfig(
      fonts: PdfFonts(
        fallbacks: [PdfFont(MemorySource(subsetCjkFallbackFont))],
      ),
    ),
  );
  try {
    await _buildAndJudge(ctx, pdf, [
      _PageSpec(const PdfPageSize.a4(), (p) async {
        await p.paragraph(texts[0]);
        await p.paragraph(texts[1]);
        await p.paragraph(texts[2]);
      }),
    ], texts: texts);
  } finally {
    await pdf.dispose();
  }
}

/// Builds [pages] with [pdf] and judges the file; null when nothing was
/// written.
Future<String?> _buildAndJudge(
  Ctx ctx,
  Pdf pdf,
  List<_PageSpec> pages, {
  List<String> texts = const [],
  List<String> fields = const [],
}) async {
  final sink = MemorySink();
  await pdf.buildTo(sink, (b) async {
    for (final spec in pages) {
      final page = await b.addPage(spec.size);
      await spec.draw(page);
    }
  });
  final file = await ctx.checked('out.pdf', sink.takeBytes());
  await _judgePages(ctx, file, [for (final p in pages) p.size]);
  if (texts.isNotEmpty) {
    final text = await pdftotext(file, encoding: utf8);
    ctx.expect(
      'pdftotext-strings-in-order',
      text.exitCode == 0 && inOrder(text.out, texts) == null,
      text.exitCode == 0 ? inOrder(text.out, texts) ?? '' : text.err,
    );
    final fonts = await pdffonts(file);
    ctx.expect(
      'pdffonts-embedded',
      fonts != null &&
          fonts.isNotEmpty &&
          fonts.every((f) => f.isBase14 || f.embedded),
      fonts == null
          ? 'pdffonts failed'
          : fonts.isEmpty
          ? 'no font listed'
          : 'not embedded: ${fonts.where((f) => !f.isBase14 && !f.embedded).map((f) => f.name).join(', ')}',
    );
    bool needsMap(FontRow f) =>
        f.embedded || f.isType0 || !f.hasStandardEncoding;
    ctx.expect(
      'pdffonts-tounicode',
      fonts != null &&
          fonts.isNotEmpty &&
          fonts.every((f) => !needsMap(f) || f.unicode),
      fonts == null
          ? 'pdffonts failed'
          : fonts.isEmpty
          ? 'no font listed'
          : 'no ToUnicode: ${fonts.where((f) => needsMap(f) && !f.unicode).map((f) => f.name).join(', ')}',
    );
    final unused = await unusedPageFonts(file);
    ctx.expect(
      'fonts-only-used',
      unused != null && unused.isEmpty,
      unused == null
          ? 'qpdf json unreadable'
          : '${unused.length} unused: ${unused.join(', ')}',
    );
  }
  if (fields.isNotEmpty) await _judgeFields(ctx, file, fields);
  return file;
}

Future<void> _judgePages(Ctx ctx, String file, List<PdfPageSize> sizes) async {
  final info = await pdfinfo(
    file,
    options: ['-f', '1', '-l', '${sizes.length}'],
  );
  ctx.expect(
    'pdfinfo-page-count',
    pageCount(info.out) == sizes.length,
    'pdfinfo says ${pageCount(info.out)}, asked ${sizes.length}',
  );
  for (var n = 1; n <= sizes.length; n++) {
    final got = pageNumbers(info.out, n, 'size');
    ctx.expect(
      'pdfinfo-page-$n-size',
      got.length >= 2 &&
          (got[0] - sizes[n - 1].width).abs() < 0.01 &&
          (got[1] - sizes[n - 1].height).abs() < 0.01,
      'pdfinfo says ${got.take(2).join(' x ')}, asked '
          '${sizes[n - 1].width} x ${sizes[n - 1].height}',
    );
  }
}

/// Every name in [names] is the full name of a field in qpdf's acroform view.
Future<void> _judgeFields(Ctx ctx, String file, List<String> names) async {
  final r = await qpdf(['--json=2', '--json-key=acroform', file]);
  final found = <String>{};
  try {
    final json = jsonDecode(r.out) as Map<String, Object?>;
    final form = json['acroform'] as Map<String, Object?>;
    for (final field in form['fields'] as List<Object?>) {
      final name = (field as Map<String, Object?>)['fullname'];
      if (name is String) found.add(name.replaceFirst(RegExp(r'^u:'), ''));
    }
  } on Object catch (e) {
    ctx.expect(
      'qpdf-acroform',
      false,
      '${e.runtimeType}: ${firstLines(r.err, 2)}',
    );
    return;
  }
  for (final name in names) {
    ctx.expect(
      'acroform-has-$name',
      found.contains(name),
      'qpdf lists ${found.toList()..sort()}',
    );
  }
}

int _pngWidth(Uint8List png) => ByteData.sublistView(png).getUint32(16);

int _pngHeight(Uint8List png) => ByteData.sublistView(png).getUint32(20);
