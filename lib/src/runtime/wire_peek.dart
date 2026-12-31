// Minimal wire-format peeks the Router needs for routing decisions.
//
// The Router never DECODES requests or responses (that's the
// protocol codec's job) — it only peeks two facts:
//   - which op a request carries (dispose detection, diagnostics)
//   - the handleId field, if present (pinning)
//
// Wire format (must match binary_codec.rs):
//   Request:  [op_len u8][op utf8][field_count u16 LE][fields...]
//   Response: [status u8][field_count u16 LE][fields...]
//             status 0 → [kind u8][field_count u16 LE][fields...]
//   Field:    [key_len u8][key utf8][type u8][value]
//   Types:    0=null 1=i32 2=i64 3=f64 4=bool 5=string 6=bytes
//             7=int_list 8=float_list 9=string_list 10=map_list
//
// INTERNAL — used by the Router only.

import 'dart:convert';
import 'dart:typed_data';

import 'package:pdf_manipulator/src/bridge/protocol/binary_codec.dart';

/// Reads the op name from request bytes. Returns null on malformed
/// input — the engine owns parse errors, peeks never throw.
String? peekRequestOp(Uint8List request) {
  if (request.isEmpty) return null;
  final opLen = request[0];
  if (request.length < 1 + opLen) return null;
  return utf8.decode(request.sublist(1, 1 + opLen));
}

/// Reads the `handleId` i32 field from request bytes, or null.
int? peekRequestHandleId(Uint8List request) {
  if (request.isEmpty) return null;
  final opLen = request[0];
  final fieldsStart = 1 + opLen + 2;
  if (request.length < fieldsStart) return null;
  final count = ByteData.sublistView(
    request,
    1 + opLen,
    fieldsStart,
  ).getUint16(0, Endian.little);
  return _scanFieldsForHandleId(request, fieldsStart, count);
}

/// Reads the `handleId` i32 field from a SUCCESS response, or null.
/// Error responses (status 0) never carry handles.
int? peekResponseHandleId(Uint8List response) {
  if (response.length < 3 || response[0] != 1) return null;
  final count = ByteData.sublistView(
    response,
    1,
    3,
  ).getUint16(0, Endian.little);
  return _scanFieldsForHandleId(response, 3, count);
}

/// Overwrites the `handleId` i32 in a REQUEST with [newId], returning a
/// fresh buffer. The Router owns a global handle-id space (per-lane
/// engine ids collide); this swaps the caller's global id back to the
/// engine's own id before the request reaches the lane. Returns the
/// input unchanged when there is no handleId field.
Uint8List rewriteRequestHandleId(Uint8List request, int newId) {
  if (request.isEmpty) return request;
  final opLen = request[0];
  final fieldsStart = 1 + opLen + 2;
  if (request.length < fieldsStart) return request;
  final count = ByteData.sublistView(
    request,
    1 + opLen,
    fieldsStart,
  ).getUint16(0, Endian.little);
  return _rewriteHandleIdAt(request, fieldsStart, count, newId);
}

/// Overwrites the `handleId` i32 in a SUCCESS response with [newId] —
/// the engine id → Router global id swap done when a handle is created.
/// Returns the input unchanged for error responses or when no handleId
/// field is present.
Uint8List rewriteResponseHandleId(Uint8List response, int newId) {
  if (response.length < 3 || response[0] != 1) return response;
  final count = ByteData.sublistView(
    response,
    1,
    3,
  ).getUint16(0, Endian.little);
  return _rewriteHandleIdAt(response, 3, count, newId);
}

/// Copies [bytes] with the `handleId` i32 (found by scanning [count]
/// fields from [offset]) overwritten by [newId]. Returns the input
/// unchanged if no handleId field is found — never throws.
Uint8List _rewriteHandleIdAt(
  Uint8List bytes,
  int offset,
  int count,
  int newId,
) {
  final at = _handleIdValueOffset(bytes, offset, count);
  if (at == null) return bytes;
  final out = Uint8List.fromList(bytes);
  ByteData.sublistView(out, at, at + 4).setInt32(0, newId, Endian.little);
  return out;
}

/// The i32 value of the `handleId` field, scanning [count] fields from
/// [offset], or null. Null on any malformed structure — never throws.
int? _scanFieldsForHandleId(Uint8List bytes, int offset, int count) {
  final at = _handleIdValueOffset(bytes, offset, count);
  if (at == null) return null;
  return ByteData.sublistView(bytes, at, at + 4).getInt32(0, Endian.little);
}

/// Byte offset of the `handleId` i32 VALUE in [bytes], scanning [count]
/// fields from [offset]. Null if absent or malformed.
int? _handleIdValueOffset(Uint8List bytes, int offset, int count) {
  var pos = offset;
  for (var i = 0; i < count; i++) {
    if (pos + 1 > bytes.length) return null;
    final keyLen = bytes[pos];
    pos += 1;
    if (pos + keyLen + 1 > bytes.length) return null;
    final key = utf8.decode(bytes.sublist(pos, pos + keyLen));
    pos += keyLen;
    final type = bytes[pos];
    pos += 1;

    final isHandle = key == 'handleId' && type == 1;
    final valueLen = _valueLength(bytes, pos, type);
    if (valueLen == null || pos + valueLen > bytes.length) return null;
    if (isHandle) return pos;
    pos += valueLen;
  }
  return null;
}

/// Byte length of a field value at [pos], or null if unknown type /
/// truncated input.
int? _valueLength(Uint8List bytes, int pos, int type) {
  switch (type) {
    case 0:
      return 0;
    case 1:
      return 4;
    case 2:
    case 3:
      return 8;
    case 4:
      return 1;
    case 5: // string: [len u32][utf8]
    case 6: // bytes:  [len u32][raw]
      if (pos + 4 > bytes.length) return null;
      final len = ByteData.sublistView(
        bytes,
        pos,
        pos + 4,
      ).getUint32(0, Endian.little);
      return 4 + len;
    case 7: // int_list: [count u32][i32 * count]
    case 8: // float_list: [count u32][f64 * count]
      if (pos + 4 > bytes.length) return null;
      final n = ByteData.sublistView(
        bytes,
        pos,
        pos + 4,
      ).getUint32(0, Endian.little);
      return 4 + n * (type == 7 ? 4 : 8);
    case 9: // string_list: [count u32]([len u32][utf8])*
    case 10: // map_list: [count u32]([len u32][fields])*
      if (pos + 4 > bytes.length) return null;
      final view = ByteData.sublistView(bytes);
      final count = view.getUint32(pos, Endian.little);
      var at = pos + 4;
      for (var i = 0; i < count; i++) {
        if (at + 4 > bytes.length) return null;
        at += 4 + view.getUint32(at, Endian.little);
      }
      return at - pos;
    default:
      return null;
  }
}

/// Builds a cancelled response (status 2) — used by lanes to
/// complete jobs they own once the lane has ended, matching
/// `ResponseWriter::cancelled` on the Rust side.
Uint8List buildCancelledResponse() => Uint8List.fromList(const [2]);

/// Builds an error response carrying [message] — used by lanes for
/// transport-layer failures (worker init failed, pre-copy failed). [kind]
/// is the error the caller decodes it as; [detail] is the `cause` of a
/// [WireErrorKind.engine] one. Layout matches `ResponseWriter::error_kind`,
/// with the field a lane may add:
/// `[0][kind][field_count, LE][message field][detail field]`.
Uint8List buildErrorResponse(
  String message, {
  WireErrorKind kind = WireErrorKind.engine,
  String? detail,
}) {
  final out = BytesBuilder(copy: false)
    ..addByte(0)
    ..addByte(kind.code)
    ..add([detail == null ? 1 : 2, 0]); // field_count, LE
  void field(String name, String value) {
    final bytes = utf8.encode(value);
    out
      ..addByte(name.length)
      ..add(utf8.encode(name))
      ..addByte(5) // string type
      ..add(_u32le(bytes.length))
      ..add(bytes);
  }

  field('message', message);
  if (detail != null) field('detail', detail);
  return out.takeBytes();
}

Uint8List _u32le(int v) =>
    Uint8List(4)..buffer.asByteData().setUint32(0, v, Endian.little);
