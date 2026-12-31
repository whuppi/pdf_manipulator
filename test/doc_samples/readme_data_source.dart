import 'dart:async';
import 'dart:typed_data';

// dart format off
// #region data_source
abstract interface class DataSource {
  // how big are you?
  int get length;
  // count bytes from offset
  FutureOr<Uint8List> readAt(int offset, int count);
  // let go of what you hold
  FutureOr<void> close();
}
// #endregion
// dart format on
