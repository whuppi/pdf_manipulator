import 'package:pdf_manipulator/src/types/pdf_wire.dart';

/// A kind of content that `PdfEdits.sanitize` removes.
///
/// No category removes actions that stay inside the document (a jump to a
/// page, a form reset, a change of a layer), bookmarks, form field values,
/// layers, comments, thumbnails, page labels or pages outside the page tree.
///
/// A later release may add a category: give a switch over this a `default`.
enum PdfSanitizeCategory implements PdfWire {
  /// The document information, every XMP packet, and the metadata inside
  /// embedded JPEG and JPEG 2000 images (EXIF, XMP, IPTC, comments). The
  /// pictures are not encoded again. A PDF/A file loses its mark with it.
  metadata('metadata'),

  /// Private data other programs keep in the file (`/PieceInfo`), such as an
  /// editor's own copy of a page.
  applicationData('applicationData'),

  /// Every script: JavaScript of the document, its pages, fields, annotations
  /// and 3D content, `javascript:` links, and the XFA layer of a form that also
  /// has an AcroForm, when a script stands in it.
  scripts('scripts'),

  /// Attached files: every embedded file, the ones that rich media plays
  /// included, and file attachment annotations. The data file of an electronic
  /// invoice is one.
  attachments('attachments'),

  /// Sound, movie, screen, rich media and 3D content, with the actions that
  /// play it.
  multimedia('multimedia'),

  /// Links that open a web or mail address. A link that is left with nothing to
  /// do is removed, since a viewer would still show it as a link.
  webLinks('webLinks'),

  /// Actions that open another file or a program, or send or read form data
  /// outside the document: `Launch`, `GoToR`, `GoToE`, `SubmitForm` and
  /// `ImportData`. A link that is left with nothing to do is removed. For now two
  /// rarer actions stay: a `Thread` that names another file, and a `Named` action
  /// that runs a command of the viewer.
  externalActions('externalActions');

  const PdfSanitizeCategory(this.wire);

  @override
  final String wire;
}
