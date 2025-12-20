import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/material.dart';

import '../services/local_database.dart';
import '../services/speech_service.dart';

class LocalAlert {
  LocalAlert({
    required this.id,
    required this.type,
    required this.title,
    required this.body,
    required this.source,
    required this.timestamp,
  });

  final int id;
  final String type;
  final String title;
  final String body;
  final String source;
  final int timestamp;

  factory LocalAlert.fromMap(Map<String, Object?> map) {
    return LocalAlert(
      id: (map['id'] as int?) ?? 0,
      type: (map['type'] as String?) ?? 'notification',
      title: (map['title'] as String?) ?? 'Notification',
      body: (map['body'] as String?) ?? '',
      source: (map['source'] as String?) ?? 'app',
      timestamp: (map['ts'] as int?) ?? 0,
    );
  }
}

class LocalDataProvider extends ChangeNotifier {
  LocalDataProvider();

  final LocalDatabase _db = LocalDatabase.instance;
  StreamSubscription<User?>? _authSub;
  StreamSubscription<void>? _alertsSub;
  StreamSubscription<DatabaseEvent>? _liveSub;

  String? _uid;
  bool _alertsLoading = false;
  List<LocalAlert> _alerts = [];

  int _lastSensorLogMs = 0;
  static const int _sensorIntervalMs = 5000;

  List<LocalAlert> get alerts => List.unmodifiable(_alerts);
  bool get alertsLoading => _alertsLoading;
  bool get hasUser => _uid != null;

  Future<void> initialize() async {
    await _db.initialize();
    _alertsSub = _db.alertsChanged.listen((_) {
      if (_uid != null) {
        _refreshAlerts();
      }
    });
    _authSub =
        FirebaseAuth.instance.authStateChanges().listen(_handleAuthChanged);
    final user = FirebaseAuth.instance.currentUser;
    if (user != null) {
      await _handleAuthChanged(user);
    }
  }

  @override
  void dispose() {
    _authSub?.cancel();
    _alertsSub?.cancel();
    _liveSub?.cancel();
    super.dispose();
  }

  Future<void> _handleAuthChanged(User? user) async {
    _uid = user?.uid;
    if (_uid == null) {
      _alerts = [];
      _liveSub?.cancel();
      notifyListeners();
      return;
    }
    await _refreshAlerts();
    _startLiveLogging();
  }

  Future<void> refreshAlerts() => _refreshAlerts();

  Future<void> _refreshAlerts() async {
    final uid = _uid;
    if (uid == null) {
      return;
    }
    _alertsLoading = true;
    notifyListeners();
    final rows = await _db.fetchAlerts(uid: uid);
    _alerts = rows.map(LocalAlert.fromMap).toList();
    _alertsLoading = false;
    notifyListeners();
  }

  void _startLiveLogging() {
    _liveSub?.cancel();
    final uid = _uid;
    if (uid == null) {
      return;
    }
    _liveSub = FirebaseDatabase.instance.ref('live').onValue.listen((event) {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final live = _asMap(event.snapshot.value);
      final session = _asMap(live['session']);
      final status = session['status'] is String
          ? (session['status'] as String).toLowerCase()
          : '';
      final state = _asMap(live['state']);
      final label = state['label'] is String
          ? state['label'] as String
          : 'Unknown';
      var electrodes = _asMap(live['electrodes']);
      if (electrodes.containsKey('electrodes')) {
        electrodes = _asMap(electrodes['electrodes']);
      }
      SpeechService.instance.handleLiveUpdate(
        sessionStatus: status,
        mentalState: label,
        electrodes: electrodes,
        timestampMs: nowMs,
      );
      if (nowMs - _lastSensorLogMs < _sensorIntervalMs) {
        return;
      }
      if (status != 'running' && status != 'calibrating') {
        return;
      }
      final bands = _asMap(live['bands']);
      if (bands.isEmpty) {
        return;
      }

      _lastSensorLogMs = nowMs;
      unawaited(
        _db.insertSensorActivity(
          uid: uid,
          ts: nowMs,
          delta: _asDouble(bands, 'delta'),
          theta: _asDouble(bands, 'theta'),
          alpha: _asDouble(bands, 'alpha'),
          beta: _asDouble(bands, 'beta'),
          gamma: _asDouble(bands, 'gamma'),
          mentalState: label,
        ),
      );
    });
  }

  Future<void> logScheduleTask({
    required int createdAt,
    int? startAt,
    int? stopAt,
    String status = 'scheduled',
    String source = 'app',
  }) async {
    final uid = _uid;
    if (uid == null) {
      return;
    }
    await _db.insertScheduledTask(
      uid: uid,
      createdAt: createdAt,
      startAt: startAt,
      stopAt: stopAt,
      status: status,
      source: source,
    );
  }

  Map<dynamic, dynamic> _asMap(dynamic value) {
    if (value is Map) {
      return value;
    }
    return <dynamic, dynamic>{};
  }

  double _asDouble(Map<dynamic, dynamic> map, String key) {
    final value = map[key];
    if (value is num) {
      return value.toDouble();
    }
    return 0.0;
  }
}
