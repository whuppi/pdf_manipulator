// CHARTER — this file alone proves the one length rule of a DataSource read: an
// answer holds exactly min(count, length - offset) bytes, and a short or long
// answer, or a throw, is the source failing.

import 'dart:typed_data';

import 'package:pdf_manipulator/pdf_manipulator.dart';
import 'package:pdf_manipulator/src/types/data_source.dart';
import 'package:test/test.dart';

/// Answers [answer] bytes to every read of a 100-byte source.
class _Source implements DataSource {
  _Source(this.answer);

  final int Function(int offset, int count) answer;

  @override
  int get length => 100;

  @override
  Uint8List readAt(int offset, int count) => Uint8List(answer(offset, count));

  @override
  void close() {}
}

void main() {
  test('an answer of exactly the bytes asked passes, to the end', () async {
    final source = _Source((o, c) => c < 100 - o ? c : 100 - o);
    expect(await readExactly(source, 0, 10), hasLength(10));
    expect(await readExactly(source, 95, 10), hasLength(5));
    expect(await readExactly(_Source((_, _) => 0), 100, 10), isEmpty);
    expect(await readExactly(_Source((_, _) => 0), 200, 10), isEmpty);
  });

  for (final (label, answer) in [
    ('short', 9),
    ('long', 11),
    ('empty before the end', 0),
  ]) {
    test('a $label answer is PdfIoFailed', () async {
      await expectLater(
        readExactly(_Source((_, _) => answer), 0, 10),
        throwsA(isA<PdfIoFailed>()),
      );
    });
  }

  test('bytes past the end are PdfIoFailed', () async {
    await expectLater(
      readExactly(_Source((_, _) => 10), 95, 10),
      throwsA(isA<PdfIoFailed>()),
    );
    await expectLater(
      readExactly(_Source((_, _) => 1), 100, 10),
      throwsA(isA<PdfIoFailed>()),
    );
  });

  test('what the source throws is PdfIoFailed', () async {
    await expectLater(
      readExactly(_Source((_, _) => throw StateError('gone')), 0, 1),
      throwsA(isA<PdfIoFailed>()),
    );
  });
}
