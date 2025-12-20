import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:speech_to_text/speech_to_text.dart';
import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_recognition_result.dart';

import 'session_commands.dart';

class SpeechService {
  SpeechService._();

  static final SpeechService instance = SpeechService._();

  final FlutterTts _tts = FlutterTts();
  final SpeechToText _speech = SpeechToText();
  StreamSubscription<User?>? _authSub;
  Timer? _listenRestart;

  bool _initialized = false;
  bool _ttsEnabled = false;
  bool _speechEnabled = false;
  bool _speechAvailable = false;
  bool _listening = false;
  bool _speaking = false;
  String? _uid;

  String? _lastSessionStatus;
  String? _lastMentalState;
  final Map<int, String> _lastChannelStatus = {};
  int _lastStatusSpokenMs = 0;
  int _lastStateSpokenMs = 0;
  int _lastSensorSpokenMs = 0;
  int _lastCommandMs = 0;
  int _lastListenStartMs = 0;

  static const int _statusCooldownMs = 3000;
  static const int _stateCooldownMs = 5000;
  static const int _sensorCooldownMs = 4000;
  static const int _commandCooldownMs = 1500;
  static const int _minListenWindowMs = 6000;
  static const int _restartDelayMs = 2000;
  static const int _restartBackoffMs = 6000;

  Future<void> initialize() async {
    if (_initialized) {
      return;
    }
    _initialized = true;
    await _initTts();
    _authSub =
        FirebaseAuth.instance.authStateChanges().listen(_handleAuthChanged);
    final user = FirebaseAuth.instance.currentUser;
    if (user != null) {
      await _handleAuthChanged(user);
    }
  }

  void dispose() {
    _authSub?.cancel();
    _listenRestart?.cancel();
  }

  bool get ttsEnabled => _ttsEnabled;
  bool get speechCommandsEnabled => _speechEnabled;
  bool get speechCommandsAvailable => _speechAvailable;

  Future<void> _initTts() async {
    await _tts.setLanguage('en-US');
    await _tts.setSpeechRate(0.5);
    await _tts.setVolume(1.0);
    await _tts.setPitch(1.0);
    await _tts.awaitSpeakCompletion(true);
    _tts.setStartHandler(() {
      _speaking = true;
    });
    _tts.setCompletionHandler(() {
      _speaking = false;
    });
    _tts.setCancelHandler(() {
      _speaking = false;
    });
    _tts.setErrorHandler((_) {
      _speaking = false;
    });
  }

  Future<void> _handleAuthChanged(User? user) async {
    _uid = user?.uid;
    if (user == null) {
      _ttsEnabled = false;
      _speechEnabled = false;
      await _stopListening();
      return;
    }
    _ttsEnabled = await _readPref(user.uid, 'ttsEnabled', false);
    _speechEnabled = await _readPref(user.uid, 'speechCommandsEnabled', false);
    if (_speechEnabled) {
      await _startListening();
    } else {
      await _stopListening();
    }
  }

  DatabaseReference _prefRef(String uid, String key) {
    return FirebaseDatabase.instance.ref('users/$uid/preferences/$key');
  }

  Future<bool> _readPref(
    String uid,
    String key,
    bool fallback,
  ) async {
    try {
      final snapshot = await _prefRef(uid, key).get();
      final value = snapshot.value;
      if (value is bool) {
        return value;
      }
      if (value is num) {
        return value != 0;
      }
    } catch (_) {
      // Default to fallback.
    }
    return fallback;
  }

  Future<void> _writePref(String uid, String key, bool value) async {
    try {
      await _prefRef(uid, key).set(value);
    } catch (_) {
      // Best-effort preference save.
    }
  }

  Future<bool> getTtsEnabled() async {
    final uid = _uid ?? FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) {
      return _ttsEnabled;
    }
    _ttsEnabled = await _readPref(uid, 'ttsEnabled', _ttsEnabled);
    return _ttsEnabled;
  }

  Future<bool> getSpeechCommandsEnabled() async {
    final uid = _uid ?? FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) {
      return _speechEnabled;
    }
    _speechEnabled =
        await _readPref(uid, 'speechCommandsEnabled', _speechEnabled);
    return _speechEnabled;
  }

  Future<bool> setTtsEnabled(bool enabled) async {
    final wasEnabled = _ttsEnabled;
    _ttsEnabled = enabled;
    if (enabled && !wasEnabled) {
      _lastSessionStatus = null;
      _lastMentalState = null;
      _lastChannelStatus.clear();
      _lastStatusSpokenMs = 0;
      _lastStateSpokenMs = 0;
      _lastSensorSpokenMs = 0;
    }
    final uid = _uid ?? FirebaseAuth.instance.currentUser?.uid;
    if (uid != null) {
      await _writePref(uid, 'ttsEnabled', enabled);
    }
    return _ttsEnabled;
  }

  Future<bool> setSpeechCommandsEnabled(bool enabled) async {
    final uid = _uid ?? FirebaseAuth.instance.currentUser?.uid;
    if (enabled) {
      final available = await _ensureSpeechAvailable();
      if (!available) {
        _speechEnabled = false;
      } else {
        _speechEnabled = true;
        await _startListening();
      }
    } else {
      _speechEnabled = false;
      await _stopListening();
    }
    if (uid != null) {
      await _writePref(uid, 'speechCommandsEnabled', _speechEnabled);
    }
    return _speechEnabled;
  }

  Future<bool> _ensureSpeechAvailable() async {
    if (_speechAvailable) {
      return true;
    }
    try {
      _speechAvailable = await _speech.initialize(
        onStatus: _onSpeechStatus,
        onError: _onSpeechError,
        debugLogging: false,
      );
    } catch (_) {
      _speechAvailable = false;
    }
    return _speechAvailable;
  }

  Future<void> _startListening() async {
    if (_listening || _speaking) {
      return;
    }
    if (!_speechEnabled) {
      return;
    }
    final available = await _ensureSpeechAvailable();
    if (!available) {
      return;
    }
    try {
      _lastListenStartMs = DateTime.now().millisecondsSinceEpoch;
      await _speech.listen(
        onResult: _handleSpeechResult,
        listenFor: const Duration(minutes: 2),
        pauseFor: const Duration(seconds: 10),
        partialResults: true,
        listenMode: ListenMode.confirmation,
      );
      _listening = true;
    } catch (_) {
      _listening = false;
    }
  }

  Future<void> _stopListening() async {
    if (!_listening) {
      return;
    }
    try {
      await _speech.stop();
    } catch (_) {
      // Best-effort stop.
    }
    _listening = false;
  }

  void _resumeListening() {
    if (!_speechEnabled || _speaking) {
      return;
    }
    _scheduleListenRestart();
  }

  void _scheduleListenRestart() {
    _listenRestart?.cancel();
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final elapsed = nowMs - _lastListenStartMs;
    final delayMs =
        elapsed < _minListenWindowMs ? _restartBackoffMs : _restartDelayMs;
    _listenRestart = Timer(Duration(milliseconds: delayMs), () {
      if (_speechEnabled && !_speaking) {
        _startListening();
      }
    });
  }

  void _onSpeechStatus(String status) {
    if (status == 'listening') {
      _listening = true;
      return;
    }
    if (status == 'notListening' || status == 'done') {
      _listening = false;
      if (_speechEnabled && !_speaking) {
        _scheduleListenRestart();
      }
    }
  }

  void _onSpeechError(SpeechRecognitionError error) {
    _listening = false;
    if (_speechEnabled && !_speaking) {
      _scheduleListenRestart();
    }
  }

  Future<void> speak(String text, {bool interrupt = true}) async {
    if (!_ttsEnabled) {
      return;
    }
    final message = text.trim();
    if (message.isEmpty) {
      return;
    }
    if (interrupt) {
      try {
        await _tts.stop();
      } catch (_) {
        // Best-effort stop.
      }
    }
    try {
      await _tts.speak(message);
    } catch (_) {
      // Best-effort speech.
    }
  }

  void handleLiveUpdate({
    required String? sessionStatus,
    required String mentalState,
    required Map<dynamic, dynamic> electrodes,
    required int timestampMs,
  }) {
    if (!_ttsEnabled) {
      return;
    }
    final status = sessionStatus?.toLowerCase() ?? '';
    _handleStatusChange(status, timestampMs);
    if (status == 'running') {
      _handleMentalState(mentalState, timestampMs);
    }
    if (status == 'running' || status == 'calibrating') {
      _handleElectrodes(electrodes, timestampMs);
    }
  }

  void _handleStatusChange(String status, int timestampMs) {
    if (status.isEmpty) {
      return;
    }
    if (_lastSessionStatus == status) {
      return;
    }
    final elapsed = timestampMs - _lastStatusSpokenMs;
    if (elapsed < _statusCooldownMs) {
      _lastSessionStatus = status;
      return;
    }
    String? message;
    if (_lastSessionStatus == null) {
      if (status == 'running') {
        message = 'Session is running.';
      } else if (status == 'calibrating') {
        message = 'Calibration in progress.';
      } else if (status == 'stopped') {
        message = 'Session is stopped.';
      }
    } else if (status == 'calibrating') {
      message = 'Calibration starting.';
    } else if (status == 'running') {
      message = 'Session starting.';
    } else if (status == 'stopped') {
      message = 'Session stopped.';
    }
    _lastSessionStatus = status;
    if (message != null) {
      _lastStatusSpokenMs = timestampMs;
      unawaited(speak(message));
    }
  }

  void _handleMentalState(String mentalState, int timestampMs) {
    final label = mentalState.trim();
    final lower = label.toLowerCase();
    if (label.isEmpty || lower == 'unknown') {
      return;
    }
    if (_lastMentalState != null &&
        _lastMentalState!.toLowerCase() == lower) {
      return;
    }
    if (timestampMs - _lastStateSpokenMs < _stateCooldownMs) {
      _lastMentalState = label;
      return;
    }
    _lastMentalState = label;
    _lastStateSpokenMs = timestampMs;
    unawaited(speak('Mental state: $label.'));
  }

  void _handleElectrodes(Map<dynamic, dynamic> electrodes, int timestampMs) {
    final data = electrodes.containsKey('electrodes')
        ? _asMap(electrodes['electrodes'])
        : electrodes;
    if (data.isEmpty) {
      return;
    }
    if (timestampMs - _lastSensorSpokenMs < _sensorCooldownMs) {
      _updateChannelCache(data);
      return;
    }
    for (var i = 1; i <= 8; i++) {
      final entry = data['eeg$i'];
      if (entry is! Map) {
        continue;
      }
      final labelRaw = entry['label'];
      if (labelRaw is! String) {
        continue;
      }
      final label = labelRaw.trim().toLowerCase();
      if (label.isEmpty) {
        continue;
      }
      final prev = _lastChannelStatus[i];
      if (prev == label) {
        continue;
      }
      _lastChannelStatus[i] = label;
      if (label == 'bad') {
        _lastSensorSpokenMs = timestampMs;
        unawaited(speak('Sensor channel $i is bad.'));
        return;
      }
      if (label == 'good' && prev == 'bad') {
        _lastSensorSpokenMs = timestampMs;
        unawaited(speak('Sensor channel $i is back to good.'));
        return;
      }
    }
  }

  void _updateChannelCache(Map<dynamic, dynamic> electrodes) {
    for (var i = 1; i <= 8; i++) {
      final entry = electrodes['eeg$i'];
      if (entry is! Map) {
        continue;
      }
      final labelRaw = entry['label'];
      if (labelRaw is! String) {
        continue;
      }
      final label = labelRaw.trim().toLowerCase();
      if (label.isEmpty) {
        continue;
      }
      _lastChannelStatus[i] = label;
    }
  }

  Map<dynamic, dynamic> _asMap(dynamic value) {
    if (value is Map) {
      return value;
    }
    return <dynamic, dynamic>{};
  }

  void _handleSpeechResult(SpeechRecognitionResult result) {
    if (_speaking) {
      return;
    }
    if (!result.finalResult) {
      return;
    }
    final text = result.recognizedWords.trim().toLowerCase();
    if (text.isEmpty) {
      return;
    }
    unawaited(_processCommand(text));
  }

  bool _containsAny(String text, List<String> phrases) {
    for (final phrase in phrases) {
      if (text.contains(phrase)) {
        return true;
      }
    }
    return false;
  }

  Future<void> _processCommand(String text) async {
    if (!_speechEnabled) {
      return;
    }
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if (nowMs - _lastCommandMs < _commandCooldownMs) {
      return;
    }
    _lastCommandMs = nowMs;

    if (_containsAny(text, ['speech mode'])) {
      await setTtsEnabled(true);
      await setSpeechCommandsEnabled(true);
      await speak('Speech mode enabled.');
      return;
    }
    if (_containsAny(text, [
      'enable speech commands',
      'speech commands on',
      'voice commands on',
    ])) {
      final enabled = await setSpeechCommandsEnabled(true);
      if (enabled) {
        await speak('Speech commands enabled.');
      }
      return;
    }
    if (_containsAny(text, [
      'disable speech commands',
      'speech commands off',
      'voice commands off',
      'stop listening',
    ])) {
      await speak('Speech commands disabled.');
      await setSpeechCommandsEnabled(false);
      return;
    }
    if (_containsAny(text, [
      'enable tts',
      'speech on',
      'turn on speech',
      'voice on',
    ])) {
      await setTtsEnabled(true);
      await speak('Speech output enabled.');
      return;
    }
    if (_containsAny(text, [
      'disable tts',
      'speech off',
      'turn off speech',
      'mute speech',
    ])) {
      await speak('Speech output disabled.');
      await setTtsEnabled(false);
      return;
    }
    if (_containsAny(text, [
      'start session',
      'begin session',
      'start streaming',
    ])) {
      await SessionCommands.startSession(source: 'voice');
      unawaited(speak('Starting session. Calibration will begin.'));
      return;
    }
    if (_containsAny(text, [
      'stop session',
      'stop streaming',
    ])) {
      await SessionCommands.stopSession(source: 'voice');
      unawaited(speak('Stopping session.'));
      return;
    }
    if (_containsAny(text, [
      'recalibrate',
      're-calibrate',
      'start calibration',
      'calibrate',
    ])) {
      SessionCommands.openCalibration(mode: 'recalibrate', source: 'voice');
      unawaited(speak('Recalibration starting.'));
    }
  }
}
