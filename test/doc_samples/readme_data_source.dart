import 'dart:async';
import 'dart:typed_data';

// dart format off
// #region data_source
abstract interface class DataSource {
  int get length; // how big are you?
  FutureOr<Uint8List> readAt(int offset, int count); // count bytes from offset
  FutureOr<void> close(); // let go of what you hold
}
// #endregion
// dart format on
