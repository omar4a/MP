import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:mind_metric/screens/calibration_screen.dart';

import 'support/test_setup.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await setupTestFirebase();
  });

  testWidgets('shows first calibration step', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: CalibrationScreen()));
    await tester.pump();

    expect(find.text('Session Calibration'), findsOneWidget);
    expect(find.textContaining('Step 1 of 3'), findsOneWidget);
    expect(find.text('Click when you are ready'), findsOneWidget);
  });
}
