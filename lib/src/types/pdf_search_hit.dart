import 'package:meta/meta.dart';

import 'package:pdf_manipulator/src/types/pdf_rect.dart';

/// A text search hit with position on the page.
@immutable
final class PdfSearchHit {
  /// Creates a search hit.
  const PdfSearchHit({
    required this.text,
    required this.page,
    required this.bounds,
  });

  /// The matched text.
  final String text;

  /// Zero-based page index where the match was found.
  final int page;

  /// The box round the text that holds the match, where the page draws it: in
  /// the page's own space, before `/Rotate` turns it, so `PdfEdits.redact` takes
  /// it as it is. It is tall and narrow for text that runs up or down the page.
  /// To draw it over a rendered page, see `PdfRenderedPage`.
  final PdfRect bounds;

  @override
  bool operator ==(Object other) =>
      other is PdfSearchHit &&
      other.text == text &&
      other.page == page &&
      other.bounds == bounds;

  @override
  int get hashCode => Object.hash(text, page, bounds);

  @override
  String toString() => 'PdfSearchHit(page $page, "$text")';
}
