// The receipt: what a build asked for and which rung of the resolver answered,
// written where the build keeps its own files. Nothing reads it in a build; a
// release check reads it to prove that each file was downloaded.

import 'dart:convert';
import 'dart:io';

import 'package:logging/logging.dart';
import 'package:pdf_manipulator/src/hook/resolver.dart';

/// The name of the receipt in a build hook's output folder, and in the build
/// folder of the setup command.
const receiptFileName = 'pdf_manipulator_receipt.json';

final _log = Logger('pdf_manipulator:receipt');

/// One resolved (or about to be compiled) asset.
typedef ReceiptAsk = ({
  String asset,
  Map<String, String> target,
  ResolveRung rung,
  bool verified,
  String? refused,
});

/// Writes [asks] into [dir], replacing the receipt of an earlier run. It only
/// observes: a folder that cannot be written never fails a build.
void writeReceipt(Directory dir, List<ReceiptAsk> asks) {
  final json = const JsonEncoder.withIndent('  ').convert({
    'asks': [
      for (final ask in asks)
        {
          'asset': ask.asset,
          ...ask.target,
          'rung': ask.rung.name,
          'verified': ask.verified,
          if (ask.refused != null) 'refused': ask.refused,
        },
    ],
  });
  try {
    dir.createSync(recursive: true);
    File('${dir.path}/$receiptFileName').writeAsStringSync('$json\n');
  } on FileSystemException catch (e) {
    _log.warning('the receipt could not be written: $e');
  }
}
