// ignore_for_file: non_constant_identifier_names
/// Data structure for valence/arousal predictions.
class EmotionPrediction {
  /// Probability of high valence (0 to 1).
  final double valenceProbability;

  /// Probability of high arousal (0 to 1).
  final double arousalProbability;

  /// Valence classification class: 0 (Low Valence/Negative) or 1 (High Valence/Positive).
  final int valenceClass;

  /// Arousal classification class: 0 (Low Arousal/Calm) or 1 (High Arousal/Excited).
  final int arousalClass;

  const EmotionPrediction({
    required this.valenceProbability,
    required this.arousalProbability,
    required this.valenceClass,
    required this.arousalClass,
  });

  @override
  String toString() {
    return 'Valence: $valenceClass (${(valenceProbability * 100).toStringAsFixed(1)}%), '
        'Arousal: $arousalClass (${(arousalProbability * 100).toStringAsFixed(1)}%)';
  }
}

/// Abstract interface for emotion recognition classifiers.
abstract class IEmotionClassifier {
  /// Unique name of the model classifier.
  String get name;

  /// Asynchronously loads model files (ONNX, JSON, etc.) and prepares sessions.
  Future<void> initialize();

  /// Runs inference on a 4-second EEG window (8 channels x 1000 samples @ 250Hz).
  ///
  /// Optional parameters:
  /// - [RInvSqrt]: Pre-computed inverse square root covariance matrix for Euclidean Alignment.
  EmotionPrediction predict(List<List<double>> rawWindow, {List<List<double>>? RInvSqrt});

  /// Releases resources when the classifier is no longer needed.
  void dispose();
}
