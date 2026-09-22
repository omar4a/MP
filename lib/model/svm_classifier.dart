// ignore_for_file: non_constant_identifier_names
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/services.dart' show rootBundle;
import 'emotion_classifier.dart';
import 'dsp_utils.dart';
import 'feature_extractor.dart';

/// Support Vector Machine (RBF Kernel) classifier for Valence/Arousal.
class SVMClassifier implements IEmotionClassifier {
  @override
  String get name => "SVM-RBF";

  Map<String, dynamic>? _valenceModel;
  Map<String, dynamic>? _arousalModel;
  bool _initialized = false;

  @override
  Future<void> initialize() async {
    if (_initialized) return;

    // Load JSON asset files
    final valJsonStr = await rootBundle.loadString('assets/svm_subject_02_valence.json');
    _valenceModel = json.decode(valJsonStr) as Map<String, dynamic>;

    final aroJsonStr = await rootBundle.loadString('assets/svm_subject_02_arousal.json');
    _arousalModel = json.decode(aroJsonStr) as Map<String, dynamic>;

    _initialized = true;
  }

  @override
  EmotionPrediction predict(List<List<double>> rawWindow, {List<List<double>>? RInvSqrt}) {
    if (!_initialized) {
      throw StateError("SVMClassifier is not initialized. Call initialize() first.");
    }

    // 1. Preprocess: CAR -> Filter -> Resample
    List<List<double>> car = DspUtils.averageReference(rawWindow);
    List<List<double>> filtered = DspUtils.applyFilters(car);
    List<List<double>> resampled = DspUtils.resampleEpoch(filtered, 512); // resample to 128Hz

    // 2. Feature extraction: 60 features (40 DE + 20 Asymmetry)
    List<double> feats = FeatureExtractor.extractFeatures(resampled);

    // 3. SVM prediction for Valence
    final valResult = _predictSingle(feats, _valenceModel!);

    // 4. SVM prediction for Arousal
    final aroResult = _predictSingle(feats, _arousalModel!);

    return EmotionPrediction(
      valenceProbability: valResult.probability,
      valenceClass: valResult.predictedClass,
      arousalProbability: aroResult.probability,
      arousalClass: aroResult.predictedClass,
    );
  }

  _SVMResult _predictSingle(List<double> feats, Map<String, dynamic> model) {
    // Parse model data
    List<double> mean = (model["scaler_mean"] as List).map((v) => (v as num).toDouble()).toList();
    List<double> scale = (model["scaler_scale"] as List).map((v) => (v as num).toDouble()).toList();
    double gamma = (model["gamma"] as num).toDouble();
    double intercept = (model["intercept"] as List).first as double;

    List<List<double>> supportVectors = (model["support_vectors"] as List)
        .map((row) => (row as List).map((v) => (v as num).toDouble()).toList())
        .toList();

    List<double> dualCoef = (model["dual_coef"] as List).first
        .map((v) => (v as num).toDouble())
        .toList()
        .cast<double>();

    // 1. Calculate adaptive session scaling shift from the 40 DE features (indices 0 to 39)
    double sumLive = 0.0;
    double sumModel = 0.0;
    for (int i = 0; i < 40; i++) {
      sumLive += feats[i];
      sumModel += mean[i];
    }
    double shift = (sumLive - sumModel) / 40.0;

    // 2. Apply shift to DE features
    List<double> normalizedFeats = List.from(feats);
    for (int i = 0; i < 40; i++) {
      normalizedFeats[i] -= shift;
    }

    // 3. Recalculate RASM features (asymmetry ratio) using normalized DEs
    // PO7_PO8 pair is at index 40. Pair index 0: PO7 (5) and PO8 (7).
    for (int b = 0; b < 5; b++) {
      double deLeft = normalizedFeats[5 * 5 + b];
      double deRight = normalizedFeats[7 * 5 + b];
      normalizedFeats[40 + b * 2 + 1] = deLeft / (deRight == 0.0 ? 1e-12 : deRight);
    }
    // C3_C4 pair is at index 50. Pair index 1: C3 (1) and C4 (3).
    for (int b = 0; b < 5; b++) {
      double deLeft = normalizedFeats[1 * 5 + b];
      double deRight = normalizedFeats[3 * 5 + b];
      normalizedFeats[50 + b * 2 + 1] = deLeft / (deRight == 0.0 ? 1e-12 : deRight);
    }

    // 4. Standardize features and clamp to [-4.0, 4.0] to prevent RBF distance explosion
    int nFeats = feats.length;
    List<double> scaledFeats = List.filled(nFeats, 0.0);
    for (int i = 0; i < nFeats; i++) {
      double val = (normalizedFeats[i] - mean[i]) / scale[i];
      scaledFeats[i] = val.clamp(-4.0, 4.0);
    }

    // RBF Kernel computation: K(x, z) = exp(-gamma * ||x - z||^2)
    int nSv = supportVectors.length;
    double kernelSum = 0.0;
    for (int j = 0; j < nSv; j++) {
      List<double> sv = supportVectors[j];
      double distSq = 0.0;
      for (int k = 0; k < nFeats; k++) {
        double diff = sv[k] - scaledFeats[k];
        distSq += diff * diff;
      }
      double kVal = math.exp(-gamma * distSq);
      kernelSum += dualCoef[j] * kVal;
    }

    double decisionVal = kernelSum + intercept;

    // Direct logistic sigmoid mapping for pseudo-probabilities
    double prob = 1.0 / (1.0 + math.exp(-decisionVal));
    int predClass = decisionVal >= 0.0 ? 1 : 0;

    return _SVMResult(decisionVal: decisionVal, probability: prob, predictedClass: predClass);
  }

  @override
  void dispose() {
    _valenceModel = null;
    _arousalModel = null;
    _initialized = false;
  }
}

class _SVMResult {
  final double decisionVal;
  final double probability;
  final int predictedClass;

  const _SVMResult({
    required this.decisionVal,
    required this.probability,
    required this.predictedClass,
  });
}
