/// The `cause` of the `PdfEngineFailed` an `invalidArgument` response throws:
/// the engine refused an argument, and an op whose caller can have got it
/// wrong (a search query) turns it into a [FormatException].
final class RefusedArgument {
  /// Creates the marker.
  const RefusedArgument();
}
