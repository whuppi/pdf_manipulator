// The check of the receipts: a build that compiled, used a file it could not
// verify, or asked for other files than its row, fails.

@TestOn('vm')
library;

import 'package:test/test.dart';

import '../../tool/check_receipts.dart';
import '../../tool/release_table.dart';

Map<String, Object?> _ask(
  String asset, {
  String rung = 'download',
  bool verified = true,
}) => {'asset': asset, 'rung': rung, 'verified': verified};

void main() {
  test('verified downloads of the expected files pass', () {
    expect(
      receiptProblems([_ask('a'), _ask('a'), _ask('b')], {'a', 'b'}),
      isEmpty,
    );
  });

  test('every way a build can miss is named', () {
    expect(
      receiptProblems(
        [
          _ask('a', rung: 'compile', verified: false),
          _ask('b', rung: 'cache'),
          _ask('c', verified: false),
          _ask('x'),
        ],
        {'a', 'b', 'c', 'd'},
      ),
      [
        'a was answered by compile, not by a download',
        'b was answered by cache, not by a download',
        'c was downloaded without a matching hash',
        'd was never asked for',
        'x was asked for and was not expected',
      ],
    );
  });

  test('no receipt at all fails', () {
    expect(receiptProblems([], {}), ['no receipt names any ask']);
  });

  test('the union a release needs is every file with an asker', () {
    final files = askedFiles(readReleaseTable());
    expect(files, contains('ios-arm64-libpdf_manipulator_engine.dylib'));
    expect(files, contains('wasm-executor_worker.js'));
    expect(files, isNot(contains('NOTICES.txt')));
    expect(files, isNot(contains('-')));
  });
}
