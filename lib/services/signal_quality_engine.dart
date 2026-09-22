import 'dart:math' as math;
import 'dart:developer' as developer;

import '../core/models.dart';
import '../core/constants.dart';

// ─── Threshold Configuration ─────────────────────────────────────────────────

/// Per-channel threshold configuration for contact quality detection.
///
/// Defaults are derived from Unicorn Hybrid Black hardware specifications:
/// - 24-bit ADC, ±750mV input sensitivity
/// - Scale factor: 4500000/50331642 ≈ 0.0894 µV/bit
/// - Typical dry electrode RMS: ~15 µV (published validation studies)
/// - 4096× oversampling for improved SNR
class ChannelThresholds {
  const ChannelThresholds({
    this.railingThresholdUv = 375000.0,
    this.flatlineThresholdUv = 0.5,
    this.redRmsUv = 200.0,
    this.yellowRmsUv = 120.0,
    this.redGoertzelUv = 200.0,
    this.yellowGoertzelUv = 120.0,
    this.driftThresholdUv = 500.0,
    this.hysteresisRatio = 0.8,
  });

  /// ADC railing: |mean| above this → RED. Half of ±750mV saturation range.
  final double railingThresholdUv;

  /// Flatline: peak-to-peak below this → RED. Electrode shorted or disconnected.
  final double flatlineThresholdUv;

  /// RMS above this → RED. ~2.2× typical raw good-contact RMS (~90 µV on unfiltered Unicorn data).
  final double redRmsUv;

  /// RMS above this → YELLOW. ~1.3× typical raw good-contact RMS.
  final double yellowRmsUv;

  /// 50Hz Goertzel RMS above this → RED. Disconnected electrode antenna effect.
  /// Good contact on raw Unicorn data shows ~85 µV at 50Hz (Egypt mains).
  final double redGoertzelUv;

  /// 50Hz Goertzel RMS above this → YELLOW. Degrading contact.
  final double yellowGoertzelUv;

  /// Drift peak-to-peak after 1Hz highpass above this → YELLOW.
  /// Raw DC-coupled data shows ~300 µV drift with good contact.
  final double driftThresholdUv;

  /// Hysteresis band: recovery threshold = nominal × this ratio (e.g., 0.8 = 20% band).
  final double hysteresisRatio;
}

// ─── Contact Quality Engine ──────────────────────────────────────────────────

/// Best-effort contact quality detection engine for the Unicorn Hybrid Black.
///
/// Integrates five independent checks per electrode:
/// 1. Railing check (ADC saturation)
/// 2. Flatline check (no signal)
/// 3. 50Hz antenna test (Goertzel at 50Hz + 100Hz harmonic, Egyptian grid)
/// 4. RMS variance gating (movement/loose contact)
/// 5. Drift test (slow baseline wander from sweat/gel)
///
/// Features:
/// - Per-channel threshold architecture (uniform defaults, trivial overrides)
/// - Hysteresis to prevent flickering between states
/// - Debouncing state machine (3-second history buffer)
/// - Transition logging for threshold tuning
/// - Epoch acceptance policy (≥2 RED → reject, ≥3 YELLOW for >2s → reject)
class ContactQualityEngine {
  ContactQualityEngine({
    this.sampleRate = 250.0,
    this.smoothingWindowMs = 750,
  }) {
    // Initialize uniform thresholds for all channels
    for (final label in kChannelLabels) {
      _thresholds[label] = const ChannelThresholds();
    }
  }

  final double sampleRate;
  final int smoothingWindowMs;

  /// Per-channel thresholds — start uniform, override per-channel as needed.
  final Map<String, ChannelThresholds> _thresholds = {};

  /// Per-channel state machines.
  final Map<String, _ChannelState> _channels = {};

  /// Consecutive epochs with ≥3 YELLOW channels (for epoch acceptance policy).
  int _consecutiveYellowEpochs = 0;

  // ── Public API ─────────────────────────────────────────────────────────────

  /// Override thresholds for a specific channel (e.g., frontal Fz may need
  /// different values than occipital Oz due to proximity to eyes/muscles).
  void setChannelThresholds(String label, ChannelThresholds t) {
    _thresholds[label] = t;
  }

  /// Process a window of raw EEG data for one channel and return its quality.
  ///
  /// The window should be 500ms–1s of data (125–250 samples at 250Hz).
  ElectrodeStatus processWindow(String label, List<double> rawSamples) {
    if (rawSamples.isEmpty) {
      return ElectrodeStatus(
        label: label,
        quality: ElectrodeQuality.critical,
        detail: 'No data',
      );
    }

    final t = _thresholds[label] ?? const ChannelThresholds();

    // ── 1. Basic statistics ──────────────────────────────────────────────
    double sum = 0.0;
    double minVal = double.infinity;
    double maxVal = double.negativeInfinity;
    for (final v in rawSamples) {
      sum += v;
      if (v < minVal) minVal = v;
      if (v > maxVal) maxVal = v;
    }
    final mean = sum / rawSamples.length;
    final peakToPeak = maxVal - minVal;

    // ── 2. Hardware fault checks (instant RED) ───────────────────────────
    if (mean.abs() > t.railingThresholdUv) {
      return _applyDebounce(
        label, ElectrodeQuality.critical, t,
        rms: 0.0, goertzel: 0.0, p2p: peakToPeak, drift: 0.0,
        detail: 'RAILING: mean ${mean.toStringAsFixed(0)} µV',
      );
    }
    if (peakToPeak < t.flatlineThresholdUv) {
      return _applyDebounce(
        label, ElectrodeQuality.critical, t,
        rms: 0.0, goertzel: 0.0, p2p: peakToPeak, drift: 0.0,
        detail: 'FLATLINE: p2p ${peakToPeak.toStringAsFixed(2)} µV',
      );
    }

    // ── 3. De-mean the signal ────────────────────────────────────────────
    // The Unicorn is DC-coupled — raw data sits on a ~150mV baseline.
    // All frequency-domain and variance metrics must operate on the
    // zero-mean signal, otherwise the DC offset dominates everything.
    final demeaned = List<double>.generate(
      rawSamples.length, (i) => rawSamples[i] - mean,
    );

    // ── 4. 50Hz antenna test (Goertzel) ──────────────────────────────────
    // Strictly 50Hz (Egyptian power grid) + 100Hz first harmonic.
    final goertzel50 = _goertzelRms(demeaned, sampleRate, 50.0);
    final goertzel100 = _goertzelRms(demeaned, sampleRate, 100.0);
    final goertzel = math.max(goertzel50, goertzel100);

    // ── 5. RMS of the de-meaned window ───────────────────────────────────
    final rms = _rms(demeaned);

    // ── 6. Drift test ────────────────────────────────────────────────────
    final filtered = _simpleHighpass(demeaned, sampleRate, 1.0);
    double filtMin = double.infinity;
    double filtMax = double.negativeInfinity;
    for (final v in filtered) {
      if (v < filtMin) filtMin = v;
      if (v > filtMax) filtMax = v;
    }
    final drift = filtMax - filtMin;

    // ── 6. Determine instant quality ─────────────────────────────────────
    ElectrodeQuality instantQ;
    if (goertzel > t.redGoertzelUv || rms > t.redRmsUv) {
      instantQ = ElectrodeQuality.critical;
    } else if (goertzel > t.yellowGoertzelUv ||
               rms > t.yellowRmsUv ||
               drift > t.driftThresholdUv) {
      instantQ = ElectrodeQuality.unstable;
    } else {
      instantQ = ElectrodeQuality.good;
    }

    // ── 7. Apply hysteresis ──────────────────────────────────────────────
    final state = _channels.putIfAbsent(label, () => _ChannelState());
    if (state.currentQuality != null) {
      instantQ = _applyHysteresis(instantQ, state.currentQuality!, t,
          rms: rms, goertzel: goertzel, drift: drift);
    }

    // ── 8. Build detail string ───────────────────────────────────────────
    final detail = 'RMS ${rms.toStringAsFixed(1)} µV | '
        '50Hz ${goertzel.toStringAsFixed(1)} µV | '
        'Drift ${drift.toStringAsFixed(0)} µV';

    return _applyDebounce(
      label, instantQ, t,
      rms: rms, goertzel: goertzel, p2p: peakToPeak, drift: drift,
      detail: detail,
    );
  }

  /// Evaluate an entire epoch across all channels.
  ///
  /// Epoch acceptance policy:
  /// - REJECT if ≥ 2 channels are RED (critical).
  /// - REJECT if ≥ 3 channels are YELLOW (unstable) for > 2 consecutive seconds.
  /// - Otherwise ACCEPT.
  EpochVote voteOnEpoch(List<ElectrodeStatus> channelStatuses) {
    final qualities = channelStatuses.map((s) => s.quality).toList();
    final redCount = qualities.where((q) => q == ElectrodeQuality.critical).length;
    final yellowCount = qualities.where((q) => q == ElectrodeQuality.unstable).length;

    // Rule 1: ≥ 2 RED channels → reject
    if (redCount >= 2) {
      _consecutiveYellowEpochs = 0;
      return EpochVote(
        verdict: EpochVerdict.rejected,
        reason: '$redCount channels in critical state',
        channelQualities: qualities,
      );
    }

    // Rule 2: ≥ 3 YELLOW channels for > 2 consecutive seconds
    if (yellowCount >= 3) {
      _consecutiveYellowEpochs++;
    } else {
      _consecutiveYellowEpochs = 0;
    }

    if (_consecutiveYellowEpochs >= 2) {
      return EpochVote(
        verdict: EpochVerdict.rejected,
        reason: '$yellowCount unstable channels for ${_consecutiveYellowEpochs}s',
        channelQualities: qualities,
      );
    }

    // All checks passed
    final reason = redCount == 0 && yellowCount == 0
        ? 'All channels good'
        : '$yellowCount unstable, $redCount critical (acceptable)';

    return EpochVote(
      verdict: EpochVerdict.accepted,
      reason: reason,
      channelQualities: qualities,
    );
  }

  /// Reset all channel states and counters.
  void reset() {
    _channels.clear();
    _consecutiveYellowEpochs = 0;
  }

  // ── Private: Hysteresis ────────────────────────────────────────────────────

  /// Apply hysteresis when recovering from a worse state to a better state.
  /// Recovery thresholds are multiplied by hysteresisRatio (e.g., 0.8 = 20% band).
  ElectrodeQuality _applyHysteresis(
    ElectrodeQuality instantQ,
    ElectrodeQuality currentQ,
    ChannelThresholds t, {
    required double rms,
    required double goertzel,
    required double drift,
  }) {
    // Only apply hysteresis when trying to recover (better state)
    if (instantQ.index < currentQ.index) {
      // Recovering from critical → unstable or good
      if (currentQ == ElectrodeQuality.critical) {
        // Must be clearly below RED thresholds (with hysteresis band)
        if (goertzel > t.redGoertzelUv * t.hysteresisRatio ||
            rms > t.redRmsUv * t.hysteresisRatio) {
          return ElectrodeQuality.critical; // Stay RED
        }
      }
      // Recovering from unstable → good
      if (currentQ == ElectrodeQuality.unstable &&
          instantQ == ElectrodeQuality.good) {
        if (goertzel > t.yellowGoertzelUv * t.hysteresisRatio ||
            rms > t.yellowRmsUv * t.hysteresisRatio ||
            drift > t.driftThresholdUv * t.hysteresisRatio) {
          return ElectrodeQuality.unstable; // Stay YELLOW
        }
      }
    }
    return instantQ;
  }

  // ── Private: Debouncing ────────────────────────────────────────────────────

  ElectrodeStatus _applyDebounce(
    String label,
    ElectrodeQuality instantQ,
    ChannelThresholds t, {
    required double rms,
    required double goertzel,
    required double p2p,
    required double drift,
    required String detail,
  }) {
    final state = _channels.putIfAbsent(label, () => _ChannelState());

    // Add to rolling history (3 entries ≈ 3 seconds at ~1Hz update rate)
    state.history.add(instantQ);
    if (state.history.length > 3) {
      state.history.removeAt(0);
    }

    // Only flip debounced state when ALL recent entries agree
    final allAgree = state.history.isNotEmpty &&
        state.history.every((q) => q == state.history.last);

    ElectrodeQuality debouncedQ;
    if (allAgree) {
      final newQ = state.history.last;
      // Log transition if state actually changed
      if (state.currentQuality != null && state.currentQuality != newQ) {
        _logTransition(label, state.currentQuality!, newQ, rms, goertzel, p2p, drift);
      }
      state.currentQuality = newQ;
      debouncedQ = newQ;
    } else {
      // Keep previous state during disagreement (debounce)
      debouncedQ = state.currentQuality ?? ElectrodeQuality.calibrating;
    }

    return ElectrodeStatus(
      label: label,
      quality: debouncedQ,
      rmsUv: rms,
      goertzel50Uv: goertzel,
      peakToPeakUv: p2p,
      driftUv: drift,
      detail: detail,
    );
  }

  // ── Private: Transition Logging ────────────────────────────────────────────

  void _logTransition(
    String label,
    ElectrodeQuality oldQ,
    ElectrodeQuality newQ,
    double rms,
    double goertzel,
    double p2p,
    double drift,
  ) {
    developer.log(
      '[$label] ${oldQ.name.toUpperCase()} → ${newQ.name.toUpperCase()} | '
      'RMS=${rms.toStringAsFixed(1)}µV '
      'G50=${goertzel.toStringAsFixed(1)}µV '
      'P2P=${p2p.toStringAsFixed(1)}µV '
      'Drift=${drift.toStringAsFixed(0)}µV',
      name: 'ContactQuality',
      time: DateTime.now(),
    );
  }

  // ── Private: DSP Helpers ───────────────────────────────────────────────────

  /// Goertzel algorithm to compute true RMS amplitude at a specific frequency.
  double _goertzelRms(List<double> data, double fs, double freq) {
    if (data.isEmpty || fs < 2 * freq) return 0.0;
    final n = data.length;
    final k = ((n * freq) / fs).round();
    final omega = (2 * math.pi * k) / n;
    final coeff = 2 * math.cos(omega);
    double q0 = 0, q1 = 0, q2 = 0;
    for (final sample in data) {
      q0 = coeff * q1 - q2 + sample;
      q2 = q1;
      q1 = q0;
    }
    // DFT magnitude squared, then convert to RMS: |X(k)|*sqrt(2)/N
    final magnitudeSq = q1 * q1 + q2 * q2 - q1 * q2 * coeff;
    final rmsSq = magnitudeSq * 2.0 / (n * n);
    return math.sqrt(rmsSq.abs());
  }

  /// Simple first-order IIR highpass filter.
  List<double> _simpleHighpass(List<double> data, double fs, double cutoff) {
    if (data.length < 2) return List.from(data);
    final rc = 1.0 / (2.0 * math.pi * cutoff);
    final dt = 1.0 / fs;
    final alpha = rc / (rc + dt);
    final out = List<double>.filled(data.length, 0.0);
    out[0] = data[0];
    for (var i = 1; i < data.length; i++) {
      out[i] = alpha * (out[i - 1] + data[i] - data[i - 1]);
    }
    return out;
  }

  /// Root Mean Square of a data array.
  double _rms(List<double> data) {
    if (data.isEmpty) return 0.0;
    double sumSq = 0.0;
    for (final v in data) {
      sumSq += v * v;
    }
    return math.sqrt(sumSq / data.length);
  }
}

// ─── Private State ───────────────────────────────────────────────────────────

class _ChannelState {
  /// Rolling quality history for debouncing (3 entries ≈ 3 seconds).
  final List<ElectrodeQuality> history = [];

  /// Debounced official quality state.
  ElectrodeQuality? currentQuality;
}
