import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../core/theme.dart';
import '../core/models.dart';
import '../state/app_state.dart';
import '../widgets/glass_card.dart';
import '../widgets/gradient_button.dart';
import '../widgets/metric_tile.dart';
import '../widgets/circular_gauge.dart';
import '../widgets/electrode_map.dart';
import '../widgets/sam_dialog.dart';

/// Home dashboard showing connection status, live metrics, and quick controls.
class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Consumer<AppState>(
      builder: (context, appState, _) {
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            _ConnectionCard(appState: appState),
            const SizedBox(height: 16),
            _QuickControls(appState: appState),
            const SizedBox(height: 16),
            _LiveMetricsRow(appState: appState),
            const SizedBox(height: 16),
            _MiniElectrodeMap(appState: appState),
            const SizedBox(height: 16),
            _WorkloadGauge(appState: appState),
          ],
        );
      },
    );
  }
}

class _ConnectionCard extends StatelessWidget {
  const _ConnectionCard({required this.appState});
  final AppState appState;

  @override
  Widget build(BuildContext context) {
    final isConnected = appState.connectionState == DeviceConnectionState.connected;
    final statusText = switch (appState.connectionState) {
      DeviceConnectionState.connected    => 'Connected',
      DeviceConnectionState.connecting   => 'Connecting...',
      DeviceConnectionState.error        => 'Connection Error',
      DeviceConnectionState.disconnected => 'Disconnected',
    };
    final statusColor = isConnected ? kAccentGreen : kAccentRed;

    return GlassCard(
      glowColor: statusColor,
      child: Row(
        children: [
          Container(
            width: 44, height: 44,
            decoration: BoxDecoration(
              color: statusColor.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(
              isConnected ? Icons.bluetooth_connected : Icons.bluetooth_disabled,
              color: statusColor, size: 22,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Unicorn Hybrid Black',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: kTextPrimary)),
                const SizedBox(height: 2),
                Row(
                  children: [
                    Container(
                      width: 6, height: 6,
                      decoration: BoxDecoration(color: statusColor, shape: BoxShape.circle),
                    ),
                    const SizedBox(width: 6),
                    Text(statusText,
                      style: TextStyle(fontSize: 12, color: statusColor, fontWeight: FontWeight.w500)),
                  ],
                ),
              ],
            ),
          ),
          if (!isConnected)
            GradientButton(
              label: 'Connect',
              icon: Icons.link,
              compact: true,
              onPressed: () => appState.connectDevice(),
            ),
          if (isConnected)
            IconButton(
              icon: const Icon(Icons.link_off, color: kTextMuted, size: 20),
              onPressed: () => appState.disconnectDevice(),
            ),
        ],
      ),
    );
  }
}

class _QuickControls extends StatelessWidget {
  const _QuickControls({required this.appState});
  final AppState appState;

  @override
  Widget build(BuildContext context) {
    final isConnected = appState.connectionState == DeviceConnectionState.connected;
    return Row(
      children: [
        Expanded(
          child: GradientButton(
            label: appState.isSessionActive ? 'Stop Stream' : 'Start Stream',
            icon: appState.isSessionActive ? Icons.stop_rounded : Icons.play_arrow_rounded,
            gradient: appState.isSessionActive ? kGradientDanger : kGradientPrimary,
            enabled: isConnected,
            onPressed: () async {
              if (appState.isSessionActive) {
                await appState.stopStream();
                if (context.mounted) {
                  final result = await showDialog<Map<String, int>>(
                    context: context,
                    barrierDismissible: false,
                    builder: (context) => const SamDialog(),
                  );
                  if (result != null) {
                    final valence = result['valence']!;
                    final arousal = result['arousal']!;
                    await appState.savePendingSessionSummary(valence, arousal);
                  } else {
                    await appState.savePendingSessionSummary(null, null);
                  }
                }
              } else {
                await appState.startStream();
              }
            },
          ),
        ),
      ],
    );
  }
}

class _LiveMetricsRow extends StatelessWidget {
  const _LiveMetricsRow({required this.appState});
  final AppState appState;

  @override
  Widget build(BuildContext context) {
    final bands = appState.bandPowers;
    return Row(
      children: [
        Expanded(child: MetricTile(
          label: 'Alpha', value: bands.alpha.toStringAsFixed(2),
          color: kBandColors['alpha']!, icon: Icons.waves,
        )),
        const SizedBox(width: 10),
        Expanded(child: MetricTile(
          label: 'Beta', value: bands.beta.toStringAsFixed(2),
          color: kBandColors['beta']!, icon: Icons.bolt,
        )),
        const SizedBox(width: 10),
        Expanded(child: MetricTile(
          label: 'Theta', value: bands.theta.toStringAsFixed(2),
          color: kBandColors['theta']!, icon: Icons.water,
        )),
      ],
    );
  }
}

class _MiniElectrodeMap extends StatelessWidget {
  const _MiniElectrodeMap({required this.appState});
  final AppState appState;

  @override
  Widget build(BuildContext context) {
    return GlassCard(
      child: Column(
        children: [
          Row(
            children: [
              const Icon(Icons.sensors, size: 16, color: kAccentCyan),
              const SizedBox(width: 8),
              Text('Electrode Quality',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: kTextPrimary)),
            ],
          ),
          const SizedBox(height: 12),
          Center(
            child: ElectrodeMap(statuses: appState.electrodeStatuses, size: 200),
          ),
        ],
      ),
    );
  }
}

class _WorkloadGauge extends StatelessWidget {
  const _WorkloadGauge({required this.appState});
  final AppState appState;

  @override
  Widget build(BuildContext context) {
    final wl = appState.workload;
    final levelLabel = switch (wl.level) {
      WorkloadLevel.underload => 'Underload',
      WorkloadLevel.optimal   => 'Optimal',
      WorkloadLevel.overload  => 'Overload',
    };
    final levelColor = switch (wl.level) {
      WorkloadLevel.underload => kAccentCyan,
      WorkloadLevel.optimal   => kAccentPurple,
      WorkloadLevel.overload  => kAccentPurple,
    };

    return GlassCard(
      glowColor: levelColor,
      child: Row(
        children: [
          CircularGauge(
            value: appState.isWorkloadCalibrated ? (wl.score.clamp(-2.0, 2.0) + 2.0) / 4.0 : 0.0,
            label: 'Workload',
            size: 100,
            strokeWidth: 8,
            colors: [levelColor, levelColor.withValues(alpha: 0.4)],
          ),
          const SizedBox(width: 20),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Mental Workload',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: kTextPrimary)),
                const SizedBox(height: 4),
                Text(appState.isWorkloadCalibrated ? levelLabel : 'Locked (Requires Calibration)',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: levelColor)),
                const SizedBox(height: 4),
                Text('Based on θ/β ratio & engagement index',
                  style: TextStyle(fontSize: 11, color: kTextMuted)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
