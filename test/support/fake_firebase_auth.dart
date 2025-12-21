import 'dart:async';

import 'package:firebase_auth_platform_interface/firebase_auth_platform_interface.dart';
import 'package:firebase_core/firebase_core.dart';

class FakeAuthStore {
  final Map<String, _FakeUserRecord> usersByEmail = {};
  final Map<String, _FakeUserRecord> usersByUid = {};
  UserPlatform? currentUser;
  int uidCounter = 0;
}

class _FakeUserRecord {
  _FakeUserRecord({
    required this.uid,
    required this.email,
    required this.password,
    this.displayName,
  });

  final String uid;
  final String email;
  String password;
  String? displayName;
}

class FakeFirebaseAuthPlatform extends FirebaseAuthPlatform {
  FakeFirebaseAuthPlatform({
    FakeAuthStore? store,
    FirebaseApp? appInstance,
  })  : _store = store ?? FakeAuthStore(),
        super(appInstance: appInstance);

  final FakeAuthStore _store;
  final StreamController<UserPlatform?> _authStateController =
      StreamController<UserPlatform?>.broadcast();
  final StreamController<UserPlatform?> _userChangesController =
      StreamController<UserPlatform?>.broadcast();
  final StreamController<UserPlatform?> _idTokenController =
      StreamController<UserPlatform?>.broadcast();
  String? _languageCode;

  FakeAuthStore get store => _store;

  void reset() {
    _store.usersByEmail.clear();
    _store.usersByUid.clear();
    _store.currentUser = null;
    _store.uidCounter = 0;
  }

  @override
  FirebaseAuthPlatform delegateFor({required FirebaseApp app}) {
    return FakeFirebaseAuthPlatform(store: _store, appInstance: app);
  }

  @override
  FirebaseAuthPlatform setInitialValues({
    PigeonUserDetails? currentUser,
    String? languageCode,
  }) {
    _languageCode = languageCode;
    if (currentUser != null) {
      _store.currentUser = FakeUserPlatform.fromDetails(
        auth: this,
        store: _store,
        details: currentUser,
      );
    }
    return this;
  }

  @override
  UserPlatform? get currentUser => _store.currentUser;

  @override
  set currentUser(UserPlatform? userPlatform) {
    _store.currentUser = userPlatform;
    _emitUserChange(userPlatform);
  }

  @override
  String? get languageCode => _languageCode;

  @override
  void sendAuthChangesEvent(String appName, UserPlatform? userPlatform) {
    _emitUserChange(userPlatform);
  }

  @override
  Stream<UserPlatform?> authStateChanges() => _authStateController.stream;

  @override
  Stream<UserPlatform?> idTokenChanges() => _idTokenController.stream;

  @override
  Stream<UserPlatform?> userChanges() => _userChangesController.stream;

  @override
  Future<UserCredentialPlatform> createUserWithEmailAndPassword(
    String email,
    String password,
  ) async {
    final normalized = email.trim().toLowerCase();
    if (!_isValidEmail(normalized)) {
      throw FirebaseAuthException(code: 'invalid-email');
    }
    if (_store.usersByEmail.containsKey(normalized)) {
      throw FirebaseAuthException(code: 'email-already-in-use');
    }
    if (password.length < 6) {
      throw FirebaseAuthException(code: 'weak-password');
    }
    final uid = 'uid_${++_store.uidCounter}';
    final record = _FakeUserRecord(
      uid: uid,
      email: normalized,
      password: password,
    );
    _store.usersByEmail[normalized] = record;
    _store.usersByUid[uid] = record;
    final user = FakeUserPlatform.fromRecord(
      auth: this,
      store: _store,
      record: record,
    );
    currentUser = user;
    return FakeUserCredentialPlatform(auth: this, user: user);
  }

  @override
  Future<UserCredentialPlatform> signInWithEmailAndPassword(
    String email,
    String password,
  ) async {
    final normalized = email.trim().toLowerCase();
    if (!_isValidEmail(normalized)) {
      throw FirebaseAuthException(code: 'invalid-email');
    }
    final record = _store.usersByEmail[normalized];
    if (record == null) {
      throw FirebaseAuthException(code: 'user-not-found');
    }
    if (record.password != password) {
      throw FirebaseAuthException(code: 'wrong-password');
    }
    final user = FakeUserPlatform.fromRecord(
      auth: this,
      store: _store,
      record: record,
    );
    currentUser = user;
    return FakeUserCredentialPlatform(auth: this, user: user);
  }

  @override
  Future<void> sendPasswordResetEmail(
    String email, [
    ActionCodeSettings? actionCodeSettings,
  ]) async {
    final normalized = email.trim().toLowerCase();
    if (!_store.usersByEmail.containsKey(normalized)) {
      throw FirebaseAuthException(code: 'user-not-found');
    }
  }

  @override
  Future<void> signOut() async {
    currentUser = null;
  }

  void _emitUserChange(UserPlatform? user) {
    _authStateController.add(user);
    _idTokenController.add(user);
    _userChangesController.add(user);
  }

  bool _isValidEmail(String email) => email.contains('@');
}

class FakeMultiFactorPlatform extends MultiFactorPlatform {
  FakeMultiFactorPlatform(super.auth);

  @override
  Future<List<MultiFactorInfo>> getEnrolledFactors() async => [];
}

class FakeUserPlatform extends UserPlatform {
  FakeUserPlatform._({
    required FirebaseAuthPlatform auth,
    required FakeAuthStore store,
    required PigeonUserInfo info,
  })  : _store = store,
        _info = info,
        super(auth, FakeMultiFactorPlatform(auth), _buildDetails(info));

  factory FakeUserPlatform.fromRecord({
    required FirebaseAuthPlatform auth,
    required FakeAuthStore store,
    required _FakeUserRecord record,
  }) {
    return FakeUserPlatform._(
      auth: auth,
      store: store,
      info: _buildUserInfo(record),
    );
  }

  factory FakeUserPlatform.fromDetails({
    required FirebaseAuthPlatform auth,
    required FakeAuthStore store,
    required PigeonUserDetails details,
  }) {
    return FakeUserPlatform._(
      auth: auth,
      store: store,
      info: details.userInfo,
    );
  }

  final FakeAuthStore _store;
  PigeonUserInfo _info;

  @override
  String get uid => _info.uid;

  @override
  String? get email => _info.email;

  @override
  String? get displayName => _info.displayName;

  @override
  bool get isAnonymous => _info.isAnonymous;

  @override
  bool get isEmailVerified => _info.isEmailVerified;

  @override
  String? get phoneNumber => _info.phoneNumber;

  @override
  String? get photoURL => _info.photoUrl;

  @override
  Future<void> updateProfile(Map<String, String?> profile) async {
    if (profile.containsKey('displayName')) {
      _info = _copyUserInfo(displayName: profile['displayName']);
      final record = _store.usersByUid[_info.uid];
      if (record != null) {
        record.displayName = _info.displayName;
      }
    }
    if (profile.containsKey('photoURL')) {
      _info = _copyUserInfo(photoUrl: profile['photoURL']);
    }
  }

  PigeonUserInfo _copyUserInfo({
    String? displayName,
    String? photoUrl,
  }) {
    return PigeonUserInfo(
      uid: _info.uid,
      email: _info.email,
      displayName: displayName ?? _info.displayName,
      photoUrl: photoUrl ?? _info.photoUrl,
      phoneNumber: _info.phoneNumber,
      isAnonymous: _info.isAnonymous,
      isEmailVerified: _info.isEmailVerified,
      providerId: _info.providerId,
      tenantId: _info.tenantId,
      refreshToken: _info.refreshToken,
      creationTimestamp: _info.creationTimestamp,
      lastSignInTimestamp: _info.lastSignInTimestamp,
    );
  }
}

class FakeUserCredentialPlatform extends UserCredentialPlatform {
  FakeUserCredentialPlatform({
    required super.auth,
    required super.user,
  });
}

PigeonUserDetails _buildDetails(PigeonUserInfo info) {
  return PigeonUserDetails(userInfo: info, providerData: const []);
}

PigeonUserInfo _buildUserInfo(_FakeUserRecord record) {
  return PigeonUserInfo(
    uid: record.uid,
    email: record.email,
    displayName: record.displayName,
    photoUrl: null,
    phoneNumber: null,
    isAnonymous: false,
    isEmailVerified: false,
    providerId: 'password',
    tenantId: null,
    refreshToken: null,
    creationTimestamp: DateTime.now().millisecondsSinceEpoch,
    lastSignInTimestamp: DateTime.now().millisecondsSinceEpoch,
  );
}
