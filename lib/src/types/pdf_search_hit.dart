import 'package:meta/meta.dart';

import 'package:pdf_manipulator/src/types/pdf_rect.dart';

/// A text search hit with position on the page.
///
/// [rects] and [bounds] are in the page's own user space, whatever its
/// `/Rotate`: the frame `redact`, `markRedaction` and the stamps take, so
/// that they can be passed to `redact` as they are. Redacting a match is
///
/// ```dart
/// for (final hit in (await doc.search('secret')).hits) {
///   await editor.redact(hit.page, hit.rects);
/// }
/// ```
///
/// A match in a form field's value or an annotation's text is the whole box
/// of the field or annotation, and so is a match in right-to-left or vertical
/// text.
@immutable
final class PdfSearchHit {
  /// Creates a search hit.
  const PdfSearchHit({
    required this.text,
    required this.page,
    required this.bounds,
    required this.rects,
  });

  /// The matched text.
  final String text;

  /// Zero-based page index where the match was found.
  final int page;

  /// The smallest rectangle that holds every one of [rects].
  ///
  /// It is where the page draws the text: in
  /// the page's own space, before `/Rotate` turns it, so `PdfEdits.redact` takes
  /// it as it is. It is tall and narrow for text that runs up or down the page.
  /// To draw it over a rendered page, see `PdfRenderedPage`.
  final PdfRect bounds;

  /// One rectangle for each line the match touches, from its first character
  /// on that line to its last, in the page's user space and made to be passed
  /// to `redact`. It reaches from the lowest to the highest ink of the line's
  /// fonts, so it holds the descender of a `g` and the ascender of an `l`,
  /// and at ordinary leading it does not reach the lines above and below. On
  /// lines set solid it can lose a neighbour.
  final List<PdfRect> rects;

  @override
  bool operator ==(Object other) =>
      other is PdfSearchHit &&
      other.text == text &&
      other.page == page &&
      other.bounds == bounds &&
      _sameList(other.rects, rects);

  @override
  int get hashCode => Object.hash(text, page, bounds, Object.hashAll(rects));

  @override
  String toString() => 'PdfSearchHit(page $page, "$text")';
}

/// What a search found: the hits, and whether there were more.
@immutable
final class PdfSearchResults {
  /// Creates the results of a search.
  const PdfSearchResults({required this.hits, required this.isTruncated});

  /// The hits in the order of their pages, at most as many as the search's
  /// `limit`.
  final List<PdfSearchHit> hits;

  /// The document holds at least one hit more than [hits], which the search
  /// left out: it stopped at its `limit`. Search again with a larger limit,
  /// or with `limit: null`, to get the rest.
  final bool isTruncated;

  @override
  bool operator ==(Object other) =>
      other is PdfSearchResults &&
      other.isTruncated == isTruncated &&
      _sameList(other.hits, hits);

  @override
  int get hashCode => Object.hash(isTruncated, Object.hashAll(hits));

  @override
  String toString() =>
      'PdfSearchResults(${hits.length} hits, isTruncated: $isTruncated)';
}

bool _sameList<T>(List<T> a, List<T> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
