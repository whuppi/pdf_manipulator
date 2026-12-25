import 'package:meta/meta.dart';

import 'package:pdf_manipulator/src/types/pdf_enums.dart';
import 'package:pdf_manipulator/src/types/pdf_wire.dart';

/// The kind of problem a PDF/A conversion fixed. A later release may add a
/// kind and is not a breaking release for it: give a `switch` over this a
/// default.
enum PdfAFixKind implements PdfWire {
  /// Added the XMP metadata packet the file lacked.
  xmpMetadata('xmpMetadata'),

  /// Added the PDF/A identification to the XMP metadata.
  identification('identification'),

  /// Described the PDF/UA identification in the XMP extension schema.
  extensionSchema('extensionSchema'),

  /// Embedded a font the file only named.
  font('font'),

  /// Added the output intent and its colour profile.
  outputIntent('outputIntent'),

  /// Removed JavaScript.
  javaScript('javaScript'),

  /// Removed the encryption.
  encryption('encryption'),

  /// Flattened transparency.
  transparency('transparency'),

  /// Removed embedded files.
  embeddedFiles('embeddedFiles'),

  /// Added a structure tree.
  structure('structure'),

  /// Fixed an annotation's flags or appearance.
  annotation('annotation'),

  /// Removed actions PDF/A forbids.
  actions('actions'),

  /// Rewrote the identification of another PDF/A level to the one converted to.
  identificationRewrite('identificationRewrite'),

  /// Removed or reset what a graphics rule forbids in a dictionary.
  graphics('graphics'),

  /// Completed an embedded file's specification or its association.
  fileSpecification('fileSpecification'),

  /// Left the file's bytes to a full rewrite, which writes them clean.
  fileRewrite('fileRewrite'),

  /// Added the document language.
  language('language');

  const PdfAFixKind(this.wire);

  @override
  final String wire;
}

/// One fix a PDF/A conversion made: its [kind], what was done, and the
/// clauses of the standard that the problems it cleared broke.
@immutable
final class PdfAFix {
  /// Creates a fix.
  const PdfAFix({
    required this.kind,
    required this.description,
    required this.clauses,
  });

  /// The kind of problem fixed.
  final PdfAFixKind kind;

  /// What was done, in a sentence.
  final String description;

  /// The clauses of ISO 19005 the cleared problems broke, sorted and without
  /// repeats: for example `6.1.13`. Empty when the fix cleared no problem a
  /// clause names, such as the identification a file lacked.
  final List<String> clauses;

  @override
  bool operator ==(Object other) =>
      other is PdfAFix &&
      other.kind == kind &&
      other.description == description &&
      other.clauses.length == clauses.length &&
      [
        for (var i = 0; i < clauses.length; i++) other.clauses[i] == clauses[i],
      ].every((same) => same);

  @override
  int get hashCode => Object.hash(kind, description, clauses.length);

  @override
  String toString() => 'PdfAFix(${kind.wire}: $description)';
}

/// A font the file only named, embedded as a substitute face whose glyphs were
/// scaled sideways to the widths the file states, so every line stays where it
/// was. The substitute's letter shapes are not the named font's: a narrow or a
/// black name is drawn with the upright or the bold face of its family,
/// squeezed or widened.
@immutable
final class PdfAFontSubstitution {
  /// Creates a substitution.
  const PdfAFontSubstitution({required this.font, required this.face});

  /// The font's name, as the file has it.
  final String font;

  /// The PostScript name of the substitute face.
  final String face;

  @override
  bool operator ==(Object other) =>
      other is PdfAFontSubstitution && other.font == font && other.face == face;

  @override
  int get hashCode => Object.hash(font, face);

  @override
  String toString() => 'PdfAFontSubstitution($font: $face)';
}

/// What `convertToPdfA` did to a file it now claims as PDF/A: the [level]
/// claimed, every fix made, in order, and the fonts it drew with a substitute.
///
/// A conversion that cannot claim its file throws `PdfAConversionRefused`, or
/// `PdfFontMissing` or `PdfFontNotEmbeddable` for a font, and changes nothing,
/// so there is no report for a file left unmarked: a conversion that returns
/// has claimed its file.
@immutable
final class PdfAConversionReport {
  /// Creates a report.
  const PdfAConversionReport({
    required this.level,
    required this.fixes,
    this.fontSubstitutions = const [],
  });

  /// The fonts embedded with a substitute whose glyphs were scaled to the
  /// file's widths. Empty when every font had a face of its own name and widths.
  final List<PdfAFontSubstitution> fontSubstitutions;

  /// The PDF/A level the file claims.
  final PdfALevel level;

  /// The fixes, in the order they were made. Empty for a file that was
  /// already as the level asks.
  final List<PdfAFix> fixes;

  /// How many fixes were made.
  int get fixCount => fixes.length;

  @override
  bool operator ==(Object other) =>
      other is PdfAConversionReport &&
      other.level == level &&
      other.fixes.length == fixes.length &&
      other.fontSubstitutions.length == fontSubstitutions.length &&
      [
        for (var i = 0; i < fixes.length; i++) other.fixes[i] == fixes[i],
        for (var i = 0; i < fontSubstitutions.length; i++)
          other.fontSubstitutions[i] == fontSubstitutions[i],
      ].every((same) => same);

  @override
  int get hashCode =>
      Object.hash(level, fixes.length, fontSubstitutions.length);

  @override
  String toString() =>
      'PdfAConversionReport(${level.wire}, $fixCount fixes, '
      '${fontSubstitutions.length} font substitutions)';
}
