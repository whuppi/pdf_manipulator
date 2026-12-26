import 'package:pdf_manipulator/src/types/data_source.dart';

/// A font program: the bytes of a TrueType or OpenType file in [source].
///
/// The instance reads [source] when it needs the font, at any time from its
/// first operation until it is disposed; keep it readable until then. The
/// library never closes [source]; whoever opened it closes it, after the
/// instance is disposed.
///
/// The file has to name its face: by a PostScript name, a full name or a
/// family name. One that gives none fails the instance's first operation with
/// `PdfIoFailed`, which says which font it is.
final class PdfFont {
  /// A font read from [source].
  const PdfFont(this.source);

  /// Where the font file is read from.
  final DataSource source;
}

/// One family of fonts by style. A style left out is drawn with the nearest
/// one given.
final class PdfFontFamily {
  /// A family with its [regular] face and any of the other three.
  const PdfFontFamily({
    required this.regular,
    this.bold,
    this.italic,
    this.boldItalic,
  });

  /// The upright face at normal weight.
  final PdfFont regular;

  /// The upright bold face.
  final PdfFont? bold;

  /// The italic face at normal weight.
  final PdfFont? italic;

  /// The italic bold face.
  final PdfFont? boldItalic;
}

/// Where the faces of the standard fonts come from: Helvetica, Times and
/// Courier, and every name of their class (Arial, Times New Roman, Consolas).
sealed class PdfStandardFonts {
  const PdfStandardFonts();

  /// The faces the engine carries: twelve Liberation faces, metric-compatible
  /// with Helvetica, Times and Courier, and one for ZapfDingbats (the marks of
  /// check boxes and radio buttons).
  const factory PdfStandardFonts.bundled() = PdfBundledStandardFonts;

  /// No standard faces: only the families and fallbacks of [PdfFonts] draw,
  /// and a document that names another font gets none. Nothing bundled is used,
  /// so ZapfDingbats marks paint nothing and are reported missing.
  const factory PdfStandardFonts.none() = PdfNoStandardFonts;

  /// Your own faces for the three classes of standard font. They hold no
  /// symbols, so ZapfDingbats keeps the bundled face.
  const factory PdfStandardFonts.custom({
    required PdfFontFamily sans,
    required PdfFontFamily serif,
    required PdfFontFamily mono,
  }) = PdfCustomStandardFonts;
}

/// The bundled standard faces.
final class PdfBundledStandardFonts extends PdfStandardFonts {
  /// The bundled standard faces.
  const PdfBundledStandardFonts();

  @override
  bool operator ==(Object other) => other is PdfBundledStandardFonts;

  @override
  int get hashCode => (PdfBundledStandardFonts).hashCode;
}

/// No standard faces.
final class PdfNoStandardFonts extends PdfStandardFonts {
  /// No standard faces.
  const PdfNoStandardFonts();

  @override
  bool operator ==(Object other) => other is PdfNoStandardFonts;

  @override
  int get hashCode => (PdfNoStandardFonts).hashCode;
}

/// The caller's faces for the three classes of standard font.
final class PdfCustomStandardFonts extends PdfStandardFonts {
  /// The caller's faces.
  const PdfCustomStandardFonts({
    required this.sans,
    required this.serif,
    required this.mono,
  });

  /// The sans-serif faces (Helvetica, Arial).
  final PdfFontFamily sans;

  /// The serif faces (Times, Georgia).
  final PdfFontFamily serif;

  /// The monospaced faces (Courier, Consolas).
  final PdfFontFamily mono;

  /// Equal when both hold the same three families, the objects themselves.
  @override
  bool operator ==(Object other) =>
      other is PdfCustomStandardFonts &&
      other.sans == sans &&
      other.serif == serif &&
      other.mono == mono;

  @override
  int get hashCode => Object.hash(sans, serif, mono);
}

/// The fonts of one `Pdf` instance: what its operations draw and embed text
/// with. The machine's fonts are never read; a font that is not named here is
/// a font the document gets no face for.
///
/// ```dart
/// final pdf = Pdf(
///   config: PdfConfig(
///     fonts: PdfFonts(
///       families: {'Brand Sans': PdfFontFamily(regular: PdfFont(regularSource))},
///       fallbacks: [PdfFont(cjkSource)],
///     ),
///   ),
/// );
/// ```
final class PdfFonts {
  /// The fonts of an instance. Without arguments it holds the bundled standard
  /// faces and nothing else.
  const PdfFonts({
    this.standard = const PdfStandardFonts.bundled(),
    this.families = const {},
    this.fallbacks = const [],
  });

  /// The faces of the standard fonts.
  final PdfStandardFonts standard;

  /// Families by the name a document calls them: a document that names `Brand
  /// Sans` without embedding it is drawn with the face of this family. The
  /// match ignores case, spaces and hyphens, and a style suffix of the
  /// document's name (`BrandSans-Bold`) picks the style. A family named here
  /// wins over the standard faces for that name.
  final Map<String, PdfFontFamily> families;

  /// Faces for glyphs the face a document names does not have, in the order
  /// tried: the first whose character map covers a glyph draws it. Form
  /// values baked into a page use them the same way.
  final List<PdfFont> fallbacks;
}
