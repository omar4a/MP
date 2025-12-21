import 'package:firebase_database_platform_interface/firebase_database_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:mind_metric/screens/control_panel_screen.dart';

import 'support/fake_firebase_database.dart';
import 'support/test_setup.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await setupTestFirebase();
  });

  testWidgets('shows scheduled start and stop times', (tester) async {
    final db = DatabasePlatform.instance as FakeDatabasePlatform;
    final start = DateTime(2025, 2, 10, 8, 15);
    final stop = DateTime(2025, 2, 10, 9, 45);
    await db.store.setValue('control/schedule', {
      'startAt': start.millisecondsSinceEpoch,
      'stopAt': stop.millisecondsSinceEpoch,
    });

    await tester.pumpWidget(const MaterialApp(home: ControlPanelScreen()));
    await tester.pump();

    expect(find.text('Start: 2025-02-10 08:15'), findsOneWidget);
    expect(find.text('Stop: 2025-02-10 09:45'), findsOneWidget);
    expect(find.text('Schedule Start'), findsOneWidget);
    expect(find.text('Schedule Stop'), findsOneWidget);
  });
}
