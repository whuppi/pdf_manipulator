import 'package:meta/meta.dart';

import 'package:pdf_manipulator/src/types/pdf_rect.dart';

/// A text search hit with position on the page.
///
/// [rects] and [bounds] are in the page's own user space, whatever its
/// `/Rotate`: the frame `redact`, `markRedaction` and the stamps take, so
/// that they can be passed to `redact` as they are. Redacting a match is
///
/// ```dart
/// for (final hit in await doc.search('secret')) {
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
  final PdfRect bounds;

  /// One rectangle for each line the match touches, from its first character
  /// on that line to its last, in the page's user space and made to be passed
  /// to `redact`.
  final List<PdfRect> rects;

  @override
  bool operator ==(Object other) =>
      other is PdfSearchHit &&
      other.text == text &&
      other.page == page &&
      other.bounds == bounds &&
      _sameRects(other.rects, rects);

  @override
  int get hashCode => Object.hash(text, page, bounds, Object.hashAll(rects));

  @override
  String toString() => 'PdfSearchHit(page $page, "$text")';
}

bool _sameRects(List<PdfRect> a, List<PdfRect> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
