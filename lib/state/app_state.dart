import 'dart:async';
import 'package:flutter/material.dart';
import '../core/models.dart';
import '../services/device_service.dart';
import '../services/workload_engine.dart';
import '../services/emotion_engine.dart';
import '../services/recommendation_engine.dart';
import '../services/auth_service.dart';
import '../services/telemetry_service.dart';
import '../model/emotion_classifier.dart';

/// Top-level state provider that orchestrates all inference engines
/// and exposes unified state to the UI layer.
class AppState extends ChangeNotifier {
  AppState({
    required this.deviceService,
    required this.authService,
    required this.telemetryService,
  }) {
    deviceService.addListener(_onDeviceUpdate);
    authService.addListener(_onAuthUpdate);
    _initializeCalibration();
    _initializeModels();
  }

  final DeviceService deviceService;
  final AuthService authService;
  final TelemetryService telemetryService;

  // Session summary tracking lists
  DateTime? _sessionStartTime;
  final List<double> _sessionWorkloads = [];
  final List<String> _sessionEmotions = [];
  SessionSummary? _pendingSessionSummary;

  SessionSummary? get pendingSessionSummary => _pendingSessionSummary;
  final WorkloadEngine _workloadEngine = WorkloadEngine();
  final EmotionEngine _emotionEngine = EmotionEngine();
  final RecommendationEngine _recommendationEngine = RecommendationEngine();

  // ── Session History ────────────────────────────────────────────────────────
  List<Map<String, dynamic>> _sessionHistory = [];
  List<Map<String, dynamic>> get sessionHistory => _sessionHistory;
  bool _isLoadingHistory = false;
  bool get isLoadingHistory => _isLoadingHistory;

  // ── Inference Scheduling ──────────────────────────────────────────────────
  int _lastInferenceSampleCount = 0;
  bool _isModelsLoaded = false;
  bool get isModelsLoaded => _isModelsLoaded;

  // ── Exposed Model Predictions ─────────────────────────────────────────────
  EmotionPrediction? _tsceptionPrediction;
  EmotionPrediction? get tsceptionPrediction => _tsceptionPrediction;

  // ── Smoothed Coordinates (mapped from [0, 1] probability to [-1, 1]) ──────
  double _smoothedTsceptionValence = 0.0;
  double _smoothedTsceptionArousal = 0.0;
  double get smoothedTsceptionValence => _smoothedTsceptionValence;
  double get smoothedTsceptionArousal => _smoothedTsceptionArousal;

  // EMA smoothing weight
  static const double _emaAlpha = 0.15;

  // ── Derived State ──────────────────────────────────────────────────────────
  WorkloadState _workload = WorkloadState(
    level: WorkloadLevel.optimal,
    score: 0.0,
    rawTar: 0.0,
    timestamp: DateTime.now(),
  );
  WorkloadState get workload => _workload;

  // Legacy fallback emotion state
  EmotionState _emotion = EmotionState.neutral;
  EmotionState get emotion => _emotion;

  List<Recommendation> _recommendations = [];
  List<Recommendation> get recommendations => _recommendations;

  // History for analytics
  final List<BandPowers> _bandHistory = [];
  List<BandPowers> get bandHistory => List.unmodifiable(_bandHistory);

  final List<WorkloadState> _workloadHistory = [];
  List<WorkloadState> get workloadHistory => List.unmodifiable(_workloadHistory);

  bool _isSessionActive = false;
  bool get isSessionActive => _isSessionActive;

  // ── Initialization & Setup ────────────────────────────────────────────────
  Future<void> _initializeCalibration() async {
    await deviceService.loadCalibrationData();
    await _workloadEngine.loadCalibration();
    notifyListeners();
  }

  Future<void> _initializeModels() async {
    try {
      await _emotionEngine.initialize();
      _isModelsLoaded = true;
      notifyListeners();
    } catch (e) {
      debugPrint('Failed to initialize ONNX/SVM models: $e');
    }
  }

  // ── Session Control ────────────────────────────────────────────────────────
  Future<void> connectDevice({String? serialPort, String? macAddress}) async {
    await deviceService.connect(serialPort: serialPort, macAddress: macAddress);
    notifyListeners();
  }

  Future<void> startStream() async {
    await deviceService.startStream();
    _isSessionActive = true;
    _lastInferenceSampleCount = 0;
    _sessionStartTime = DateTime.now();
    _sessionWorkloads.clear();
    _sessionEmotions.clear();
    _pendingSessionSummary = null;
    notifyListeners();
  }

  void clearCalibration() {
    deviceService.clearCalibration();
    _workloadEngine.reset();
    _emotionEngine.reset();
    _smoothedTsceptionValence = 0.0;
    _smoothedTsceptionArousal = 0.0;
    _tsceptionPrediction = null;
    notifyListeners();
  }

  Future<void> stopStream() async {
    await deviceService.stopStream();
    _isSessionActive = false;

    // Calculate session summary
    if (_sessionStartTime != null) {
      final durationSeconds = DateTime.now().difference(_sessionStartTime!).inSeconds;
      
      // Calculate average workload
      double avgWorkload = 0.0;
      if (_sessionWorkloads.isNotEmpty) {
        avgWorkload = _sessionWorkloads.reduce((a, b) => a + b) / _sessionWorkloads.length;
      }

      // Calculate dominant emotion
      String dominantEmotion = 'Relaxed'; // Default fallback
      if (_sessionEmotions.isNotEmpty) {
        final emotionCounts = <String, int>{};
        for (var emotion in _sessionEmotions) {
          emotionCounts[emotion] = (emotionCounts[emotion] ?? 0) + 1;
        }
        dominantEmotion = emotionCounts.entries
            .reduce((a, b) => a.value > b.value ? a : b)
            .key;
      }

      _pendingSessionSummary = SessionSummary(
        avgWorkload: avgWorkload,
        dominantEmotion: dominantEmotion,
        durationSeconds: durationSeconds,
        timestamp: _sessionStartTime!,
      );
    }
    notifyListeners();
  }

  // ── Cloud Telemetry Synchronization ────────────────────────────────────────

  void _onAuthUpdate() {
    final uid = authService.currentUserUid;
    if (uid != null) {
      _loadUserCalibrationFromCloud(uid);
      fetchHistory();
    } else {
      clearCalibration();
      _sessionHistory = [];
      notifyListeners();
    }
  }

  Future<void> _loadUserCalibrationFromCloud(String uid) async {
    try {
      final data = await telemetryService.downloadCalibrationData(uid: uid);
      if (data != null) {
        final matrix = data['rInvSqrt'] as List<List<double>>;
        _emotionEngine.loadCalibrationMatrix(matrix);
        
        final workloadMu = data['workloadMu'] as double?;
        final workloadSigma = data['workloadSigma'] as double?;
        if (workloadMu != null && workloadSigma != null) {
          _workloadEngine.loadWorkloadCalibration(workloadMu, workloadSigma);
        }
        
        notifyListeners();
        debugPrint('Successfully loaded calibration from Firestore.');
      }
    } catch (e) {
      debugPrint('Failed to load user calibration from cloud: $e');
    }
  }

  Future<void> _uploadCalibrationToCloud() async {
    final uid = authService.currentUserUid;
    final matrix = _emotionEngine.rInvSqrt;
    if (uid != null && matrix != null) {
      double? mu = _workloadEngine.isCalibrated ? _workloadEngine.muBase : null;
      double? sigma = _workloadEngine.isCalibrated ? _workloadEngine.sigmaBase : null;
      await telemetryService.uploadCalibrationData(
        uid: uid,
        rInvSqrt: matrix,
        workloadMu: mu,
        workloadSigma: sigma,
      );
    }
  }

  Future<void> fetchHistory() async {
    final uid = authService.currentUserUid;
    if (uid == null) return;
    
    _isLoadingHistory = true;
    notifyListeners();
    
    try {
      _sessionHistory = await telemetryService.fetchSessionHistory(uid: uid);
    } catch (e) {
      debugPrint('Error fetching session history: $e');
    } finally {
      _isLoadingHistory = false;
      notifyListeners();
    }
  }

  Future<void> savePendingSessionSummary(int? valence, int? arousal) async {
    final summary = _pendingSessionSummary;
    final uid = authService.currentUserUid;
    if (summary == null || uid == null) return;
    
    await telemetryService.uploadSessionSummary(
      uid: uid,
      avgWorkload: summary.avgWorkload,
      dominantEmotion: summary.dominantEmotion,
      durationSeconds: summary.durationSeconds,
      timestamp: summary.timestamp,
      labeledValence: valence,
      labeledArousal: arousal,
    );
    
    _pendingSessionSummary = null;
    notifyListeners();
    
    // Refresh history
    await fetchHistory();
  }

  void disconnectDevice() {
    deviceService.disconnect();
    _isSessionActive = false;
    notifyListeners();
  }

  // ── Calibration ────────────────────────────────────────────────────────────
  bool get isWorkloadCalibrated => _workloadEngine.isCalibrated;
  bool get isEmotionCalibrated => _emotionEngine.isCalibrated;

  void startEmotionCalibration() {
    _calibrationSamples.clear();
    _isCalibrating = true;
    notifyListeners();
  }

  bool _isCalibrating = false;
  bool get isCalibrating => _isCalibrating;
  final List<BandPowers> _calibrationSamples = [];

  void finishEmotionCalibration() {
    // Keep legacy fallback interface happy
    _isCalibrating = false;
    notifyListeners();
  }

  // ── Emotion Labeling ───────────────────────────────────────────────────────
  void labelCurrentEmotion(String label) {
    _emotionEngine.recordLabel(deviceService.bandPowers, label);
  }

  int get labeledSampleCount => _emotionEngine.labeledSampleCount;

  // ── Private Updates Loop ───────────────────────────────────────────────────
  void _onDeviceUpdate() {
    if (deviceService.connectionState != DeviceConnectionState.connected) return;
    if (deviceService.streamStatus != 'streaming') return;

    final bands = deviceService.bandPowers;
    
    // Print electrode contact quality details
    final statuses = deviceService.electrodeStatuses;
    final statusStrings = statuses.map((s) => '${s.label}: ${s.quality.name} (RMS: ${s.rmsUv.toStringAsFixed(1)}uV, 50Hz: ${s.goertzel50Uv.toStringAsFixed(1)}uV)').join(', ');
    debugPrint('EEG QUALITY -> $statusStrings');

    // 1. Run Workload Engine
    _workload = _workloadEngine.infer(bands, deviceService.lastEpochVote);

    // Accumulate workload for active session
    if (_isSessionActive && _workloadEngine.isCalibrated) {
      _sessionWorkloads.add(_workload.score);
    }

    // 2. Euclidean Alignment Calibration on Session Start
    bool emotionJustCalibrated = false;
    if (deviceService.isCalibrated && !_emotionEngine.isCalibrated) {
      final calBuffer = deviceService.calibrationBuffer;
      if (calBuffer.isNotEmpty && calBuffer[0].length >= 1000) {
        // Slice calBuffer into overlapping 4s windows (1000 samples @ 250Hz, 50% overlap)
        List<List<List<double>>> windows = [];
        int totalSamples = calBuffer[0].length;
        for (int start = 0; start <= totalSamples - 1000; start += 500) {
          List<List<double>> window = List.generate(8, (_) => []);
          for (int c = 0; c < 8; c++) {
            window[c] = calBuffer[c].sublist(start, start + 1000);
          }
          windows.add(window);
        }
        _emotionEngine.calibrateRaw(windows);
        emotionJustCalibrated = true;
      }
    }

    // 3. Clock-Synchronized Emotion Inference (Every 500 samples ~ 2.0s stride)
    final buffer = deviceService.emotionBuffer;
    int samplesDiff = deviceService.totalSamplesStreamed - _lastInferenceSampleCount;

    if (buffer.isNotEmpty) {
      debugPrint('Emotion Engine Sync Check -> loaded: $_isModelsLoaded, bufferLen: ${buffer[0].length}, samplesDiff: $samplesDiff');
    }

    if (_isModelsLoaded &&
        buffer.isNotEmpty &&
        buffer[0].length >= 1000 &&
        (samplesDiff >= 500 || _lastInferenceSampleCount == 0)) {
      _lastInferenceSampleCount = deviceService.totalSamplesStreamed;
      debugPrint('Triggering Emotion Inference!');
      _runEmotionInference(buffer);
    }

    // 4. Fallback legacy heuristic logic for backwards compatibility
    _emotion = _emotionEngine.inferHeuristic(bands);

    // 5. Workload Calibration Accumulation
    bool workloadJustCalibrated = false;
    if (deviceService.isRecordingCalibration) {
      final sampleRate = deviceService.sampleRate ?? 250;
      final samplesRecorded = deviceService.calibrationSamplesRecorded;
      if (samplesRecorded > 60 * sampleRate) {
        _workloadEngine.collectCalibrationSample(bands);
      }
    } else if (!_workloadEngine.isCalibrated && deviceService.isCalibrated) {
      _workloadEngine.finalizeCalibration();
      workloadJustCalibrated = true;
    }

    // Sync calibration to cloud if just calibrated
    if (emotionJustCalibrated || workloadJustCalibrated) {
      _uploadCalibrationToCloud();
    }

    // Record history
    _bandHistory.add(bands);
    if (_bandHistory.length > 3600) _bandHistory.removeAt(0);

    _workloadHistory.add(_workload);
    if (_workloadHistory.length > 3600) _workloadHistory.removeAt(0);

    if (_isCalibrating) {
      _calibrationSamples.add(bands);
    }

    notifyListeners();
  }

  /// Expose the total samples routed (fallback getter)
  int get totalSamplesRouted => deviceService.totalSamplesStreamed;

  // ── Device Service Delegated Properties & Methods ──────────────────────────
  DeviceConnectionState get connectionState => deviceService.connectionState;
  String? get streamStatus => deviceService.streamStatus;
  List<ElectrodeStatus> get electrodeStatuses => deviceService.electrodeStatuses;
  EpochVote? get lastEpochVote => deviceService.lastEpochVote;
  bool get isRecordingCalibration => deviceService.isRecordingCalibration;
  bool get isCalibrated => deviceService.isCalibrated;
  int get calibrationSamplesRecorded => deviceService.calibrationSamplesRecorded;
  int? get sampleRate => deviceService.sampleRate;
  BandPowers get bandPowers => deviceService.bandPowers;

  void playBeep() => deviceService.playBeep();
  void setRecordingCalibration(bool val) => deviceService.setRecordingCalibration(val);
  void finishCalibration() => deviceService.finishCalibration();

  /// Runs ONNX DualStreamTSception inference on the 4-second raw buffer.
  Future<void> _runEmotionInference(List<List<double>> rawBuffer) async {
    try {
      // Get deep copies of the last 1000 samples for the 8 channels
      List<List<double>> rawWindow = List.generate(8, (c) => List.from(rawBuffer[c]));

      _tsceptionPrediction = await _emotionEngine.predict(rawWindow);

      if (_tsceptionPrediction != null) {
        double rawVal = 2.0 * _tsceptionPrediction!.valenceProbability - 1.0;
        double rawAro = 2.0 * _tsceptionPrediction!.arousalProbability - 1.0;
        _smoothedTsceptionValence = _emaAlpha * rawVal + (1.0 - _emaAlpha) * _smoothedTsceptionValence;
        _smoothedTsceptionArousal = _emaAlpha * rawAro + (1.0 - _emaAlpha) * _smoothedTsceptionArousal;

        // Record emotion for active session
        if (_isSessionActive) {
          final quadrant = getQuadrantLabel(_smoothedTsceptionValence, _smoothedTsceptionArousal);
          _sessionEmotions.add(quadrant);
        }
      }

      debugPrint('EMOTION INFERENCE SUCCESS -> TSception: [V: ${_tsceptionPrediction?.valenceProbability.toStringAsFixed(3)}, A: ${_tsceptionPrediction?.arousalProbability.toStringAsFixed(3)}]');

      notifyListeners();
    } catch (e) {
      debugPrint('Error running TSception emotion inference: $e');
    }
  }

  void refreshRecommendations(List<DailyInsight> insights) {
    _recommendations = _recommendationEngine.generate(insights);
    notifyListeners();
  }

  @override
  void dispose() {
    deviceService.removeListener(_onDeviceUpdate);
    _emotionEngine.dispose();
    super.dispose();
  }

  /// Utility function to label emotion quadrants
  String getQuadrantLabel(double valence, double arousal) {
    if (valence >= 0 && arousal >= 0) return 'Excited';
    if (valence >= 0 && arousal < 0)  return 'Relaxed';
    if (valence < 0 && arousal >= 0)  return 'Stressed';
    return 'Sad';
  }
}
