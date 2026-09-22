import 'package:flutter/foundation.dart';
import '../core/models.dart';
import '../model/emotion_classifier.dart';
import '../model/tsception_classifier.dart';
import '../model/matrix_utils.dart';
import '../model/dsp_utils.dart';

/// Coordinating engine for edge-native emotion recognition.
///
/// Orchestrates the DualStreamTSception classifier,
/// manages Euclidean Alignment session calibration, and delivers predictions.
class EmotionEngine {
  EmotionEngine() {
    _tsception = DualStreamTSceptionClassifier();
  }

  late final DualStreamTSceptionClassifier _tsception;

  // Calibration covariance alignment matrix
  List<List<double>>? _rInvSqrt;
  List<List<double>>? get rInvSqrt => _rInvSqrt;

  bool _isInitialized = false;
  bool get isInitialized => _isInitialized;

  bool _isCalibrated = false;
  bool get isCalibrated => _isCalibrated;

  // Labels for feedback/retraining
  final List<_LabeledSample> _labeledSamples = [];

  /// Asynchronously initialize ONNX model parameters.
  Future<void> initialize() async {
    if (_isInitialized) return;
    await _tsception.initialize();
    _isInitialized = true;
  }

  /// Calibrates Euclidean Alignment matrix from raw baseline windows (channels x samples).
  ///
  /// Computes the average covariance matrix across all baseline windows
  /// and calculates its inverse square root using Jacobi Eigenvalue Decomposition.
  void calibrateRaw(List<List<List<double>>> rawWindows) {
    if (rawWindows.isEmpty) return;

    int channels = rawWindows[0].length;
    
    // 1. Preprocess and calculate covariance matrix for each window
    List<List<List<double>>> covs = [];
    for (final window in rawWindows) {
      // Apply same preprocessing as live inference
      List<List<double>> car = DspUtils.averageReference(window);
      List<List<double>> filtered = DspUtils.applyFilters(car);
      List<List<double>> resampled = DspUtils.resampleEpoch(filtered, 512);
      List<List<double>> zScored = DspUtils.zScoreEpoch(resampled);
      
      covs.add(MatrixUtils.computeCovariance(zScored));
    }

    // 2. Average the covariance matrices
    List<List<double>> rRef = List.generate(channels, (_) => List.filled(channels, 0.0));
    for (int i = 0; i < channels; i++) {
      for (int j = 0; j < channels; j++) {
        double sum = 0.0;
        for (final cov in covs) {
          sum += cov[i][j];
        }
        rRef[i][j] = sum / covs.length;
      }
    }

    // 3. Compute R_{ref}^{-1/2}
    _rInvSqrt = MatrixUtils.inverseSquareRoot(rRef);
    _isCalibrated = true;
  }

  /// Predicts valence and arousal using the TSception model.
  Future<EmotionPrediction> predict(List<List<double>> rawWindow) async {
    if (!_isInitialized) {
      throw StateError("EmotionEngine is not initialized. Call initialize() first.");
    }

    // Run TSception (Asynchronous ONNX execution)
    debugPrint('predict -> Running TSception...');
    final tsceptionPrediction = await _tsception.predictAsync(rawWindow, RInvSqrt: _rInvSqrt);
    debugPrint('predict -> TSception complete.');

    return tsceptionPrediction;
  }

  /// Fallback heuristic inference when models are not loaded (uses band powers).
  EmotionState inferHeuristic(BandPowers bands) {
    if (bands.total <= 0) return EmotionState.neutral;

    // Approximated valence from alpha asymmetry
    final rawValence = bands.alpha > 0 ? (bands.alpha - 0.5) / 0.5 : 0.0;
    // Approximated arousal from beta/alpha ratio
    final rawArousal = bands.beta > 0 ? (bands.beta - 0.5) / 0.5 : 0.0;

    final valence = rawValence.clamp(-1.0, 1.0);
    final arousal = rawArousal.clamp(-1.0, 1.0);
    final label = _quadrantLabel(valence, arousal);

    return EmotionState(
      valence: valence,
      arousal: arousal,
      label: label,
      confidence: 0.3, // Low confidence fallback
      timestamp: DateTime.now(),
    );
  }

  /// Record a user-labeled sample for future retraining.
  void recordLabel(BandPowers bands, String userLabel) {
    _labeledSamples.add(_LabeledSample(
      bands: bands,
      label: userLabel,
      timestamp: DateTime.now(),
    ));
  }

  int get labeledSampleCount => _labeledSamples.length;

  /// Load a pre-computed calibration matrix from the cloud.
  void loadCalibrationMatrix(List<List<double>> matrix) {
    _rInvSqrt = matrix;
    _isCalibrated = true;
  }

  void reset() {
    _rInvSqrt = null;
    _isCalibrated = false;
  }

  void dispose() {
    _tsception.dispose();
    _isInitialized = false;
    _isCalibrated = false;
    _rInvSqrt = null;
  }

  String _quadrantLabel(double valence, double arousal) {
    if (valence >= 0 && arousal >= 0) return 'Excited';
    if (valence >= 0 && arousal < 0)  return 'Relaxed';
    if (valence < 0 && arousal >= 0)  return 'Stressed';
    return 'Sad';
  }
}

class _LabeledSample {
  const _LabeledSample({
    required this.bands,
    required this.label,
    required this.timestamp,
  });

  final BandPowers bands;
  final String label;
  final DateTime timestamp;
}
