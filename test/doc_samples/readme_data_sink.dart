import 'dart:async';
import 'dart:typed_data';

// dart format off
// #region data_sink
abstract interface class DataSink {
  FutureOr<void> write(Uint8List chunk); // here's a chunk of output
  FutureOr<void> abort(Object reason); // the job failed or was cancelled: throw it all away
  FutureOr<void> close(); // let go of what you hold
}
// #endregion
// dart format on
