import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:flutter_animate/flutter_animate.dart';
import '../core/theme.dart';
import '../state/app_state.dart';

enum _Phase { intro, countdownClosed, recordingClosed, introOpen, countdownOpen, recordingOpen, done }

class CalibrationScreen extends StatefulWidget {
  const CalibrationScreen({super.key});

  @override
  State<CalibrationScreen> createState() => _CalibrationScreenState();
}

class _CalibrationScreenState extends State<CalibrationScreen> {
  _Phase _phase = _Phase.intro;
  int _countdown = 5;
  Timer? _countdownTimer;

  @override
  void initState() {
    super.initState();
    
    // Safety clear just in case
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<AppState>().clearCalibration();
    });
  }

  @override
  void dispose() {
    _countdownTimer?.cancel();
    super.dispose();
  }

  void _playBeep() {
    context.read<AppState>().playBeep();
  }

  void _startCountdown(VoidCallback onDone) {
    setState(() => _countdown = 5);
    _countdownTimer?.cancel();
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (_countdown > 1) {
        setState(() => _countdown--);
      } else {
        timer.cancel();
        _playBeep();
        onDone();
      }
    });
  }

  void _checkProgress(AppState appState) {
    if (_phase == _Phase.recordingClosed) {
      // 60 seconds at 250Hz = 15000 samples
      int target = 60 * (appState.sampleRate ?? 250);
      if (appState.calibrationSamplesRecorded >= target) {
        appState.setRecordingCalibration(false);
        _playBeep();
        setState(() => _phase = _Phase.introOpen);
      }
    } else if (_phase == _Phase.recordingOpen) {
      // 120 seconds total = 30000 samples
      int target = 120 * (appState.sampleRate ?? 250);
      if (appState.calibrationSamplesRecorded >= target) {
        _playBeep();
        appState.finishCalibration();
        setState(() => _phase = _Phase.done);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kSurfaceDark,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: const BackButton(color: kTextPrimary),
      ),
      body: Consumer<AppState>(
        builder: (context, appState, _) {
          
          // Constantly check progress during recording phases
          WidgetsBinding.instance.addPostFrameCallback((_) => _checkProgress(appState));

          return Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32),
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 600),
                switchInCurve: Curves.easeOutQuint,
                switchOutCurve: Curves.easeInQuint,
                child: _buildPhaseContent(appState, _phase),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildPhaseContent(AppState appState, _Phase phase) {
    switch (phase) {
      case _Phase.intro:
        return _buildIntro(
          key: const ValueKey('intro'),
          icon: Icons.psychology,
          title: 'Unlock Maximum Precision',
          text: 'We need a quick 2-minute baseline.\n\nSit comfortably, close your eyes, relax and let your mind do whatever it wants. Remain absolutely still and wait for the beep.',
          buttonText: 'Begin Calibration',
          onTap: () {
            setState(() => _phase = _Phase.countdownClosed);
            _startCountdown(() {
              setState(() => _phase = _Phase.recordingClosed);
              appState.setRecordingCalibration(true);
            });
          },
        );

      case _Phase.countdownClosed:
        return _buildCountdown(key: const ValueKey('count1'), text: 'Close your eyes...');

      case _Phase.recordingClosed:
        return _buildRecording(
          key: const ValueKey('rec1'),
          text: 'Eyes Closed 😌',
          progress: (appState.calibrationSamplesRecorded / (60 * (appState.sampleRate ?? 250))).clamp(0.0, 1.0),
          isPhase2: false,
        );

      case _Phase.introOpen:
        return _buildIntro(
          key: const ValueKey('intro2'),
          icon: Icons.visibility,
          title: 'Halfway There!',
          text: 'Great job.\n\nFor the second phase, keep your eyes open. Focus softly on the expanding circle and minimize blinking for 60 seconds.',
          buttonText: 'Continue',
          onTap: () {
            setState(() => _phase = _Phase.countdownOpen);
            _startCountdown(() {
              setState(() => _phase = _Phase.recordingOpen);
              appState.setRecordingCalibration(true);
            });
          },
        );

      case _Phase.countdownOpen:
        return _buildCountdown(key: const ValueKey('count2'), text: 'Keep your eyes open...');

      case _Phase.recordingOpen:
        double openProgress = ((appState.calibrationSamplesRecorded - (60 * (appState.sampleRate ?? 250))) / (60 * (appState.sampleRate ?? 250))).clamp(0.0, 1.0);
        return _buildRecording(
          key: const ValueKey('rec2'),
          text: 'Eyes Open 👀',
          progress: openProgress,
          isPhase2: true,
        );

      case _Phase.done:
        return _buildIntro(
          key: const ValueKey('done'),
          icon: Icons.check_circle,
          title: 'Calibration Complete!',
          text: 'Your baseline is recorded. You are now ready to begin!',
          buttonText: 'Return to Dashboard',
          onTap: () => Navigator.pop(context),
        );
    }
  }

  Widget _buildIntro({required Key key, required IconData icon, required String title, required String text, required String buttonText, required VoidCallback onTap}) {
    return Column(
      key: key,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(icon, size: 80, color: kAccentCyan).animate().scale(delay: 200.ms, duration: 600.ms, curve: Curves.easeOutBack),
        const SizedBox(height: 32),
        Text(title, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold, color: kTextPrimary), textAlign: TextAlign.center)
            .animate().fadeIn(delay: 400.ms).slideY(begin: 0.2),
        const SizedBox(height: 16),
        Text(text, style: const TextStyle(fontSize: 16, color: kTextSecondary, height: 1.5), textAlign: TextAlign.center)
            .animate().fadeIn(delay: 600.ms).slideY(begin: 0.2),
        const SizedBox(height: 48),
        ElevatedButton(
          onPressed: onTap,
          style: ElevatedButton.styleFrom(
            backgroundColor: kAccentCyan,
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 48, vertical: 16),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            elevation: 4,
            shadowColor: kAccentCyan.withValues(alpha: 0.5),
          ),
          child: Text(buttonText, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
        ).animate().fadeIn(delay: 800.ms).scale(),
      ],
    );
  }

  Widget _buildCountdown({required Key key, required String text}) {
    return Column(
      key: key,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text(text, style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w600, color: kTextPrimary))
            .animate(onPlay: (c) => c.repeat(reverse: true)).shimmer(duration: 2.seconds, color: kAccentCyan),
        const SizedBox(height: 48),
        Container(
          width: 120, height: 120,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: kSurfaceElevated,
            border: Border.all(color: kAccentCyan.withValues(alpha: 0.3), width: 2),
          ),
          child: Center(
            child: Text('$_countdown', style: const TextStyle(fontSize: 64, fontWeight: FontWeight.bold, color: kAccentCyan))
                .animate(key: ValueKey(_countdown)).scale(begin: const Offset(0.5, 0.5), end: const Offset(1, 1), duration: 400.ms, curve: Curves.elasticOut),
          ),
        ),
      ],
    );
  }

  Widget _buildRecording({required Key key, required String text, required double progress, required bool isPhase2}) {
    return Column(
      key: key,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text(text, style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w600, color: kTextPrimary)),
        const SizedBox(height: 8),
        const Text('Please remain still...', style: TextStyle(fontSize: 16, color: kTextSecondary))
            .animate(onPlay: (c) => c.repeat(reverse: true)).fade(begin: 0.4, end: 1.0, duration: 1.seconds),
        const SizedBox(height: 48),
        SizedBox(
          width: 200, height: 200,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Container(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: (Color.lerp(kAccentCyan, kAccentPurple, progress) ?? kAccentCyan).withValues(alpha: 0.3),
                      blurRadius: 20,
                      spreadRadius: 4,
                    )
                  ]
                ),
              ).animate(onPlay: (c) => c.repeat(reverse: true)).scaleXY(begin: 0.98, end: 1.02, duration: 1.seconds),
              CircularProgressIndicator(
                value: progress,
                strokeWidth: 8,
                backgroundColor: kSurfaceElevated,
                valueColor: AlwaysStoppedAnimation<Color>(Color.lerp(kAccentCyan, kAccentPurple, progress) ?? kAccentCyan),
              ),
              if (isPhase2)
                Center(
                  child: Container(
                    width: 140,
                    height: 140,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: RadialGradient(
                        colors: [
                          (Color.lerp(kAccentCyan, kAccentPurple, progress) ?? kAccentCyan).withValues(alpha: 0.8),
                          (Color.lerp(kAccentCyan, kAccentPurple, progress) ?? kAccentCyan).withValues(alpha: 0.1),
                        ]
                      )
                    ),
                  ).animate(onPlay: (c) => c.repeat(reverse: true)).scaleXY(begin: 0.6, end: 1.0, duration: 3.seconds, curve: Curves.easeInOutSine),
                ),
              Center(
                child: Text('${(60 - (progress * 60)).toInt()}', style: const TextStyle(fontSize: 48, fontWeight: FontWeight.bold, color: kTextPrimary)),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
