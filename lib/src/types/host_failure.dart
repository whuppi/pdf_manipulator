// What a failure of the caller's own code ends an operation with: one rule for
// a source, a sink and a sink factory, wherever the library calls them.
//
// INTERNAL — used by PdfInput, the Router, the bridge and the jobs of Pdf.

import 'dart:async';

import 'package:pdf_manipulator/src/types/data_source.dart';
import 'package:pdf_manipulator/src/types/errors.dart';

/// The error a caller's source or sink threw while a job ran: the engine's
/// own answer to it says only that a read or a write failed.
typedef HostFailure = ({Object error, StackTrace stack});

/// [error] as an operation reports it: a [PdfError] as it is, anything else as
/// the cause of a [PdfIoFailed].
PdfError hostFailureError(Object error) => error is PdfError
    ? error
    : PdfIoFailed('the source or sink failed: $error', cause: error);

/// Runs [call], a call of the caller's source or sink, and throws what it
/// throws as [hostFailureError] has it.
Future<T> callingHost<T>(FutureOr<T> Function() call) async {
  try {
    return await call();
  } catch (error, stack) {
    Error.throwWithStackTrace(hostFailureError(error), stack);
  }
}

/// The length of the caller's [source], failing as [callingHost] does.
int sourceLength(DataSource source) {
  try {
    return source.length;
  } catch (error, stack) {
    Error.throwWithStackTrace(hostFailureError(error), stack);
  }
}
