// The images section: extracted images, reduced images and placements must
// match what pdfimages lists and decodes, and reduced files must pass qpdf.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:pdf_manipulator/pdf_manipulator.dart';

import '../../../test/fixtures/generated/fixtures.dart';
import '../../../test/fixtures/handwritten.dart';
import '../../../test/fixtures/third_party/tp_image_kinds.dart';
import '../gate.dart';
import '../support.dart';

const _table = 'tool/audit/tables/images.tsv';

final imagesSection = Section(
  name: 'images',
  tools: const ['qpdf', 'pdfimages', 'pdfinfo'],
  table: _table,
  run: (r) => runCaseTable(r, _table, _cases),
);

/// Every fixture that draws an image, over the ways one is stored: Flate
/// gray, RGB, indexed and 16-bit, bilevel and CCITT, DCT in RGB and CMYK,
/// stencil, soft and colour-key masks, a Separation space, a JBIG2 stub and
/// an image reached through a form XObject.
final Map<String, Uint8List> _fixtures = {
  'fImages': fImages,
  'fImagesSmask': fImagesSmask,
  'fImagesJpeg': fImagesJpeg,
  'fImagesHires': fImagesHires,
  'imageAndFontPdf': imageAndFontPdf,
  'imageAndFormPdf': imageAndFormPdf,
  'imageInFormPdf': imageInFormPdf,
  'rampImagePdf': rampImagePdf,
  'sharedImagePdf': sharedImagePdf,
  'separationImagePdf': separationImagePdf,
  'colorKeyMaskPdf': colorKeyMaskPdf,
  'stencilImageMaskPdf': stencilImageMaskPdf,
  'bilevelRawPdf': bilevelRawPdf,
  'gray16RawPdf': gray16RawPdf,
  'jbig2StubPdf': jbig2StubPdf,
  'tpKindGray': tpKindGray,
  'tpKindCmykJpeg': tpKindCmykJpeg,
  'tpKindIndexed': tpKindIndexed,
  'tpKindBilevelG4': tpKindBilevelG4,
};

/// The fixtures the reduce cases run: images above, at and below the
/// policy's target resolution, JPEG and lossless.
final Map<String, Uint8List> _reduceFixtures = {
  'fImagesHires': fImagesHires,
  'fImagesJpeg': fImagesJpeg,
  'rampImagePdf': rampImagePdf,
};

final _cases = [
  for (final e in _fixtures.entries)
    Case('extract-${e.key}', (ctx) => _extract(ctx, e.value)),
  for (final e in _reduceFixtures.entries) ...[
    Case(
      'reduce-screen-${e.key}',
      (ctx) => _reduce(ctx, e.value, PdfImagePolicy.screen),
    ),
    Case(
      'reduce-lossless-${e.key}',
      (ctx) => _reduce(ctx, e.value, PdfImagePolicy.lossless),
    ),
  ],
  for (final e in {
    'fImages': fImages,
    'fImagesJpeg': fImagesJpeg,
    'fImagesSmask': fImagesSmask,
    'imageAndFontPdf': imageAndFontPdf,
    'imageAndFormPdf': imageAndFormPdf,
    'imageInFormPdf': imageInFormPdf,
    'sharedImagePdf': sharedImagePdf,
    'stencilImageMaskPdf': stencilImageMaskPdf,
  }.entries)
    Case('placements-${e.key}', (ctx) => _placements(ctx, e.value)),
];

// ── What pdfimages lists ──

class _Row {
  const _Row(
    this.index,
    this.page,
    this.type,
    this.width,
    this.height,
    this.bpc,
    this.object,
    this.generation,
  );

  /// Position in the whole listing, which names the file `pdfimages -png`
  /// writes.
  final int index;
  final int page;
  final String type;
  final int width;
  final int height;
  final int bpc;
  final int object;
  final int generation;

  /// An image a page draws; the soft mask (`smask`) and the `mask` stream
  /// hang off one and are not drawn on their own.
  bool get drawn => type == 'image' || type == 'stencil';
}

Future<List<_Row>?> _list(String file, {int? page}) async {
  final r = await runTool('pdfimages', [
    '-list',
    if (page != null) ...['-f', '$page', '-l', '$page'],
    file,
  ]);
  if (r.exitCode != 0) return null;
  final rows = <_Row>[];
  for (final line in r.out.split('\n').skip(2)) {
    final c = line.trim().split(RegExp(r'\s+'));
    if (c.length < 12) continue;
    rows.add(
      _Row(
        rows.length,
        int.parse(c[0]),
        c[2],
        int.parse(c[3]),
        int.parse(c[4]),
        int.parse(c[7]),
        int.parse(c[10]),
        int.parse(c[11]),
      ),
    );
  }
  return rows;
}

/// Image-stream lengths by object number, as qpdf reads them.
Future<Map<int, int>?> _lengths(String file) async {
  final r = await Process.run('qpdf', [
    '--json=2',
    '--json-key=qpdf',
    file,
  ], stdoutEncoding: utf8);
  final Object? json;
  try {
    json = jsonDecode(r.stdout as String);
  } on FormatException {
    return null;
  }
  final objects = (((json as Map)['qpdf'] as List)[1] as Map)
      .cast<String, Object?>();
  final lengths = <int, int>{};
  for (final e in objects.entries) {
    final stream = e.value is Map ? (e.value as Map)['stream'] : null;
    final dict = stream is Map ? stream['dict'] : null;
    if (dict is! Map || dict['/Subtype'] != '/Image') continue;
    var length = dict['/Length'];
    if (length is String) {
      final target = objects['obj:$length'];
      length = target is Map ? target['value'] : null;
    }
    if (length is int) {
      lengths[int.parse(e.key.split(':')[1].split(' ')[0])] = length;
    }
  }
  return lengths;
}

// ── PNG to RGBA8 ──

class _Rgba {
  _Rgba(this.width, this.height, this.pixels);

  final int width;
  final int height;

  /// Four bytes a pixel, row by row.
  final Uint8List pixels;
}

/// Decodes a non-interlaced PNG of any colour type and depth to RGBA8; 16-bit
/// samples keep their high byte.
_Rgba _decodePng(Uint8List bytes) {
  const signature = [137, 80, 78, 71, 13, 10, 26, 10];
  for (var i = 0; i < 8; i++) {
    if (bytes[i] != signature[i]) throw const FormatException('not a PNG');
  }
  final data = ByteData.sublistView(bytes);
  var width = 0;
  var height = 0;
  var depth = 0;
  var type = 0;
  var interlace = 0;
  Uint8List? palette;
  Uint8List? transparency;
  final idat = BytesBuilder();
  var at = 8;
  while (at + 8 <= bytes.length) {
    final length = data.getUint32(at);
    final name = String.fromCharCodes(bytes.sublist(at + 4, at + 8));
    final body = Uint8List.sublistView(bytes, at + 8, at + 8 + length);
    switch (name) {
      case 'IHDR':
        width = ByteData.sublistView(body).getUint32(0);
        height = ByteData.sublistView(body).getUint32(4);
        depth = body[8];
        type = body[9];
        interlace = body[12];
      case 'PLTE':
        palette = body;
      case 'tRNS':
        transparency = body;
      case 'IDAT':
        idat.add(body);
    }
    at += 12 + length;
  }
  if (interlace != 0) throw const FormatException('interlaced PNG');
  final channels = switch (type) {
    0 => 1,
    2 => 3,
    3 => 1,
    4 => 2,
    6 => 4,
    _ => throw FormatException('PNG colour type $type'),
  };
  final bits = channels * depth;
  final stride = (width * bits + 7) ~/ 8;
  final step = (bits + 7) ~/ 8;
  final raw = Uint8List.fromList(ZLibDecoder().convert(idat.takeBytes()));
  final rows = Uint8List(stride * height);
  for (var y = 0; y < height; y++) {
    final filter = raw[y * (stride + 1)];
    final src = y * (stride + 1) + 1;
    for (var i = 0; i < stride; i++) {
      final left = i >= step ? rows[y * stride + i - step] : 0;
      final up = y > 0 ? rows[(y - 1) * stride + i] : 0;
      final upLeft = y > 0 && i >= step ? rows[(y - 1) * stride + i - step] : 0;
      final x = raw[src + i];
      final value = switch (filter) {
        0 => x,
        1 => x + left,
        2 => x + up,
        3 => x + ((left + up) >> 1),
        4 => x + _paeth(left, up, upLeft),
        _ => throw FormatException('PNG filter $filter'),
      };
      rows[y * stride + i] = value & 0xff;
    }
  }
  int sample(int y, int x, int c) {
    final n = x * channels + c;
    final base = y * stride;
    return switch (depth) {
      16 => (rows[base + n * 2] << 8) | rows[base + n * 2 + 1],
      8 => rows[base + n],
      _ =>
        (rows[base + (n * depth) ~/ 8] >> (8 - depth - (n * depth) % 8)) &
            ((1 << depth) - 1),
    };
  }

  int to8(int v) => switch (depth) {
    16 => v >> 8,
    8 => v,
    _ => v * 255 ~/ ((1 << depth) - 1),
  };
  final out = Uint8List(width * height * 4);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final o = (y * width + x) * 4;
      var r = 0;
      var g = 0;
      var b = 0;
      var a = 255;
      switch (type) {
        case 0:
          final v = sample(y, x, 0);
          r = g = b = to8(v);
          if (transparency != null &&
              transparency.length >= 2 &&
              v == (transparency[0] << 8 | transparency[1])) {
            a = 0;
          }
        case 2:
          final s = [sample(y, x, 0), sample(y, x, 1), sample(y, x, 2)];
          r = to8(s[0]);
          g = to8(s[1]);
          b = to8(s[2]);
          if (transparency != null &&
              transparency.length >= 6 &&
              s[0] == (transparency[0] << 8 | transparency[1]) &&
              s[1] == (transparency[2] << 8 | transparency[3]) &&
              s[2] == (transparency[4] << 8 | transparency[5])) {
            a = 0;
          }
        case 3:
          final i = sample(y, x, 0);
          r = palette![i * 3];
          g = palette[i * 3 + 1];
          b = palette[i * 3 + 2];
          if (transparency != null && i < transparency.length) {
            a = transparency[i];
          }
        case 4:
          r = g = b = to8(sample(y, x, 0));
          a = to8(sample(y, x, 1));
        case 6:
          r = to8(sample(y, x, 0));
          g = to8(sample(y, x, 1));
          b = to8(sample(y, x, 2));
          a = to8(sample(y, x, 3));
      }
      out[o] = r;
      out[o + 1] = g;
      out[o + 2] = b;
      out[o + 3] = a;
    }
  }
  return _Rgba(width, height, out);
}

int _paeth(int a, int b, int c) {
  final p = a + b - c;
  final pa = (p - a).abs();
  final pb = (p - b).abs();
  final pc = (p - c).abs();
  if (pa <= pb && pa <= pc) return a;
  return pb <= pc ? b : c;
}

/// What differs between two decoded images, or null when they are equal.
String? _pixelDiff(_Rgba ours, _Rgba theirs) {
  if (ours.width != theirs.width || ours.height != theirs.height) {
    return 'size ${ours.width}x${ours.height} vs '
        '${theirs.width}x${theirs.height}';
  }
  var differing = 0;
  int? first;
  for (var i = 0; i < ours.pixels.length; i += 4) {
    var same = true;
    for (var c = 0; c < 4; c++) {
      if (ours.pixels[i + c] != theirs.pixels[i + c]) same = false;
    }
    if (!same) {
      differing++;
      first ??= i;
    }
  }
  if (differing == 0) return null;
  final at = first!;
  String px(_Rgba i) => i.pixels.sublist(at, at + 4).join(',');
  return '$differing of ${ours.width * ours.height} pixels differ, first at '
      'index ${at ~/ 4}: ours ${px(ours)}, pdfimages ${px(theirs)}';
}

// ── Cases ──

Future<void> _extract(Ctx ctx, Uint8List bytes) async {
  final file = ctx.output('in.pdf', bytes);
  final listed = await _list(file);
  if (listed == null) {
    ctx.expect('pdfimages-list', false, 'pdfimages could not list the file');
    return;
  }
  // extractImages documents that it skips images narrower or shorter than 8
  // pixels.
  final theirs = listed
      .where((r) => r.drawn && r.width >= 8 && r.height >= 8)
      .toList();
  final skipped = listed.where((r) => r.drawn).length - theirs.length;
  if (skipped > 0) {
    ctx.notes.add('$skipped drawn image(s) under 8 pixels are not expected');
  }
  final sinks = <MemorySink>[];
  final infos = await ctx.pdf.read(
    input(bytes),
    (doc) => doc.extractImages((info) {
      final sink = MemorySink();
      sinks.add(sink);
      return sink;
    }),
  );
  final files = <String>[];
  for (var i = 0; i < infos.length; i++) {
    final ext = switch (infos[i].encoding) {
      PdfImageEncoding.jpeg => 'jpg',
      PdfImageEncoding.jpx => 'jp2',
      _ => 'png',
    };
    files.add(ctx.output('image-$i.$ext', sinks[i].takeBytes()));
  }
  ctx.expect(
    'image-count',
    infos.length == theirs.length,
    'extracted ${infos.length}, pdfimages lists ${theirs.length} drawn '
        '(${listed.map((r) => r.type).join(',')})',
  );
  if (infos.length != theirs.length) return;
  final shape = <String>[];
  for (var i = 0; i < infos.length; i++) {
    final a = infos[i];
    final b = theirs[i];
    if (a.width != b.width ||
        a.height != b.height ||
        a.bitsPerComponent != b.bpc) {
      shape.add(
        '#$i ${a.width}x${a.height}x${a.bitsPerComponent} vs '
        '${b.width}x${b.height}x${b.bpc}',
      );
    }
  }
  ctx.expect('image-shape', shape.isEmpty, shape.take(4).join('; '));

  final lossless = [
    for (var i = 0; i < infos.length; i++)
      if (infos[i].encoding != PdfImageEncoding.jpeg &&
          infos[i].encoding != PdfImageEncoding.jpx)
        i,
  ];
  for (var i = 0; i < infos.length; i++) {
    if (!lossless.contains(i)) {
      ctx.notes.add(
        'image #$i is ${infos[i].encoding.name}: dimensions only, pixels '
        'not compared',
      );
    }
  }
  if (lossless.isEmpty) return;
  final png = await runTool('pdfimages', ['-png', file, '${ctx.dir}/pi']);
  ctx.expect(
    'pdfimages-png',
    png.exitCode == 0,
    'exit ${png.exitCode}: ${firstLines(png.err, 2)}',
  );
  final bad = <String>[];
  for (final i in lossless) {
    String path(_Row row) =>
        '${ctx.dir}/pi-${row.index.toString().padLeft(3, '0')}.png';
    final row = theirs[i];
    if (!File(path(row)).existsSync()) {
      bad.add('#$i: pdfimages wrote no file');
      continue;
    }
    try {
      final ours = _decodePng(File(files[i]).readAsBytesSync());
      final base = _decodePng(File(path(row)).readAsBytesSync());
      final soft =
          row.index + 1 < listed.length && listed[row.index + 1].type == 'smask'
          ? _decodePng(File(path(listed[row.index + 1])).readAsBytesSync())
          : null;
      if (soft != null) {
        if (soft.width != base.width || soft.height != base.height) {
          bad.add(
            '#$i: soft mask ${soft.width}x${soft.height}, image '
            '${base.width}x${base.height}',
          );
          continue;
        }
        for (var p = 0; p < base.pixels.length; p += 4) {
          base.pixels[p + 3] = soft.pixels[p];
        }
      }
      final diff = _pixelDiff(ours, base);
      if (diff != null) bad.add('#$i (${theirs[i].type}): $diff');
    } on Object catch (e) {
      bad.add('#$i: ${e.runtimeType}: $e');
    }
  }
  ctx.expect('image-pixels', bad.isEmpty, bad.take(4).join('; '));
}

Future<void> _reduce(Ctx ctx, Uint8List bytes, PdfImagePolicy policy) async {
  final before = await _list(ctx.output('in.pdf', bytes));
  final beforeLengths = await _lengths('${ctx.dir}/in.pdf');
  late PdfImageReport report;
  final out = await rewrite(ctx, bytes, (e) async {
    report = await e.reduceImages(policy);
  });
  final file = await ctx.checked('out.pdf', out);
  final after = await _list(file);
  final afterLengths = await _lengths(file);
  if (before == null ||
      after == null ||
      beforeLengths == null ||
      afterLengths == null) {
    ctx.expect(
      'outside-read',
      false,
      'pdfimages or qpdf could not read a file',
    );
    return;
  }
  ctx.notes.add(report.toString());
  final drawnBefore = before.where((r) => r.drawn).toList();
  final drawnAfter = after.where((r) => r.drawn).toList();
  ctx.expect(
    'image-count',
    drawnBefore.length == drawnAfter.length,
    'pdfimages lists ${drawnBefore.length} drawn images before, '
        '${drawnAfter.length} after',
  );
  final idsBefore = (drawnBefore.map((r) => r.object).toSet().toList()..sort());
  final idsAfter = (drawnAfter.map((r) => r.object).toSet().toList()..sort());
  final reported = report.images.map((o) => o.objectId).toList()..sort();
  ctx.expect(
    'report-names-the-images',
    reported.join(',') == idsBefore.join(','),
    'report objects ${reported.join(',')}, pdfimages objects '
        '${idsBefore.join(',')}',
  );
  if (idsBefore.length != idsAfter.length) {
    ctx.expect(
      'image-objects',
      false,
      '${idsBefore.length} image objects before, ${idsAfter.length} after',
    );
    return;
  }
  final grew = <String>[];
  final notSmaller = <String>[];
  final byId = {for (final o in report.images) o.objectId: o};
  for (var i = 0; i < idsBefore.length; i++) {
    final was = beforeLengths[idsBefore[i]];
    final now = afterLengths[idsAfter[i]];
    if (was == null || now == null) {
      grew.add('object ${idsBefore[i]}: no length in qpdf');
      continue;
    }
    if (now > was) grew.add('object ${idsBefore[i]}: $was to $now bytes');
    final outcome = byId[idsBefore[i]];
    if (outcome != null &&
        outcome.action != PdfImageAction.kept &&
        now >= was) {
      notSmaller.add(
        'object ${idsBefore[i]}: reported ${outcome.action.name}, '
        '$was to $now bytes',
      );
    }
  }
  ctx.expect('none-larger', grew.isEmpty, grew.take(4).join('; '));
  ctx.expect(
    'reduced-are-smaller',
    notSmaller.isEmpty,
    notSmaller.take(4).join('; '),
  );
}

Future<void> _placements(Ctx ctx, Uint8List bytes) async {
  final file = ctx.output('in.pdf', bytes);
  final info = await pdfinfo(file);
  final pages = pageCount(info.out) ?? 0;
  final listed = await _list(file);
  if (listed == null) {
    ctx.expect('pdfimages-list', false, 'pdfimages could not list the file');
    return;
  }
  final ours = <int>[];
  await rewrite(ctx, bytes, (e) async {
    for (var p = 0; p < pages; p++) {
      ours.add((await e.pageImages(p)).length);
    }
  });
  final bad = <String>[];
  for (var p = 0; p < pages; p++) {
    final theirs = listed.where((r) => r.drawn && r.page == p + 1).length;
    if (ours[p] != theirs) {
      bad.add('page ${p + 1}: ${ours[p]} placements, pdfimages lists $theirs');
    }
  }
  ctx.expect('page-image-counts', bad.isEmpty, bad.take(4).join('; '));
}
