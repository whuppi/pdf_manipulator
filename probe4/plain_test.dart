import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'probe_beat.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a spinner draws a hundred frames', (t) async {
    await probed('control', () async {
      runApp(const MaterialApp(
          home: Center(child: CircularProgressIndicator())));
      var pumps = 0;
      while (probeFrames < 100 && pumps < 2000) {
        await t.pump(const Duration(milliseconds: 16));
        pumps++;
      }
      expect(probeFrames, greaterThanOrEqualTo(100));
      probeSay('HUNDRED');
      // The app stays up for the screenshot.
      final until = DateTime.now().add(const Duration(seconds: 40));
      while (DateTime.now().isBefore(until)) {
        await t.pump(const Duration(milliseconds: 100));
      }
    });
  }, timeout: const Timeout(Duration(minutes: 8)));
}
