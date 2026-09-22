import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'firebase_service.dart';

/// Service managing user authentication with Firebase Auth.
class AuthService extends ChangeNotifier {
  FirebaseAuth get _auth => FirebaseAuth.instance;

  User? _currentUser;
  User? get currentUser => _currentUser;

  AuthService() {
    if (FirebaseService.isFirebaseEnabled) {
      _auth.authStateChanges().listen((user) {
        _currentUser = user;
        notifyListeners();
      });
    }
  }

  /// Stream of user auth state changes.
  Stream<User?> get authStateChanges {
    if (FirebaseService.isFirebaseEnabled) {
      return _auth.authStateChanges();
    }
    return Stream.value(null);
  }

  /// Active user email.
  String? get currentUserEmail => _currentUser?.email;

  /// Active user UID.
  String? get currentUserUid => _currentUser?.uid;

  /// Log in with email and password.
  /// Returns null on success, or an error message on failure.
  Future<String?> login(String email, String password) async {
    if (!FirebaseService.isFirebaseEnabled) {
      return "Firebase is not configured. Please add google-services.json.";
    }
    try {
      await _auth.signInWithEmailAndPassword(email: email.trim(), password: password);
      return null;
    } on FirebaseAuthException catch (e) {
      return e.message ?? 'An error occurred during login.';
    } catch (e) {
      return e.toString();
    }
  }

  /// Sign up a new user with email and password.
  /// Returns null on success, or an error message on failure.
  Future<String?> signUp(String email, String password) async {
    if (!FirebaseService.isFirebaseEnabled) {
      return "Firebase is not configured. Please add google-services.json.";
    }
    try {
      await _auth.createUserWithEmailAndPassword(email: email.trim(), password: password);
      return null;
    } on FirebaseAuthException catch (e) {
      return e.message ?? 'An error occurred during registration.';
    } catch (e) {
      return e.toString();
    }
  }

  /// Sign out the current user.
  Future<void> logout() async {
    if (FirebaseService.isFirebaseEnabled) {
      await _auth.signOut();
    }
  }
}
