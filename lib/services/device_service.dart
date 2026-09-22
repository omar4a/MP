import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../core/constants.dart';
import '../core/models.dart';
import 'signal_quality_engine.dart';

/// Service managing the direct BrainFlow connection to the Unicorn Hybrid Black
/// via Flutter Platform Channels (MethodChannel + EventChannel).
///
/// Replaces the old WebSocket-based BridgeService.
/// The native Android layer (BrainFlowPlugin.java) handles:
/// - Bluetooth connection via BrainFlow SDK
/// - Raw/clean EEG streaming with synthetic clock (jitter correction)
/// - Band power computation (native C++ DataFilter)
class DeviceService extends ChangeNotifier {
  DeviceService();

  static const _methodChannel = MethodChannel('com.mindmetric/brainflow');
  static const _eventChannel  = EventChannel('com.mindmetric/eeg_stream');

  // ── Connection State ───────────────────────────────────────────────────────
  DeviceConnectionState _connectionState = DeviceConnectionState.disconnected;
  DeviceConnectionState get connectionState => _connectionState;

  String? _errorMessage;
  String? get errorMessage => _errorMessage;

  // ── Device Info ────────────────────────────────────────────────────────────
  bool _sessionPrepared = false;
  bool get sessionPrepared => _sessionPrepared;

  String _boardName = 'Unicorn Hybrid Black';
  String get boardName => _boardName;

  int? _sampleRate;
  String? _streamStatus;

  int? get sampleRate => _sampleRate;
  String? get streamStatus => _streamStatus;

  // ── Signal Quality ─────────────────────────────────────────────────────────
  final ContactQualityEngine _qualityEngine = ContactQualityEngine();
  List<ElectrodeStatus> _electrodeStatuses = [];
  List<ElectrodeStatus> get electrodeStatuses => _electrodeStatuses;
  EpochVote? _lastEpochVote;
  EpochVote? get lastEpochVote => _lastEpochVote;

  // Rolling full-rate (250Hz) buffer for quality analysis — 1 second per channel
  static const int _qualityWindowSamples = 250; // 1 second at 250Hz
  final List<List<double>> _qualityBuffer = [];

  // Rolling 4-second (1000 samples @ 250Hz) buffer for emotion recognition
  static const int _emotionWindowSamples = 1000;
  final List<List<double>> _emotionBuffer = [];
  List<List<double>> get emotionBuffer => _emotionBuffer;

  bool _isCalibratingASR = false;
  bool get isCalibratingASR => _isCalibratingASR;
  
  bool _isCalibrated = false;
  bool get isCalibrated => _isCalibrated;
  
  bool _isRecordingCalibration = false;
  bool get isRecordingCalibration => _isRecordingCalibration;
  
  int _calibrationProgress = 0;
  int get calibrationProgress => _calibrationProgress;
  
  final List<List<double>> _calibrationBuffer = [];
  List<List<double>> get calibrationBuffer => _calibrationBuffer;

  int get calibrationSamplesRecorded => _calibrationBuffer.isNotEmpty ? _calibrationBuffer[0].length : 0;

  int _totalSamplesStreamed = 0;
  int get totalSamplesStreamed => _totalSamplesStreamed;

  // ── Band Powers ────────────────────────────────────────────────────────────
  BandPowers _bandPowers = const BandPowers();
  BandPowers get bandPowers => _bandPowers;

  // ── Internals ──────────────────────────────────────────────────────────────
  StreamSubscription? _streamSubscription;
  DateTime? _lastMessageTime;
  DateTime? get lastMessageTime => _lastMessageTime;

  // ── Public API ─────────────────────────────────────────────────────────────

  /// Prepare the BrainFlow session (connect to the Unicorn via Bluetooth).
  Future<void> connect({String? serialPort, String? macAddress}) async {
    if (_connectionState == DeviceConnectionState.connecting) return;

    _connectionState = DeviceConnectionState.connecting;
    _errorMessage = null;
    notifyListeners();

    try {
      final result = await _methodChannel.invokeMethod<Map>('prepareSession', {
        if (serialPort != null) 'serialPort': serialPort,
        if (macAddress != null) 'macAddress': macAddress,
      });

      if (result != null) {
        _sessionPrepared = result['prepared'] == true;
        _sampleRate = result['sampleRate'] as int?;
        _boardName = (result['boardName'] as String?) ?? 'Unicorn Hybrid Black';
      }

      _connectionState = DeviceConnectionState.connected;

      // Start listening to the EventChannel for EEG data
      _startListening();

      notifyListeners();
    } on PlatformException catch (e) {
      _connectionState = DeviceConnectionState.error;
      _errorMessage = e.message ?? 'Connection failed';
      notifyListeners();
    }
  }

  /// Start the EEG data stream.
  Future<void> startStream() async {
    if (_connectionState != DeviceConnectionState.connected) return;

    try {
      await _methodChannel.invokeMethod('startStream');
      _streamStatus = 'streaming';
      notifyListeners();
    } on PlatformException catch (e) {
      _errorMessage = e.message;
      notifyListeners();
    }
  }

  /// Stop the EEG data stream.
  Future<void> stopStream() async {
    try {
      await _methodChannel.invokeMethod('stopStream');
      _streamStatus = 'stopped';
      notifyListeners();
    } on PlatformException catch (e) {
      _errorMessage = e.message;
      notifyListeners();
    }
  }

  /// Start gathering data for ASR Calibration
  void setRecordingCalibration(bool isRecording) {
    if (_connectionState != DeviceConnectionState.connected || _streamStatus != 'streaming') return;
    
    _isRecordingCalibration = isRecording;
    if (isRecording && _calibrationBuffer.isEmpty) {
      _ensureBufferSize(kChannelCount, _calibrationBuffer);
    }
    notifyListeners();
  }
  
  void clearCalibration() {
    for (var ch in _calibrationBuffer) {
      ch.clear();
    }
    _calibrationProgress = 0;
    notifyListeners();
  }

  void finishCalibration() {
    _isRecordingCalibration = false;
    _isCalibratingASR = false;
    _isCalibrated = true;
    calibrateASR(_calibrationBuffer);
    _saveCalibrationData(_calibrationBuffer);
  }

  Future<void> _saveCalibrationData(List<List<double>> data) async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final file = File('${dir.path}/asr_calibration.csv');
      final sb = StringBuffer();
      // Write basic CSV of the first 50 samples for sanity check or entire file
      for (int i = 0; i < data[0].length; i++) {
        List<String> row = [];
        for (int ch = 0; ch < data.length; ch++) {
          row.add(data[ch][i].toStringAsFixed(4));
        }
        sb.writeln(row.join(','));
      }
      await file.writeAsString(sb.toString());
    } catch (e) {
      debugPrint('Failed to save calib data: $e');
    }
  }

  Future<void> loadCalibrationData() async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final file = File('${dir.path}/asr_calibration.csv');
      if (await file.exists()) {
        final lines = await file.readAsLines();
        if (lines.isNotEmpty) {
          final firstLine = lines.first.split(',');
          final int numChannels = firstLine.length;
          
          List<List<double>> loadedData = List.generate(numChannels, (_) => []);
          for (final line in lines) {
            final parts = line.split(',');
            if (parts.length == numChannels) {
              for (int ch = 0; ch < numChannels; ch++) {
                loadedData[ch].add(double.tryParse(parts[ch]) ?? 0.0);
              }
            }
          }
          if (loadedData.isNotEmpty && loadedData[0].isNotEmpty) {
            _calibrationBuffer.clear();
            _calibrationBuffer.addAll(loadedData);
            _isCalibrated = true;
            await calibrateASR(_calibrationBuffer);
            notifyListeners();
            debugPrint('Successfully loaded ASR calibration data');
          }
        }
      }
    } catch (e) {
      debugPrint('Failed to load calib data: $e');
    }
  }

  /// Calibrate the native C++ ASR filter using a baseline of 2 minutes
  Future<void> calibrateASR(List<List<double>> data) async {
    try {
      await _methodChannel.invokeMethod('calibrateASR', {'data': data});
    } on PlatformException catch (e) {
      _errorMessage = 'ASR Calibration failed: ${e.message}';
      notifyListeners();
    }
  }

  /// Reset the ASR filter
  Future<void> resetASR() async {
    try {
      await _methodChannel.invokeMethod('resetASR');
    } on PlatformException catch (_) {
      // ignore
    }
  }

  /// Play a native beep sound (using Android ToneGenerator if available)
  Future<void> playBeep() async {
    try {
      await _methodChannel.invokeMethod('playBeep');
    } catch (_) {
      SystemSound.play(SystemSoundType.alert);
    }
  }

  /// Disconnect and release the BrainFlow session.
  void disconnect() {
    _streamSubscription?.cancel();
    _streamSubscription = null;

    _methodChannel.invokeMethod('releaseSession').catchError((_) {});

    _connectionState = DeviceConnectionState.disconnected;
    _sessionPrepared = false;
    _streamStatus = null;
    _errorMessage = null;
    _electrodeStatuses = [];
    _qualityEngine.reset();
    _qualityBuffer.clear();
    // Do not clear _calibrationBuffer on disconnect, keep it loaded for next session
    notifyListeners();
  }

  @override
  void dispose() {
    disconnect();
    super.dispose();
  }

  // ── EventChannel Listener ──────────────────────────────────────────────────

  void _startListening() {
    _streamSubscription?.cancel();
    _streamSubscription = _eventChannel
        .receiveBroadcastStream()
        .listen(_onData, onError: _onError);
  }

  void _onData(dynamic event) {
    if (event is! Map) return;
    final payload = Map<String, dynamic>.from(event);

    _lastMessageTime = DateTime.now();
    _streamStatus = payload['status'] as String?;
    debugPrint('DeviceService _onData -> payload keys: ${payload.keys}, status: $_streamStatus, hasRaw: ${payload['rawFullRate'] != null}');

    // Parse sample rate
    _sampleRate = payload['sampleRate'] as int?;
    // Parse matrix
    final rawFullRate = _parseMatrix(payload['rawFullRate']);
    _totalSamplesStreamed += rawFullRate.isNotEmpty ? rawFullRate[0].length : 0;

    // Parse band powers
    if (payload['bands'] is Map) {
      _bandPowers = BandPowers.fromMap(
        Map<String, dynamic>.from(payload['bands'] as Map),
      );
    }

    // Handle ASR Calibration Buffer
    if (_isRecordingCalibration && _sampleRate != null) {
      int targetSamples = 120 * _sampleRate!; // 2 minutes
      for (int i = 0; i < rawFullRate.length && i < _calibrationBuffer.length; i++) {
        _calibrationBuffer[i].addAll(rawFullRate[i]);
      }
      int currentSamples = _calibrationBuffer.isNotEmpty ? _calibrationBuffer[0].length : 0;
      _calibrationProgress = ((currentSamples / targetSamples) * 100).clamp(0, 100).toInt();
    }

    // Accumulate full-rate data into the quality analysis buffer
    _updateQualityBuffer(rawFullRate);
    _updateEmotionBuffer(rawFullRate);

    // Run signal quality analysis from the accumulated full-rate buffer
    if (_qualityBuffer.isNotEmpty && _qualityBuffer[0].length >= 125) {
      final statuses = <ElectrodeStatus>[];
      for (var i = 0; i < _qualityBuffer.length && i < kChannelLabels.length; i++) {
        statuses.add(
          _qualityEngine.processWindow(kChannelLabels[i], _qualityBuffer[i]),
        );
      }
      _electrodeStatuses = statuses;
      _lastEpochVote = _qualityEngine.voteOnEpoch(statuses);
    }

    _connectionState = DeviceConnectionState.connected;
    notifyListeners();
  }

  void _onError(dynamic error) {
    _errorMessage = error.toString();
    notifyListeners();
  }

  void _ensureBufferSize(int count, List<List<double>> buffer) {
    if (buffer.length == count) return;
    buffer
      ..clear()
      ..addAll(List.generate(count, (_) => <double>[]));
  }



  /// Accumulate full-rate (250Hz) raw EEG into a rolling 1-second window
  /// dedicated to the contact quality engine. This buffer is NOT downsampled.
  void _updateQualityBuffer(List<List<double>> rawFullRate) {
    if (rawFullRate.isEmpty) return;

    // Initialize buffer channels if needed
    _ensureBufferSize(rawFullRate.length, _qualityBuffer);

    // Append incoming full-rate samples
    final count = rawFullRate.length < _qualityBuffer.length
        ? rawFullRate.length : _qualityBuffer.length;
    for (var i = 0; i < count; i++) {
      _qualityBuffer[i].addAll(rawFullRate[i]);
      // Keep only the last 1 second (250 samples at 250Hz)
      final excess = _qualityBuffer[i].length - _qualityWindowSamples;
      if (excess > 0) _qualityBuffer[i].removeRange(0, excess);
    }
  }

  List<List<double>> _parseMatrix(dynamic value) {
    if (value is! List) return [];
    return value.map<List<double>>((row) {
      if (row is! List) return <double>[];
      return row.whereType<num>().map((n) => n.toDouble()).toList();
    }).toList();
  }

  /// Accumulate full-rate (250Hz) raw EEG into a rolling 4-second window
  /// dedicated to the emotion classifiers.
  void _updateEmotionBuffer(List<List<double>> rawFullRate) {
    if (rawFullRate.isEmpty) return;

    _ensureBufferSize(rawFullRate.length, _emotionBuffer);

    final count = rawFullRate.length < _emotionBuffer.length
        ? rawFullRate.length : _emotionBuffer.length;
    for (var i = 0; i < count; i++) {
      _emotionBuffer[i].addAll(rawFullRate[i]);
      final excess = _emotionBuffer[i].length - _emotionWindowSamples;
      if (excess > 0) _emotionBuffer[i].removeRange(0, excess);
    }
  }
}
