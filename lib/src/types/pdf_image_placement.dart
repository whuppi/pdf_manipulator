import 'package:meta/meta.dart';

import 'package:pdf_manipulator/src/types/pdf_matrix.dart';
import 'package:pdf_manipulator/src/types/pdf_rect.dart';

/// An image XObject as placed on a page.
///
/// Returned by `PdfEditor.pageImages`. [name] is the resource name the
/// page's content stream draws the image by — the name `setImageBounds`
/// takes. It is unique within a page, not across pages.
@immutable
final class PdfImagePlacement {
  /// Creates a page-image descriptor.
  const PdfImagePlacement({
    required this.name,
    required this.bounds,
    required this.transform,
  });

  /// XObject resource name within the page (for example `Im1`), as the PDF
  /// spells it: byte for byte, one character per byte. A name with a byte
  /// above 0x7F shows as those bytes' characters, not as decoded text, so
  /// treat it as an identifier to hand back to the editor.
  final String name;

  /// Placement rectangle in page units (points): the lower-left corner
  /// and the drawn size. For a rotated or skewed placement this is the
  /// transform's translation and scale, not the visual envelope — read
  /// [transform] for the exact geometry.
  final PdfRect bounds;

  /// The full transform the image is drawn with.
  final PdfMatrix transform;

  @override
  bool operator ==(Object other) =>
      other is PdfImagePlacement &&
      other.name == name &&
      other.bounds == bounds &&
      other.transform == transform;

  @override
  int get hashCode => Object.hash(name, bounds, transform);

  @override
  String toString() =>
      'PdfImagePlacement($name, ${bounds.width}x${bounds.height} at '
      '(${bounds.x}, ${bounds.y}))';
}
