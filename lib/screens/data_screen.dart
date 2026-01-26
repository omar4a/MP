import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import '../custom_widgets/scaffold.dart';

/// DATA Screen - Real-time EEG visualization like Unicorn Suite
///
/// Based on Unicorn Hybrid Black specifications:
/// - 8 channels: Electrode Map 1-8
/// - 250 Hz sample rate, 24-bit resolution
/// - Signal quality based on RMS amplitude thresholds
///
/// References:
/// - https://github.com/unicorn-bi/Unicorn-Suite-Hybrid-Black
/// - https://robertoostenveld.nl/unicorn-hybrid-black/

enum _WsStatus { disconnected, connecting, connected, error }

/// Signal quality state for each channel
enum SignalQuality { good, bad, unknown }

/// Channel label mappings for Unicorn Hybrid Black (Electrode Map 1-8)
const List<String> kChannelNames = [
  'Channel 1',
  'Channel 2',
  'Channel 3',
  'Channel 4',
  'Channel 5',
  'Channel 6',
  'Channel 7',
  'Channel 8',
];

/// Signal quality thresholds for Unicorn Hybrid Black
///
/// BrainFlow returns data in raw units (not µV directly).
/// Unicorn: 24-bit ADC, ±750mV range → ~0.089 µV/LSB
/// Typical EEG: 10-100 µV → raw values ~100,000-1,000,000
///
/// Based on observed RMS ~170,000 for normal signal:
/// - Flatline: RMS < 10,000 (electrode disconnected)
/// - Good: RMS 10,000 - 500,000 (normal EEG range)
/// - Bad/Noise: RMS > 500,000 (floating/saturated)
class SignalQualityConfig {
  /// Minimum RMS for valid signal (below = flatline/disconnected)
  final double minRms;
  /// Maximum RMS for valid signal (above = floating/noise)
  final double maxRms;
  /// Conversion factor to µV (Unicorn: ~0.089 µV/LSB, but varies)
  final double toMicrovolts;
  /// Impedance thresholds in kOhm
  final double impedanceExcellent;
  final double impedanceAcceptable;
  final double impedancePoor;
  /// Amplitude (peak-to-peak) thresholds in µV
  final double minP2PUv;
  final double maxP2PUv;
  /// Standard deviation thresholds in µV
  final double minStdUv;
  final double maxStdUv;
  /// Line noise ratio threshold (line power / total power)
  final double lineNoiseRatioBad;
  /// Correlation threshold (abs) for neighbor comparison
  final double correlationBad;

  const SignalQualityConfig({
    this.minRms = 10000.0,     // Flatline threshold
    this.maxRms = 500000.0,    // Noise/floating threshold
    this.toMicrovolts = 0.0001, // Approximate: divide by 10000 to get ~µV
    this.impedanceExcellent = 5.0,
    this.impedanceAcceptable = 20.0,
    this.impedancePoor = 50.0,
    this.minP2PUv = 5.0,
    this.maxP2PUv = 300.0,
    this.minStdUv = 1.0,
    this.maxStdUv = 150.0,
    this.lineNoiseRatioBad = 0.35,
    this.correlationBad = 0.08,
  });

  SignalQuality evaluate(double rms) {
    if (rms < minRms) return SignalQuality.bad;   // Flatline
    if (rms > maxRms) return SignalQuality.bad;   // Floating/noise
    return SignalQuality.good;
  }

}

class DataScreen extends StatefulWidget {
  const DataScreen({super.key});

  @override
  State<DataScreen> createState() => _DataScreenState();
}

class _DataScreenState extends State<DataScreen> {
  final TextEditingController _wsUrlController = TextEditingController();
  WebSocketChannel? _wsChannel;
  StreamSubscription? _wsSub;

  _WsStatus _wsStatus = _WsStatus.disconnected;
  String? _wsError;

  // Per-channel signal quality
  List<SignalQuality> _channelQualities = List.filled(8, SignalQuality.unknown);
  List<double> _channelRms = List.filled(8, 0.0);
  List<String> _channelReasons = List.filled(8, '');
  List<double?> _channelImpedance = List.filled(8, null);

  int? _sampleRate;
  int? _downsample;
  double? _mainsHz;
  int _lastWsUpdateMs = 0;
  String? _streamStatus;

  // Display options
  bool _showFiltered = false;
  bool _showGedai = false;
  bool _autoScale = true;
  double _amplitudeScale = 200.0; // uV per half-screen
  final SignalQualityConfig _qualityConfig = const SignalQualityConfig();

  // Rolling buffers (per channel)
  final List<List<double>> _rawBuffer = List.generate(8, (_) => <double>[]);
  final List<List<double>> _standardBuffer = List.generate(8, (_) => <double>[]);
  final List<List<double>> _gedaiBuffer = List.generate(8, (_) => <double>[]);
  List<double> _artifactP2P = List.filled(8, 0.0);
  List<double> _channelCenters = List.filled(8, 0.0);
  List<double> _channelRanges = List.filled(8, 1.0);
  double _bufferSeconds = 3.0;
  double _artifactWindowSeconds = 0.25;
  int _bufferSize = 0;
  int _lastScaleUpdateMs = 0;
  int _lastPaintMs = 0;
  bool _pendingRepaint = false;
  Timer? _repaintTimer;

  // GEDAI info
  int _nArtifactComponents = 0;
  double _sensaiScore = 0.0;

  @override
  void initState() {
    super.initState();
    _wsUrlController.text = 'ws://localhost:8765';
    _repaintTimer = Timer.periodic(const Duration(milliseconds: 33), (_) {
      if (!mounted) return;
      if (_pendingRepaint) {
        _pendingRepaint = false;
        _lastPaintMs = DateTime.now().millisecondsSinceEpoch;
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    _disconnectWs(updateState: false);
    _repaintTimer?.cancel();
    _wsUrlController.dispose();
    super.dispose();
  }

  void _connectWs() {
    final url = _wsUrlController.text.trim();
    if (url.isEmpty) {
      setState(() {
        _wsStatus = _WsStatus.error;
        _wsError = 'WebSocket URL is empty.';
      });
      return;
    }
    _disconnectWs(updateState: false);
    setState(() {
      _wsStatus = _WsStatus.connecting;
      _wsError = null;
    });
    try {
      final channel = WebSocketChannel.connect(Uri.parse(url));
      _wsChannel = channel;
      _wsSub = channel.stream.listen(
        _handleWsMessage,
        onError: (error) {
          if (!mounted) return;
          setState(() {
            _wsStatus = _WsStatus.error;
            _wsError = error.toString();
          });
        },
        onDone: () {
          if (!mounted) return;
          setState(() => _wsStatus = _WsStatus.disconnected);
        },
      );
    } catch (error) {
      setState(() {
        _wsStatus = _WsStatus.error;
        _wsError = error.toString();
      });
    }
  }

  void _disconnectWs({bool updateState = true}) {
    _wsSub?.cancel();
    _wsSub = null;
    _wsChannel?.sink.close();
    _wsChannel = null;
    if (updateState && mounted) {
      setState(() {
        _wsStatus = _WsStatus.disconnected;
        _wsError = null;
      });
    }
  }

  void _scheduleRepaint({bool force = false}) {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (force || now - _lastPaintMs >= 33) {
      _lastPaintMs = now;
      if (mounted) {
        setState(() {});
      }
    } else {
      _pendingRepaint = true;
    }
  }

  int _computeBufferSize() {
    final fs = _effectiveSampleRate() ?? 250.0;
    final count = (fs * _bufferSeconds).round();
    return count.clamp(128, 4000);
  }

  void _ensureBufferSize() {
    final nextSize = _computeBufferSize();
    if (nextSize == _bufferSize) return;
    _bufferSize = nextSize;
    _trimBuffers();
  }

  void _trimBuffers() {
    void trim(List<List<double>> buffers) {
      for (final series in buffers) {
        if (series.length > _bufferSize) {
          series.removeRange(0, series.length - _bufferSize);
        }
      }
    }

    trim(_rawBuffer);
    trim(_standardBuffer);
    trim(_gedaiBuffer);
  }

  void _clearBuffers() {
    for (final series in _rawBuffer) {
      series.clear();
    }
    for (final series in _standardBuffer) {
      series.clear();
    }
    for (final series in _gedaiBuffer) {
      series.clear();
    }
    _artifactP2P = List.filled(8, 0.0);
    _channelCenters = List.filled(8, 0.0);
    _channelRanges = List.filled(8, 1.0);
  }

  void _appendToBuffer(List<List<double>> incoming, List<List<double>> buffers) {
    if (incoming.isEmpty) return;
    final limit = _bufferSize > 0 ? _bufferSize : 750;
    final count = math.min(incoming.length, buffers.length);
    for (var i = 0; i < count; i++) {
      final samples = incoming[i];
      if (samples.isEmpty) continue;
      final dest = buffers[i];
      dest.addAll(samples);
      if (dest.length > limit) {
        dest.removeRange(0, dest.length - limit);
      }
    }
  }

  int _artifactWindowSamples() {
    final fs = _effectiveSampleRate() ?? 250.0;
    final count = (fs * _artifactWindowSeconds).round();
    return count.clamp(8, 500);
  }

  void _updateArtifactMetrics() {
    final window = _artifactWindowSamples();
    final p2p = List<double>.filled(8, 0.0);

    for (var i = 0; i < 8; i++) {
      final series = _rawBuffer[i];
      if (series.isEmpty) continue;
      final start = math.max(0, series.length - window);
      double minVal = double.infinity;
      double maxVal = double.negativeInfinity;
      int count = 0;
      for (var idx = start; idx < series.length; idx++) {
        final v = series[idx];
        if (v < minVal) minVal = v;
        if (v > maxVal) maxVal = v;
        count++;
      }
      if (count > 0) {
        p2p[i] = (maxVal - minVal).abs();
      }
    }

    _artifactP2P = p2p;
  }

  void _updateCenterAndScale(int nowMs) {
    if (nowMs - _lastScaleUpdateMs < 250 && _lastScaleUpdateMs != 0) return;
    _lastScaleUpdateMs = nowMs;

    final centers = List<double>.filled(8, 0.0);
    final ranges = List<double>.filled(8, 1.0);

    for (var i = 0; i < 8; i++) {
      final series = _rawBuffer[i];
      if (series.isEmpty) continue;
      final sorted = List<double>.from(series)..sort();
      final medianRaw = _medianSorted(sorted);
      final madRaw = _madFromSorted(sorted, medianRaw);
      final sigmaRaw = madRaw * 1.4826;
      double rangeRaw = sigmaRaw * 6.0;
      if (rangeRaw <= 1e-6) {
        final minVal = sorted.first;
        final maxVal = sorted.last;
        rangeRaw = (maxVal - minVal).abs() / 2.0;
      }
      if (rangeRaw < 1.0) rangeRaw = 1.0;

      final factor = _qualityConfig.toMicrovolts;
      centers[i] = medianRaw * factor;
      final rangeUv = rangeRaw * factor;
      ranges[i] = rangeUv < 1e-6 ? 1.0 : rangeUv;
    }

    _channelCenters = centers;
    _channelRanges = ranges;
  }

  double _medianSorted(List<double> sorted) {
    if (sorted.isEmpty) return 0.0;
    final mid = sorted.length ~/ 2;
    if (sorted.length.isOdd) return sorted[mid];
    return (sorted[mid - 1] + sorted[mid]) / 2.0;
  }

  double _madFromSorted(List<double> sorted, double median) {
    if (sorted.isEmpty) return 0.0;
    final deviations = sorted.map((v) => (v - median).abs()).toList()..sort();
    return _medianSorted(deviations);
  }

  void _handleWsMessage(dynamic message) {
    String payloadText;
    if (message is String) {
      payloadText = message;
    } else if (message is List<int>) {
      payloadText = utf8.decode(message);
    } else {
      return;
    }

    Map<String, dynamic> payload;
    try {
      final decoded = jsonDecode(payloadText);
      if (decoded is! Map) return;
      payload = decoded.map((key, value) => MapEntry(key.toString(), value));
    } catch (_) {
      return;
    }

    // Parse all three data streams
    final raw = _parseMatrix(payload['raw']);
    final standard = _parseMatrix(payload['standard']);
    final gedai = _parseMatrix(payload['gedai']);
    final status = _asString(payload['status']);
    final sampleRate = _asInt(payload['sampleRate']);
    final downsample = _asInt(payload['downsample']);
    final impedance = _parseVector(payload['impedanceKOhm']);
    final mainsHz = _asDouble(payload['mainsHz']);

    // Parse GEDAI info
    final gedaiInfo = payload['gedaiInfo'];
    if (gedaiInfo is Map) {
      _nArtifactComponents = _asInt(gedaiInfo['nArtifactComponents']) ?? 0;
      final sensai = gedaiInfo['sensai'];
      if (sensai is Map) {
        _sensaiScore = _asDouble(sensai['score']) ?? 0.0;
      }
    }

    // Calculate per-channel signal quality from RMS
    _updateChannelQualities(raw, impedance);

    if (sampleRate != null) {
      _sampleRate = sampleRate;
    }
    if (downsample != null) {
      _downsample = downsample;
    }
    if (mainsHz != null && mainsHz > 0) {
      _mainsHz = mainsHz;
    }

    _channelImpedance = impedance.isNotEmpty
        ? _padImpedance(impedance, 8)
        : List<double?>.filled(8, null);

    _ensureBufferSize();
    if (raw.isNotEmpty) _appendToBuffer(raw, _rawBuffer);
    if (standard.isNotEmpty) _appendToBuffer(standard, _standardBuffer);
    if (gedai.isNotEmpty) _appendToBuffer(gedai, _gedaiBuffer);

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    _wsStatus = _WsStatus.connected;
    _lastWsUpdateMs = nowMs;
    _streamStatus = status;

    if (status == 'stopped') {
      _channelQualities = List.filled(8, SignalQuality.unknown);
      _channelReasons = List.filled(8, '');
      _channelImpedance = List.filled(8, null);
      _clearBuffers();
    }

    _updateArtifactMetrics();
    _updateCenterAndScale(nowMs);
    _scheduleRepaint(force: true);
  }

  void _updateChannelQualities(List<List<double>> rawData, List<double> impedance) {
    if (rawData.isEmpty) return;

    final qualities = <SignalQuality>[];
    final rmsValues = <double>[];
    final reasons = <String>[];

    for (var ch = 0; ch < rawData.length && ch < 8; ch++) {
      final samples = rawData[ch];
      if (samples.isEmpty) {
        qualities.add(SignalQuality.unknown);
        rmsValues.add(0.0);
        reasons.add('No signal');
        continue;
      }

      // Calculate RMS, mean, std, and range in one pass
      double sum = 0.0;
      double sumSquares = 0.0;
      double minVal = double.infinity;
      double maxVal = double.negativeInfinity;
      for (final s in samples) {
        sum += s;
        sumSquares += s * s;
        if (s < minVal) minVal = s;
        if (s > maxVal) maxVal = s;
      }
      final n = samples.length;
      final mean = sum / n;
      final rms = math.sqrt(sumSquares / n);
      final variance = (sumSquares / n) - (mean * mean);
      final std = variance > 0 ? math.sqrt(variance) : 0.0;
      final p2p = (maxVal - minVal).abs();
      final p2pUv = p2p * _qualityConfig.toMicrovolts;
      final stdUv = std * _qualityConfig.toMicrovolts;
      rmsValues.add(rms);

      // Compute line noise ratio (Goertzel) and correlation
      final effectiveHz = _effectiveSampleRate();
      final lineNoiseRatio = (effectiveHz != null && effectiveHz > 0)
          ? _lineNoiseRatio(samples, effectiveHz, _mainsHz ?? 50.0)
          : null;
      final corr = _neighborCorrelation(rawData, ch);

      // Impedance if provided
      final impedanceKOhm = ch < impedance.length ? impedance[ch] : null;

      // Build reason list in priority order
      final issues = <String>[];

      if (impedanceKOhm != null && impedanceKOhm > 0) {
        if (impedanceKOhm > _qualityConfig.impedancePoor) {
          issues.add('Very poor contact (Z ${_formatImpedance(impedanceKOhm)})');
        } else if (impedanceKOhm > _qualityConfig.impedanceAcceptable) {
          issues.add('Poor contact (Z ${_formatImpedance(impedanceKOhm)})');
        }
      }

      if (p2pUv < _qualityConfig.minP2PUv || stdUv < _qualityConfig.minStdUv) {
        issues.add('No signal (flatline)');
      } else if (p2pUv > _qualityConfig.maxP2PUv || stdUv > _qualityConfig.maxStdUv) {
        issues.add('Signal too large');
      }

      if (lineNoiseRatio != null &&
          lineNoiseRatio > _qualityConfig.lineNoiseRatioBad) {
        issues.add('Line noise ${(_mainsHz ?? 50).toInt()}Hz');
      }

      if (corr != null &&
          corr.abs() < _qualityConfig.correlationBad &&
          stdUv >= _qualityConfig.minStdUv) {
        issues.add('Low correlation');
      }

      final quality = issues.isEmpty ? SignalQuality.good : SignalQuality.bad;
      qualities.add(quality);
      reasons.add(issues.isNotEmpty ? issues.first : '');
    }

    // Pad to 8 channels if needed
    while (qualities.length < 8) {
      qualities.add(SignalQuality.unknown);
      rmsValues.add(0.0);
      reasons.add('');
    }

    _channelQualities = qualities;
    _channelRms = rmsValues;
    _channelReasons = reasons;
  }

  List<List<double>> _parseMatrix(dynamic value) {
    if (value is! List) return [];
    final out = <List<double>>[];
    for (final row in value) {
      if (row is! List) {
        out.add([]);
        continue;
      }
      final series = <double>[];
      for (final v in row) {
        if (v is num) series.add(v.toDouble());
      }
      out.add(series);
    }
    return out;
  }

  List<double> _parseVector(dynamic value) {
    if (value is! List) return [];
    final out = <double>[];
    for (final entry in value) {
      if (entry is num) out.add(entry.toDouble());
    }
    return out;
  }

  List<double?> _padImpedance(List<double> values, int target) {
    final out = List<double?>.filled(target, null);
    for (var i = 0; i < target && i < values.length; i++) {
      out[i] = values[i];
    }
    return out;
  }

  int? _asInt(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return null;
  }

  double? _asDouble(dynamic value) {
    if (value is double) return value;
    if (value is num) return value.toDouble();
    return null;
  }

  String? _asString(dynamic value) {
    if (value is String && value.trim().isNotEmpty) return value.trim();
    return null;
  }

  double? _effectiveSampleRate() {
    if (_sampleRate == null) return null;
    final down = _downsample ?? 1;
    if (down <= 0) return _sampleRate!.toDouble();
    return _sampleRate! / down;
  }

  double? _lineNoiseRatio(List<double> samples, double sampleRate, double mainsHz) {
    if (samples.length < 8) return null;
    if (mainsHz <= 0 || sampleRate <= 0) return null;
    if (sampleRate < mainsHz * 2.0) return null;

    // Remove DC offset
    double mean = 0.0;
    for (final s in samples) {
      mean += s;
    }
    mean /= samples.length;
    final centered = samples.map((s) => s - mean).toList();

    final power = _goertzelPower(centered, sampleRate, mainsHz);
    double totalPower = 0.0;
    for (final s in centered) {
      totalPower += s * s;
    }
    if (totalPower <= 0) return null;
    return power / totalPower;
  }

  double _goertzelPower(List<double> samples, double sampleRate, double targetHz) {
    final n = samples.length;
    final k = (n * targetHz / sampleRate).round();
    final omega = (2 * math.pi * k) / n;
    final coeff = 2 * math.cos(omega);

    double s0 = 0.0;
    double s1 = 0.0;
    double s2 = 0.0;
    for (final sample in samples) {
      s0 = sample + coeff * s1 - s2;
      s2 = s1;
      s1 = s0;
    }
    return (s1 * s1 + s2 * s2 - coeff * s1 * s2).abs();
  }

  double? _neighborCorrelation(List<List<double>> rawData, int index) {
    final current = rawData[index];
    if (current.isEmpty) return null;

    final neighbors = <List<double>>[];
    if (index > 0 && index - 1 < rawData.length) {
      if (rawData[index - 1].isNotEmpty) neighbors.add(rawData[index - 1]);
    }
    if (index + 1 < rawData.length) {
      if (rawData[index + 1].isNotEmpty) neighbors.add(rawData[index + 1]);
    }
    if (neighbors.isEmpty) return null;

    final minLen = neighbors.fold<int>(
      current.length,
      (minVal, series) => math.min(minVal, series.length),
    );
    if (minLen < 4) return null;

    final avg = List<double>.filled(minLen, 0.0);
    for (final series in neighbors) {
      for (var i = 0; i < minLen; i++) {
        avg[i] += series[i];
      }
    }
    for (var i = 0; i < minLen; i++) {
      avg[i] /= neighbors.length;
    }

    return _pearson(current, avg, minLen);
  }

  double? _pearson(List<double> a, List<double> b, int len) {
    if (len < 4) return null;
    double sumA = 0.0;
    double sumB = 0.0;
    for (var i = 0; i < len; i++) {
      sumA += a[i];
      sumB += b[i];
    }
    final meanA = sumA / len;
    final meanB = sumB / len;
    double num = 0.0;
    double denA = 0.0;
    double denB = 0.0;
    for (var i = 0; i < len; i++) {
      final da = a[i] - meanA;
      final db = b[i] - meanB;
      num += da * db;
      denA += da * da;
      denB += db * db;
    }
    final denom = math.sqrt(denA * denB);
    if (denom <= 0) return null;
    return num / denom;
  }

  Color _qualityColor(SignalQuality q) {
    switch (q) {
      case SignalQuality.good:
        return Colors.green;
      case SignalQuality.bad:
        return Colors.red;
      case SignalQuality.unknown:
        return Colors.grey;
    }
  }

  String _qualityLabel(SignalQuality q) {
    switch (q) {
      case SignalQuality.good:
        return 'GOOD';
      case SignalQuality.bad:
        return 'BAD';
      case SignalQuality.unknown:
        return '---';
    }
  }

  Widget _buildConnectionPanel() {
    final theme = Theme.of(context);
    final isConnected = _wsStatus == _WsStatus.connected;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _wsUrlController,
                    decoration: const InputDecoration(
                      labelText: 'WebSocket URL',
                      hintText: 'ws://localhost:8765',
                      border: OutlineInputBorder(),
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    ),
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
                const SizedBox(width: 8),
                ElevatedButton(
                  onPressed: isConnected ? _disconnectWs : _connectWs,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: isConnected ? Colors.red.shade700 : Colors.green.shade700,
                    foregroundColor: Colors.white,
                  ),
                  child: Text(isConnected ? 'Disconnect' : 'Connect'),
                ),
              ],
            ),
            if (_wsError != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_wsError!, style: TextStyle(color: theme.colorScheme.error, fontSize: 12)),
              ),
            const SizedBox(height: 8),
            Row(
              children: [
                _StatusChip(
                  label: _wsStatus.name.toUpperCase(),
                  color: isConnected ? Colors.green : (_wsStatus == _WsStatus.error ? Colors.red : Colors.grey),
                ),
                const SizedBox(width: 8),
                if (_sampleRate != null)
                  _StatusChip(label: '${_sampleRate}Hz', color: Colors.blue),
                const SizedBox(width: 8),
                if (_streamStatus != null)
                  _StatusChip(label: _streamStatus!.toUpperCase(), color: Colors.orange),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDisplayModeSelector() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Wrap(
          spacing: 10,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            const Text('Traces:', style: TextStyle(fontWeight: FontWeight.bold)),
            FilterChip(
              label: const Text('Filtered'),
              selected: _showFiltered,
              onSelected: (v) => setState(() => _showFiltered = v),
            ),
            FilterChip(
              label: const Text('GEDAI'),
              selected: _showGedai,
              onSelected: (v) => setState(() => _showGedai = v),
            ),
            const SizedBox(width: 8),
            const Text('Scale:', style: TextStyle(fontWeight: FontWeight.bold)),
            FilterChip(
              label: const Text('Auto'),
              selected: _autoScale,
              onSelected: (v) => setState(() => _autoScale = v),
            ),
            if (!_autoScale)
              DropdownButton<double>(
                value: _amplitudeScale,
                isDense: true,
                items: const [
                  DropdownMenuItem(value: 50.0, child: Text('+/-50 uV')),
                  DropdownMenuItem(value: 100.0, child: Text('+/-100 uV')),
                  DropdownMenuItem(value: 200.0, child: Text('+/-200 uV')),
                  DropdownMenuItem(value: 500.0, child: Text('+/-500 uV')),
                  DropdownMenuItem(value: 1000.0, child: Text('+/-1 mV')),
                ],
                onChanged: (v) => setState(() => _amplitudeScale = v ?? 200.0),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildGedaiInfoBar() {
    if (!_showGedai) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      child: Row(
        children: [
          const Icon(Icons.auto_fix_high, size: 16, color: Colors.green),
          const SizedBox(width: 4),
          Text(
            'GEDAI: ${_nArtifactComponents} artifacts removed',
            style: const TextStyle(fontSize: 12, color: Colors.green),
          ),
          const SizedBox(width: 16),
          Text(
            'SENSAI: ${_sensaiScore.toStringAsFixed(1)}',
            style: TextStyle(
              fontSize: 12,
              color: _sensaiScore > 0 ? Colors.green : Colors.orange,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildChannelGrid() {
    final hasData = _rawBuffer.any((series) => series.isNotEmpty);
    final theme = Theme.of(context);

    return Expanded(
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: [
                    Text(
                      'EEG Channels (RAW${_showFiltered ? ' + FILTERED' : ''}${_showGedai ? ' + GEDAI' : ''})',
                      style: theme.textTheme.titleSmall,
                    ),
                    const Spacer(),
                    Text(
                      _lastWsUpdateMs > 0
                          ? 'Last: ${_formatTime(_lastWsUpdateMs)}'
                          : 'Waiting for data...',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              _buildGedaiInfoBar(),
              // Channel waveforms
              Expanded(
                child: hasData
                    ? ListView.builder(
                        itemCount: 8,
                        itemBuilder: (context, index) {
                          final channelName = index < kChannelNames.length
                              ? kChannelNames[index]
                              : 'Ch${index + 1}';
                          final quality = index < _channelQualities.length
                              ? _channelQualities[index]
                              : SignalQuality.unknown;
                          final rms = index < _channelRms.length ? _channelRms[index] : 0.0;
                          final reason = index < _channelReasons.length
                              ? _channelReasons[index]
                              : '';
                          final impedanceRaw = index < _channelImpedance.length
                              ? _channelImpedance[index]
                              : null;
                          final impedance = (impedanceRaw != null && impedanceRaw > 0)
                              ? impedanceRaw
                              : null;
                          final p2pUv = index < _artifactP2P.length
                              ? _artifactP2P[index] * _qualityConfig.toMicrovolts
                              : 0.0;

                          final rawSamples = _rawBuffer[index];
                          final filteredSamples = _showFiltered ? _standardBuffer[index] : const <double>[];
                          final gedaiSamples = _showGedai ? _gedaiBuffer[index] : const <double>[];
                          final center = index < _channelCenters.length ? _channelCenters[index] : 0.0;
                          final range = _autoScale
                              ? (index < _channelRanges.length ? _channelRanges[index] : 1.0)
                              : _amplitudeScale;

                          return _ChannelRow(
                            channelName: channelName,
                            quality: quality,
                            qualityColor: _qualityColor(quality),
                            qualityLabel: _qualityLabel(quality),
                            qualityReason: reason,
                            rms: rms,
                            p2pUv: p2pUv,
                            impedanceKOhm: impedance,
                            centerUv: center,
                            halfRangeUv: range,
                            samplesRaw: rawSamples,
                            samplesFiltered: filteredSamples,
                            samplesGedai: gedaiSamples,
                            color: _channelColor(index),
                            toMicrovolts: _qualityConfig.toMicrovolts,
                          );
                        },
                      )
                    : Center(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.show_chart, size: 48, color: theme.disabledColor),
                            const SizedBox(height: 8),
                            Text(
                              _wsStatus == _WsStatus.connected
                                  ? 'Waiting for EEG data...'
                                  : 'Connect to WebSocket to view data',
                              style: TextStyle(color: theme.disabledColor),
                            ),
                          ],
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Color _channelColor(int index) {
    // Distinct colors for each channel
    const colors = [
      Color(0xFF1976D2), // Blue
      Color(0xFF388E3C), // Green
      Color(0xFFD32F2F), // Red
      Color(0xFF7B1FA2), // Purple
      Color(0xFFF57C00), // Orange
      Color(0xFF00796B), // Teal
      Color(0xFF5D4037), // Brown
      Color(0xFF455A64), // Blue Grey
    ];
    return colors[index % colors.length];
  }

  String _formatTime(int ms) {
    final dt = DateTime.fromMillisecondsSinceEpoch(ms).toLocal();
    return '${dt.hour.toString().padLeft(2, '0')}:'
        '${dt.minute.toString().padLeft(2, '0')}:'
        '${dt.second.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    return AppScaffold(
      title: 'DATA - EEG Viewer',
      currentIndex: 2,
      actions: [
        IconButton(
          icon: const Icon(Icons.help_outline),
          tooltip: 'Help',
          onPressed: _showHelpDialog,
        ),
      ],
      body: Padding(
        padding: const EdgeInsets.all(8),
        child: Column(
          children: [
            _buildConnectionPanel(),
            const SizedBox(height: 4),
            _buildDisplayModeSelector(),
            const SizedBox(height: 4),
            _buildChannelGrid(),
          ],
        ),
      ),
    );
  }

  void _showHelpDialog() {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.help_outline),
            SizedBox(width: 8),
            Text('DATA Screen Help'),
          ],
        ),
        content: const SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Electrode Map (1-8):',
                  style: TextStyle(fontWeight: FontWeight.bold)),
              SizedBox(height: 4),
              Text('Channel 1'),
              Text('Channel 2'),
              Text('Channel 3'),
              Text('Channel 4'),
              Text('Channel 5'),
              Text('Channel 6'),
              Text('Channel 7'),
              Text('Channel 8'),
              SizedBox(height: 12),
              Text('Signal Quality:', style: TextStyle(fontWeight: FontWeight.bold)),
              SizedBox(height: 4),
              Text('GREEN (GOOD): Signal in normal EEG range'),
              Text('RED (BAD): Flatline or excessive noise'),
              SizedBox(height: 12),
              Text('Trace Overlays:', style: TextStyle(fontWeight: FontWeight.bold)),
              SizedBox(height: 4),
              Text('RAW: Unprocessed EEG signal (always on)'),
              Text('FILTERED: Bandpass (1-45Hz) + Notch filter'),
              Text('GEDAI: Artifact removal via GEVD'),
              SizedBox(height: 12),
              Text('Based on Unicorn Hybrid Black specifications',
                  style: TextStyle(fontSize: 11, color: Colors.grey)),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }
}

/// Status chip widget
class _StatusChip extends StatelessWidget {
  final String label;
  final Color color;

  const _StatusChip({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Text(
        label,
        style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: color),
      ),
    );
  }
}

String _formatUv(double uv) {
  final absVal = uv.abs();
  if (absVal >= 1000) {
    return '${(uv / 1000).toStringAsFixed(1)}mV';
  }
  if (absVal >= 100) {
    return '${uv.toStringAsFixed(0)}uV';
  }
  return '${uv.toStringAsFixed(1)}uV';
}

String _formatImpedance(double kOhm) {
  if (kOhm >= 100) {
    return '${kOhm.toStringAsFixed(0)}kOhm';
  }
  return '${kOhm.toStringAsFixed(1)}kOhm';
}

/// Single channel row with label, quality indicator, and waveform
class _ChannelRow extends StatelessWidget {
  final String channelName;
  final SignalQuality quality;
  final Color qualityColor;
  final String qualityLabel;
  final String qualityReason;
  final double rms;
  final double p2pUv;
  final double? impedanceKOhm;
  final double centerUv;
  final double halfRangeUv;
  final double toMicrovolts;
  final List<double> samplesRaw;
  final List<double> samplesFiltered;
  final List<double> samplesGedai;
  final Color color;

  const _ChannelRow({
    required this.channelName,
    required this.quality,
    required this.qualityColor,
    required this.qualityLabel,
    required this.qualityReason,
    required this.rms,
    required this.p2pUv,
    required this.impedanceKOhm,
    required this.centerUv,
    required this.halfRangeUv,
    required this.toMicrovolts,
    required this.samplesRaw,
    required this.samplesFiltered,
    required this.samplesGedai,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    final showReason = quality == SignalQuality.bad && qualityReason.isNotEmpty;
    final rmsUv = rms * toMicrovolts;
    final infoText = impedanceKOhm == null
        ? 'RMS: ${_formatUv(rmsUv)} | P2P: ${_formatUv(p2pUv)}'
        : 'RMS: ${_formatUv(rmsUv)} | P2P: ${_formatUv(p2pUv)} | Z: ${_formatImpedance(impedanceKOhm!)}';

    final traces = <_TraceSeries>[
      _TraceSeries(samples: samplesRaw, color: color, strokeWidth: 1.1),
    ];
    if (samplesFiltered.isNotEmpty) {
      traces.add(_TraceSeries(
        samples: samplesFiltered,
        color: Colors.blueAccent,
        strokeWidth: 1.0,
      ));
    }
    if (samplesGedai.isNotEmpty) {
      traces.add(_TraceSeries(
        samples: samplesGedai,
        color: Colors.green,
        strokeWidth: 1.0,
      ));
    }

    return Container(
      height: showReason ? 78 : 68,
      margin: const EdgeInsets.only(bottom: 2),
      child: Row(
        children: [
          // Channel label and quality indicator
          SizedBox(
            width: 90,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: qualityColor,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      channelName,
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 12,
                        color: color,
                      ),
                    ),
                  ],
                ),
                Text(
                  qualityLabel,
                  style: TextStyle(
                    fontSize: 9,
                    fontWeight: FontWeight.bold,
                    color: qualityColor,
                  ),
                ),
                Text(
                  infoText,
                  style: const TextStyle(fontSize: 8, color: Colors.grey),
                ),
                if (showReason)
                  Text(
                    qualityReason,
                    style: TextStyle(fontSize: 8, color: qualityColor),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
              ],
            ),
          ),
          // Waveform
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.03),
                border: Border(
                  bottom: BorderSide(color: Colors.grey.withValues(alpha: 0.2)),
                ),
              ),
              child: CustomPaint(
                size: Size.infinite,
                painter: _WaveformPainter(
                  traces: traces,
                  centerUv: centerUv,
                  halfRangeUv: halfRangeUv,
                  toMicrovolts: toMicrovolts,
                  gridColor: Colors.grey.withValues(alpha: 0.3),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TraceSeries {
  final List<double> samples;
  final Color color;
  final double strokeWidth;

  const _TraceSeries({
    required this.samples,
    required this.color,
    this.strokeWidth = 1.2,
  });
}

/// Waveform painter with proper EEG-style display
class _WaveformPainter extends CustomPainter {
  final List<_TraceSeries> traces;
  final double centerUv;
  final double halfRangeUv;
  final double toMicrovolts;
  final Color gridColor;

  _WaveformPainter({
    required this.traces,
    required this.centerUv,
    required this.halfRangeUv,
    required this.toMicrovolts,
    required this.gridColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    // Draw center line (zero baseline)
    final gridPaint = Paint()
      ..color = gridColor
      ..strokeWidth = 0.5;

    final midY = size.height / 2;
    canvas.drawLine(Offset(0, midY), Offset(size.width, midY), gridPaint);

    final range = halfRangeUv.abs() < 1e-6 ? 1.0 : halfRangeUv.abs();
    final scale = (size.height / 2) / range;

    for (final trace in traces) {
      final samples = trace.samples;
      if (samples.isEmpty) continue;

      final linePaint = Paint()
        ..color = trace.color
        ..strokeWidth = trace.strokeWidth
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;

      final path = Path();
      final len = samples.length;
      final step = math.max(1, (len / size.width).ceil());
      for (var i = 0; i < len; i += step) {
        final x = len == 1
            ? size.width / 2
            : (i / (len - 1)) * size.width;
        final vUv = (samples[i] * toMicrovolts) - centerUv;
        final y = midY - (vUv * scale);
        final clampedY = y.clamp(0.0, size.height);

        if (i == 0) {
          path.moveTo(x, clampedY);
        } else {
          path.lineTo(x, clampedY);
        }
      }
      canvas.drawPath(path, linePaint);
    }
  }

  @override
  bool shouldRepaint(covariant _WaveformPainter oldDelegate) => true;
}
