import 'dart:async';
import 'dart:typed_data';

// dart format off
// #region data_sink
abstract interface class DataSink {
  // here's a chunk of output
  FutureOr<void> write(Uint8List chunk);
  // the job failed or was cancelled: throw it all away
  FutureOr<void> abort(Object reason);
  // let go of what you hold
  FutureOr<void> close();
}
// #endregion
// dart format on
