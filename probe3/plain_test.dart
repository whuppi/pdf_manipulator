import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'probe_beat.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('PROBE control: a spinner and no package', (t) async {
    await probed('control', () async {
      runApp(const MaterialApp(
          home: Center(child: CircularProgressIndicator())));
      for (var i = 0; i < 20; i++) {
        probeSay('control pump $i');
        await t.pump(const Duration(milliseconds: 16));
      }
    });
  }, timeout: const Timeout(Duration(minutes: 8)));

}
