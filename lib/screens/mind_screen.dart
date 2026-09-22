import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../core/theme.dart';
import '../core/models.dart';
import '../state/app_state.dart';
import '../widgets/glass_card.dart';
import '../widgets/circular_gauge.dart';
import 'calibration_screen.dart';

/// Mind screen showing real-time workload, emotion state, and calibration.
class MindScreen extends StatelessWidget {
  const MindScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Consumer<AppState>(
      builder: (context, appState, _) {
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            _WorkloadSection(appState: appState),
            const SizedBox(height: 16),
            _EmotionSection(appState: appState),
            const SizedBox(height: 16),
            _BandPowerBreakdown(appState: appState),
            const SizedBox(height: 16),
            _CalibrationSection(appState: appState),
          ],
        );
      },
    );
  }
}

class _WorkloadSection extends StatelessWidget {
  const _WorkloadSection({required this.appState});
  final AppState appState;

  @override
  Widget build(BuildContext context) {
    final wl = appState.workload;
    final isCalibrated = appState.isWorkloadCalibrated;
    final (label, color) = switch (wl.level) {
      WorkloadLevel.underload => ('Underload 🥱', kAccentCyan),
      WorkloadLevel.optimal => ('Optimal 🎯', Color.lerp(kAccentCyan, kAccentPurple, 0.5) ?? kAccentPurple),
      WorkloadLevel.overload => ('Overload 🤯', kAccentPurple),
    };

    return GlassCard(
      glowColor: color,
      child: Column(
        children: [
          Row(
            children: [
              const Icon(Icons.psychology, size: 18, color: kAccentCyan),
              const SizedBox(width: 8),
              Text('Cognitive Workload',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: kTextPrimary)),
            ],
          ),
          const SizedBox(height: 20),
          isCalibrated ? CircularGauge(
            value: (wl.score.clamp(-2.0, 2.0) + 2.0) / 4.0, // map roughly -2..2 Z to 0..1
            label: 'Workload',
            size: 160,
            strokeWidth: 12,
            colors: [color, color.withValues(alpha: 0.3)],
            centerWidget: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(wl.score.toStringAsFixed(2),
                  style: TextStyle(fontSize: 28, fontWeight: FontWeight.w700, color: color)),
                Text(label,
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: kTextMuted)),
              ],
            ),
          ) : Column(
            children: [
              const SizedBox(height: 30),
              Icon(Icons.lock, size: 64, color: kTextMuted.withValues(alpha: 0.5)),
              const SizedBox(height: 16),
              const Text('Requires 2-minute Calibration', style: TextStyle(color: kTextMuted)),
              const SizedBox(height: 16),
              OutlinedButton.icon(
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const CalibrationScreen()),
                  );
                },
                icon: const Icon(Icons.play_arrow, size: 16),
                label: const Text('Start Calibration'),
              ),
              const SizedBox(height: 16),
            ],
          ),
          const SizedBox(height: 12),
          Text(isCalibrated 
              ? 'Based on Theta/Alpha Ratio (TAR) EMA\nLive Z-Score: ${wl.score.toStringAsFixed(2)} | Raw: ${wl.rawTar.toStringAsFixed(2)}'
              : 'Tap to establish your unique TAR baseline.',
            style: TextStyle(fontSize: 11, color: kTextMuted),
            textAlign: TextAlign.center),
        ],
      ),
    );
  }
}

class _EmotionSection extends StatelessWidget {
  const _EmotionSection({required this.appState});
  final AppState appState;

  @override
  Widget build(BuildContext context) {
    if (!appState.isModelsLoaded) {
      return GlassCard(
        child: Column(
          children: [
            Row(
              children: [
                const Icon(Icons.emoji_emotions, size: 18, color: kAccentPurple),
                const SizedBox(width: 8),
                Text('Emotional State',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: kTextPrimary)),
              ],
            ),
            const SizedBox(height: 30),
            const Center(child: CircularProgressIndicator(color: kAccentPurple)),
            const SizedBox(height: 16),
            const Center(child: Text('Loading AI Models...', style: TextStyle(color: kTextMuted))),
            const SizedBox(height: 30),
          ],
        ),
      );
    }

    final tsLabel = appState.getQuadrantLabel(appState.smoothedTsceptionValence, appState.smoothedTsceptionArousal);

    return GlassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.emoji_emotions, size: 18, color: kAccentPurple),
              const SizedBox(width: 8),
              Text('TSception Emotion Recognition',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: kTextPrimary)),
            ],
          ),
          const SizedBox(height: 16),
          _ValenceArousalGrid(
            tsValence: appState.smoothedTsceptionValence,
            tsArousal: appState.smoothedTsceptionArousal,
          ),
          const SizedBox(height: 16),
          _ModelMetricCard(
            modelName: 'TSception (Deep Learning)',
            color: kAccentCyan,
            label: tsLabel,
            emoji: _emotionEmoji(tsLabel),
            valProb: appState.tsceptionPrediction?.valenceProbability ?? 0.5,
            aroProb: appState.tsceptionPrediction?.arousalProbability ?? 0.5,
          ),
          const SizedBox(height: 12),
          if (!appState.isEmotionCalibrated)
            const Center(
              child: Text('⚠️ Session not calibrated (Euclidean Alignment uses identity)',
                style: TextStyle(fontSize: 10, color: kAccentAmber)),
            ),
        ],
      ),
    );
  }

  String _emotionEmoji(String label) => switch (label.toLowerCase()) {
    'excited'  => '😃',
    'relaxed'  => '😌',
    'stressed' => '😰',
    'sad'      => '😔',
    'happy'    => '😊',
    'focused'  => '🎯',
    _          => '😐',
  };
}

class _ModelMetricCard extends StatelessWidget {
  const _ModelMetricCard({
    required this.modelName,
    required this.color,
    required this.label,
    required this.emoji,
    required this.valProb,
    required this.aroProb,
  });

  final String modelName;
  final Color color;
  final String label;
  final String emoji;
  final double valProb;
  final double aroProb;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.25), width: 1.0),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  color: color,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  modelName,
                  style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: kTextPrimary),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Text(emoji, style: const TextStyle(fontSize: 22)),
              const SizedBox(width: 8),
              Text(label, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: color)),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'Valence: ${valProb >= 0.5 ? 'High (H)' : 'Low (L)'}',
            style: const TextStyle(fontSize: 10, color: kTextSecondary),
          ),
          Text(
            'Arousal: ${aroProb >= 0.5 ? 'High (H)' : 'Low (L)'}',
            style: const TextStyle(fontSize: 10, color: kTextSecondary),
          ),
        ],
      ),
    );
  }
}

class _ValenceArousalGrid extends StatelessWidget {
  const _ValenceArousalGrid({
    required this.tsValence,
    required this.tsArousal,
  });

  final double tsValence, tsArousal;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 140,
      child: CustomPaint(
        painter: _VAGridPainter(
          tsValence: tsValence,
          tsArousal: tsArousal,
        ),
        size: const Size(double.infinity, 140),
      ),
    );
  }
}

class _VAGridPainter extends CustomPainter {
  _VAGridPainter({
    required this.tsValence,
    required this.tsArousal,
  });

  final double tsValence, tsArousal;

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height / 2;
    final halfW = size.width * 0.42;
    final halfH = size.height * 0.42;

    // Grid lines
    final gridPaint = Paint()
      ..color = kBorderSubtle
      ..strokeWidth = 1.0;
    canvas.drawLine(Offset(cx - halfW, cy), Offset(cx + halfW, cy), gridPaint);
    canvas.drawLine(Offset(cx, cy - halfH), Offset(cx, cy + halfH), gridPaint);

    // Labels
    for (final (text, dx, dy) in [
      ('Excited (HV/HA)', cx + halfW - 65, cy - halfH - 8),
      ('Stressed (LV/HA)', cx - halfW, cy - halfH - 8),
      ('Relaxed (HV/LA)', cx + halfW - 65, cy + halfH + 4),
      ('Sad (LV/LA)', cx - halfW, cy + halfH + 4),
    ]) {
      final tp = TextPainter(
        text: TextSpan(text: text,
          style: const TextStyle(fontSize: 8, fontWeight: FontWeight.bold, color: kTextMuted)),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(dx, dy));
    }

    // TSception Dot (Cyan)
    final tsX = cx + tsValence.clamp(-1.0, 1.0) * halfW;
    final tsY = cy - tsArousal.clamp(-1.0, 1.0) * halfH;

    canvas.drawCircle(Offset(tsX, tsY), 10,
      Paint()
        ..color = kAccentCyan.withValues(alpha: 0.3)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6));
    canvas.drawCircle(Offset(tsX, tsY), 6, Paint()..color = kAccentCyan);
    canvas.drawCircle(Offset(tsX, tsY), 3, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(covariant _VAGridPainter o) =>
    o.tsValence != tsValence || o.tsArousal != tsArousal;
}

class _BandPowerBreakdown extends StatelessWidget {
  const _BandPowerBreakdown({required this.appState});
  final AppState appState;

  @override
  Widget build(BuildContext context) {
    final bands = appState.bandPowers;
    final total = bands.total;

    return GlassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.bar_chart, size: 16, color: kAccentCyan),
              const SizedBox(width: 8),
              Text('Band Powers',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: kTextPrimary)),
            ],
          ),
          const SizedBox(height: 12),
          for (final entry in bands.toMap().entries)
            _BandBar(
              name: entry.key,
              value: entry.value,
              fraction: total > 0 ? entry.value / total : 0,
              color: kBandColors[entry.key] ?? kTextMuted,
            ),
        ],
      ),
    );
  }
}

class _BandBar extends StatelessWidget {
  const _BandBar({required this.name, required this.value, required this.fraction, required this.color});
  final String name;
  final double value, fraction;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          SizedBox(width: 50,
            child: Text(name.toUpperCase(),
              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: color))),
          Expanded(
            child: Container(
              height: 6,
              decoration: BoxDecoration(
                color: kSurfaceElevated,
                borderRadius: BorderRadius.circular(3),
              ),
              child: FractionallySizedBox(
                alignment: Alignment.centerLeft,
                widthFactor: fraction.clamp(0, 1),
                child: Container(
                  decoration: BoxDecoration(
                    color: color,
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(width: 50,
            child: Text(value.toStringAsFixed(3),
              style: TextStyle(fontSize: 10, color: kTextMuted),
              textAlign: TextAlign.right)),
        ],
      ),
    );
  }
}

class _CalibrationSection extends StatelessWidget {
  const _CalibrationSection({required this.appState});
  final AppState appState;

  @override
  Widget build(BuildContext context) {
    return GlassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.tune, size: 16, color: kAccentAmber),
              const SizedBox(width: 8),
              Text('Emotion Calibration',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: kTextPrimary)),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            appState.isEmotionCalibrated
              ? 'Calibrated ✓ – Emotion model is personalized.'
              : 'Run a 5-minute calibration to improve emotion accuracy.',
            style: TextStyle(fontSize: 12, color: kTextSecondary),
          ),
          const SizedBox(height: 12),
          if (!appState.isCalibrating)
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: appState.isEmotionCalibrated ? null : () => appState.startEmotionCalibration(),
                icon: const Icon(Icons.play_arrow, size: 16),
                label: Text(appState.isEmotionCalibrated ? 'Recalibrate' : 'Start Calibration'),
              ),
            ),
          if (appState.isCalibrating)
            Column(
              children: [
                const LinearProgressIndicator(),
                const SizedBox(height: 8),
                Text('Collecting baseline... sit still with eyes closed.',
                  style: TextStyle(fontSize: 11, color: kTextMuted)),
              ],
            ),
        ],
      ),
    );
  }
}
