import 'dart:async';

import 'package:path/path.dart' as path;
import 'package:sqflite/sqflite.dart';

class LocalDatabase {
  LocalDatabase._();

  static final LocalDatabase instance = LocalDatabase._();

  static const int _retentionDays = 30;
  static const int _purgeIntervalMs = 60 * 60 * 1000;
  Database? _db;
  int? _lastPurgeMs;

  final StreamController<void> _alertsChanged =
      StreamController<void>.broadcast();

  Stream<void> get alertsChanged => _alertsChanged.stream;

  Future<void> initialize() async {
    await _openDb();
  }

  Future<Database> _openDb() async {
    if (_db != null) {
      return _db!;
    }
    final base = await getDatabasesPath();
    final dbPath = path.join(base, 'mind_metric.db');
    _db = await openDatabase(
      dbPath,
      version: 1,
      onCreate: (db, _) async {
        await db.execute('''
          CREATE TABLE sensor_activity (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            user_id TEXT NOT NULL,
            ts INTEGER NOT NULL,
            delta REAL,
            theta REAL,
            alpha REAL,
            beta REAL,
            gamma REAL,
            mental_state TEXT,
            source TEXT
          )
        ''');
        await db.execute(
          'CREATE INDEX idx_sensor_user_ts ON sensor_activity(user_id, ts)',
        );
        await db.execute('''
          CREATE TABLE actuator_activity (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            user_id TEXT NOT NULL,
            ts INTEGER NOT NULL,
            action TEXT NOT NULL,
            source TEXT
          )
        ''');
        await db.execute(
          'CREATE INDEX idx_actuator_user_ts ON actuator_activity(user_id, ts)',
        );
        await db.execute('''
          CREATE TABLE alerts (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            user_id TEXT NOT NULL,
            ts INTEGER NOT NULL,
            type TEXT NOT NULL,
            title TEXT NOT NULL,
            body TEXT,
            source TEXT
          )
        ''');
        await db.execute(
          'CREATE INDEX idx_alerts_user_ts ON alerts(user_id, ts)',
        );
        await db.execute('''
          CREATE TABLE scheduled_tasks (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            user_id TEXT NOT NULL,
            created_at INTEGER NOT NULL,
            start_at INTEGER,
            stop_at INTEGER,
            status TEXT,
            source TEXT
          )
        ''');
        await db.execute(
          'CREATE INDEX idx_tasks_user_created ON scheduled_tasks(user_id, created_at)',
        );
      },
    );
    return _db!;
  }

  Future<void> insertSensorActivity({
    required String uid,
    required int ts,
    required double delta,
    required double theta,
    required double alpha,
    required double beta,
    required double gamma,
    required String mentalState,
    String source = 'live',
  }) async {
    final db = await _openDb();
    await db.insert('sensor_activity', {
      'user_id': uid,
      'ts': ts,
      'delta': delta,
      'theta': theta,
      'alpha': alpha,
      'beta': beta,
      'gamma': gamma,
      'mental_state': mentalState,
      'source': source,
    });
    await _purgeIfNeeded(db);
  }

  Future<void> insertActuatorActivity({
    required String uid,
    required int ts,
    required String action,
    String source = 'app',
  }) async {
    final db = await _openDb();
    await db.insert('actuator_activity', {
      'user_id': uid,
      'ts': ts,
      'action': action,
      'source': source,
    });
    await _purgeIfNeeded(db);
  }

  Future<void> insertAlert({
    required String uid,
    required int ts,
    required String type,
    required String title,
    required String body,
    String source = 'app',
  }) async {
    final db = await _openDb();
    await db.insert('alerts', {
      'user_id': uid,
      'ts': ts,
      'type': type,
      'title': title,
      'body': body,
      'source': source,
    });
    _alertsChanged.add(null);
    await _purgeIfNeeded(db);
  }

  Future<void> insertScheduledTask({
    required String uid,
    required int createdAt,
    int? startAt,
    int? stopAt,
    String status = 'scheduled',
    String source = 'app',
  }) async {
    final db = await _openDb();
    await db.insert('scheduled_tasks', {
      'user_id': uid,
      'created_at': createdAt,
      'start_at': startAt,
      'stop_at': stopAt,
      'status': status,
      'source': source,
    });
    await _purgeIfNeeded(db);
  }

  Future<List<Map<String, Object?>>> fetchAlerts({
    required String uid,
    int limit = 50,
  }) async {
    final db = await _openDb();
    return db.query(
      'alerts',
      where: 'user_id = ?',
      whereArgs: [uid],
      orderBy: 'ts DESC',
      limit: limit,
    );
  }

  Future<void> _purgeIfNeeded(Database db) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (_lastPurgeMs != null && now - _lastPurgeMs! < _purgeIntervalMs) {
      return;
    }
    final cutoff = now - _retentionDays * 24 * 60 * 60 * 1000;
    await db.delete('sensor_activity', where: 'ts < ?', whereArgs: [cutoff]);
    await db.delete('actuator_activity', where: 'ts < ?', whereArgs: [cutoff]);
    await db.delete('alerts', where: 'ts < ?', whereArgs: [cutoff]);
    await db.delete(
      'scheduled_tasks',
      where: 'created_at < ?',
      whereArgs: [cutoff],
    );
    _lastPurgeMs = now;
  }
}
