import 'package:meta/meta.dart';

/// One problem a PDF/A or PDF/UA check found.
@immutable
final class PdfValidationIssue {
  /// Creates an issue.
  const PdfValidationIssue({required this.message, this.clause});

  /// The clause of the standard the problem breaks (`6.2.11.4.1`), or null
  /// when the engine names none.
  final String? clause;

  /// The problem, in a sentence.
  final String message;

  @override
  bool operator ==(Object other) =>
      other is PdfValidationIssue &&
      other.clause == clause &&
      other.message == message;

  @override
  int get hashCode => Object.hash(clause, message);

  @override
  String toString() => clause == null ? message : '$clause: $message';
}
