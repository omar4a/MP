import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_database/firebase_database.dart';

import '../routes.dart';
import 'app_navigator.dart';
import 'alert_service.dart';
import 'local_database.dart';

class SessionCommands {
  static final DatabaseReference _sessionRef =
      FirebaseDatabase.instance.ref('control/session');
  static final DatabaseReference _historyRef =
      FirebaseDatabase.instance.ref('control/history');

  static Future<void> sendCommand(
    String command, {
    required String source,
  }) async {
    final user = FirebaseAuth.instance.currentUser;
    final payload = <String, dynamic>{
      'command': command,
      'requestedAt': ServerValue.timestamp,
      'source': source,
    };
    if (user != null) {
      payload['requestedBy'] = user.uid;
      if (user.email != null) {
        payload['requestedByEmail'] = user.email;
      }
    }
    await _sessionRef.set(payload);
    await _historyRef.push().set({
      'action': 'session_$command',
      'command': command,
      'source': source,
      'timestamp': ServerValue.timestamp,
      if (user != null) 'requestedBy': user.uid,
      if (user?.email != null) 'requestedByEmail': user?.email,
    });
    if (user != null) {
      try {
        await LocalDatabase.instance.insertActuatorActivity(
          uid: user.uid,
          ts: DateTime.now().millisecondsSinceEpoch,
          action: command,
          source: source,
        );
      } catch (_) {
        // Best-effort local log.
      }
    }
  }

  static Future<void> startSession({
    String source = 'app',
    bool navigate = true,
  }) async {
    await sendCommand('calibrate', source: source);
    if (navigate) {
      openCalibration(mode: 'start', source: source);
    }
  }

  static Future<void> stopSession({String source = 'app'}) async {
    await sendCommand('stop', source: source);
    if (source != 'schedule') {
      try {
        await AlertService.logAlert(
          type: 'session_stop',
          title: 'Session stopped',
          body: 'Streaming has been stopped.',
          source: source,
        );
      } catch (_) {
        // Best-effort alert log.
      }
    }
  }

  static void openCalibration({
    required String mode,
    String source = 'app',
  }) {
    if (AppNavigator.observer.currentRoute == Routes.calibration) {
      return;
    }
    AppNavigator.key.currentState?.pushNamed(
      Routes.calibration,
      arguments: {'mode': mode, 'source': source},
    );
  }
}
