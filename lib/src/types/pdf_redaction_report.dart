import 'package:meta/meta.dart';
import 'package:pdf_manipulator/src/types/pdf_unredacted_part.dart';

/// What a destructive redaction pass actually removed, so the caller can
/// assert the redaction did real work instead of trusting a silent no-op, and
/// which parts of the document may hold text it did not look at.
@immutable
final class PdfRedactionReport {
  /// Creates a report from the engine's counts.
  PdfRedactionReport({
    required this.regionCount,
    required this.removedGlyphCount,
    required this.changedImageCount,
    required this.removedImageCount,
    required this.changedPathCount,
    required this.copiedSharedObjectCount,
    required Set<PdfUnredactedPart> unredactedParts,
  }) : unredactedParts = Set.unmodifiable(unredactedParts);

  /// Number of redaction regions applied.
  final int regionCount;

  /// Glyphs physically removed from content streams. A redaction whose boxes
  /// met no text does not fail: 0 here, where you meant to remove words, is the
  /// only sign that they missed, so check it.
  final int removedGlyphCount;

  /// Images whose covered pixels were overwritten and re-encoded.
  final int changedImageCount;

  /// Images deleted entirely because they were fully covered.
  final int removedImageCount;

  /// Path subpaths dropped or geometry-clipped.
  final int changedPathCount;

  /// Shared XObjects, patterns or Type3 fonts cloned and specialized so the
  /// redaction did not leak into an unredacted sibling that shared them.
  final int copiedSharedObjectCount;

  /// The parts of this document that the redaction did not read and that may
  /// repeat removed text; empty when it has none.
  final Set<PdfUnredactedPart> unredactedParts;

  @override
  bool operator ==(Object other) =>
      other is PdfRedactionReport &&
      other.regionCount == regionCount &&
      other.removedGlyphCount == removedGlyphCount &&
      other.changedImageCount == changedImageCount &&
      other.removedImageCount == removedImageCount &&
      other.changedPathCount == changedPathCount &&
      other.copiedSharedObjectCount == copiedSharedObjectCount &&
      other.unredactedParts.length == unredactedParts.length &&
      other.unredactedParts.containsAll(unredactedParts);

  @override
  int get hashCode => Object.hash(
    regionCount,
    removedGlyphCount,
    changedImageCount,
    removedImageCount,
    changedPathCount,
    copiedSharedObjectCount,
    Object.hashAllUnordered(unredactedParts),
  );
}
