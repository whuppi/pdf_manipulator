import 'dart:convert';
import 'dart:typed_data';

import 'package:pdf_manipulator/src/types/errors.dart';
import 'package:pdf_manipulator/src/types/pdf_validation_issue.dart';
import 'package:pdf_manipulator/src/types/refused_argument.dart';

// Wire types — same values the Rust parser expects.
const _tNull = 0;
const _tI32 = 1;
const _tI64 = 2;
const _tF64 = 3;
const _tBool = 4;
const _tString = 5;
const _tBytes = 6;
const _tIntList = 7;
const _tF64List = 8;
const _tStringList = 9;
const _tMapList = 10;

/// The error kind in byte 1 of an error response. A value's [code] is its
/// wire byte, the same as Rust's `ErrorKind`, and the wire sync test
/// fails when the two differ. An unknown byte decodes as [engine].
enum WireErrorKind {
  /// Thrown as [PdfEngineFailed].
  engine(0),

  /// Thrown as [PdfEngineFailed]: the engine refused an argument the caller
  /// could not have checked, and the wire carries no finer kind.
  invalidArgument(1),

  /// Thrown as [PdfIoFailed].
  io(2),

  /// Thrown as [PdfCorrupted].
  corrupted(3),

  /// Thrown as [PdfUnsupported].
  unsupported(4),

  /// Thrown as [PdfPasswordRequired].
  passwordRequired(5),

  /// Thrown as [PdfWrongPassword].
  wrongPassword(6),

  /// Thrown as [PdfCryptoFailed].
  crypto(7),

  /// Thrown as [PdfPageOutOfRange], from the `page` and `pageCount` fields.
  pageRange(8),

  /// Thrown as [PdfIncrementalRefused].
  incrementalRefused(9),

  /// Thrown as [PdfFontMissing], from the `op`, `fontName`, `bold`, `italic`
  /// and `sampleText` fields.
  fontMissing(10),

  /// Thrown as [PdfAConversionRefused], from the `issues` field.
  pdfARefused(11),

  /// Thrown as [PdfFontNotEmbeddable], from the `op`, `fontName` and `reason`
  /// fields.
  fontNotEmbeddable(12);

  const WireErrorKind(this.code);

  /// The byte Rust writes for this kind.
  final int code;

  /// The kind written as [byte]; an unknown byte is [engine].
  static WireErrorKind fromByte(int byte) {
    for (final kind in values) {
      if (kind.code == byte) return kind;
    }
    return engine;
  }
}

/// Encodes an operation name and fields into a binary request payload.
Uint8List encodeRequest(String op, Map<String, Object?> fields) {
  final buf = BytesBuilder(copy: false);
  final opBytes = utf8.encode(op);
  buf.addByte(opBytes.length);
  buf.add(opBytes);
  final entries = fields.entries.where((e) => e.value != null).toList();
  _writeU16(buf, entries.length);
  for (final e in entries) {
    _writeField(buf, e.key, e.value!);
  }
  return buf.takeBytes();
}

/// Decodes a binary response payload into a field map.
///
/// Every engine failure is a [PdfError], thrown here so callers can
/// pattern-match it — and so it can never be mistaken for a
/// [StateError] or an [ArgumentError], which are reserved for programmer
/// errors. Status 0 carries an error kind that maps to a [PdfError]
/// subtype; status 2 throws [PdfCancelled]. Every other status returns
/// the field map.
Map<String, Object?> decodeResponse(Uint8List bytes) {
  if (bytes.isEmpty) throw const PdfEngineFailed('empty response');
  final r = _Reader(bytes);
  final status = r.u8();
  if (status == 0) {
    final byte = r.u8();
    final map = _readFields(r);
    final message = map['message'] as String? ?? '';
    final kind = WireErrorKind.fromByte(byte);
    throw switch (kind) {
      WireErrorKind.engine => PdfEngineFailed(message, cause: map['detail']),
      WireErrorKind.invalidArgument => PdfEngineFailed(
        message,
        cause: const RefusedArgument(),
      ),
      WireErrorKind.io => PdfIoFailed(message),
      WireErrorKind.corrupted => PdfCorrupted(message),
      WireErrorKind.unsupported => PdfUnsupported(message),
      WireErrorKind.passwordRequired => const PdfPasswordRequired(),
      WireErrorKind.wrongPassword => const PdfWrongPassword(),
      WireErrorKind.crypto => PdfCryptoFailed(message),
      WireErrorKind.pageRange => PdfPageOutOfRange(
        page: map['page'] as int? ?? 0,
        pageCount: map['pageCount'] as int? ?? 0,
      ),
      WireErrorKind.incrementalRefused => PdfIncrementalRefused(message),
      WireErrorKind.fontMissing => PdfFontMissing(
        message,
        op: map['op'] as String? ?? '',
        query: PdfFontQuery(
          fontName: map['fontName'] as String? ?? '',
          isBold: map['bold'] as bool? ?? false,
          isItalic: map['italic'] as bool? ?? false,
          sampleText: map['sampleText'] as String? ?? '',
        ),
      ),
      WireErrorKind.fontNotEmbeddable => PdfFontNotEmbeddable(
        message,
        op: map['op'] as String? ?? '',
        fontName: map['fontName'] as String? ?? '',
        reason: map['reason'] as String? ?? '',
      ),
      WireErrorKind.pdfARefused => PdfAConversionRefused(
        message,
        issues: [
          for (final line
              in (map['issues'] as List?)?.cast<String>() ?? const <String>[])
            PdfValidationIssue(message: line),
        ],
      ),
    };
  }
  // Status 2 = cancelled (dispose or task cancel). Thrown here so
  // every op maps it to the one typed error with zero per-op code.
  if (status == 2) {
    throw const PdfCancelled();
  }
  return _readFields(r);
}

/// Reads a field-counted block of key-value fields into a map.
Map<String, Object?> _readFields(_Reader r) {
  final fieldCount = r.u16();
  final map = <String, Object?>{};
  for (var i = 0; i < fieldCount; i++) {
    final keyLen = r.u8();
    final key = utf8.decode(r.bytes(keyLen));
    map[key] = _readValue(r);
  }
  return map;
}

void _writeField(BytesBuilder buf, String key, Object value) {
  final keyBytes = utf8.encode(key);
  buf.addByte(keyBytes.length);
  buf.add(keyBytes);
  _writeValue(buf, value);
}

void _writeValue(BytesBuilder buf, Object value) {
  switch (value) {
    case final int v:
      if (v.abs() <= 0x7FFFFFFF) {
        buf.addByte(_tI32);
        _writeI32(buf, v);
      } else {
        buf.addByte(_tI64);
        _writeI64(buf, v);
      }
    case final double v:
      buf.addByte(_tF64);
      _writeF64(buf, v);
    case final bool v:
      buf.addByte(_tBool);
      buf.addByte(v ? 1 : 0);
    case final String v:
      buf.addByte(_tString);
      final strBytes = utf8.encode(v);
      _writeU32(buf, strBytes.length);
      buf.add(strBytes);
    case final Uint8List v:
      buf.addByte(_tBytes);
      _writeU32(buf, v.length);
      buf.add(v);
    case final List<int> v:
      buf.addByte(_tIntList);
      _writeU32(buf, v.length);
      for (final n in v) {
        _writeI32(buf, n);
      }
    case final List<double> v:
      buf.addByte(_tF64List);
      _writeU32(buf, v.length);
      for (final n in v) {
        _writeF64(buf, n);
      }
    case final List<String> v:
      buf.addByte(_tStringList);
      _writeU32(buf, v.length);
      for (final s in v) {
        final sb = utf8.encode(s);
        _writeU32(buf, sb.length);
        buf.add(sb);
      }
    case final List<Uint8List> v:
      buf.addByte(_tMapList);
      _writeU32(buf, v.length);
      for (final item in v) {
        _writeU32(buf, item.length);
        buf.add(item);
      }
    case final List<Map<String, Object?>> v:
      buf.addByte(_tMapList);
      _writeU32(buf, v.length);
      for (final m in v) {
        final nested = _encodeNestedMap(m);
        _writeU32(buf, nested.length);
        buf.add(nested);
      }
    case final Map<String, Object?> v:
      final nested = _encodeNestedMap(v);
      buf.addByte(_tBytes);
      _writeU32(buf, nested.length);
      buf.add(nested);
    case final Enum v:
      throw PdfEngineFailed(
        'an enum reaches the wire only as a PdfWire name (putEnum): $v',
      );
    default:
      if (value is List) {
        if (value.every((e) => e is int)) {
          buf.addByte(_tIntList);
          _writeU32(buf, value.length);
          for (final n in value) {
            _writeI32(buf, n as int);
          }
        } else if (value.every((e) => e is Uint8List)) {
          buf.addByte(_tMapList);
          _writeU32(buf, value.length);
          for (final item in value) {
            final b = item as Uint8List;
            _writeU32(buf, b.length);
            buf.add(b);
          }
        } else if (value.every((e) => e is Map)) {
          buf.addByte(_tMapList);
          _writeU32(buf, value.length);
          for (final item in value) {
            final nested = _encodeNestedMap(item as Map<String, Object?>);
            _writeU32(buf, nested.length);
            buf.add(nested);
          }
        }
      }
  }
}

Uint8List _encodeNestedMap(Map<String, Object?> m) {
  final buf = BytesBuilder(copy: false);
  final entries = m.entries.where((e) => e.value != null).toList();
  _writeU16(buf, entries.length);
  for (final e in entries) {
    _writeField(buf, e.key, e.value!);
  }
  return buf.takeBytes();
}

Object? _readValue(_Reader r) {
  final type = r.u8();
  return switch (type) {
    _tNull => null,
    _tI32 => r.i32(),
    _tI64 => r.i64(),
    _tF64 => r.f64(),
    _tBool => r.u8() != 0,
    _tString => _readString(r),
    _tBytes => _readBytes(r),
    _tIntList => _readIntList(r),
    _tF64List => _readF64List(r),
    _tStringList => _readStringList(r),
    _tMapList => _readMapList(r),
    _ => null,
  };
}

String _readString(_Reader r) {
  final len = r.u32();
  return utf8.decode(r.bytes(len));
}

Uint8List _readBytes(_Reader r) {
  final len = r.u32();
  return r.bytesAsUint8List(len);
}

List<int> _readIntList(_Reader r) {
  final count = r.u32();
  return List.generate(count, (_) => r.i32());
}

List<double> _readF64List(_Reader r) {
  final count = r.u32();
  return List.generate(count, (_) => r.f64());
}

List<String> _readStringList(_Reader r) {
  final count = r.u32();
  return List.generate(count, (_) => _readString(r));
}

List<Map<String, Object?>> _readMapList(_Reader r) {
  final count = r.u32();
  return List.generate(count, (_) {
    final len = r.u32();
    final mapBytes = r.bytesAsUint8List(len);
    final mr = _Reader(mapBytes);
    final fieldCount = mr.u16();
    final map = <String, Object?>{};
    for (var i = 0; i < fieldCount; i++) {
      final keyLen = mr.u8();
      final key = utf8.decode(mr.bytes(keyLen));
      map[key] = _readValue(mr);
    }
    return map;
  });
}

void _writeU16(BytesBuilder buf, int v) {
  buf.addByte(v & 0xFF);
  buf.addByte((v >> 8) & 0xFF);
}

void _writeU32(BytesBuilder buf, int v) {
  buf.addByte(v & 0xFF);
  buf.addByte((v >> 8) & 0xFF);
  buf.addByte((v >> 16) & 0xFF);
  buf.addByte((v >> 24) & 0xFF);
}

void _writeI32(BytesBuilder buf, int v) {
  final bd = ByteData(4)..setInt32(0, v, Endian.little);
  buf.add(bd.buffer.asUint8List());
}

// An i64 travels as two 32-bit halves: dart2js has no 64-bit ByteData
// accessor, and JS numbers are exact to 2^53, which every count on this
// wire stays under. The arithmetic split (not bit masks, which are 32-bit
// in JS) keeps the VM and the browser reading the same bytes.
const _two32 = 4294967296;

void _writeI64(BytesBuilder buf, int v) {
  final hi = (v / _two32).floor();
  final lo = v - hi * _two32;
  final bd = ByteData(8)
    ..setUint32(0, lo, Endian.little)
    ..setInt32(4, hi, Endian.little);
  buf.add(bd.buffer.asUint8List());
}

/// Reads the i64 at [pos] the way [_writeI64] wrote it.
int readI64(ByteData bd, int pos) =>
    bd.getInt32(pos + 4, Endian.little) * _two32 +
    bd.getUint32(pos, Endian.little);

void _writeF64(BytesBuilder buf, double v) {
  final bd = ByteData(8)..setFloat64(0, v, Endian.little);
  buf.add(bd.buffer.asUint8List());
}

class _Reader {
  _Reader(this._data) : _bd = ByteData.sublistView(_data);
  final Uint8List _data;
  final ByteData _bd;
  int _pos = 0;

  int u8() => _data[_pos++];

  int u16() {
    final v = _bd.getUint16(_pos, Endian.little);
    _pos += 2;
    return v;
  }

  int u32() {
    final v = _bd.getUint32(_pos, Endian.little);
    _pos += 4;
    return v;
  }

  int i32() {
    final v = _bd.getInt32(_pos, Endian.little);
    _pos += 4;
    return v;
  }

  int i64() {
    final v = readI64(_bd, _pos);
    _pos += 8;
    return v;
  }

  double f64() {
    final v = _bd.getFloat64(_pos, Endian.little);
    _pos += 8;
    return v;
  }

  List<int> bytes(int count) {
    final slice = _data.sublist(_pos, _pos + count);
    _pos += count;
    return slice;
  }

  Uint8List bytesAsUint8List(int count) {
    final slice = Uint8List.sublistView(_data, _pos, _pos + count);
    _pos += count;
    return slice;
  }
}
