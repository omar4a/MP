import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_database/firebase_database.dart';
import '../services/alert_service.dart';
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

class CalibrationScreen extends StatefulWidget {
  const CalibrationScreen({super.key});

  @override
  State<CalibrationScreen> createState() => _CalibrationScreenState();
}

class _CalibrationScreenState extends State<CalibrationScreen> {
  static const Duration _stepDuration = Duration(seconds: 30);
  static const List<CalibrationStep> _steps = [
    CalibrationStep(
      keyName: 'eyes_closed',
      title: 'Eyes Closed',
      description: 'Close your eyes and remain still for 30 seconds.',
    ),
    CalibrationStep(
      keyName: 'relaxed',
      title: 'Relaxed Fixation',
      description: 'Relax and fixate on a single point for 30 seconds.',
    ),
    CalibrationStep(
      keyName: 'focused',
      title: 'Focused Task',
      description:
          'Focus on a mental task, like counting backwards from 1000 by 7s.',
    ),
  ];

  final DatabaseReference _calibrationRef =
      FirebaseDatabase.instance.ref('control/calibration');
  final DatabaseReference _sessionRef =
      FirebaseDatabase.instance.ref('control/session');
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
            if (!_isRunning && !_stepComplete)
              ElevatedButton(
                onPressed: _startStep,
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
