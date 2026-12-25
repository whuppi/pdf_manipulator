// check_receipts.dart — the receipts of a run of app builds, held to the
// release table. Every file a build asked for must have been downloaded and
// verified against its pinned hash, so a build that compiled, or used a file
// it could not verify, fails.
//
//   dart tool/check_receipts.dart --expect=<asset,asset> <dir>...
//       the builds under <dir> asked for exactly these assets
//   dart tool/check_receipts.dart --all <dir>...
//       together they asked for every file a build can ask for
//
// A receipt is pdf_manipulator_receipt.json, written by the build hook into
// its output folder and by the setup command into the app's .dart_tool. Every
// receipt under each <dir> is read, at any depth.

import 'dart:convert';
import 'dart:io';

import 'package:pdf_manipulator/src/hook/receipt.dart';

import 'release_table.dart';

/// What is wrong with [asks], the entries of the receipts, when the builds
/// should have asked for [expected].
List<String> receiptProblems(
  List<Map<String, Object?>> asks,
  Set<String> expected,
) {
  final problems = <String>[];
  if (asks.isEmpty) problems.add('no receipt names any ask');
  for (final ask in asks) {
    final asset = ask['asset'];
    if (ask['rung'] != 'download') {
      problems.add('$asset was answered by ${ask['rung']}, not by a download');
    } else if (ask['verified'] != true) {
      problems.add('$asset was downloaded without a matching hash');
    }
  }
  final asked = {for (final ask in asks) ask['asset']! as String};
  for (final asset in expected.difference(asked)) {
    problems.add('$asset was never asked for');
  }
  for (final asset in asked.difference(expected)) {
    problems.add('$asset was asked for and was not expected');
  }
  return problems;
}

/// Every entry of every receipt under [dirs].
List<Map<String, Object?>> readReceipts(List<Directory> dirs) => [
  for (final dir in dirs)
    for (final file
        in dir.listSync(recursive: true, followLinks: false).whereType<File>())
      if (file.uri.pathSegments.last == receiptFileName)
        ...((jsonDecode(file.readAsStringSync()) as Map)['asks'] as List)
            .cast<Map<String, Object?>>(),
];

void main(List<String> args) {
  Set<String>? expected;
  var all = false;
  final dirs = <Directory>[];
  for (final arg in args) {
    if (arg.startsWith('--expect=')) {
      expected = arg.substring('--expect='.length).split(',').toSet();
    } else if (arg == '--all') {
      all = true;
    } else {
      dirs.add(Directory(arg));
    }
  }
  if (dirs.isEmpty || (expected == null) == !all) {
    stderr.writeln(
      'usage: dart tool/check_receipts.dart '
      '(--expect=<assets> | --all) <dir>...',
    );
    exit(64);
  }
  final missing = dirs.where((d) => !d.existsSync()).toList();
  if (missing.isNotEmpty) {
    stderr.writeln('no such folder: ${missing.map((d) => d.path).join(', ')}');
    exit(1);
  }
  final asks = readReceipts(dirs);
  final problems = receiptProblems(
    asks,
    expected ?? askedFiles(readReleaseTable()),
  );
  if (problems.isNotEmpty) {
    stderr.writeln('::error::receipts fail:\n  ${problems.join('\n  ')}');
    exit(1);
  }
  stdout.writeln(
    'receipts: ${asks.length} asks, every one a verified download',
  );
}
