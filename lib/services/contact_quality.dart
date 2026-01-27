import 'dart:math' as math;

class ChannelQualityResult {
  ChannelQualityResult({
    required this.label,
    required this.detail,
  });

  final String label;
  final String detail;
}

class ContactQualityAnalyzer {
  ContactQualityAnalyzer({
    this.bandpassLowHz = 1.0,
    this.bandpassHighHz = 20.0,
    this.baselineSeconds = 10.0,
    this.gateStableWindows = 3,
    this.goodStableWindows = 2,
    this.badStableWindows = 5,
    this.minRmsUv = 0.3,
    this.maxRmsUv = 600.0,
    this.minP2PUv = 0.7,
    this.maxP2PUv = 1200.0,
    this.minStdUv = 0.1,
    this.maxLineNoiseRatio = 0.95,
  });

  final double bandpassLowHz;
  final double bandpassHighHz;
  final double baselineSeconds;
  final int gateStableWindows;
  final int goodStableWindows;
  final int badStableWindows;
  final double minRmsUv;
  final double maxRmsUv;
  final double minP2PUv;
  final double maxP2PUv;
  final double minStdUv;
  final double maxLineNoiseRatio;

  double? _lastSampleRate;
  int _baselineCount = 30;
  bool _baselineLocked = false;
  final List<_ChannelQualityState> _channels = [];

  void reset() {
    _channels.clear();
    _lastSampleRate = null;
    _baselineCount = 30;
    _baselineLocked = false;
  }

  bool get hasBaselineReady {
    if (_channels.isEmpty) {
      return false;
    }
    for (final channel in _channels) {
      if (channel.baseline.length < _baselineCount) {
        return false;
      }
    }
    return true;
  }

  ContactQualitySnapshot? snapshot({bool onlyIfReady = false}) {
    if (onlyIfReady && !hasBaselineReady) {
      return null;
    }
    final baselines = <List<double>>[];
    final labels = <String?>[];
    for (final channel in _channels) {
      baselines.add(List<double>.from(channel.baseline));
      labels.add(channel.stableLabel);
    }
    return ContactQualitySnapshot(
      baselines: baselines,
      stableLabels: labels,
      baselineCount: _baselineCount,
    );
  }

  bool applySnapshot(
    ContactQualitySnapshot snapshot, {
    required int? sampleRate,
    required int? downsample,
    required int channelCount,
  }) {
    if (snapshot.baselines.isEmpty || snapshot.baselines.length != channelCount) {
      return false;
    }
    final effectiveRate = _effectiveSampleRate(sampleRate, downsample);
    _ensureChannels(channelCount, effectiveRate);
    _baselineCount =
        snapshot.baselineCount > 0 ? snapshot.baselineCount : _baselineCount;
    for (var i = 0; i < channelCount; i++) {
      final channel = _channels[i];
      channel.baseline
        ..clear()
        ..addAll(snapshot.baselines[i]);
      channel.stableLabel =
          i < snapshot.stableLabels.length ? snapshot.stableLabels[i] : null;
      channel.gateStreak = gateStableWindows;
      channel.goodStreak = 0;
      channel.badStreak = 0;
    }
    _baselineLocked = true;
    return true;
  }

  List<ChannelQualityResult> update(
    List<List<double>> raw, {
    required int? sampleRate,
    required int? downsample,
  }) {
    if (raw.isEmpty) {
      return [];
    }
    final effectiveRate = _effectiveSampleRate(sampleRate, downsample);
    final channelCount = raw.length;
    _ensureChannels(channelCount, effectiveRate);
    _updateBaselineCount(raw.first, effectiveRate);

    final results = <ChannelQualityResult>[];
    for (var i = 0; i < channelCount; i++) {
      final series = raw[i];
      if (series.isEmpty) {
        results.add(
          ChannelQualityResult(label: 'Waiting', detail: 'No samples'),
        );
        continue;
      }
      final channel = _channels[i];
      final stats = _computeStats(series, channel.filter);
      final lineNoiseRatio = _lineNoiseRatio(series, effectiveRate);
      final lineNoiseOk =
          lineNoiseRatio == null || lineNoiseRatio <= maxLineNoiseRatio;
      final lowFail = stats.rms < minRmsUv ||
          stats.std < minStdUv ||
          stats.p2p < minP2PUv;
      final highFail = stats.rms > maxRmsUv || stats.p2p > maxP2PUv;
      final lineFail = !lineNoiseOk;
      final gateOk = !(lowFail || highFail || lineFail);

      if (gateOk) {
        channel.gateStreak += 1;
      } else {
        channel.gateStreak = 0;
      }

      if (gateOk && channel.gateStreak >= gateStableWindows) {
        channel.baseline.add(stats.rms);
        if (channel.baseline.length > _baselineCount) {
          channel.baseline.removeAt(0);
        }
      }

      if (!gateOk) {
        final detail = 'Gate fail - RMS ${stats.rms.toStringAsFixed(1)} uV';
        channel.goodStreak = 0;
        channel.badStreak = 0;
        if (lowFail) {
          results.add(ChannelQualityResult(label: 'Check', detail: detail));
        } else {
          results.add(ChannelQualityResult(label: 'Bad', detail: detail));
        }
        continue;
      }

      if (channel.baseline.length < _baselineCount) {
        final detail =
            'Calibrating ${channel.baseline.length}/$_baselineCount';
        results.add(ChannelQualityResult(label: 'Calibrating', detail: detail));
        continue;
      }

      final range = _baselineRange(channel.baseline);
      final inRange = stats.rms >= range.$1 && stats.rms <= range.$2;
      if (inRange) {
        channel.goodStreak += 1;
        channel.badStreak = 0;
      } else {
        channel.badStreak += 1;
        channel.goodStreak = 0;
      }
      if (channel.stableLabel == null) {
        channel.stableLabel = inRange ? 'Good' : 'Bad';
      } else if (inRange && channel.goodStreak >= goodStableWindows) {
        channel.stableLabel = 'Good';
      } else if (!inRange && channel.badStreak >= badStableWindows) {
        channel.stableLabel = 'Bad';
      }
      final label = channel.stableLabel ?? (inRange ? 'Good' : 'Bad');
      final detail =
          'RMS ${stats.rms.toStringAsFixed(1)} uV - '
          '${range.$1.toStringAsFixed(1)}-${range.$2.toStringAsFixed(1)} uV';
      results.add(ChannelQualityResult(label: label, detail: detail));
    }

    return results;
  }

  void _ensureChannels(int count, double? sampleRate) {
    if (_channels.length != count || _lastSampleRate != sampleRate) {
      _channels
        ..clear()
        ..addAll(List.generate(count, (_) => _ChannelQualityState()));
      for (final channel in _channels) {
        if (sampleRate != null && sampleRate > 2 * bandpassHighHz) {
          channel.filter = _BandpassFilter(
            sampleRate,
            bandpassLowHz,
            bandpassHighHz,
          );
        } else {
          channel.filter = null;
        }
        channel.reset();
      }
      _lastSampleRate = sampleRate;
      _baselineLocked = false;
    }
  }

  void _updateBaselineCount(List<double> series, double? sampleRate) {
    if (sampleRate == null || sampleRate <= 0 || series.isEmpty) {
      return;
    }
    if (_baselineLocked) {
      return;
    }
    final windowSeconds = series.length / sampleRate;
    if (windowSeconds <= 0) {
      return;
    }
    final required = math.max(10, (baselineSeconds / windowSeconds).round());
    _baselineCount = required;
  }

  double? _effectiveSampleRate(int? sampleRate, int? downsample) {
    if (sampleRate == null) {
      return null;
    }
    final factor = math.max(1, downsample ?? 1);
    return sampleRate / factor;
  }

  _SignalStats _computeStats(List<double> series, _BandpassFilter? filter) {
    if (series.isEmpty) {
      return const _SignalStats(rms: 0, std: 0, p2p: 0);
    }
    double sum = 0;
    double sumSq = 0;
    double minVal = double.infinity;
    double maxVal = double.negativeInfinity;
    for (final value in series) {
      final sample = filter?.process(value) ?? value;
      sum += sample;
      sumSq += sample * sample;
      if (sample < minVal) {
        minVal = sample;
      }
      if (sample > maxVal) {
        maxVal = sample;
      }
    }
    final n = series.length;
    final mean = sum / n;
    final variance = math.max(0, sumSq / n - mean * mean);
    final rms = math.sqrt(sumSq / n);
    final std = math.sqrt(variance);
    final p2p = (maxVal - minVal).abs();
    return _SignalStats(rms: rms, std: std, p2p: p2p);
  }

  double? _lineNoiseRatio(List<double> series, double? sampleRate) {
    if (sampleRate == null || sampleRate < 120 || series.isEmpty) {
      return null;
    }
    final p50 = _goertzelPower(series, sampleRate, 50);
    final p60 = _goertzelPower(series, sampleRate, 60);
    final total = _signalPower(series);
    if (total <= 0) {
      return null;
    }
    return math.max(p50, p60) / total;
  }

  double _signalPower(List<double> series) {
    if (series.isEmpty) {
      return 0;
    }
    double sumSq = 0;
    for (final v in series) {
      sumSq += v * v;
    }
    return sumSq / series.length;
  }

  double _goertzelPower(List<double> series, double sampleRate, double freq) {
    final n = series.length;
    final k = ((n * freq) / sampleRate).round();
    final omega = (2 * math.pi * k) / n;
    final coeff = 2 * math.cos(omega);
    double q0 = 0;
    double q1 = 0;
    double q2 = 0;
    for (final sample in series) {
      q0 = coeff * q1 - q2 + sample;
      q2 = q1;
      q1 = q0;
    }
    final power = q1 * q1 + q2 * q2 - q1 * q2 * coeff;
    return power / n;
  }

  (double, double) _baselineRange(List<double> values) {
    if (values.isEmpty) {
      return (minRmsUv, maxRmsUv);
    }
    final sorted = List<double>.from(values)..sort();
    final low = _percentile(sorted, 0);
    final high = _percentile(sorted, 100);
    var lower = (low - 10).clamp(minRmsUv, maxRmsUv);
    var upper = (high + 10).clamp(minRmsUv, maxRmsUv);
    if (upper < lower) {
      final temp = lower;
      lower = upper;
      upper = temp;
    }
    return (lower.toDouble(), upper.toDouble());
  }

  double _percentile(List<double> sorted, double percent) {
    if (sorted.isEmpty) {
      return 0;
    }
    final clamped = percent.clamp(0, 100).toDouble();
    final index = (clamped / 100) * (sorted.length - 1);
    final lower = index.floor();
    final upper = index.ceil();
    if (lower == upper) {
      return sorted[lower];
    }
    final weight = index - lower;
    return sorted[lower] * (1 - weight) + sorted[upper] * weight;
  }
}

class _ChannelQualityState {
  _BandpassFilter? filter;
  final List<double> baseline = [];
  int gateStreak = 0;
  int goodStreak = 0;
  int badStreak = 0;
  String? stableLabel;

  void reset() {
    baseline.clear();
    gateStreak = 0;
    goodStreak = 0;
    badStreak = 0;
    stableLabel = null;
  }
}

class _SignalStats {
  const _SignalStats({
    required this.rms,
    required this.std,
    required this.p2p,
  });

  final double rms;
  final double std;
  final double p2p;
}

class ContactQualitySnapshot {
  const ContactQualitySnapshot({
    required this.baselines,
    required this.stableLabels,
    required this.baselineCount,
  });

  final List<List<double>> baselines;
  final List<String?> stableLabels;
  final int baselineCount;
}

class ContactQualitySessionCache {
  static ContactQualitySnapshot? baseline;
}

class _BandpassFilter {
  _BandpassFilter(double sampleRate, double lowCut, double highCut)
      : _lowPass = _Biquad.lowPass(sampleRate, highCut),
        _highPass = _Biquad.highPass(sampleRate, lowCut);

  final _Biquad _lowPass;
  final _Biquad _highPass;

  double process(double input) {
    return _lowPass.process(_highPass.process(input));
  }
}

class _Biquad {
  _Biquad._(this._b0, this._b1, this._b2, this._a1, this._a2);

  final double _b0;
  final double _b1;
  final double _b2;
  final double _a1;
  final double _a2;

  double _x1 = 0;
  double _x2 = 0;
  double _y1 = 0;
  double _y2 = 0;

  factory _Biquad.lowPass(double sampleRate, double cutoff, {double q = 0.707}) {
    final omega = 2 * math.pi * cutoff / sampleRate;
    final sin = math.sin(omega);
    final cos = math.cos(omega);
    final alpha = sin / (2 * q);
    final b0 = (1 - cos) / 2;
    final b1 = 1 - cos;
    final b2 = (1 - cos) / 2;
    final a0 = 1 + alpha;
    final a1 = -2 * cos;
    final a2 = 1 - alpha;
    return _Biquad._(b0 / a0, b1 / a0, b2 / a0, a1 / a0, a2 / a0);
  }

  factory _Biquad.highPass(double sampleRate, double cutoff, {double q = 0.707}) {
    final omega = 2 * math.pi * cutoff / sampleRate;
    final sin = math.sin(omega);
    final cos = math.cos(omega);
    final alpha = sin / (2 * q);
    final b0 = (1 + cos) / 2;
    final b1 = -(1 + cos);
    final b2 = (1 + cos) / 2;
    final a0 = 1 + alpha;
    final a1 = -2 * cos;
    final a2 = 1 - alpha;
    return _Biquad._(b0 / a0, b1 / a0, b2 / a0, a1 / a0, a2 / a0);
  }

  double process(double input) {
    final output =
        _b0 * input + _b1 * _x1 + _b2 * _x2 - _a1 * _y1 - _a2 * _y2;
    _x2 = _x1;
    _x1 = input;
    _y2 = _y1;
    _y1 = output;
    return output;
  }
}
