import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_auth_platform_interface/firebase_auth_platform_interface.dart';
import 'package:firebase_database_platform_interface/firebase_database_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:provider/provider.dart';

import 'package:mind_metric/main.dart';
import 'package:mind_metric/providers/local_data_provider.dart';

import '../test/support/fake_firebase_auth.dart';
import '../test/support/fake_firebase_database.dart';
import '../test/support/test_setup.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await setupTestFirebase(useDatabaseFfi: false);
  });

  Future<void> resetState() async {
    final authPlatform = FirebaseAuthPlatform.instance as FakeFirebaseAuthPlatform;
    authPlatform.reset();
    final dbPlatform = DatabasePlatform.instance as FakeDatabasePlatform;
    dbPlatform.store.clear();
    await FirebaseAuth.instance.signOut();
  }

  Widget buildApp() {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider(
          create: (_) {
            final provider = LocalDataProvider();
            provider.initialize();
            return provider;
          },
        ),
      ],
      child: const EEGApp(initializeServices: false),
    );
  }

  Future<void> registerUser(WidgetTester tester, String email) async {
    await tester.tap(find.text('Create account'));
    await tester.pumpAndSettle();

    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), 'Test User');
    await tester.enterText(fields.at(1), email);
    await tester.enterText(fields.at(2), 'password123');
    await tester.enterText(fields.at(3), 'password123');

    await tester.tap(find.text('Register'));
    await tester.pumpAndSettle();
  }

  testWidgets('registers and starts session calibration', (tester) async {
    await resetState();
    await tester.pumpWidget(buildApp());
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();

    final email = 'user${DateTime.now().millisecondsSinceEpoch}@example.com';
    await registerUser(tester, email);

    expect(find.text('Dashboard'), findsOneWidget);

    await tester.tap(find.text('Start Session'));
    await tester.pumpAndSettle();

    expect(find.text('Session Calibration'), findsOneWidget);
  });

  testWidgets('schedules start and stop times', (tester) async {
    await resetState();
    await tester.pumpWidget(buildApp());
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();

    final email = 'user${DateTime.now().millisecondsSinceEpoch}@example.com';
    await registerUser(tester, email);
    expect(find.text('Dashboard'), findsOneWidget);

    await tester.tap(find.text('Control'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Schedule Start'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    final dbPlatform = DatabasePlatform.instance as FakeDatabasePlatform;
    final schedule = dbPlatform.store.readValue('control/schedule') as Map?;
    expect(schedule?['startAt'], isNotNull);

    await tester.tap(find.text('Schedule Stop'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    final scheduleUpdated =
        dbPlatform.store.readValue('control/schedule') as Map?;
    expect(scheduleUpdated?['stopAt'], isNotNull);
  });
}
