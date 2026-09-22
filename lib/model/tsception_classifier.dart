// ignore_for_file: non_constant_identifier_names
import 'package:flutter/foundation.dart';
import 'dart:math' as math;
import 'package:flutter_onnxruntime/flutter_onnxruntime.dart';
import 'emotion_classifier.dart';
import 'dsp_utils.dart';
import 'matrix_utils.dart';

/// ONNX-based DualStreamTSception classifier.
class DualStreamTSceptionClassifier implements IEmotionClassifier {
  @override
  String get name => "DualStreamTSception";

  OrtSession? _valenceSession;
  OrtSession? _arousalSession;
  bool _initialized = false;
  final OnnxRuntime _ort = OnnxRuntime();

  @override
  Future<void> initialize() async {
    if (_initialized) return;

    // Load ONNX sessions from assets
    _valenceSession = await _ort.createSessionFromAsset('assets/pt_SEED_DEAP_valence_DualStreamTSception.onnx');
    _arousalSession = await _ort.createSessionFromAsset('assets/pt_SEED_DEAP_arousal_DualStreamTSception.onnx');

    _initialized = true;
  }

  @override
  EmotionPrediction predict(List<List<double>> rawWindow, {List<List<double>>? RInvSqrt}) {
    throw UnimplementedError(
      "ONNX execution is asynchronous in Dart. Use predictAsync() instead.",
    );
  }

  /// Asynchronous inference execution for ONNX.
  Future<EmotionPrediction> predictAsync(List<List<double>> rawWindow, {List<List<double>>? RInvSqrt}) async {
    if (!_initialized) {
      throw StateError("DualStreamTSceptionClassifier is not initialized. Call initialize() first.");
    }

    // 1. CAR -> Filter -> Resample
    List<List<double>> car = DspUtils.averageReference(rawWindow);
    List<List<double>> filtered = DspUtils.applyFilters(car);
    List<List<double>> resampled = DspUtils.resampleEpoch(filtered, 512);

    // 2. Z-Score Raw Window
    List<List<double>> segmentZ = DspUtils.zScoreEpoch(resampled);

    // 3. Euclidean Alignment: X_ea = R^{-1/2} * X_raw_std
    List<List<double>> segmentEa;
    if (RInvSqrt != null) {
      segmentEa = MatrixUtils.matmul(RInvSqrt, segmentZ);
    } else {
      // Fallback to identity alignment if no calibration is loaded
      segmentEa = segmentZ;
    }

    // 4. Flatten inputs for ONNX (shape: [1, 1, 8, 512])
    List<double> rawFlat = [];
    List<double> eaFlat = [];
    for (int c = 0; c < 8; c++) {
      rawFlat.addAll(segmentZ[c]);
      eaFlat.addAll(segmentEa[c]);
    }

    // 5. Create OrtValues
    debugPrint('predictAsync -> Creating OrtValues...');
    OrtValue rawValue = await OrtValue.fromList(rawFlat, [1, 1, 8, 512]);
    OrtValue eaValue = await OrtValue.fromList(eaFlat, [1, 1, 8, 512]);
    debugPrint('predictAsync -> OrtValues created.');

    final inputs = {
      'x_raw': rawValue,
      'x_ea': eaValue,
    };

    // 6. Run ONNX sessions
    debugPrint('predictAsync -> Running ONNX sessions...');
    final outputsVal = await _valenceSession!.run(inputs);
    final outputsAro = await _arousalSession!.run(inputs);
    debugPrint('predictAsync -> ONNX sessions complete.');

    // 7. Extract outputs
    final OrtValue outVal = outputsVal['output']!;
    final List<dynamic> logitsValDynamic = await outVal.asList();
    final List<double> logitsVal = (logitsValDynamic[0] as List).map((v) => (v as num).toDouble()).toList();

    final OrtValue outAro = outputsAro['output']!;
    final List<dynamic> logitsAroDynamic = await outAro.asList();
    final List<double> logitsAro = (logitsAroDynamic[0] as List).map((v) => (v as num).toDouble()).toList();

    // 8. Softmax probabilities
    final valProb = _softmax(logitsVal);
    final aroProb = _softmax(logitsAro);

    // 9. Clean up native OrtValues
    rawValue.dispose();
    eaValue.dispose();
    outVal.dispose();
    outAro.dispose();
    for (var tensor in outputsVal.values) {
      if (tensor != outVal) tensor.dispose();
    }
    for (var tensor in outputsAro.values) {
      if (tensor != outAro) tensor.dispose();
    }

    return EmotionPrediction(
      valenceProbability: valProb[1],
      valenceClass: valProb[1] >= 0.5 ? 1 : 0,
      arousalProbability: aroProb[1],
      arousalClass: aroProb[1] >= 0.5 ? 1 : 0,
    );
  }

  List<double> _softmax(List<double> logits) {
    double maxLogit = math.max(logits[0], logits[1]);
    double e0 = math.exp(logits[0] - maxLogit);
    double e1 = math.exp(logits[1] - maxLogit);
    double sum = e0 + e1;
    return [e0 / sum, e1 / sum];
  }

  @override
  void dispose() {
    _valenceSession?.close();
    _arousalSession?.close();
    _valenceSession = null;
    _arousalSession = null;
    _initialized = false;
  }
}
