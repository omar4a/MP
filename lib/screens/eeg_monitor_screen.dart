import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import '../custom_widgets/scaffold.dart';
import '../routes.dart';
import '../services/contact_quality.dart';

enum _WsStatus { disconnected, connecting, connected, error }

class EEGMonitorScreen extends StatefulWidget {
  const EEGMonitorScreen({super.key});

  @override
  State<EEGMonitorScreen> createState() => _EEGMonitorScreenState();
}

class _EEGMonitorScreenState extends State<EEGMonitorScreen> {
  final DatabaseReference _ref = FirebaseDatabase.instance.ref('live');
  final TextEditingController _wsUrlController = TextEditingController();
  final ContactQualityAnalyzer _qualityAnalyzer = ContactQualityAnalyzer();
  WebSocketChannel? _wsChannel;
  StreamSubscription? _wsSub;

  bool _autoUpdate = true;
  bool _isRefreshing = false;
  Map<dynamic, dynamic> _manualLive = <dynamic, dynamic>{};

  _WsStatus _wsStatus = _WsStatus.disconnected;
  String? _wsError;
  List<ChannelQualityResult> _liveQuality = [];
  bool _baselineSeeded = false;
  final List<List<double>> _rawBuffer = [];
  final List<List<double>> _cleanBuffer = [];
  static const double _displayWindowSeconds = 5.0;
  int _maxBufferSamples = 300;
  bool _showAsr = false;
  int? _sampleRate;
  int? _downsample;
  int _lastWsUpdateMs = 0;
  String? _streamStatus;
  bool? _asrReady;
  String? _asrStatus;
  Timer? _repaintTimer;
  final ValueNotifier<int> _repaintTicker = ValueNotifier<int>(0);

  @override
  void initState() {
    super.initState();
    _wsUrlController.text = 'ws://localhost:8765';
    _refreshOnce();
    _repaintTimer = Timer.periodic(const Duration(milliseconds: 33), (_) {
      _repaintTicker.value += 1;
    });
  }

  @override
  void dispose() {
    _disconnectWs(updateState: false);
    _wsUrlController.dispose();
    _repaintTimer?.cancel();
    _repaintTicker.dispose();
    super.dispose();
  }

  Map<dynamic, dynamic> _asMap(dynamic value) {
    if (value is Map) {
      return value;
    }
    return <dynamic, dynamic>{};
  }

  ChannelQualityResult? _liveQualityFor(int ch) {
    final index = ch - 1;
    if (index < 0 || index >= _liveQuality.length) {
      return null;
    }
    return _liveQuality[index];
  }

  String _labelFor(int ch) {
    final live = _liveQualityFor(ch);
    if (live != null) {
      return live.label;
    }
    if (_wsStatus == _WsStatus.connected) {
      return 'Waiting';
    }
    return 'Connect WS';
  }

  String? _detailFor(int ch) {
    final live = _liveQualityFor(ch);
    return live?.detail;
  }

  Color _qualityColor(String label) {
    final lower = label.toLowerCase();
    if (lower == 'good') {
      return Colors.green;
    }
    if (lower == 'bad') {
      return Colors.red;
    }
    if (lower.contains('calibrating')) {
      return Colors.orange;
    }
    if (lower.contains('check')) {
      return Colors.redAccent;
    }
    if (lower.contains('gate')) {
      return Colors.orangeAccent;
    }
    return Colors.grey;
  }

  Future<void> _refreshOnce() async {
    setState(() => _isRefreshing = true);
    try {
      final snapshot = await _ref.get();
      final live = _asMap(snapshot.value);
      if (mounted) {
        setState(() {
          _manualLive = live;
        });
      }
    } catch (_) {
      // Ignore refresh errors for now.
    } finally {
      if (mounted) {
        setState(() => _isRefreshing = false);
      }
    }
  }

  void _toggleAutoUpdate(bool value) {
    setState(() => _autoUpdate = value);
    if (!value) {
      _refreshOnce();
    }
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
          if (!mounted) {
            return;
          }
          setState(() {
            _wsStatus = _WsStatus.error;
            _wsError = error.toString();
          });
        },
      onDone: () {
        if (!mounted) {
          return;
        }
        setState(() {
          _wsStatus = _WsStatus.disconnected;
          _liveQuality = [];
          _qualityAnalyzer.reset();
          _asrReady = null;
          _asrStatus = null;
          _baselineSeeded = false;
        });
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
        _liveQuality = [];
        _qualityAnalyzer.reset();
        _asrReady = null;
        _asrStatus = null;
        _baselineSeeded = false;
      });
    }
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
      if (decoded is! Map) {
        return;
      }
      payload = decoded.map((key, value) => MapEntry(key.toString(), value));
    } catch (_) {
      return;
    }

    final raw = _parseMatrix(payload['raw']);
    final clean = _parseMatrix(payload['clean']);
    final status = _asString(payload['status']);
    final asrReady = _asBool(payload['asrReady']);
    final asrStatus = _asString(payload['asrStatus']);
    final sampleRate = _asInt(payload['sampleRate']);
    final downsample = _asInt(payload['downsample']);
    if (!_baselineSeeded) {
      final snapshot = ContactQualitySessionCache.baseline;
      if (snapshot != null && raw.length == snapshot.baselines.length) {
        _baselineSeeded = _qualityAnalyzer.applySnapshot(
          snapshot,
          sampleRate: sampleRate,
          downsample: downsample,
          channelCount: raw.length,
        );
      }
    }
    final quality = raw.isNotEmpty
        ? _qualityAnalyzer.update(
            raw,
            sampleRate: sampleRate,
            downsample: downsample,
          )
        : <ChannelQualityResult>[];
    _updateBuffers(raw, clean, sampleRate, downsample);

    if (!mounted) {
      return;
    }
    setState(() {
      _wsStatus = _WsStatus.connected;
      _lastWsUpdateMs = DateTime.now().millisecondsSinceEpoch;
      _streamStatus = status;
      _sampleRate = sampleRate;
      _downsample = downsample;
      _liveQuality = quality;
      _asrReady = asrReady;
      _asrStatus = asrStatus;
    });
  }

  List<List<double>> _parseMatrix(dynamic value) {
    if (value is! List) {
      return [];
    }
    final out = <List<double>>[];
    for (final row in value) {
      if (row is! List) {
        out.add([]);
        continue;
      }
      final series = <double>[];
      for (final v in row) {
        if (v is num) {
          series.add(v.toDouble());
        }
      }
      out.add(series);
    }
    return out;
  }

  int? _asInt(dynamic value) {
    if (value is int) {
      return value;
    }
    if (value is num) {
      return value.toInt();
    }
    return null;
  }

  bool? _asBool(dynamic value) {
    if (value is bool) {
      return value;
    }
    if (value is num) {
      return value != 0;
    }
    if (value is String) {
      final normalized = value.trim().toLowerCase();
      if (normalized == 'true') {
        return true;
      }
      if (normalized == 'false') {
        return false;
      }
    }
    return null;
  }

  String? _asString(dynamic value) {
    if (value is String && value.trim().isNotEmpty) {
      return value.trim();
    }
    return null;
  }

  String _wsStatusLabel() {
    switch (_wsStatus) {
      case _WsStatus.connected:
        return 'Connected';
      case _WsStatus.connecting:
        return 'Connecting';
      case _WsStatus.error:
        return 'Error';
      case _WsStatus.disconnected:
      default:
        return 'Disconnected';
    }
  }

  Color _wsStatusColor(ThemeData theme) {
    switch (_wsStatus) {
      case _WsStatus.connected:
        return Colors.green;
      case _WsStatus.connecting:
        return theme.colorScheme.secondary;
      case _WsStatus.error:
        return theme.colorScheme.error;
      case _WsStatus.disconnected:
      default:
        return theme.disabledColor;
    }
  }

  String _formatWsUpdate() {
    if (_lastWsUpdateMs <= 0) {
      return '';
    }
    final dt = DateTime.fromMillisecondsSinceEpoch(_lastWsUpdateMs).toLocal();
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    final ss = dt.second.toString().padLeft(2, '0');
    return '$hh:$mm:$ss';
  }

  void _updateBuffers(
    List<List<double>> raw,
    List<List<double>> clean,
    int? sampleRate,
    int? downsample,
  ) {
    if (sampleRate == null || sampleRate <= 0) {
      return;
    }
    final effectiveRate =
        sampleRate / math.max(1, downsample ?? 1).toDouble();
    _maxBufferSamples =
        math.max(20, (effectiveRate * _displayWindowSeconds).round());
    _ensureBuffers(raw.length, _rawBuffer);
    _ensureBuffers(clean.length, _cleanBuffer);
    _appendSamples(raw, _rawBuffer);
    _appendSamples(clean, _cleanBuffer);
  }

  void _ensureBuffers(int count, List<List<double>> buffer) {
    if (buffer.length == count) {
      return;
    }
    buffer
      ..clear()
      ..addAll(List.generate(count, (_) => <double>[]));
  }

  void _appendSamples(List<List<double>> incoming, List<List<double>> buffer) {
    if (incoming.isEmpty || buffer.isEmpty) {
      return;
    }
    final channelCount = math.min(incoming.length, buffer.length);
    for (var i = 0; i < channelCount; i++) {
      buffer[i].addAll(incoming[i]);
      final extra = buffer[i].length - _maxBufferSamples;
      if (extra > 0) {
        buffer[i].removeRange(0, extra);
      }
    }
  }

  Widget _buildWaveformCard() {
    final theme = Theme.of(context);
    final lastUpdate = _formatWsUpdate();
    final sampleRateText = _sampleRate == null ? 'n/a' : _sampleRate.toString();
    final downsampleText = _downsample == null ? 'n/a' : _downsample.toString();
    final streamLabel = _streamStatus == null || _streamStatus!.isEmpty
        ? ''
        : _streamStatus!;
    final asrLabel = _asrStatus ??
        (_asrReady == null ? null : (_asrReady! ? 'ready' : 'calibrating'));
    final asrText =
        asrLabel == null || asrLabel.isEmpty ? '' : '  |  ASR: $asrLabel';

    final activeBuffer = _showAsr ? _cleanBuffer : _rawBuffer;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Live EEG Waveforms',
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _wsUrlController,
              decoration: const InputDecoration(
                labelText: 'WebSocket URL',
                hintText: 'ws://localhost:8765',
                helperText: 'Android emulator: ws://10.0.2.2:8765',
                border: OutlineInputBorder(),
              ),
              keyboardType: TextInputType.url,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                ElevatedButton.icon(
                  onPressed: _wsStatus == _WsStatus.connected
                      ? _disconnectWs
                      : _connectWs,
                  icon: Icon(_wsStatus == _WsStatus.connected
                      ? Icons.link_off
                      : Icons.link),
                  label: Text(
                    _wsStatus == _WsStatus.connected ? 'Disconnect' : 'Connect',
                  ),
                ),
                Chip(
                  label: Text(_wsStatusLabel()),
                  backgroundColor: _wsStatusColor(theme).withOpacity(0.15),
                  labelStyle: TextStyle(color: _wsStatusColor(theme)),
                ),
              ],
            ),
            if (_wsError != null && _wsError!.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _wsError!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ),
            const SizedBox(height: 8),
            Text(
              'Sample rate: $sampleRateText  |  Downsample: $downsampleText'
              '${lastUpdate.isEmpty ? '' : '  |  Last: $lastUpdate'}'
              '${streamLabel.isEmpty ? '' : '  |  Status: $streamLabel'}'
              '$asrText',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            // ASR toggle row
            Row(
              children: [
                const Text('RAW', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                Switch(
                  value: _showAsr,
                  onChanged: (v) => setState(() => _showAsr = v),
                ),
                Text(
                  'ASR Cleaned',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: _showAsr ? Colors.blue : null,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            _EegChannelStack(
              channels: activeBuffer,
              repaint: _repaintTicker,
              color: _showAsr ? Colors.blue : Colors.orange,
              qualityResults: _liveQuality,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildContent(Map<dynamic, dynamic> live) {
    final session = _asMap(live['session']);
    final sessionStatus = session['status'] is String
        ? session['status'] as String
        : null;
    final isStopped =
        sessionStatus != null && sessionStatus.toLowerCase() == 'stopped';
    final hasLiveData = live.isNotEmpty;
    final qualitySource =
        _wsStatus == _WsStatus.connected ? 'Live quality (WS)' : 'WebSocket';
    final gridCrossAxisCount =
        MediaQuery.of(context).size.width < 380 ? 1 : 2;
    final gridMainAxisExtent = gridCrossAxisCount == 1 ? 140.0 : 160.0;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: Column(
            children: [
              SwitchListTile(
                title: const Text('Auto-update'),
                subtitle: Text(_autoUpdate
                    ? 'Live updates enabled'
                    : 'Manual refresh only'),
                value: _autoUpdate,
                onChanged: _toggleAutoUpdate,
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    onPressed: _autoUpdate || _isRefreshing
                        ? null
                        : _refreshOnce,
                    icon: const Icon(Icons.refresh),
                    label: Text(
                      _isRefreshing ? 'Refreshing...' : 'Refresh Now',
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: ListTile(
            leading: const Icon(Icons.tune),
            title: const Text('ASR Calibration'),
            subtitle: const Text('Run the 60-second eyes-closed calibration.'),
            trailing: TextButton(
              onPressed: () => Navigator.pushNamed(
                context,
                Routes.calibration,
                arguments: {'mode': 'recalibrate'},
              ),
              child: const Text('Recalibrate'),
            ),
          ),
        ),
        const SizedBox(height: 16),
        _buildWaveformCard(),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              children: [
                Text(
                  'Electrode Map (1-8)',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 12),
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: SizedBox(
                    height: 260,
                    child: Image.asset(
                      'assets/channels.png',
                      fit: BoxFit.contain,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        if (!hasLiveData)
          const Padding(
            padding: EdgeInsets.only(bottom: 12),
            child: Text('Waiting for live EEG data...'),
          ),
        if (isStopped)
          const Padding(
            padding: EdgeInsets.only(bottom: 12),
            child: Text(
              'Session is stopped. Start it from the Dashboard or Control Panel.',
            ),
          ),
        Text(
          'Channel Quality - $qualitySource',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 4),
        Text(
          'Gate: absolute RMS/peak limits. Calibrating builds amplitude range.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: gridCrossAxisCount,
            mainAxisSpacing: 12,
            crossAxisSpacing: 12,
            mainAxisExtent: gridMainAxisExtent,
          ),
          itemCount: 8,
          itemBuilder: (context, index) {
            final ch = index + 1;
            final label = _labelFor(ch);
            final detail = _detailFor(ch);
            final color = _qualityColor(label);

            return Card(
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Row(
                  children: [
                    CircleAvatar(
                      child: Text('$ch'),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Channel $ch',
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                          const SizedBox(height: 6),
                          Text(
                            label,
                            style: Theme.of(context)
                                .textTheme
                                .titleMedium
                                ?.copyWith(
                                  fontWeight: FontWeight.bold,
                                  color: color,
                                ),
                          ),
                          if (detail != null && detail.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Text(
                                detail,
                                style: Theme.of(context).textTheme.bodySmall,
                                softWrap: true,
                                maxLines: 3,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
        const SizedBox(height: 16),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return AppScaffold(
      title: 'EEG Sensor Monitor',
      currentIndex: 1,
      body: _autoUpdate
          ? StreamBuilder<DatabaseEvent>(
              stream: _ref.onValue,
              builder: (context, snapshot) {
                final live = _asMap(snapshot.data?.snapshot.value);
                return _buildContent(live);
              },
            )
          : _buildContent(_manualLive),
    );
  }
}

/// Channel labels for the Unicorn Hybrid Black 10-20 montage.
const List<String> _kChannelLabels = ['Fz', 'C3', 'Cz', 'C4', 'Pz', 'PO7', 'Oz', 'PO8'];

/// Distinct colors per channel for easy visual identification.
const List<Color> _kChannelColors = [
  Color(0xFF2196F3), // Blue
  Color(0xFF4CAF50), // Green
  Color(0xFFF44336), // Red
  Color(0xFF9C27B0), // Purple
  Color(0xFFFF9800), // Orange
  Color(0xFF009688), // Teal
  Color(0xFF795548), // Brown
  Color(0xFF607D8B), // Blue Grey
];

/// Height of each channel lane in the stacked waveform view.
const double _kChannelHeight = 56.0;

/// Width reserved for the channel label column on the left.
const double _kLabelWidth = 40.0;

/// Widget that displays all 8 EEG channels stacked vertically, each with its
/// own label, quality dot, and independently-scaled waveform trace.
class _EegChannelStack extends StatelessWidget {
  const _EegChannelStack({
    required this.channels,
    required this.repaint,
    required this.color,
    this.qualityResults = const [],
  });

  final List<List<double>> channels;
  final Listenable repaint;
  final Color color;
  final List<ChannelQualityResult> qualityResults;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final channelCount = channels.isEmpty ? 8 : channels.length.clamp(1, 8);
    final totalHeight = _kChannelHeight * channelCount;
    final hasSamples = channels.isNotEmpty &&
        channels.any((ch) => ch.isNotEmpty);

    return Container(
      height: totalHeight,
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.25),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: theme.dividerColor.withValues(alpha: 0.3),
        ),
      ),
      child: Row(
        children: [
          // Left label column
          SizedBox(
            width: _kLabelWidth,
            child: Column(
              children: List.generate(channelCount, (i) {
                final label = i < _kChannelLabels.length
                    ? _kChannelLabels[i]
                    : 'Ch${i + 1}';
                final qualityColor = _qualityDotColor(i);
                return SizedBox(
                  height: _kChannelHeight,
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(
                            color: qualityColor,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          label,
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                            color: _kChannelColors[i % _kChannelColors.length],
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }),
            ),
          ),
          // Waveform area
          Expanded(
            child: ClipRRect(
              borderRadius: const BorderRadius.horizontal(
                right: Radius.circular(8),
              ),
              child: hasSamples
                  ? CustomPaint(
                      size: Size.infinite,
                      painter: _StackedWaveformPainter(
                        channels: channels,
                        baseColor: color,
                        gridColor: theme.dividerColor,
                        repaint: repaint,
                      ),
                    )
                  : Center(
                      child: Text(
                        'Waiting for data...',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.disabledColor,
                        ),
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Color _qualityDotColor(int channelIndex) {
    if (channelIndex >= qualityResults.length) return Colors.grey;
    final label = qualityResults[channelIndex].label.toLowerCase();
    if (label == 'good') return Colors.green;
    if (label == 'bad') return Colors.red;
    if (label.contains('calibrating')) return Colors.orange;
    return Colors.grey;
  }
}

/// CustomPainter that draws each channel in its own horizontal lane.
///
/// Each channel is independently normalized using its own mean and standard
/// deviation, so a noisy channel won't squash a quiet one.
class _StackedWaveformPainter extends CustomPainter {
  _StackedWaveformPainter({
    required this.channels,
    required this.baseColor,
    required this.gridColor,
    Listenable? repaint,
  }) : super(repaint: repaint);

  final List<List<double>> channels;
  final Color baseColor;
  final Color gridColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (channels.isEmpty || size.width <= 0 || size.height <= 0) return;

    final channelCount = channels.length.clamp(1, 8);
    final bandHeight = size.height / channelCount;

    // Grid: thin separator between channel lanes + center baseline per lane
    final separatorPaint = Paint()
      ..color = gridColor.withValues(alpha: 0.18)
      ..strokeWidth = 1;
    final baselinePaint = Paint()
      ..color = gridColor.withValues(alpha: 0.10)
      ..strokeWidth = 0.5;

    for (var i = 0; i < channelCount; i++) {
      final top = i * bandHeight;
      final mid = top + bandHeight / 2;
      // Channel separator
      if (i > 0) {
        canvas.drawLine(Offset(0, top), Offset(size.width, top), separatorPaint);
      }
      // Center baseline
      canvas.drawLine(Offset(0, mid), Offset(size.width, mid), baselinePaint);
    }

    // Draw each channel's waveform
    for (var ch = 0; ch < channelCount; ch++) {
      final series = channels[ch];
      if (series.length < 2) continue;

      final top = ch * bandHeight;
      final mid = top + bandHeight / 2;
      // Use 80% of the lane height (±40% from center)
      final amplitude = bandHeight * 0.40;

      // Per-channel normalization: subtract mean, scale by std dev.
      // This makes each channel independently auto-scaled so its own
      // variations fill the lane regardless of absolute amplitude.
      double sum = 0;
      for (final v in series) {
        sum += v;
      }
      final mean = sum / series.length;

      double sumSqDiff = 0;
      for (final v in series) {
        final d = v - mean;
        sumSqDiff += d * d;
      }
      final std = math.sqrt(sumSqDiff / series.length);
      // Scale so that ±3 std deviations fills the lane.
      // If std is ~0, the signal is flat -- avoid divide-by-zero.
      final scale = std > 1e-9 ? amplitude / (3.0 * std) : 0.0;

      final channelColor = _kChannelColors[ch % _kChannelColors.length];
      final paint = Paint()
        ..color = channelColor
        ..strokeWidth = 1.2
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round
        ..isAntiAlias = true;

      final path = Path();
      final sampleCount = series.length;
      for (var i = 0; i < sampleCount; i++) {
        final x = (i / (sampleCount - 1)) * size.width;
        final normalized = (series[i] - mean) * scale;
        // Clamp to the lane bounds
        final y = (mid - normalized).clamp(top + 1, top + bandHeight - 1);
        if (i == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _StackedWaveformPainter oldDelegate) => true;
}
