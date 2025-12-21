import 'package:firebase_auth_platform_interface/firebase_auth_platform_interface.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_core_platform_interface/test.dart';
import 'package:firebase_database_platform_interface/firebase_database_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'fake_firebase_auth.dart';
import 'fake_firebase_database.dart';

Future<void> setupTestFirebase({bool useDatabaseFfi = true}) async {
  setupFirebaseCoreMocks();
  FirebaseAuthPlatform.instance = FakeFirebaseAuthPlatform();
  DatabasePlatform.instance = FakeDatabasePlatform();
  if (useDatabaseFfi) {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  }
  await Firebase.initializeApp();
}
