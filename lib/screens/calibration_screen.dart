import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:firebase_database/firebase_database.dart';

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
  Timer? _timer;
  int _stepIndex = 0;
  Duration _elapsed = Duration.zero;
  bool _isRunning = false;
  bool _stepComplete = false;
  bool _alertPlayed = false;

  @override
  void initState() {
    super.initState();
    _writeCalibrationState('pending');
  }

  @override
  void dispose() {
    _timer?.cancel();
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

  void _startStep() {
    if (_isRunning) {
      return;
    }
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
      Navigator.of(context).pop();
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

    return Scaffold(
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
    );
  }
}
