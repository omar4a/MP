import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../core/theme.dart';
import '../core/constants.dart';
import '../core/models.dart';
import '../services/device_service.dart';
import '../services/auth_service.dart';
import '../widgets/glass_card.dart';

/// Settings screen for device configuration and app preferences.
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Consumer2<DeviceService, AuthService>(
      builder: (context, device, auth, _) {
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            _AccountSection(auth: auth),
            const SizedBox(height: 16),
            _DeviceSection(device: device),
            const SizedBox(height: 16),
            _ConnectionSection(device: device),
            const SizedBox(height: 16),
            _AboutSection(),
          ],
        );
      },
    );
  }
}

class _AccountSection extends StatelessWidget {
  const _AccountSection({required this.auth});
  final AuthService auth;

  @override
  Widget build(BuildContext context) {
    final email = auth.currentUserEmail ?? 'guest@mindmetric.com';
    return GlassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.account_circle_outlined, size: 16, color: kAccentPurple),
              const SizedBox(width: 8),
              Text('Account Profile',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: kTextPrimary)),
            ],
          ),
          const SizedBox(height: 12),
          _SettingRow(label: 'Email', value: email),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: () => auth.logout(),
              icon: const Icon(Icons.logout, size: 14),
              label: const Text('Sign Out'),
              style: OutlinedButton.styleFrom(
                side: BorderSide(color: kAccentPurple.withValues(alpha: 0.5)),
                foregroundColor: kAccentPurple,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DeviceSection extends StatelessWidget {
  const _DeviceSection({required this.device});
  final DeviceService device;

  @override
  Widget build(BuildContext context) {
    final isConnected = device.connectionState == DeviceConnectionState.connected;
    return GlassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.bluetooth, size: 16, color: kAccentCyan),
              const SizedBox(width: 8),
              Text('Device', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: kTextPrimary)),
            ],
          ),
          const SizedBox(height: 12),
          _SettingRow(label: 'Headset', value: device.boardName),
          _SettingRow(label: 'Channels', value: '$kChannelCount (10-20 montage)'),
          _SettingRow(label: 'Sample Rate', value: '${device.sampleRate ?? 250} Hz'),
          _SettingRow(
            label: 'Status',
            value: isConnected ? 'Connected' : 'Disconnected',
            valueColor: isConnected ? kAccentGreen : kTextMuted,
          ),
        ],
      ),
    );
  }
}

class _ConnectionSection extends StatelessWidget {
  const _ConnectionSection({required this.device});
  final DeviceService device;

  @override
  Widget build(BuildContext context) {
    final isConnected = device.connectionState == DeviceConnectionState.connected;
    final isConnecting = device.connectionState == DeviceConnectionState.connecting;

    return GlassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.bluetooth_searching, size: 16, color: kAccentCyan),
              const SizedBox(width: 8),
              Text('Bluetooth Connection',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: kTextPrimary)),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            'Connect directly to the Unicorn Hybrid Black via BrainFlow.\n'
            'Ensure Bluetooth is enabled and the headset is powered on.',
            style: TextStyle(fontSize: 12, color: kTextSecondary),
          ),
          if (device.errorMessage != null) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: kAccentRed.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: kAccentRed.withValues(alpha: 0.3)),
              ),
              child: Text(device.errorMessage!,
                style: TextStyle(fontSize: 11, color: kAccentRed)),
            ),
          ],
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: isConnected
              ? ElevatedButton.icon(
                  onPressed: () => device.disconnect(),
                  icon: const Icon(Icons.link_off, size: 16),
                  label: const Text('Disconnect'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: kAccentRed.withValues(alpha: 0.15),
                    foregroundColor: kAccentRed,
                  ),
                )
              : ElevatedButton.icon(
                  onPressed: isConnecting ? null : () => device.connect(),
                  icon: isConnecting
                    ? const SizedBox(width: 14, height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.bluetooth_connected, size: 16),
                  label: Text(isConnecting ? 'Connecting...' : 'Connect'),
                ),
          ),
        ],
      ),
    );
  }
}

class _AboutSection extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return GlassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.info_outline, size: 16, color: kAccentPurple),
              const SizedBox(width: 8),
              Text('About', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: kTextPrimary)),
            ],
          ),
          const SizedBox(height: 12),
          _SettingRow(label: 'App', value: 'MindMetric v2.0.0'),
          _SettingRow(label: 'Platform', value: 'Flutter / Dart'),
          _SettingRow(label: 'Connection', value: 'BrainFlow Direct BT'),
          _SettingRow(label: 'Signal Processing', value: 'Native C++'),
        ],
      ),
    );
  }
}

class _SettingRow extends StatelessWidget {
  const _SettingRow({required this.label, required this.value, this.valueColor});
  final String label, value;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: TextStyle(fontSize: 13, color: kTextSecondary)),
          Text(value, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500,
            color: valueColor ?? kTextPrimary)),
        ],
      ),
    );
  }
}
