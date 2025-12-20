import 'package:flutter/material.dart';
import 'package:firebase_database/firebase_database.dart';
import '../custom_widgets/scaffold.dart';
import '../custom_widgets/eeg_card.dart';
import '../custom_widgets/system_status.dart';
import '../services/session_commands.dart';

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  DatabaseReference get _liveRef => FirebaseDatabase.instance.ref('live');

  bool _isSending = false;

  Map<dynamic, dynamic> _asMap(dynamic value) {
    if (value is Map) {
      return value;
    }
    return <dynamic, dynamic>{};
  }

  double _bandValue(Map<dynamic, dynamic> bands, String key) {
    final value = bands[key];
    if (value is num) {
      return value.toDouble();
    }
    return 0.0;
  }

  String _formatUpdatedAt(dynamic value) {
    if (value is int) {
      final dt = DateTime.fromMillisecondsSinceEpoch(value).toLocal();
      final hh = dt.hour.toString().padLeft(2, '0');
      final mm = dt.minute.toString().padLeft(2, '0');
      final ss = dt.second.toString().padLeft(2, '0');
      return '$hh:$mm:$ss';
    }
    return '';
  }

  Future<void> _startSession() async {
    setState(() => _isSending = true);
    try {
      await SessionCommands.startSession(source: 'dashboard');
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Session start sent.')),
      );
    } catch (error) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to send command: $error')),
      );
    } finally {
      if (mounted) {
        setState(() => _isSending = false);
      }
    }
  }

  Future<void> _stopSession() async {
    setState(() => _isSending = true);
    try {
      await SessionCommands.stopSession(source: 'dashboard');
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Session stop sent.')),
      );
    } catch (error) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to send command: $error')),
      );
    } finally {
      if (mounted) {
        setState(() => _isSending = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AppScaffold(
      title: 'Dashboard',
      currentIndex: 0,
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          StreamBuilder<DatabaseEvent>(
            stream: _liveRef.onValue,
            builder: (context, snapshot) {
              final live = _asMap(snapshot.data?.snapshot.value);
              final session = _asMap(live['session']);
              final status = session['status'] is String
                  ? session['status'] as String
                  : null;
              final statusLower = status?.toLowerCase();
              final isStreaming =
                  statusLower == 'running' || statusLower == 'calibrating';
              final statusLabel = statusLower == 'calibrating'
                  ? 'Calibrating'
                  : (isStreaming ? 'Streaming' : 'Offline');
              final updatedAt = _formatUpdatedAt(live['updatedAt']);
              final bands = _asMap(live['bands']);
              final stateObj = _asMap(live['state']);
              final stateLabel = stateObj['label'] is String
                  ? stateObj['label'] as String
                  : 'Unknown';
              final hasLiveData = live.isNotEmpty;

              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SystemStatus(
                    isStreaming: isStreaming,
                    label: statusLabel,
                    subtitle: updatedAt.isEmpty ? null : 'Last update: $updatedAt',
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: ElevatedButton.icon(
                          onPressed: _isSending ? null : _startSession,
                          icon: const Icon(Icons.play_arrow),
                          label: const Text('Start Session'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: ElevatedButton.icon(
                          onPressed: _isSending ? null : _stopSession,
                          icon: const Icon(Icons.stop),
                          label: const Text('Stop Session'),
                        ),
                      ),
                    ],
                  ),
                  if (!hasLiveData)
                    const Padding(
                      padding: EdgeInsets.only(top: 12),
                      child: Text('Waiting for live EEG data...'),
                    ),
                  const SizedBox(height: 16),
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.psychology),
                      title: const Text('Mental State'),
                      subtitle: Text(stateLabel),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Band Powers',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  GridView.count(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    crossAxisCount: 2,
                    mainAxisSpacing: 12,
                    crossAxisSpacing: 12,
                    childAspectRatio: 1.6,
                    children: [
                      EEGCard(
                        title: 'Delta',
                        value: _bandValue(bands, 'delta').toStringAsFixed(3),
                      ),
                      EEGCard(
                        title: 'Theta',
                        value: _bandValue(bands, 'theta').toStringAsFixed(3),
                      ),
                      EEGCard(
                        title: 'Alpha',
                        value: _bandValue(bands, 'alpha').toStringAsFixed(3),
                      ),
                      EEGCard(
                        title: 'Beta',
                        value: _bandValue(bands, 'beta').toStringAsFixed(3),
                      ),
                      EEGCard(
                        title: 'Gamma',
                        value: _bandValue(bands, 'gamma').toStringAsFixed(3),
                      ),
                    ],
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}
