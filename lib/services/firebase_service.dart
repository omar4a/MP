import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';

/// Service managing the lifecycle and initialization of the Firebase project.
class FirebaseService {
  static bool _isFirebaseEnabled = false;

  /// Returns true if Firebase Core was initialized successfully.
  static bool get isFirebaseEnabled => _isFirebaseEnabled;

  /// Asynchronously initialize Firebase Core.
  static Future<void> initialize() async {
    if (_isFirebaseEnabled) return;

    try {
      // Initialize Firebase. For Android, it reads values from the google-services.json automatically
      await Firebase.initializeApp();
      _isFirebaseEnabled = true;
      debugPrint('Firebase successfully initialized.');
    } catch (e) {
      debugPrint('Firebase initialization warning: $e');
      debugPrint('Running app in local offline/mock fallback mode.');
      _isFirebaseEnabled = false;
    }
  }
}
