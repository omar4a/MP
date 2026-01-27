import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import '../services/alert_service.dart';
import '../services/contact_quality.dart';
import '../services/local_database.dart';

class CalibrationStep {
  final String keyName;
  final String title;
  final String description;

  const CalibrationStep({
    required this.keyName,
    required this.title,
    required this.description,
  });
}

enum _WsStatus { disconnected, connecting, connected, error }

class CalibrationScreen extends StatefulWidget {
  const CalibrationScreen({super.key});

  @override
  State<CalibrationScreen> createState() => _CalibrationScreenState();
}

class _CalibrationScreenState extends State<CalibrationScreen> {
  static const Duration _stepDuration = Duration(seconds: 60);
  static const List<CalibrationStep> _steps = [
    CalibrationStep(
      keyName: 'eyes_closed',
      title: 'Eyes Closed',
      description: 'Close your eyes and remain still for 60 seconds.',
    ),
  ];

  final DatabaseReference _calibrationRef =
      FirebaseDatabase.instance.ref('control/calibration');
  final DatabaseReference _sessionRef =
      FirebaseDatabase.instance.ref('control/session');
  final ContactQualityAnalyzer _qualityAnalyzer = ContactQualityAnalyzer();
  final TextEditingController _wsUrlController = TextEditingController();
  WebSocketChannel? _wsChannel;
  StreamSubscription? _wsSub;
  _WsStatus _wsStatus = _WsStatus.disconnected;
  String? _wsError;
  List<ChannelQualityResult> _liveQuality = [];
  int? _sampleRate;
  int? _downsample;
  int _lastWsUpdateMs = 0;
  Timer? _timer;
  int _stepIndex = 0;
  Duration _elapsed = Duration.zero;
  bool _isRunning = false;
  bool _stepComplete = false;
  bool _alertPlayed = false;
  bool _startSessionFlow = false;
  bool _flowInitialized = false;
  bool _flowCompleted = false;
  bool _sentCalibrate = false;
  String _resumeCommand = 'stop';
  String _commandSource = 'app';
  Future<void>? _flowFuture;

  @override
  void initState() {
    super.initState();
    _wsUrlController.text = 'ws://localhost:8765';
    _connectWs();
    _writeCalibrationState('pending');
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_flowInitialized) {
      return;
    }
    _flowInitialized = true;
    final args = ModalRoute.of(context)?.settings.arguments;
    if (args is Map && args['mode'] is String) {
      _startSessionFlow = args['mode'] == 'start';
    }
    if (args is Map && args['source'] is String) {
      _commandSource = args['source'] as String;
    }
    _flowFuture = _initializeFlow();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _disconnectWs(updateState: false);
    _wsUrlController.dispose();
    if (!_flowCompleted) {
      if (_startSessionFlow) {
        unawaited(_sendSessionCommand('stop'));
      } else {
        unawaited(_sendSessionCommand(_resumeCommand));
      }
    }
    super.dispose();
  }

  Future<void> _writeCalibrationState(String status) async {
    final step = _steps[_stepIndex];
    final payload = <String, dynamic>{
      'stage': step.keyName,
      'status': status,
      'stepIndex': _stepIndex,
      'durationSeconds': _stepDuration.inSeconds,
      'updatedAt': ServerValue.timestamp,
    };
    if (status == 'running') {
      payload['startedAt'] = ServerValue.timestamp;
    } else if (status == 'complete') {
      payload['completedAt'] = ServerValue.timestamp;
    }
    try {
      await _calibrationRef.update(payload);
    } catch (_) {
      // Calibration state is non-critical UI metadata.
    }
  }

  Future<void> _sendSessionCommand(String command) async {
    try {
      await _sessionRef.set({
        'command': command,
        'requestedAt': ServerValue.timestamp,
        'source': _commandSource,
      });
    } catch (_) {
      // Best-effort session command.
    }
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

  bool _allChannelsGood() {
    if (_liveQuality.length < 8) {
      return false;
    }
    for (var i = 0; i < 8; i++) {
      if (_liveQuality[i].label.toLowerCase() != 'good') {
        return false;
      }
    }
    return true;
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
    final sampleRate = _asInt(payload['sampleRate']);
    final downsample = _asInt(payload['downsample']);
    final quality = raw.isNotEmpty
        ? _qualityAnalyzer.update(
            raw,
            sampleRate: sampleRate,
            downsample: downsample,
          )
        : <ChannelQualityResult>[];

    if (!mounted) {
      return;
    }
    setState(() {
      _wsStatus = _WsStatus.connected;
      _lastWsUpdateMs = DateTime.now().millisecondsSinceEpoch;
      _sampleRate = sampleRate;
      _downsample = downsample;
      _liveQuality = quality;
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

  Future<String> _readResumeCommand() async {
    try {
      final snapshot = await _sessionRef.get();
      final value = snapshot.value;
      if (value is Map) {
        final command = value['command'];
        if (command is String) {
          final lower = command.toLowerCase();
          if (lower == 'stop') {
            return 'stop';
          }
          if (lower == 'start' || lower == 'calibrate') {
            return 'start';
          }
        }
      }
    } catch (_) {
      // Default to start.
    }
    return 'start';
  }

  Future<void> _initializeFlow() async {
    if (!_startSessionFlow) {
      _resumeCommand = await _readResumeCommand();
    }
    if (!_sentCalibrate) {
      await _sendSessionCommand('calibrate');
      _sentCalibrate = true;
    }
  }

  Future<void> _startStep() async {
    if (_isRunning) {
      return;
    }
    if (!_allChannelsGood()) {
      return;
    }
    await _sendSessionCommand('calibrate');
    _sentCalibrate = true;
    _timer?.cancel();
    setState(() {
      _isRunning = true;
      _stepComplete = false;
      _elapsed = Duration.zero;
    });
    _writeCalibrationState('running');
    final startedAt = DateTime.now();
    _timer = Timer.periodic(const Duration(milliseconds: 200), (timer) {
      final elapsed = DateTime.now().difference(startedAt);
      if (elapsed >= _stepDuration) {
        timer.cancel();
        _completeStep();
      } else {
        if (!mounted) {
          return;
        }
        setState(() {
          _elapsed = elapsed;
        });
      }
    });
  }

  void _completeStep() {
    if (!mounted) {
      return;
    }
    setState(() {
      _isRunning = false;
      _stepComplete = true;
      _elapsed = _stepDuration;
    });
    _writeCalibrationState('complete');
    if (_stepIndex == 0 && !_alertPlayed) {
      SystemSound.play(SystemSoundType.alert);
      _alertPlayed = true;
    }
  }

  void _advanceStep() {
    if (_stepIndex >= _steps.length - 1) {
      _finishCalibration();
      return;
    }
    setState(() {
      _stepIndex += 1;
      _elapsed = Duration.zero;
      _isRunning = false;
      _stepComplete = false;
    });
    _writeCalibrationState('pending');
  }

  Future<void> _finishCalibration() async {
    if (_flowCompleted) {
      return;
    }
    _flowCompleted = true;
    final snapshot = _qualityAnalyzer.snapshot(onlyIfReady: true);
    if (snapshot != null) {
      ContactQualitySessionCache.baseline = snapshot;
    }
    if (_flowFuture != null) {
      await _flowFuture;
    }
    final command = _startSessionFlow ? 'start' : _resumeCommand;
    await _sendSessionCommand(command);
    if (command == 'start') {
      final uid = FirebaseAuth.instance.currentUser?.uid;
      if (uid != null) {
        try {
          await LocalDatabase.instance.insertActuatorActivity(
            uid: uid,
            ts: DateTime.now().millisecondsSinceEpoch,
            action: 'start',
            source: _commandSource,
          );
        } catch (_) {
          // Best-effort local log.
        }
      }
    }
    if (_startSessionFlow) {
      try {
        await AlertService.logAlert(
          type: 'session_start',
          title: 'Session started',
          body: 'Calibration complete. Streaming is live.',
          source: _commandSource,
        );
      } catch (_) {
        // Best-effort alert log.
      }
    }
    if (!mounted) {
      return;
    }
    Navigator.of(context).pop();
  }

  Future<bool> _handleWillPop() async {
    if (_flowCompleted) {
      return true;
    }
    if (_flowFuture != null) {
      await _flowFuture;
    }
    if (_startSessionFlow) {
      await _sendSessionCommand('stop');
    } else {
      await _sendSessionCommand(_resumeCommand);
    }
    return true;
  }

  double _progressValue() {
    final totalMs = _stepDuration.inMilliseconds;
    if (totalMs == 0) {
      return 0.0;
    }
    return (_elapsed.inMilliseconds / totalMs).clamp(0.0, 1.0);
  }

  String _formatRemaining() {
    final remaining = _stepDuration - _elapsed;
    final seconds = remaining.inSeconds.clamp(0, _stepDuration.inSeconds);
    final minutes = (seconds ~/ 60).toString().padLeft(2, '0');
    final secs = (seconds % 60).toString().padLeft(2, '0');
    return '$minutes:$secs remaining';
  }

  @override
  Widget build(BuildContext context) {
    final step = _steps[_stepIndex];
    final isFinalStep = _stepIndex == _steps.length - 1;
    final theme = Theme.of(context);
    final allGood = _allChannelsGood();
    final canStart = !_isRunning && !_stepComplete && allGood;
    final sampleRateText = _sampleRate == null ? 'n/a' : _sampleRate.toString();
    final downsampleText = _downsample == null ? 'n/a' : _downsample.toString();
    final lastUpdate = _formatWsUpdate();
    final gridCrossAxisCount =
        MediaQuery.of(context).size.width < 380 ? 1 : 2;
    final gridMainAxisExtent = gridCrossAxisCount == 1 ? 140.0 : 160.0;

    return WillPopScope(
      onWillPop: _handleWillPop,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Session Calibration'),
        ),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              'Step ${_stepIndex + 1} of ${_steps.length}',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 12),
            Text(
              step.title,
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 8),
            Text(step.description),
            const SizedBox(height: 20),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Live Channel Quality',
                      style: theme.textTheme.titleMedium,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'All channels must be GOOD before starting calibration.',
                      style: theme.textTheme.bodySmall,
                    ),
                    const SizedBox(height: 12),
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
                            _wsStatus == _WsStatus.connected
                                ? 'Disconnect'
                                : 'Connect',
                          ),
                        ),
                        Chip(
                          label: Text(_wsStatusLabel()),
                          backgroundColor:
                              _wsStatusColor(theme).withOpacity(0.15),
                          labelStyle:
                              TextStyle(color: _wsStatusColor(theme)),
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
                      '${lastUpdate.isEmpty ? '' : '  |  Last: $lastUpdate'}',
                      style: theme.textTheme.bodySmall,
                    ),
                    const SizedBox(height: 12),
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
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'Channel $ch',
                                        style:
                                            theme.textTheme.titleSmall,
                                      ),
                                      const SizedBox(height: 6),
                                      Text(
                                        label,
                                        style: theme.textTheme.titleMedium
                                            ?.copyWith(
                                          fontWeight: FontWeight.bold,
                                          color: color,
                                        ),
                                      ),
                                      if (detail != null && detail.isNotEmpty)
                                        Padding(
                                          padding:
                                              const EdgeInsets.only(top: 4),
                                          child: Text(
                                            detail,
                                            style: theme.textTheme.bodySmall,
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
                  ],
                ),
              ),
            ),
            const SizedBox(height: 24),
            LinearProgressIndicator(
              value: _progressValue(),
              minHeight: 10,
            ),
            const SizedBox(height: 8),
            Text(
              _formatRemaining(),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 24),
            if (_isRunning)
              const Text('Calibration running... stay still.'),
            if (!_isRunning && !_stepComplete && !allGood)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  'Waiting for all channels to be GOOD before starting.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ),
            if (!_isRunning && !_stepComplete)
              ElevatedButton(
                onPressed: canStart ? _startStep : null,
                child: const Text('Click when you are ready'),
              ),
            if (_stepComplete)
              ElevatedButton(
                onPressed: _advanceStep,
                child: Text(isFinalStep ? 'Finish Calibration' : 'Next Step'),
              ),
            if (isFinalStep && _stepComplete)
              Padding(
                padding: const EdgeInsets.only(top: 24),
                child: Text(
                  'Calibration complete. You can return to the session controls.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
