import 'package:firebase_database_platform_interface/firebase_database_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:mind_metric/screens/dashboard_screen.dart';

import 'support/fake_firebase_database.dart';
import 'support/test_setup.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await setupTestFirebase();
  });

  testWidgets('renders streaming status and live metrics', (tester) async {
    final db = DatabasePlatform.instance as FakeDatabasePlatform;
    await db.store.setValue('live', {
      'updatedAt': DateTime(2025, 1, 1, 9, 30, 0).millisecondsSinceEpoch,
      'session': {'status': 'running'},
      'state': {'label': 'Focused/Alert'},
      'bands': {
        'delta': 0.111,
        'theta': 0.222,
        'alpha': 0.333,
        'beta': 0.444,
        'gamma': 0.555,
      },
    });

    await tester.pumpWidget(const MaterialApp(home: DashboardScreen()));
    await tester.pump();

    expect(find.textContaining('System Status: Streaming'), findsOneWidget);
    expect(find.text('Focused/Alert'), findsOneWidget);
    expect(find.text('0.333'), findsOneWidget);
    expect(find.text('0.444'), findsOneWidget);
  });
}
