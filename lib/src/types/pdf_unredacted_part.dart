import 'package:pdf_manipulator/src/types/pdf_wire.dart';

/// A part of a document outside the redacted pages' content that can hold text.
///
/// A later release may add a part: give a switch over this a `default`.
enum PdfUnredactedPart implements PdfWire {
  /// Bookmark titles. No call removes bookmarks; `bookmarkRanges()` reads the
  /// top level.
  bookmarks('bookmarks'),

  /// A title, author, subject, keywords, an entry of the author's own, or an
  /// XMP packet, whatever it holds. The programs that made the file and its
  /// dates do not count. `sanitize({.metadata})` removes it.
  metadata('metadata'),

  /// Files the document lists as attached, whose contents a redaction does not
  /// read. A file attached to a page by an annotation does not count.
  /// `sanitize({.attachments})` removes both.
  attachments('attachments'),

  /// A typed text or a chosen option in a form field that is left. Clear it with
  /// `PdfEditor.field(name).setValue`, or flatten the form and redact the page.
  formValues('formValues'),

  /// A page outside the page tree: a template page, which no viewer shows and no
  /// page number reaches, and which may be a copy of a redacted page. No call
  /// removes it.
  hiddenPages('hiddenPages');

  const PdfUnredactedPart(this.wire);

  @override
  final String wire;
}
