/// Data models for the MindMetric EEG companion app.
library;

// ─── Connection & Device ─────────────────────────────────────────────────────

/// Device connection state.
enum DeviceConnectionState { disconnected, connecting, connected, error }

/// Quality classification for a single electrode.
///
/// Maps to visual indicators:
///   [good]        → GREEN   — clean signal, good contact
///   [unstable]    → YELLOW  — marginal contact or elevated noise
///   [critical]    → RED     — no usable signal
///   [calibrating] → INITIALIZING — engine warming up
enum ElectrodeQuality { good, unstable, critical, calibrating }

/// Represents the contact quality of a single electrode.
class ElectrodeStatus {
  const ElectrodeStatus({
    required this.label,
    required this.quality,
    this.rmsUv = 0.0,
    this.goertzel50Uv = 0.0,
    this.peakToPeakUv = 0.0,
    this.driftUv = 0.0,
    this.detail = '',
  });

  final String label;
  final ElectrodeQuality quality;

  /// RMS amplitude of the raw window (µV).
  final double rmsUv;

  /// Goertzel magnitude at 50 Hz (or 100 Hz harmonic, whichever is larger) (µV).
  final double goertzel50Uv;

  /// Peak-to-peak amplitude of the raw window (µV).
  final double peakToPeakUv;

  /// Peak-to-peak amplitude after 1 Hz highpass (drift indicator) (µV).
  final double driftUv;

  /// Human-readable detail string.
  final String detail;

  static const ElectrodeStatus unknown = ElectrodeStatus(
    label: '?',
    quality: ElectrodeQuality.critical,
  );
}

// ─── EEG Data ────────────────────────────────────────────────────────────────

/// A snapshot of EEG data from the bridge.
class EegSnapshot {
  const EegSnapshot({
    required this.raw,
    required this.clean,
    required this.sampleRate,
    required this.downsample,
    required this.timestamp,
    this.status,
    this.asrReady,
  });

  /// Per-channel raw data. [channelIndex][sampleIndex]
  final List<List<double>> raw;

  /// Per-channel ASR-cleaned data.
  final List<List<double>> clean;

  final int sampleRate;
  final int downsample;
  final DateTime timestamp;
  final String? status;
  final bool? asrReady;
}

/// Band power values.
class BandPowers {
  const BandPowers({
    this.delta = 0.0,
    this.theta = 0.0,
    this.alpha = 0.0,
    this.beta  = 0.0,
    this.gamma = 0.0,
    this.frontalTheta = 0.0,
    this.parietalAlpha = 0.0,
  });

  final double delta;
  final double theta;
  final double alpha;
  final double beta;
  final double gamma;
  final double frontalTheta;
  final double parietalAlpha;

  double get total => delta + theta + alpha + beta + gamma;

  Map<String, double> toMap() => {
    'delta': delta,
    'theta': theta,
    'alpha': alpha,
    'beta':  beta,
    'gamma': gamma,
    'frontal_theta': frontalTheta,
    'parietal_alpha': parietalAlpha,
  };

  factory BandPowers.fromMap(Map<String, dynamic> m) => BandPowers(
    delta: (m['delta'] as num?)?.toDouble() ?? 0.0,
    theta: (m['theta'] as num?)?.toDouble() ?? 0.0,
    alpha: (m['alpha'] as num?)?.toDouble() ?? 0.0,
    beta:  (m['beta']  as num?)?.toDouble() ?? 0.0,
    gamma: (m['gamma'] as num?)?.toDouble() ?? 0.0,
    frontalTheta: (m['frontal_theta'] as num?)?.toDouble() ?? 0.0,
    parietalAlpha: (m['parietal_alpha'] as num?)?.toDouble() ?? 0.0,
  );
}

// ─── Mental State ────────────────────────────────────────────────────────────

/// Cognitive workload levels based on EMA of Z-scored TAR.
enum WorkloadLevel { underload, optimal, overload }

/// Mental workload inference result.
class WorkloadState {
  const WorkloadState({
    required this.level,
    required this.score,
    required this.rawTar,
    required this.timestamp,
  });

  final WorkloadLevel level;

  /// Smoothed EMA Z-score.
  final double score;
  
  /// The raw Theta/Alpha ratio for logging/development.
  final double rawTar;
  final DateTime? timestamp;

  static final WorkloadState idle = WorkloadState(
    level: WorkloadLevel.optimal,
    score: 0.0,
    rawTar: 0.0,
    timestamp: null,
  );
}

// ─── Emotion ─────────────────────────────────────────────────────────────────

/// Emotion dimensions in the valence-arousal circumplex model.
class EmotionState {
  const EmotionState({
    required this.valence,
    required this.arousal,
    required this.label,
    required this.confidence,
    required this.timestamp,
  });

  /// -1.0 (negative) to 1.0 (positive).
  final double valence;

  /// -1.0 (calm) to 1.0 (excited).
  final double arousal;

  /// Human-readable label (e.g., "Happy", "Focused", "Stressed").
  final String label;

  /// Confidence of the classification (0..1).
  final double confidence;

  final DateTime? timestamp;

  static final EmotionState neutral = EmotionState(
    valence: 0.0,
    arousal: 0.0,
    label: 'Neutral',
    confidence: 0.0,
    timestamp: null,
  );
}

// ─── Analytics ───────────────────────────────────────────────────────────────

/// A summarized data point for the analytics charts.
class DailyInsight {
  const DailyInsight({
    required this.date,
    required this.avgBands,
    required this.avgWorkload,
    required this.dominantEmotion,
    required this.sessionMinutes,
  });

  final DateTime date;
  final BandPowers avgBands;
  final double avgWorkload;
  final String dominantEmotion;
  final int sessionMinutes;
}

/// Time-range filter for analytics.
enum AnalyticsRange {
  week(7, '7D'),
  month(30, '30D'),
  quarter(90, '90D'),
  year(365, '1Y');

  const AnalyticsRange(this.days, this.label);
  final int days;
  final String label;
}

// ─── Recommendation ──────────────────────────────────────────────────────────

/// A personalized recommendation.
class Recommendation {
  const Recommendation({
    required this.title,
    required this.description,
    required this.category,
    required this.icon,
    required this.timestamp,
  });

  final String title;
  final String description;
  final String category; // 'sleep', 'study', 'exercise', 'break'
  final String icon;
  final DateTime timestamp;
}

// ─── Epoch Voting ────────────────────────────────────────────────────────────

/// Result of the epoch voting mechanism.
enum EpochVerdict { accepted, rejected }

class EpochVote {
  const EpochVote({
    required this.verdict,
    required this.reason,
    required this.channelQualities,
  });

  final EpochVerdict verdict;
  final String reason;
  final List<ElectrodeQuality> channelQualities;
}

class SessionSummary {
  final double avgWorkload;
  final String dominantEmotion;
  final int durationSeconds;
  final DateTime timestamp;
  final int? labeledValence;
  final int? labeledArousal;

  const SessionSummary({
    required this.avgWorkload,
    required this.dominantEmotion,
    required this.durationSeconds,
    required this.timestamp,
    this.labeledValence,
    this.labeledArousal,
  });

  Map<String, dynamic> toMap() => {
    'avgWorkload': avgWorkload,
    'dominantEmotion': dominantEmotion,
    'durationSeconds': durationSeconds,
    'timestamp': timestamp.toIso8601String(),
    if (labeledValence != null) 'labeledValence': labeledValence,
    if (labeledArousal != null) 'labeledArousal': labeledArousal,
  };
}

