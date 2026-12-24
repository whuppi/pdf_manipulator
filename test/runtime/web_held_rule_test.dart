// Which calls web files of an older version would answer from a source their
// handle holds: the rule the web lane refuses by.

import 'package:pdf_manipulator/src/runtime/held_rule.dart';
import 'package:test/test.dart';

void main() {
  test('an editor call reads another source from two held on', () {
    for (final (held, another) in [
      (0, false),
      (1, false),
      (2, true),
      (3, true),
    ]) {
      expect(
        oldFilesReadAnother(inBuilder: false, held: held),
        another,
        reason: '$held held',
      );
    }
  });

  test('a builder call reads another source from one held on', () {
    expect(oldFilesReadAnother(inBuilder: true, held: 0), isFalse);
    expect(oldFilesReadAnother(inBuilder: true, held: 1), isTrue);
  });
}
