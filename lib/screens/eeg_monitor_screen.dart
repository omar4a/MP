import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import '../custom_widgets/scaffold.dart';
import '../routes.dart';

enum _WsStatus { disconnected, connecting, connected, error }

class EEGMonitorScreen extends StatefulWidget {
  const EEGMonitorScreen({super.key});

  @override
  State<EEGMonitorScreen> createState() => _EEGMonitorScreenState();
}

class _EEGMonitorScreenState extends State<EEGMonitorScreen> {
  final DatabaseReference _ref = FirebaseDatabase.instance.ref('live');
  final TextEditingController _wsUrlController = TextEditingController();
  WebSocketChannel? _wsChannel;
  StreamSubscription? _wsSub;

  bool _autoUpdate = true;
  bool _isRefreshing = false;
  Map<dynamic, dynamic> _manualLive = <dynamic, dynamic>{};

  _WsStatus _wsStatus = _WsStatus.disconnected;
  String? _wsError;
  List<List<double>> _rawChannels = [];
  List<List<double>> _cleanChannels = [];
  List<String> _channelLabels = [];
  int _selectedChannel = 0;
  int? _sampleRate;
  int? _downsample;
  int _lastWsUpdateMs = 0;
  String? _streamStatus;

  @override
  void initState() {
    super.initState();
    _wsUrlController.text = 'ws://localhost:8765';
    _refreshOnce();
  }

  @override
  void dispose() {
    _disconnectWs(updateState: false);
    _wsUrlController.dispose();
    super.dispose();
  }

  Map<dynamic, dynamic> _asMap(dynamic value) {
    if (value is Map) {
      return value;
    }
    return <dynamic, dynamic>{};
  }

  String _labelFor(
    Map<dynamic, dynamic> electrodes,
    int ch,
    String? sessionStatus,
  ) {
    final key = 'eeg$ch';
    final chObj = electrodes[key];
    if (chObj is Map) {
      final label = chObj['label'];
      if (label is String && label.isNotEmpty) {
        return label;
      }
    }
    if (sessionStatus != null && sessionStatus.toLowerCase() == 'stopped') {
      return 'Stopped';
    }
    return 'Unknown';
  }

  Color _qualityColor(String label) {
    final lower = label.toLowerCase();
    if (lower == 'good') {
      return Colors.green;
    }
    if (lower == 'bad') {
      return Colors.red;
    }
    return Colors.grey;
  }

  String _stageLabel(String? stage) {
    switch (stage) {
      case 'eyes_closed':
        return 'Eyes Closed';
      case 'relaxed':
        return 'Relaxed Fixation';
      case 'focused':
        return 'Focused Task';
      default:
        return 'Unknown';
    }
  }

  String _calibrationStatus(Map<dynamic, dynamic> calibration) {
    final status = calibration['status'] is String
        ? calibration['status'] as String
        : null;
    final stage = calibration['stage'] is String
        ? calibration['stage'] as String
        : null;
    if (status == null || status.isEmpty) {
      return 'Not calibrated.';
    }
    final stageLabel = stage == null ? null : _stageLabel(stage);
    if (stageLabel == null || stageLabel == 'Unknown') {
      return 'Status: $status';
    }
    return 'Status: $status (last: $stageLabel)';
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
    final labels = _parseLabels(payload['channelLabels']);
    final status = _asString(payload['status']);
    final sampleRate = _asInt(payload['sampleRate']);
    final downsample = _asInt(payload['downsample']);

    if (!mounted) {
      return;
    }
    setState(() {
      _wsStatus = _WsStatus.connected;
      _lastWsUpdateMs = DateTime.now().millisecondsSinceEpoch;
      _streamStatus = status;
      if (raw.isNotEmpty || clean.isNotEmpty) {
        _rawChannels = raw;
        _cleanChannels = clean;
      } else if (status == 'stopped') {
        _rawChannels = [];
        _cleanChannels = [];
      }
      if (labels.isNotEmpty) {
        _channelLabels = labels;
      }
      _sampleRate = sampleRate;
      _downsample = downsample;
      final channelCount = math.max(_rawChannels.length, _cleanChannels.length);
      if (channelCount > 0 && _selectedChannel >= channelCount) {
        _selectedChannel = 0;
      }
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

  List<String> _parseLabels(dynamic value) {
    if (value is! List) {
      return [];
    }
    final labels = <String>[];
    for (final entry in value) {
      if (entry is String && entry.trim().isNotEmpty) {
        labels.add(entry.trim());
      } else if (entry != null) {
        labels.add(entry.toString());
      }
    }
    return labels;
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

  List<double> _selectedSeries(List<List<double>> matrix) {
    if (_selectedChannel < matrix.length) {
      return matrix[_selectedChannel];
    }
    return const [];
  }

  int _channelCount() {
    final rawCount = _rawChannels.length;
    final cleanCount = _cleanChannels.length;
    final labelCount = _channelLabels.length;
    if (rawCount > 0 || cleanCount > 0) {
      return math.max(rawCount, cleanCount);
    }
    if (labelCount > 0) {
      return labelCount;
    }
    return 8;
  }

  Widget _buildWaveformCard() {
    final theme = Theme.of(context);
    final rawSeries = _selectedSeries(_rawChannels);
    final cleanSeries = _selectedSeries(_cleanChannels);
    final combined = <double>[];
    combined.addAll(rawSeries);
    combined.addAll(cleanSeries);
    var minY = double.infinity;
    var maxY = double.negativeInfinity;
    for (final v in combined) {
      if (v < minY) {
        minY = v;
      }
      if (v > maxY) {
        maxY = v;
      }
    }
    if (minY == double.infinity || maxY == double.negativeInfinity) {
      minY = -1.0;
      maxY = 1.0;
    } else if ((maxY - minY).abs() < 1e-6) {
      minY -= 1.0;
      maxY += 1.0;
    }
    final channelCount = _channelCount();
    final lastUpdate = _formatWsUpdate();
    final sampleRateText = _sampleRate == null ? 'n/a' : _sampleRate.toString();
    final downsampleText = _downsample == null ? 'n/a' : _downsample.toString();
    final streamLabel = _streamStatus == null || _streamStatus!.isEmpty
        ? ''
        : _streamStatus!;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Live Waveforms (Raw vs Cleaned)',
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
                DropdownButton<int>(
                  value: math.min(_selectedChannel + 1, channelCount),
                  items: List.generate(channelCount, (index) {
                    final label = index < _channelLabels.length
                        ? _channelLabels[index]
                        : 'Channel ${index + 1}';
                    return DropdownMenuItem(
                      value: index + 1,
                      child: Text(label),
                    );
                  }),
                  onChanged: (value) {
                    if (value == null) {
                      return;
                    }
                    setState(() => _selectedChannel = value - 1);
                  },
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
              '${streamLabel.isEmpty ? '' : '  |  Status: $streamLabel'}',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            _WaveformChart(
              title: 'Raw',
              samples: rawSeries,
              minY: minY,
              maxY: maxY,
              color: Colors.orange,
            ),
            const SizedBox(height: 12),
            _WaveformChart(
              title: 'Cleaned',
              samples: cleanSeries,
              minY: minY,
              maxY: maxY,
              color: Colors.blue,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildContent(Map<dynamic, dynamic> live) {
    var electrodes = _asMap(live['electrodes']);
    if (electrodes.containsKey('electrodes')) {
      electrodes = _asMap(electrodes['electrodes']);
    }
    final session = _asMap(live['session']);
    final sessionStatus = session['status'] is String
        ? session['status'] as String
        : null;
    final isStopped =
        sessionStatus != null && sessionStatus.toLowerCase() == 'stopped';
    final calibration = _asMap(live['calibration']);
    final hasLiveData = live.isNotEmpty;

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
            title: const Text('Calibration'),
            subtitle: Text(_calibrationStatus(calibration)),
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
          'Channel Quality',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            mainAxisSpacing: 12,
            crossAxisSpacing: 12,
            childAspectRatio: 2.2,
          ),
          itemCount: 8,
          itemBuilder: (context, index) {
            final ch = index + 1;
            final label = _labelFor(electrodes, ch, sessionStatus);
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

class _WaveformChart extends StatelessWidget {
  const _WaveformChart({
    required this.title,
    required this.samples,
    required this.minY,
    required this.maxY,
    required this.color,
  });

  final String title;
  final List<double> samples;
  final double minY;
  final double maxY;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: theme.textTheme.titleSmall),
        const SizedBox(height: 6),
        Container(
          height: 140,
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceVariant.withOpacity(0.35),
            borderRadius: BorderRadius.circular(8),
          ),
          child: CustomPaint(
            painter: _WaveformPainter(
              samples: samples,
              minY: minY,
              maxY: maxY,
              color: color,
              gridColor: theme.dividerColor,
            ),
          ),
        ),
        if (samples.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              'No data yet.',
              style: theme.textTheme.bodySmall,
            ),
          ),
      ],
    );
  }
}

class _WaveformPainter extends CustomPainter {
  _WaveformPainter({
    required this.samples,
    required this.minY,
    required this.maxY,
    required this.color,
    required this.gridColor,
  });

  final List<double> samples;
  final double minY;
  final double maxY;
  final Color color;
  final Color gridColor;

  @override
  void paint(Canvas canvas, Size size) {
    final axisPaint = Paint()
      ..color = gridColor.withOpacity(0.4)
      ..strokeWidth = 1;
    final midY = size.height / 2;
    canvas.drawLine(Offset(0, midY), Offset(size.width, midY), axisPaint);

    if (samples.isEmpty) {
      return;
    }

    final range = (maxY - minY).abs() < 1e-6 ? 1.0 : (maxY - minY);
    final linePaint = Paint()
      ..color = color
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke;
    final path = Path();
    for (var i = 0; i < samples.length; i++) {
      final x = samples.length == 1
          ? size.width / 2
          : (i / (samples.length - 1)) * size.width;
      final normalized = (samples[i] - minY) / range;
      final y = size.height - (normalized * size.height);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    canvas.drawPath(path, linePaint);
  }

  @override
  bool shouldRepaint(covariant _WaveformPainter oldDelegate) {
    return true;
  }
}
