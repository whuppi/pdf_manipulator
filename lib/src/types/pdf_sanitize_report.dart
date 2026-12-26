import 'package:meta/meta.dart';
import 'package:pdf_manipulator/src/types/pdf_sanitize_category.dart';

/// What one `PdfEdits.sanitize` call removed.
@immutable
final class PdfSanitizeReport {
  /// Creates a report from the engine's counts.
  PdfSanitizeReport({required Map<PdfSanitizeCategory, int> removedCounts})
    : removedCounts = Map.unmodifiable(removedCounts);

  /// Items removed per category that was asked for; 0 for a category the
  /// document had nothing of. An item is a script, a file, a holder of metadata
  /// and so on, so the counts of two categories do not compare. What a later
  /// `appendPages` brings in is cleaned too, and is not counted.
  final Map<PdfSanitizeCategory, int> removedCounts;

  /// Items removed in all.
  int get removedCount =>
      removedCounts.values.fold(0, (sum, count) => sum + count);

  @override
  bool operator ==(Object other) =>
      other is PdfSanitizeReport &&
      other.removedCounts.length == removedCounts.length &&
      removedCounts.entries.every(
        (entry) => other.removedCounts[entry.key] == entry.value,
      );

  @override
  int get hashCode => Object.hashAllUnordered([
    for (final MapEntry(:key, :value) in removedCounts.entries)
      Object.hash(key, value),
  ]);

  @override
  String toString() => 'PdfSanitizeReport($removedCounts)';
}
