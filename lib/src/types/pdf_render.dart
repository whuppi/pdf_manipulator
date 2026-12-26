import 'package:meta/meta.dart';

import 'package:pdf_manipulator/src/types/pdf_rect.dart';
import 'package:pdf_manipulator/src/types/pdf_wire.dart';

/// What the bytes a render writes for a page are.
///
/// ```dart
/// const PdfRenderFormat.png();
/// ```
sealed class PdfRenderFormat implements PdfWire {
  const PdfRenderFormat._();

  /// A PNG file.
  const factory PdfRenderFormat.png() = PdfRenderPng;

  /// Raw rows: straight-alpha RGBA, four bytes a pixel, top to bottom, with
  /// no header. The page's size is in its [PdfRenderedPage].
  const factory PdfRenderFormat.rgba() = PdfRenderRgba;

  /// Every format, each once.
  static const List<PdfRenderFormat> all = [
    PdfRenderFormat.png(),
    PdfRenderFormat.rgba(),
  ];
}

/// [PdfRenderFormat.png].
final class PdfRenderPng extends PdfRenderFormat {
  /// Creates the PNG format.
  const PdfRenderPng() : super._();

  @override
  String get wire => 'png';

  @override
  bool operator ==(Object other) => other is PdfRenderPng;

  @override
  int get hashCode => (PdfRenderPng).hashCode;

  @override
  String toString() => 'PdfRenderFormat.png()';
}

/// [PdfRenderFormat.rgba].
final class PdfRenderRgba extends PdfRenderFormat {
  /// Creates the raw RGBA format.
  const PdfRenderRgba() : super._();

  @override
  String get wire => 'rgba';

  @override
  bool operator ==(Object other) => other is PdfRenderRgba;

  @override
  int get hashCode => (PdfRenderRgba).hashCode;

  @override
  String toString() => 'PdfRenderFormat.rgba()';
}

/// How large a rendered page is. Pixels appear only here, in
/// [PdfRenderedPage] and in `PdfImageInfo`.
///
/// ```dart
/// const PdfRenderSize.dpi(150);                       // the default
/// const PdfRenderSize.fit(maxWidth: 800, maxHeight: 600);
/// ```
sealed class PdfRenderSize {
  const PdfRenderSize();

  /// Renders at [dpi] dots per inch: a page 612 points wide is 612 / 72 *
  /// [dpi] pixels wide.
  const factory PdfRenderSize.dpi(int dpi) = PdfRenderDpi;

  /// Renders as large as fits inside [maxWidth] by [maxHeight] pixels,
  /// keeping the page's aspect ratio.
  const factory PdfRenderSize.fit({
    required int maxWidth,
    required int maxHeight,
  }) = PdfRenderFit;
}

/// [PdfRenderSize.dpi].
final class PdfRenderDpi extends PdfRenderSize {
  /// Creates a dots-per-inch size.
  const PdfRenderDpi(this.dpi) : assert(dpi >= 1, 'dpi must be >= 1');

  /// Dots per inch.
  final int dpi;

  @override
  bool operator ==(Object other) => other is PdfRenderDpi && other.dpi == dpi;

  @override
  int get hashCode => Object.hash(PdfRenderDpi, dpi);
}

/// [PdfRenderSize.fit].
final class PdfRenderFit extends PdfRenderSize {
  /// Creates a bounding-box size.
  const PdfRenderFit({required this.maxWidth, required this.maxHeight})
    : assert(maxWidth >= 1 && maxHeight >= 1, 'a size must be >= 1 pixel');

  /// Maximum output width in pixels.
  final int maxWidth;

  /// Maximum output height in pixels.
  final int maxHeight;

  @override
  bool operator ==(Object other) =>
      other is PdfRenderFit &&
      other.maxWidth == maxWidth &&
      other.maxHeight == maxHeight;

  @override
  int get hashCode => Object.hash(PdfRenderFit, maxWidth, maxHeight);
}

/// A font a page asked for that no program of the document drew: the name the
/// page uses, and the family of the face that drew its text instead.
///
/// The face comes from `PdfConfig.fonts`: a family you named, or one of the
/// standard faces.
///
/// [drawnWith] is null when the instance has no face for the name. The
/// render then paints nothing for that text: the page shows empty space
/// where its author wrote words, the render still succeeds, and
/// [isMissing] is the only sign of it.
@immutable
final class PdfSubstitutedFont {
  /// Creates a substituted-font entry.
  const PdfSubstitutedFont({required this.requested, this.drawnWith});

  /// The font name as the page uses it, with any subset tag.
  final String requested;

  /// The family of the face that drew the text, or `null` when none did.
  final String? drawnWith;

  /// Whether the instance has no face for [requested], so its text was not
  /// painted. To draw it, make a `Pdf` whose `PdfFonts.families` names it.
  bool get isMissing => drawnWith == null;

  @override
  bool operator ==(Object other) =>
      other is PdfSubstitutedFont &&
      other.requested == requested &&
      other.drawnWith == drawnWith;

  @override
  int get hashCode => Object.hash(requested, drawnWith);

  @override
  String toString() => drawnWith == null
      ? 'PdfSubstitutedFont($requested: no face)'
      : 'PdfSubstitutedFont($requested: $drawnWith)';
}

/// The image a render is about to write for one page: which page, and the
/// size in pixels. The render hands it to the sink factory before any pixel
/// is written; it holds only what is known by then. What the render learns
/// while it draws the page is on [PdfRenderedPage], which the render returns.
@immutable
final class PdfRenderTarget {
  /// Creates the target of one page's image.
  const PdfRenderTarget({
    required this.page,
    required this.width,
    required this.height,
  });

  /// Zero-based index of the page being rendered.
  final int page;

  /// Image width in pixels.
  final int width;

  /// Image height in pixels.
  final int height;

  @override
  bool operator ==(Object other) =>
      other is PdfRenderTarget &&
      other.page == page &&
      other.width == width &&
      other.height == height;

  @override
  int get hashCode => Object.hash(page, width, height);

  @override
  String toString() => 'PdfRenderTarget(page $page, ${width}x$height)';
}

/// One page a render wrote to its sink: which page, the size in pixels of
/// the image written, and what the render learned while it drew the page.
/// The render returns it once the page's sink is closed; the sink factory
/// gets a [PdfRenderTarget] before, which holds only what was known then.
///
/// To draw a [PdfRect] of the page over the image, take the box the page shows,
/// `box`: the part of `PdfPageInfo.cropBox` inside its media box, or the media
/// box when it has none. With `u = x - box.x`, `v = y - box.y`, and `s` the
/// pixels of a point, which is [width] divided by the width of `box`, or by its
/// height on a page turned by a quarter, a point of the page is at this pixel,
/// counted from the top left:
///
/// | `PdfPageInfo.rotation` | across | down |
/// |---|---|---|
/// | r0 | `u * s` | `(box.height - v) * s` |
/// | r90 | `v * s` | `u * s` |
/// | r180 | `(box.width - u) * s` | `v * s` |
/// | r270 | `(box.height - v) * s` | `(box.width - u) * s` |
@immutable
final class PdfRenderedPage {
  /// Creates a rendered-page descriptor.
  const PdfRenderedPage({
    required this.page,
    required this.width,
    required this.height,
    required this.substitutedFonts,
  });

  /// Zero-based index of the page that was rendered.
  final int page;

  /// Image width in pixels.
  final int width;

  /// Image height in pixels.
  final int height;

  /// The fonts the page asked for that no embedded program drew, by name,
  /// with the face that drew each. Empty when every font the page uses is
  /// embedded. An entry with [PdfSubstitutedFont.isMissing] marks text that
  /// was not painted: the render still succeeds, so this is how an app tells.
  final List<PdfSubstitutedFont> substitutedFonts;

  @override
  bool operator ==(Object other) =>
      other is PdfRenderedPage &&
      other.page == page &&
      other.width == width &&
      other.height == height &&
      other.substitutedFonts.length == substitutedFonts.length &&
      [
        for (var i = 0; i < substitutedFonts.length; i++)
          other.substitutedFonts[i] == substitutedFonts[i],
      ].every((same) => same);

  @override
  int get hashCode => Object.hash(page, width, height, substitutedFonts.length);

  @override
  String toString() => 'PdfRenderedPage(page $page, ${width}x$height)';
}
