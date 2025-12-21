import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:mind_metric/services/local_database.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final dbPath = path.join(await getDatabasesPath(), 'mind_metric.db');
    await deleteDatabase(dbPath);
  });

  test('purges old alerts and keeps recent entries', () async {
    final db = LocalDatabase.instance;
    await db.initialize();
    final now = DateTime.now().millisecondsSinceEpoch;
    final oldTs = now - 35 * 24 * 60 * 60 * 1000;

    await db.insertAlert(
      uid: 'user-1',
      ts: oldTs,
      type: 'session_start',
      title: 'Old',
      body: 'Old entry',
      source: 'test',
    );
    await db.insertAlert(
      uid: 'user-1',
      ts: now,
      type: 'session_start',
      title: 'New',
      body: 'Recent entry',
      source: 'test',
    );

    final dbPath = path.join(await getDatabasesPath(), 'mind_metric.db');
    final rawDb = await openDatabase(dbPath);
    final rows = await rawDb.query('alerts', orderBy: 'ts ASC');

    expect(rows.length, 1);
    expect(rows.first['title'], 'New');
  });
}
