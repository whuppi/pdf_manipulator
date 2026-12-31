// What the hooks and the setup command write for the user to read.

import 'dart:io';

import 'package:logging/logging.dart';

/// Writes the warnings of this process to stderr. Without a listener the
/// `Logger` calls of the hooks and of setup are dropped, the reason a download
/// failed with them.
void writeWarningsToStderr() {
  Logger.root.onRecord.listen((record) {
    if (record.level >= Level.WARNING) {
      stderr.writeln('pdf_manipulator: ${record.message}');
    }
  });
}
