// The text section: extraction and search must say what pdftotext says about
// the same file: the same words, in the same order, and each searched word
// found as often and on the same pages.
//
// pdftotext is the witness; the authority for each convention below is a
// clause or a doc line, never the tool alone:
//
// - Words are the whitespace-separated tokens of the text, compared as a
//   multiset and in order: `PdfDocument.text` returns "the text of the pages
//   named as a string" (lib/src/ops/pdf_reads.dart), and a reader's word
//   order is the page's reading order.
// - A ligature glyph reads as its letters (`fi`, not U+FB01): ISO 32000-1
//   9.10.3 gives a ToUnicode entry that maps a ligature code to the Unicode
//   values of its letters (U+0066 U+0069 for `fi`).
// - Code 0x60 of StandardEncoding reads as U+2018, and 0x27 as U+2019: ISO
//   32000-1 Annex D.2 gives the names quoteleft (STD code 140 octal) and
//   quoteright.
// - A `/ToUnicode` CMap maps with bfchar and bfrange only: ISO 32000-1 9.10.3.
//   A notdefrange maps to a CID, never to Unicode (9.7.5.3), so the codes it
//   covers read as no text.
// - A list box shows its options, a combo box its value alone: ISO 32000-1
//   12.7.4.4 (Table 230, the Combo flag).
// - `search` reads its query as plain text, case-sensitively, unless the call
//   asks for a regular expression, no case or a whole word (the doc of
//   `search`, lib/src/ops/pdf_reads.dart). The audit counts the matches of
//   the same query in pdftotext's text with Dart's RegExp, for each mode.

import 'dart:convert';
import 'dart:typed_data';

import '../../../test/fixtures/generated/fixtures.dart';
import '../../../test/fixtures/handwritten.dart';
import '../../../test/fixtures/third_party/tp_page_prune_objstm.dart';
import '../gate.dart';
import '../support.dart';

const _table = 'tool/audit/tables/text.tsv';

final textSection = Section(
  name: 'text',
  tools: const ['pdftotext', 'pdfinfo'],
  table: _table,
  run: (r) => runCaseTable(r, _table, _cases),
);

/// Every fixture that draws text, over the shapes the text comes in: simple
/// and subset fonts, Unicode, rotated and mixed-size pages, form widgets,
/// bookmarks and a hundred pages.
final Map<String, Uint8List> _fixtures = {
  'bookmarkedPdf': bookmarkedPdf,
  'choiceFormPdf': choiceFormPdf,
  'dashTextThreePagePdf': dashTextThreePagePdf,
  'differencesPdf': differencesPdf,
  'fFormFields': fFormFields,
  'fFormFieldsDe': fFormFieldsDe,
  'fFormFieldsProps': fFormFieldsProps,
  'fHundredPage': fHundredPage,
  'fImages': fImages,
  'fImagesHires': fImagesHires,
  'fImagesJpeg': fImagesJpeg,
  'fImagesSmask': fImagesSmask,
  'fMultisize': fMultisize,
  'fOutlineChapters': fOutlineChapters,
  'fRotated': fRotated,
  'fThreePageMarkers': fThreePageMarkers,
  'fTwoPageMarkers': fTwoPageMarkers,
  'fType0Heading': fType0Heading,
  'fUnicode': fUnicode,
  'formPdfdocNamePdf': formPdfdocNamePdf,
  'imageAndFontPdf': imageAndFontPdf,
  'indirectAnnotsForm': indirectAnnotsForm,
  'leakProbePdf': leakProbePdf,
  'multiSelectAppearanceFormPdf': multiSelectAppearanceFormPdf,
  'needAppearancesFormPdf': needAppearancesFormPdf,
  'overlongValueFormPdf': overlongValueFormPdf,
  'pageMarkersFivePdf': pageMarkersFivePdf,
  'pagePrunePdf': pagePrunePdf,
  'passwordFormPdf': passwordFormPdf,
  'splitRangeCmapsPdf': splitRangeCmapsPdf,
  'splitWordsPdf': splitWordsPdf,
  'standard14TextPdf': standard14TextPdf,
  'standardEncodingQuotesPdf': standardEncodingQuotesPdf,
  'structTreePdf': structTreePdf,
  'symbolFontPdf': symbolFontPdf,
  'tpPagePruneObjStm': tpPagePruneObjStm,
  'zapfCheckFormPdf': zapfCheckFormPdf,
  'twoColumnTextPdf': twoColumnTextPdf,
  'headedTwoColumnTextPdf': headedTwoColumnTextPdf,
  'threeColumnTextPdf': threeColumnTextPdf,
};

final _cases = [
  for (final e in _fixtures.entries)
    Case('text-${e.key}', (ctx) => _text(ctx, e.value)),
];

List<String> _words(String text) =>
    text.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();

Map<String, int> _counts(List<String> words) {
  final counts = <String, int>{};
  for (final w in words) {
    counts[w] = (counts[w] ?? 0) + 1;
  }
  return counts;
}

/// The words [a] holds more often than [b] does, one entry per extra copy.
List<String> _surplus(Map<String, int> a, Map<String, int> b) => [
  for (final e in a.entries)
    for (var i = 0; i < e.value - (b[e.key] ?? 0); i++) e.key,
];

/// What a `search` call asks: the options of its modes.
typedef _Mode = ({bool regex, bool caseSensitive, bool wholeWord});

/// The four modes the audit covers: plain text (the default), a regular
/// expression, plain text without case, and a whole word.
const _modes = <String, _Mode>{
  'plain': (regex: false, caseSensitive: true, wholeWord: false),
  'regex': (regex: true, caseSensitive: true, wholeWord: false),
  'nocase': (regex: false, caseSensitive: false, wholeWord: false),
  'whole': (regex: false, caseSensitive: true, wholeWord: true),
};

/// The matches of [word] in [text] in [mode], counted with Dart's `RegExp`
/// and not with the engine's code: the plain text is escaped, a regular
/// expression is the word itself (the probe words are plain words, where the
/// syntax of Dart's `RegExp` and Rust's `regex` crate agree), and a whole
/// word asks for no letter, digit or underscore beside an edge of the word
/// that is one. `dotAll` is set because pdftotext ends a line with a newline
/// where the search text has a space, and the engine's `.` matches a space.
int _occurrences(String text, String word, _Mode mode) {
  var pattern = mode.regex ? word : RegExp.escape(word);
  if (mode.wholeWord) {
    final wordChar = RegExp(r'[\p{L}\p{N}_]', unicode: true);
    final lead = wordChar.hasMatch(String.fromCharCode(word.runes.first));
    final trail = wordChar.hasMatch(String.fromCharCode(word.runes.last));
    pattern =
        '${lead ? r'(?<![\p{L}\p{N}_])' : ''}$pattern'
        '${trail ? r'(?![\p{L}\p{N}_])' : ''}';
  }
  return RegExp(
    pattern,
    dotAll: true,
    caseSensitive: mode.caseSensitive,
    unicode: true,
  ).allMatches(text).length;
}

Future<void> _text(Ctx ctx, Uint8List bytes) async {
  final file = ctx.output('in.pdf', bytes);
  final info = await pdfinfo(file);
  final pages = pageCount(info.out) ?? 0;
  final theirs = (await pdftotext(file, encoding: utf8)).out;
  final theirWords = _words(theirs);
  final distinct = <String>[];
  for (final w in theirWords) {
    if (!distinct.contains(w)) distinct.add(w);
  }
  final probes = distinct.isEmpty
      ? <String, String>{}
      : {
          'first': distinct.first,
          'middle': distinct[distinct.length ~/ 2],
          'last': distinct.last,
        };
  final perPage = <int, String>{
    for (var p = 1; p <= pages; p++)
      p: (await pdftotext(file, page: p, encoding: utf8)).out,
  };

  late String ours;
  final hits = <String, List<int>>{};
  await ctx.pdf.read(input(bytes), (doc) async {
    ours = await doc.text();
    for (final e in probes.entries) {
      for (final m in _modes.entries) {
        final found = await doc.search(
          e.value,
          regex: m.value.regex,
          caseSensitive: m.value.caseSensitive,
          wholeWord: m.value.wholeWord,
          limit: null,
        );
        hits['${e.key}-${m.key}'] = [for (final h in found.hits) h.page + 1];
      }
    }
  });
  ctx.output('ours.txt', Uint8List.fromList(utf8.encode(ours)));
  ctx.output('pdftotext.txt', Uint8List.fromList(utf8.encode(theirs)));
  ctx.expect('pdftotext-has-text', theirWords.isNotEmpty, 'no words');

  final ourWords = _words(ours);
  final ourCounts = _counts(ourWords);
  final theirCounts = _counts(theirWords);
  final extra = _surplus(ourCounts, theirCounts);
  final missing = _surplus(theirCounts, ourCounts);
  ctx.expect(
    'words-multiset',
    extra.isEmpty && missing.isEmpty,
    'ours ${ourWords.length} words, pdftotext ${theirWords.length}; '
        'only ours: ${extra.take(10).join(' ')}; '
        'only pdftotext: ${missing.take(10).join(' ')}',
  );

  var firstDiff = -1;
  final shared = ourWords.length < theirWords.length
      ? ourWords.length
      : theirWords.length;
  for (var i = 0; i < shared; i++) {
    if (ourWords[i] != theirWords[i]) {
      firstDiff = i;
      break;
    }
  }
  if (firstDiff < 0 && ourWords.length != theirWords.length) firstDiff = shared;
  ctx.expect(
    'word-order',
    firstDiff < 0,
    firstDiff < 0
        ? ''
        : 'first difference at word $firstDiff: ours '
              '"${firstDiff < ourWords.length ? ourWords[firstDiff] : '<end>'}", '
              'pdftotext "${firstDiff < theirWords.length ? theirWords[firstDiff] : '<end>'}"',
  );

  for (final e in probes.entries) {
    final word = e.value;
    for (final m in _modes.entries) {
      final key = '${e.key}-${m.key}';
      final wantPages = <int, int>{
        for (final p in perPage.entries)
          if (_occurrences(p.value, word, m.value) > 0)
            p.key: _occurrences(p.value, word, m.value),
      };
      final gotPages = <int, int>{};
      for (final p in hits[key]!) {
        gotPages[p] = (gotPages[p] ?? 0) + 1;
      }
      final wantTotal = wantPages.values.fold(0, (a, b) => a + b);
      ctx.expect(
        'search-$key-count',
        hits[key]!.length == wantTotal,
        '"$word": ${hits[key]!.length} hits, pdftotext '
            '${_occurrences(theirs, word, m.value)} occurrences '
            '($wantTotal over the pages)',
      );
      final wantText =
          (wantPages.entries.toList()..sort((a, b) => a.key.compareTo(b.key)))
              .map((p) => '${p.key}x${p.value}')
              .join(',');
      final gotText =
          (gotPages.entries.toList()..sort((a, b) => a.key.compareTo(b.key)))
              .map((p) => '${p.key}x${p.value}')
              .join(',');
      ctx.expect(
        'search-$key-pages',
        wantText == gotText,
        '"$word": hits on pages $gotText, pdftotext finds it on $wantText',
      );
    }
  }
}
