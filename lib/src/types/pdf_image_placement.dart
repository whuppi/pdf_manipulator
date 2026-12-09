import 'package:meta/meta.dart';

import 'package:pdf_manipulator/src/types/pdf_matrix.dart';
import 'package:pdf_manipulator/src/types/pdf_rect.dart';

/// An image XObject as placed on a page.
///
/// Returned by `PdfEditor.pageImages`. [name] is the resource name the
/// content that draws the image draws it by, and [formPath] names the forms
/// that content sits in: together they are what `setImageBounds` takes. A name
/// is unique within the content that draws it, not across pages or forms.
@immutable
final class PdfImagePlacement {
  /// Creates a page-image descriptor.
  const PdfImagePlacement({
    required this.name,
    required this.bounds,
    required this.transform,
    this.formPath = const [],
  });

  /// XObject resource name within the content that draws the image (for
  /// example `Im1`), as the PDF spells it: byte for byte, one character per
  /// byte. A name with a byte above 0x7F shows as those bytes' characters, not
  /// as decoded text, so treat it as an identifier to hand back to the editor.
  final String name;

  /// The resource names of the forms between the page and the image, outermost
  /// first: empty for an image the page's own content draws, `['Fm1']` for one
  /// that the form the page names `Fm1` draws.
  final List<String> formPath;

  /// Placement rectangle in page units (points): the lower-left corner
  /// and the drawn size, with the forms' transforms applied. For a rotated or
  /// skewed placement this is the transform's translation and scale, not the
  /// visual envelope — read [transform] for the exact geometry.
  final PdfRect bounds;

  /// The full transform the image is drawn with, in page space.
  final PdfMatrix transform;

  @override
  bool operator ==(Object other) =>
      other is PdfImagePlacement &&
      other.name == name &&
      _sameNames(other.formPath, formPath) &&
      other.bounds == bounds &&
      other.transform == transform;

  @override
  int get hashCode =>
      Object.hash(name, Object.hashAll(formPath), bounds, transform);

  @override
  String toString() =>
      'PdfImagePlacement(${[...formPath, name].join('/')}, '
      '${bounds.width}x${bounds.height} at (${bounds.x}, ${bounds.y}))';
}

bool _sameNames(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
