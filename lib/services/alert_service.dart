import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_database/firebase_database.dart';
import 'local_database.dart';

class AlertService {
  AlertService._();

  static Future<void> logAlert({
    required String type,
    required String title,
    String? body,
    String source = 'app',
  }) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      return;
    }
    final ts = DateTime.now().millisecondsSinceEpoch;
    try {
      await LocalDatabase.instance.insertAlert(
        uid: user.uid,
        ts: ts,
        type: type,
        title: title,
        body: body ?? '',
        source: source,
      );
    } catch (_) {
      // Best-effort local log.
    }
    final ref = FirebaseDatabase.instance.ref('users/${user.uid}/alerts').push();
    await ref.set({
      'type': type,
      'title': title,
      'body': body ?? '',
      'source': source,
      'createdAt': ServerValue.timestamp,
    });
  }
}
