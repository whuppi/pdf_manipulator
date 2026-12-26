import 'package:meta/meta.dart';

/// What a destructive redaction pass actually removed, so the caller can
/// assert the redaction did real work instead of trusting a silent no-op, and
/// which places outside the pages hold text it did not look at.
@immutable
final class PdfRedactionReport {
  /// Creates a report from the engine's counts.
  const PdfRedactionReport({
    required this.regionCount,
    required this.glyphsRemoved,
    required this.imagesModified,
    required this.imagesRemoved,
    required this.pathsPruned,
    required this.xobjectsSpecialized,
    required this.hasBookmarks,
    required this.hasMetadata,
    required this.hasAttachments,
    required this.hasFormValues,
  });

  /// Number of redaction regions applied.
  final int regionCount;

  /// Glyphs physically removed from content streams.
  final int glyphsRemoved;

  /// Images whose covered pixels were overwritten and re-encoded.
  final int imagesModified;

  /// Images deleted entirely because they were fully covered.
  final int imagesRemoved;

  /// Path subpaths dropped or geometry-clipped.
  final int pathsPruned;

  /// Shared XObjects, patterns or Type3 fonts cloned and specialized so the
  /// redaction did not leak into an unredacted sibling that shared them.
  final int xobjectsSpecialized;

  /// Whether the document has bookmarks. Their titles are not on a page, so a
  /// redaction leaves them, and a title may repeat removed text. No call
  /// removes bookmarks; `bookmarkRanges()` reads the titles of the top level.
  final bool hasBookmarks;

  /// Whether the document has metadata that may repeat removed text: a title,
  /// an author, a subject, keywords or an entry of the author's own, or an XMP
  /// packet, whatever it holds. The names of the programs that made the file
  /// and its dates do not count. `sanitize()` removes it.
  final bool hasMetadata;

  /// Whether the document lists attached files, whose contents a redaction
  /// does not read and which may repeat removed text. A file attached to a page
  /// by an annotation does not count. `sanitize(stripAttachments: true)`
  /// removes them.
  final bool hasAttachments;

  /// Whether a form field left in the document has a text value: a typed text
  /// or a chosen option, which may repeat removed text. A field under a
  /// redacted region went with its value; a checkbox that is on or off does not
  /// count. `sanitize()` leaves values: clear them with
  /// `PdfEditor.field(name).setValue`, or flatten the form and redact the page.
  final bool hasFormValues;

  @override
  bool operator ==(Object other) =>
      other is PdfRedactionReport &&
      other.regionCount == regionCount &&
      other.glyphsRemoved == glyphsRemoved &&
      other.imagesModified == imagesModified &&
      other.imagesRemoved == imagesRemoved &&
      other.pathsPruned == pathsPruned &&
      other.xobjectsSpecialized == xobjectsSpecialized &&
      other.hasBookmarks == hasBookmarks &&
      other.hasMetadata == hasMetadata &&
      other.hasAttachments == hasAttachments &&
      other.hasFormValues == hasFormValues;

  @override
  int get hashCode => Object.hash(
    regionCount,
    glyphsRemoved,
    imagesModified,
    imagesRemoved,
    pathsPruned,
    xobjectsSpecialized,
    hasBookmarks,
    hasMetadata,
    hasAttachments,
    hasFormValues,
  );
}
