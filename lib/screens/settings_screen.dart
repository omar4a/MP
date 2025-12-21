import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../custom_widgets/scaffold.dart';
import '../routes.dart';
import '../services/notification_service.dart';
import '../services/speech_service.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _alertsEnabled = true;
  bool _alertsLoading = false;
  bool _ttsEnabled = false;
  bool _speechEnabled = false;
  bool _ttsLoading = false;
  bool _speechLoading = false;
  bool _pushToTalkActive = false;
  String _device = 'Unicorn Hybrid Black';

  @override
  void initState() {
    super.initState();
    _loadNotificationPreference();
    _loadSpeechPreferences();
  }

  Future<void> _loadNotificationPreference() async {
    final enabled =
        await NotificationService.instance.getNotificationsEnabled();
    if (!mounted) {
      return;
    }
    setState(() => _alertsEnabled = enabled);
  }

  Future<void> _toggleNotifications(bool value) async {
    setState(() => _alertsLoading = true);
    final enabled =
        await NotificationService.instance.setNotificationsEnabled(value);
    if (!mounted) {
      return;
    }
    setState(() {
      _alertsEnabled = enabled;
      _alertsLoading = false;
    });
    if (value && !enabled) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Notifications are disabled in system settings.'),
        ),
      );
    }
  }

  Future<void> _loadSpeechPreferences() async {
    final ttsEnabled = await SpeechService.instance.getTtsEnabled();
    final speechEnabled =
        await SpeechService.instance.getSpeechCommandsEnabled();
    if (!mounted) {
      return;
    }
    setState(() {
      _ttsEnabled = ttsEnabled;
      _speechEnabled = speechEnabled;
    });
  }

  Future<void> _toggleTts(bool value) async {
    setState(() => _ttsLoading = true);
    final enabled = await SpeechService.instance.setTtsEnabled(value);
    if (!mounted) {
      return;
    }
    setState(() {
      _ttsEnabled = enabled;
      _ttsLoading = false;
    });
  }

  Future<void> _toggleSpeechCommands(bool value) async {
    setState(() => _speechLoading = true);
    final enabled =
        await SpeechService.instance.setSpeechCommandsEnabled(value);
    if (!mounted) {
      return;
    }
    setState(() {
      _speechEnabled = enabled;
      _speechLoading = false;
      if (!enabled) {
        _pushToTalkActive = false;
      }
    });
    if (value && !enabled) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Speech recognition is unavailable or permission denied.'),
        ),
      );
    }
  }

  Future<void> _startPushToTalk() async {
    if (_speechLoading || !_speechEnabled) {
      return;
    }
    setState(() => _pushToTalkActive = true);
    final started = await SpeechService.instance.startPushToTalk();
    if (!mounted) {
      return;
    }
    setState(() => _pushToTalkActive = started);
    if (!started) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Speech recognition is unavailable or permission denied.'),
        ),
      );
    }
  }

  Future<void> _stopPushToTalk() async {
    await SpeechService.instance.stopPushToTalk();
    if (!mounted) {
      return;
    }
    setState(() => _pushToTalkActive = false);
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    final name = (user?.displayName ?? '').trim();
    final email = (user?.email ?? '').trim();
    final theme = Theme.of(context);

    return AppScaffold(
      title: 'Settings',
      currentIndex: 5,
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('Profile', style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.person),
                  title: Text(name.isEmpty ? 'Not set' : name),
                  subtitle: const Text('Name'),
                ),
                const Divider(height: 0),
                ListTile(
                  leading: const Icon(Icons.email),
                  title: Text(email.isEmpty ? 'Not set' : email),
                  subtitle: const Text('Email'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          Text('Notifications', style: theme.textTheme.titleMedium),
          SwitchListTile(
            title: const Text('Enable session alerts'),
            value: _alertsEnabled,
            onChanged: _alertsLoading ? null : _toggleNotifications,
          ),
          const SizedBox(height: 20),
          Text('Accessibility', style: theme.textTheme.titleMedium),
          SwitchListTile(
            title: const Text('Text to speech'),
            subtitle: const Text('Speak status updates and mental state.'),
            value: _ttsEnabled,
            onChanged: _ttsLoading ? null : _toggleTts,
          ),
          SwitchListTile(
            title: const Text('Speech commands'),
            subtitle: const Text('Control sessions by voice.'),
            value: _speechEnabled,
            onChanged: _speechLoading ? null : _toggleSpeechCommands,
          ),
          const SizedBox(height: 8),
          Text(
            'Push to Talk',
            style: theme.textTheme.titleSmall,
          ),
          const SizedBox(height: 6),
          GestureDetector(
            onTapDown: (_) => _startPushToTalk(),
            onTapUp: (_) => _stopPushToTalk(),
            onTapCancel: _stopPushToTalk,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              height: 52,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: !_speechEnabled
                    ? theme.disabledColor.withOpacity(0.2)
                    : (_pushToTalkActive
                        ? theme.colorScheme.secondary
                        : theme.colorScheme.primary),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                _speechEnabled
                    ? (_pushToTalkActive ? 'Listening...' : 'Hold to Speak')
                    : 'Enable Speech Commands to Talk',
                style: theme.textTheme.labelLarge?.copyWith(
                  color: !_speechEnabled
                      ? theme.colorScheme.onSurface.withOpacity(0.6)
                      : (_pushToTalkActive
                          ? theme.colorScheme.onSecondary
                          : theme.colorScheme.onPrimary),
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
          const SizedBox(height: 20),
          Text('EEG Device', style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          DropdownButtonFormField<String>(
            value: _device,
            items: const [
              DropdownMenuItem(
                value: 'Unicorn Hybrid Black',
                child: Text('Unicorn Hybrid Black'),
              ),
              DropdownMenuItem(
                value: 'Emotiv Epoc',
                child: Text('Emotiv Epoc'),
              ),
              DropdownMenuItem(
                value: 'Neurable Headphones',
                child: Text('Neurable Headphones'),
              ),
            ],
            onChanged: (value) {
              if (value == null) {
                return;
              }
              setState(() => _device = value);
            },
          ),
          const SizedBox(height: 20),
          Text('System Calibration', style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () => Navigator.pushNamed(
              context,
              Routes.calibration,
              arguments: {'mode': 'recalibrate'},
            ),
            icon: const Icon(Icons.tune),
            label: const Text('Run Calibration'),
          ),
          const SizedBox(height: 24),
          ElevatedButton.icon(
            onPressed: () async {
              await FirebaseAuth.instance.signOut();
              if (!context.mounted) {
                return;
              }
              Navigator.pushNamedAndRemoveUntil(
                context,
                Routes.login,
                (route) => false,
              );
            },
            icon: const Icon(Icons.logout),
            label: const Text('Sign Out'),
          ),
        ],
      ),
    );
  }
}
