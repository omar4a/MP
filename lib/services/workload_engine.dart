import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../core/models.dart';

class WorkloadEngine {
  WorkloadEngine();

  // Smoothing factor for exponential moving average (10Hz streaming = highly smoothed)
  static const double _smoothing = 0.02;

  // Debug throttling
  int _logCounter = 0;

  double _smoothedScore = 0.0;
  final List<double> _history = [];
  static const int _historySize = 30;

  // Calibration state
  final List<double> _calibrationRawTars = [];
  double _muBase = 0.0;
  double _sigmaBase = 1.0;
  bool _isCalibrated = false;

  bool get isCalibrated => _isCalibrated;
  double get muBase => _muBase;
  double get sigmaBase => _sigmaBase;

  void loadWorkloadCalibration(double mu, double sigma) {
    _muBase = mu;
    _sigmaBase = sigma;
    _isCalibrated = true;
    _saveCalibration();
  }

  Future<void> loadCalibration() async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.containsKey('tar_mu_base') && prefs.containsKey('tar_sigma_base')) {
      _muBase = prefs.getDouble('tar_mu_base')!;
      _sigmaBase = prefs.getDouble('tar_sigma_base')!;
      _isCalibrated = true;
      debugPrint('WORKLOAD ENGINE: Loaded Calibration -> Mu: ${_muBase.toStringAsFixed(4)}, Sigma: ${_sigmaBase.toStringAsFixed(4)}');
    }
  }

  void collectCalibrationSample(BandPowers bands) {
    if (bands.parietalAlpha > 0) {
      final rawTar = bands.frontalTheta / bands.parietalAlpha;
      _calibrationRawTars.add(rawTar);
    }
  }

  void finalizeCalibration() {
    if (_calibrationRawTars.isEmpty) return;

    // Outlier Removal (IQR Method)
    _calibrationRawTars.sort();
    final q1 = _calibrationRawTars[(_calibrationRawTars.length * 0.25).toInt()];
    final q3 = _calibrationRawTars[(_calibrationRawTars.length * 0.75).toInt()];
    final iqr = q3 - q1;
    final lowerBound = q1 - 1.5 * iqr;
    final upperBound = q3 + 1.5 * iqr;

    final filtered = _calibrationRawTars.where((x) => x >= lowerBound && x <= upperBound).toList();
    if (filtered.isEmpty) return;

    // Calculate mu and sigma
    _muBase = filtered.reduce((a, b) => a + b) / filtered.length;
    final variance = filtered.map((x) => pow(x - _muBase, 2)).reduce((a, b) => a + b) / filtered.length;
    _sigmaBase = sqrt(variance);
    if (_sigmaBase < 0.1) _sigmaBase = 0.1; // minimum variance floor

    _isCalibrated = true;
    _saveCalibration();
    
    debugPrint('WORKLOAD ENGINE: Finalized Calibration -> Mu: ${_muBase.toStringAsFixed(4)}, Sigma: ${_sigmaBase.toStringAsFixed(4)} (from ${filtered.length} samples)');
  }

  Future<void> _saveCalibration() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble('tar_mu_base', _muBase);
    await prefs.setDouble('tar_sigma_base', _sigmaBase);
  }

  /// Compute workload from current band powers.
  WorkloadState infer(BandPowers bands, EpochVote? vote) {
    // Gatekeeper integration
    if (vote != null && vote.verdict == EpochVerdict.rejected) {
      return _getPreviousValidState();
    }

    if (!_isCalibrated || bands.parietalAlpha <= 0) {
      return WorkloadState.idle;
    }

    // 1. Raw TAR Calculation
    final tarRaw = bands.frontalTheta / bands.parietalAlpha;

    // 2. Real-Time Z-Score Normalization
    final zTar = (tarRaw - _muBase) / _sigmaBase;

    // 3. Temporal Smoothing (EMA)
    _smoothedScore = _smoothing * zTar + (1 - _smoothing) * _smoothedScore;

    _history.add(_smoothedScore);
    if (_history.length > _historySize) {
      _history.removeAt(0);
    }

    // 4. Classification
    final level = _classify(_smoothedScore);

    // Debug print every 1 second (10 ticks)
    _logCounter++;
    if (_logCounter % 10 == 0) {
      debugPrint('TAR LOG -> Raw: ${tarRaw.toStringAsFixed(3)} | Z-Score: ${zTar.toStringAsFixed(3)} | EMA Z-Score: ${_smoothedScore.toStringAsFixed(3)} | Level: $level');
    }

    return WorkloadState(
      level: level,
      score: _smoothedScore,
      rawTar: tarRaw,
      timestamp: DateTime.now(),
    );
  }

  WorkloadState _getPreviousValidState() {
    final score = _smoothedScore;
    return WorkloadState(
      level: _classify(score),
      score: score,
      rawTar: 0.0,
      timestamp: DateTime.now(),
    );
  }

  Future<void> reset() async {
    _smoothedScore = 0.0;
    _history.clear();
    _calibrationRawTars.clear();
    _isCalibrated = false;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('tar_mu_base');
    await prefs.remove('tar_sigma_base');
  }

  WorkloadLevel _classify(double score) {
    if (score <= -0.75) return WorkloadLevel.underload;
    if (score < 1.25) return WorkloadLevel.optimal;
    return WorkloadLevel.overload;
  }
}
