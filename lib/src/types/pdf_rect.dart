import 'package:meta/meta.dart';

/// A rectangle in points (1/72 inch), y up, in the space the page is written
/// in: before `/Rotate` turns it, and from the origin its media box and crop
/// box are given in. Every box this package takes or gives is in that space.
@immutable
final class PdfRect {
  /// Creates a rectangle from its lower-left corner and its size.
  const PdfRect({
    required this.x,
    required this.y,
    required this.width,
    required this.height,
  }) : assert(width >= 0 && height >= 0, 'a rectangle has no negative size');

  /// Creates a rectangle from its four edges. [left] and [bottom] are the
  /// lower-left corner, [right] and [top] the upper-right one.
  const PdfRect.fromEdges({
    required double left,
    required double bottom,
    required double right,
    required double top,
  }) : x = left,
       y = bottom,
       width = right - left,
       height = top - bottom,
       assert(right >= left && top >= bottom, 'an edge is behind its opposite');

  /// Left edge x-coordinate.
  final double x;

  /// Bottom edge y-coordinate.
  final double y;

  /// Rectangle width.
  final double width;

  /// Rectangle height.
  final double height;

  /// Left edge x-coordinate; the same as [x].
  double get left => x;

  /// Bottom edge y-coordinate; the same as [y].
  double get bottom => y;

  /// Right edge x-coordinate.
  double get right => x + width;

  /// Top edge y-coordinate: [bottom] plus [height].
  double get top => y + height;

  @override
  bool operator ==(Object other) =>
      other is PdfRect &&
      other.x == x &&
      other.y == y &&
      other.width == width &&
      other.height == height;

  @override
  int get hashCode => Object.hash(x, y, width, height);

  @override
  String toString() => 'PdfRect($x, $y, ${width}x$height)';
}
