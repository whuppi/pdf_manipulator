import 'package:pdf_manipulator/src/types/pdf_validation_issue.dart';

/// Typed error hierarchy for PDF operations.
///
/// A [PdfError] is a runtime failure: it reaches the caller through the
/// task. A programmer mistake is an [ArgumentError] or a [StateError], thrown
/// before any I/O and outside this hierarchy. A string that does not parse (the
/// regular expression of a search) is a [FormatException], as in `dart:core`;
/// it reaches the caller through the task.
///
/// A later release may add a subtype and is not a breaking release for it. A
/// `switch` expression over this stops compiling until it has a default. A
/// `switch` statement keeps compiling and skips a subtype it does not name, so
/// give it a `default` that rethrows or reports.
///
/// ```dart
/// try {
///   final doc = await pdf.open(PdfInput(source));
/// } on PdfPasswordRequired {
///   // prompt user for password
/// } on PdfCorrupted catch (e) {
///   print('Bad PDF: ${e.message}');
/// }
/// ```
abstract final class PdfError implements Exception {
  /// Creates a PDF error with the given [message].
  const PdfError(this.message);

  /// Human-readable error description.
  final String message;

  @override
  String toString() => '$runtimeType: $message';
}

/// A file-system or network I/O error during a PDF operation.
final class PdfIoFailed extends PdfError {
  /// Creates an I/O error.
  const PdfIoFailed(super.message, {this.cause});

  /// The underlying exception, if any.
  final Object? cause;
}

/// The PDF data is structurally corrupt or unparseable.
final class PdfCorrupted extends PdfError {
  /// Creates a corruption error.
  const PdfCorrupted(super.message, {this.cause});

  /// The underlying exception, if any.
  final Object? cause;
}

/// The PDF engine encountered an internal error. A file that asks for more
/// than the engine takes is never one: that is [PdfUnsupported].
final class PdfEngineFailed extends PdfError {
  /// Creates an engine error.
  const PdfEngineFailed(super.message, {this.cause});

  /// The underlying exception, if any.
  final Object? cause;
}

/// A page index was outside the valid range.
final class PdfPageOutOfRange extends PdfError {
  /// Creates a page-range error.
  const PdfPageOutOfRange({required this.page, required this.pageCount})
    : super('Page $page out of range ($pageCount pages)');

  /// The requested page index.
  final int page;

  /// Total number of pages in the document.
  final int pageCount;
}

/// A name the operation looks up is not in the document: [kind] says what
/// was looked for (`attachment`, `image`) and [name] is the name that was
/// given.
final class PdfNotFound extends PdfError {
  /// Creates a not-found error.
  const PdfNotFound({required this.kind, required this.name})
    : super('No $kind named "$name"');

  /// What was looked for: `attachment` or `image`.
  final String kind;

  /// The name that was looked for.
  final String name;
}

/// The requested operation is not supported by this engine.
///
/// A file that asks for more than the engine takes is one of these, and the
/// message names the limit:
///
/// - a stream, object or decoded image that would expand past 1024 MiB,
///   counted as it is held: a 20,000 x 20,000 RGB page renders, extracts
///   and reduces;
/// - a JBIG2 page past the same size;
/// - objects nested past 256 levels, though such a file is valid;
/// - `q` operators nested past 65,536;
/// - a page that draws more than 100,000 times inside its forms;
/// - an xref table section of more than 1,000,000 entries, in a file the
///   engine cannot rebuild.
///
/// A file that is wrong in itself, such as a reference to itself, is
/// [PdfCorrupted].
final class PdfUnsupported extends PdfError {
  /// Creates an unsupported-operation error.
  const PdfUnsupported(super.message);
}

/// The PDF is password-protected and no password was supplied.
final class PdfPasswordRequired extends PdfError {
  /// Creates a password-required error.
  const PdfPasswordRequired() : super('PDF is password-protected');
}

/// The supplied password was incorrect.
final class PdfWrongPassword extends PdfError {
  /// Creates a wrong-password error.
  const PdfWrongPassword() : super('Incorrect password');
}

/// An encryption or decryption error.
final class PdfCryptoFailed extends PdfError {
  /// Creates a crypto error.
  const PdfCryptoFailed(super.message, {this.cause});

  /// The underlying exception, if any.
  final Object? cause;
}

/// An incremental save cannot carry the staged edits: they remove
/// content the original bytes would keep, change page content, or the
/// source is encrypted, repaired or certified against the change. Nothing
/// was written to the sink; save with `PdfSave.full()`
/// instead. Carried on the wire as error kind incrementalRefused,
/// never matched by message text.
final class PdfIncrementalRefused extends PdfError {
  /// Creates an incremental-refused error.
  const PdfIncrementalRefused(super.message);
}

/// What an operation needed a font for: the face it asked [PdfFontMissing]
/// to find, by the name the text uses, its style and the text itself.
final class PdfFontQuery {
  /// Creates a font query.
  const PdfFontQuery({
    required this.fontName,
    this.isBold = false,
    this.isItalic = false,
    this.sampleText = '',
  });

  /// The font the text names, as the file or the call spells it.
  final String fontName;

  /// Whether the text asks for a bold face.
  final bool isBold;

  /// Whether the text asks for an italic face.
  final bool isItalic;

  /// Text the face has to draw, as far as it is known: the characters the
  /// instance's fonts lack. Empty when the operation names no text.
  final String sampleText;

  @override
  bool operator ==(Object other) =>
      other is PdfFontQuery &&
      other.fontName == fontName &&
      other.isBold == isBold &&
      other.isItalic == isItalic &&
      other.sampleText == sampleText;

  @override
  int get hashCode => Object.hash(fontName, isBold, isItalic, sampleText);

  @override
  String toString() =>
      'PdfFontQuery($fontName${isBold ? ', bold' : ''}'
      '${isItalic ? ', italic' : ''})';
}

/// An operation had to draw or embed text and no face of the instance's
/// fonts supplies it. Nothing was written: the document stands as it was.
///
/// The machine's own fonts are never read, so the fix is in the instance:
/// add a family named [query]'s font, or a fallback that covers its text, to
/// `PdfConfig.fonts` and run the operation again. Carried on the wire as
/// error kind fontMissing, never matched by message text.
final class PdfFontMissing extends PdfError {
  /// Creates a missing-font error for [op].
  const PdfFontMissing(super.message, {required this.op, required this.query});

  /// The operation that needed the font, by its name (`convertToPdfA`).
  final String op;

  /// The font it needed.
  final PdfFontQuery query;
}

/// A font of the instance's `PdfConfig.fonts` may not be embedded in a file:
/// the licence flags of its face (the OS/2 `fsType` of the font) forbid
/// embedding it, or a subset of it, which the operation needs. Nothing was
/// written: the document stands as it was.
///
/// Add a font whose licence allows embedding, in the family or the fallbacks.
/// Carried on the wire as error kind fontNotEmbeddable, never matched by
/// message text.
final class PdfFontNotEmbeddable extends PdfError {
  /// Creates a not-embeddable error for [op].
  const PdfFontNotEmbeddable(
    super.message, {
    required this.op,
    required this.fontName,
    required this.reason,
  });

  /// The operation that had to embed the font, by its name (`flattenForms`).
  final String op;

  /// The font, by its family name or the name the text asks for.
  final String fontName;

  /// Which licence flag forbids embedding it.
  final String reason;
}

/// A PDF/A conversion found problems it cannot fix and wrote nothing: the
/// editor stands as it was, and a file is never marked as PDF/A that is not.
/// A font with no face is [PdfFontMissing] instead, so the app can add the
/// family. Carried on the wire as error kind pdfARefused, never matched by
/// message text.
final class PdfAConversionRefused extends PdfError {
  /// Creates a refusal that lists the problems that remain.
  const PdfAConversionRefused(super.message, {required this.issues});

  /// Each problem the conversion could not fix.
  final List<PdfValidationIssue> issues;
}

/// The operation was cancelled — its `Pdf` instance was disposed, or
/// the task itself was cancelled. Carried on the wire as response
/// status 2, never matched by message text.
final class PdfCancelled extends PdfError {
  /// Creates a cancellation error.
  const PdfCancelled() : super('Operation cancelled');
}
