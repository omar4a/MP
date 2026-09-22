import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../core/theme.dart';
import '../core/constants.dart';
import '../core/models.dart';
import '../state/app_state.dart';
import '../widgets/glass_card.dart';
import '../widgets/electrode_map.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'calibration_screen.dart';
/// Signal quality screen showing live waveforms and detailed electrode quality.
class SignalScreen extends StatefulWidget {
  const SignalScreen({super.key});

  @override
  State<SignalScreen> createState() => _SignalScreenState();
}

class _SignalScreenState extends State<SignalScreen> {
  @override
  Widget build(BuildContext context) {
    return Consumer<AppState>(
      builder: (context, appState, _) {
        final vote = appState.lastEpochVote;

        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            // Calibration Prompt
            _CalibrationPromptCard(appState: appState),
            const SizedBox(height: 16),

            // Epoch Vote status
            if (vote != null) _EpochVoteCard(vote: vote),
            if (vote != null) const SizedBox(height: 16),

            // Electrode map
            GlassCard(
              child: Column(
                children: [
                  Row(
                    children: [
                      const Icon(Icons.sensors, size: 16, color: kAccentCyan),
                      const SizedBox(width: 8),
                      Text('Contact Quality Map',
                        style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: kTextPrimary)),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Center(child: ElectrodeMap(statuses: appState.electrodeStatuses, size: 260)),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // Detailed channel list
            _ChannelDetailList(statuses: appState.electrodeStatuses),
          ],
        );
      },
    );
  }
}


class _EpochVoteCard extends StatelessWidget {
  const _EpochVoteCard({required this.vote});
  final EpochVote vote;

  @override
  Widget build(BuildContext context) {
    final accepted = vote.verdict == EpochVerdict.accepted;
    final color = accepted ? kAccentGreen : kAccentRed;
    return GlassCard(
      glowColor: color,
      padding: const EdgeInsets.all(14),
      child: Row(
        children: [
          Icon(accepted ? Icons.check_circle : Icons.cancel,
            color: color, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(accepted ? 'Epoch Accepted' : 'Epoch Rejected',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: color)),
                Text(vote.reason, style: const TextStyle(fontSize: 11, color: kTextMuted)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ChannelDetailList extends StatelessWidget {
  const _ChannelDetailList({required this.statuses});
  final List<ElectrodeStatus> statuses;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Channel Details',
          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: kTextPrimary)),
        const SizedBox(height: 8),
        ...List.generate(kChannelCount, (i) {
          final status = i < statuses.length ? statuses[i] : ElectrodeStatus.unknown;
          final color = _qualityColor(status.quality);
          final label = i < kChannelLabels.length ? kChannelLabels[i] : 'Ch${i + 1}';
          return Container(
            margin: const EdgeInsets.only(bottom: 6),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: kSurfaceCard,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: kBorderSubtle),
            ),
            child: Row(
              children: [
                // Quality dot
                Container(
                  width: 8, height: 8,
                  decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                ),
                const SizedBox(width: 10),
                // Channel label
                Text(label, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600,
                  color: kChannelColors[i])),
                const SizedBox(width: 8),
                // Quality badge
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    status.quality.name.toUpperCase(),
                    style: TextStyle(fontSize: 9, fontWeight: FontWeight.w700, color: color),
                  ),
                ),
                const Spacer(),
                // Metric chips
                _MetricChip(label: 'RMS', value: '${status.rmsUv.toStringAsFixed(1)}µV'),
                const SizedBox(width: 6),
                _MetricChip(label: '50Hz', value: '${status.goertzel50Uv.toStringAsFixed(1)}µV'),
              ],
            ),
          );
        }),
      ],
    );
  }

  Color _qualityColor(ElectrodeQuality q) => switch (q) {
    ElectrodeQuality.good => kAccentGreen,
    ElectrodeQuality.unstable => kAccentAmber,
    ElectrodeQuality.critical => kAccentRed,
    ElectrodeQuality.calibrating => kTextMuted,
  };
}

/// Small metric chip showing a label and value in a subtle container.
class _MetricChip extends StatelessWidget {
  const _MetricChip({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      decoration: BoxDecoration(
        color: kSurfaceElevated,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: kBorderSubtle, width: 0.5),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label, style: const TextStyle(fontSize: 9, color: kTextMuted, fontWeight: FontWeight.w500)),
          const SizedBox(width: 3),
          Text(value, style: const TextStyle(fontSize: 9, color: kTextSecondary, fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }
}

class _CalibrationPromptCard extends StatelessWidget {
  const _CalibrationPromptCard({required this.appState});
  final AppState appState;

  @override
  Widget build(BuildContext context) {
    if (appState.connectionState != DeviceConnectionState.connected || appState.streamStatus != 'streaming') {
      return const SizedBox.shrink();
    }

    if (appState.isRecordingCalibration) {
      return const SizedBox.shrink();
    }

    if (appState.isCalibrated) {
      return GestureDetector(
        onTap: () {
          Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const CalibrationScreen()),
          );
        },
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            color: kSurfaceElevated,
            border: Border.all(color: kAccentPurple.withValues(alpha: 0.3), width: 1),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              const Icon(Icons.psychology, color: kAccentPurple, size: 20),
              const SizedBox(width: 12),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('ASR Artifact Suppression Active',
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: kTextPrimary)),
                    Text('Tap to recalibrate ASR & Workload baseline',
                      style: TextStyle(fontSize: 11, color: kTextMuted)),
                  ]
                ),
              ),
              const Icon(Icons.check_circle, color: kAccentGreen, size: 18),
            ],
          ),
        ),
      );
    }

    return GestureDetector(
      onTap: () {
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const CalibrationScreen()),
        );
      },
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          gradient: LinearGradient(
            colors: [kAccentPurple.withValues(alpha: 0.1), kAccentPurple.withValues(alpha: 0.2)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          border: Border.all(color: kAccentPurple.withValues(alpha: 0.5), width: 1.5),
          boxShadow: [
            BoxShadow(
              color: kAccentPurple.withValues(alpha: 0.2),
              blurRadius: 12,
              spreadRadius: 2,
            )
          ],
        ),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: kAccentPurple.withValues(alpha: 0.2),
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.auto_awesome, color: kAccentPurple, size: 24),
            ).animate(onPlay: (controller) => controller.repeat(reverse: true))
             .scaleXY(begin: 0.95, end: 1.05, duration: const Duration(seconds: 1)),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Unlock Maximum Precision',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.white)),
                  const SizedBox(height: 4),
                  const Text('Record 2 minutes of calibration for better performance!',
                    style: TextStyle(fontSize: 12, color: Colors.white70)),
                ],
              ),
            ),
            const Icon(Icons.arrow_forward_ios, color: Colors.white54, size: 16),
          ],
        ),
      ).animate(onPlay: (controller) => controller.repeat(reverse: true))
       .shimmer(duration: const Duration(seconds: 3), color: Colors.white24)
       .boxShadow(begin: const BoxShadow(color: Colors.transparent), end: BoxShadow(color: kAccentPurple.withValues(alpha: 0.3), blurRadius: 15, spreadRadius: 2)),
    );
  }
}

