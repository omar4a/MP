import 'dart:async';
import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:firebase_messaging/firebase_messaging.dart';

import 'session_commands.dart';
import 'local_database.dart';

class NotificationService {
  NotificationService._();

  static final NotificationService instance = NotificationService._();

  final FirebaseMessaging _messaging = FirebaseMessaging.instance;
  StreamSubscription<User?>? _authSubscription;
  StreamSubscription<String>? _tokenSubscription;
  String? _activeUid;
  String? _activeToken;
  String? _activeTokenKey;
  bool _notificationsEnabled = true;
  bool _initialized = false;

  Future<void> initialize() async {
    if (_initialized) {
      return;
    }
    _initialized = true;

    await _messaging.requestPermission(alert: true, badge: true, sound: true);

    _authSubscription = FirebaseAuth.instance
        .authStateChanges()
        .listen(_handleAuthChanged);
    _tokenSubscription = _messaging.onTokenRefresh.listen(_handleTokenRefresh);

    final token = await _messaging.getToken();
    if (token != null) {
      _cacheToken(token);
      await _registerToken();
    }

    FirebaseMessaging.onMessage.listen(_handleMessage);
    FirebaseMessaging.onMessageOpenedApp.listen(_handleMessage);

    final initialMessage = await _messaging.getInitialMessage();
    if (initialMessage != null) {
      await _handleMessage(initialMessage);
    }
  }

  void dispose() {
    _authSubscription?.cancel();
    _tokenSubscription?.cancel();
  }

  String _encodeToken(String token) {
    return base64Url.encode(utf8.encode(token));
  }

  DatabaseReference _tokenRef(String uid, String tokenKey) {
    return FirebaseDatabase.instance
        .ref('users/$uid/notificationTokens/$tokenKey');
  }

  DatabaseReference _prefRef(String uid) {
    return FirebaseDatabase.instance
        .ref('users/$uid/preferences/notificationsEnabled');
  }

  void _cacheToken(String token) {
    _activeToken = token;
    _activeTokenKey = _encodeToken(token);
  }

  Future<void> _handleAuthChanged(User? user) async {
    if (user == null) {
      await _removeToken();
      _activeUid = null;
      _notificationsEnabled = true;
      return;
    }
    if (_activeUid != null && _activeUid != user.uid) {
      await _removeToken();
    }
    _activeUid = user.uid;
    _notificationsEnabled = await _readPreference(user.uid);
    await _messaging.setAutoInitEnabled(_notificationsEnabled);
    if (_notificationsEnabled) {
      await _registerToken();
    } else {
      await _removeToken();
    }
  }

  void _handleTokenRefresh(String token) {
    if (!_notificationsEnabled) {
      return;
    }
    final oldKey = _activeTokenKey;
    _cacheToken(token);
    if (_activeUid != null &&
        oldKey != null &&
        oldKey != _activeTokenKey) {
      unawaited(_tokenRef(_activeUid!, oldKey).remove());
    }
    _registerToken();
  }

  Future<void> _registerToken() async {
    if (!_notificationsEnabled) {
      return;
    }
    final uid = _activeUid ?? FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) {
      return;
    }
    if (_activeToken == null) {
      final token = await _messaging.getToken();
      if (token != null) {
        _cacheToken(token);
      }
    }
    if (_activeToken == null || _activeTokenKey == null) {
      return;
    }
    try {
      await _tokenRef(uid, _activeTokenKey!).set({
        'token': _activeToken,
        'updatedAt': ServerValue.timestamp,
      });
    } catch (_) {
      // Notification tokens are best-effort.
    }
  }

  Future<void> _removeToken() async {
    if (_activeUid == null || _activeTokenKey == null) {
      return;
    }
    try {
      await _tokenRef(_activeUid!, _activeTokenKey!).remove();
    } catch (_) {
      // Best-effort cleanup.
    }
  }

  Future<bool> _readPreference(String uid) async {
    try {
      final snapshot = await _prefRef(uid).get();
      final value = snapshot.value;
      if (value is bool) {
        return value;
      }
      if (value is num) {
        return value != 0;
      }
    } catch (_) {
      // Default to enabled.
    }
    return true;
  }

  Future<bool> getNotificationsEnabled() async {
    final uid = _activeUid ?? FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) {
      return _notificationsEnabled;
    }
    _notificationsEnabled = await _readPreference(uid);
    return _notificationsEnabled;
  }

  Future<bool> setNotificationsEnabled(bool enabled) async {
    final uid = _activeUid ?? FirebaseAuth.instance.currentUser?.uid;
    _notificationsEnabled = enabled;
    await _messaging.setAutoInitEnabled(enabled);
    if (enabled) {
      final settings =
          await _messaging.requestPermission(alert: true, badge: true, sound: true);
      final allowed = settings.authorizationStatus ==
              AuthorizationStatus.authorized ||
          settings.authorizationStatus == AuthorizationStatus.provisional;
      if (!allowed) {
        _notificationsEnabled = false;
      } else {
        await _registerToken();
      }
    } else {
      await _removeToken();
      try {
        await _messaging.deleteToken();
      } catch (_) {
        // Best-effort.
      }
      _activeToken = null;
      _activeTokenKey = null;
    }
    if (uid != null) {
      try {
        await _prefRef(uid).set(_notificationsEnabled);
      } catch (_) {
        // Best-effort.
      }
    }
    return _notificationsEnabled;
  }

  Future<void> _handleMessage(RemoteMessage message) async {
    final action = message.data['action'];
    if (action is! String || action.isEmpty) {
      return;
    }
    final targetUid = message.data['targetUid'];
    final currentUid = FirebaseAuth.instance.currentUser?.uid;
    if (targetUid is! String || targetUid.isEmpty) {
      return;
    }
    if (currentUid == null || targetUid != currentUid) {
      return;
    }
    if (action == 'schedule_start') {
      try {
        if (currentUid != null) {
          await LocalDatabase.instance.insertAlert(
            uid: currentUid,
            ts: DateTime.now().millisecondsSinceEpoch,
            type: 'schedule_start',
            title: 'Scheduled session start',
            body: 'Your scheduled session is starting. Calibration is ready.',
            source: 'push',
          );
        }
        await SessionCommands.startSession(source: 'schedule');
      } catch (_) {
        // Best-effort scheduled start.
      }
    } else if (action == 'schedule_stop') {
      try {
        if (currentUid != null) {
          await LocalDatabase.instance.insertAlert(
            uid: currentUid,
            ts: DateTime.now().millisecondsSinceEpoch,
            type: 'schedule_stop',
            title: 'Scheduled session stop',
            body: 'Your scheduled session has been stopped.',
            source: 'push',
          );
        }
        await SessionCommands.stopSession(source: 'schedule');
      } catch (_) {
        // Best-effort scheduled stop.
      }
    }
  }
}
