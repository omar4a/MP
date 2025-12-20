import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:provider/provider.dart';
import '../custom_widgets/scaffold.dart';
import '../services/session_commands.dart';
import '../providers/local_data_provider.dart';

class ControlPanelScreen extends StatefulWidget {
  const ControlPanelScreen({super.key});

  @override
  State<ControlPanelScreen> createState() => _ControlPanelScreenState();
}

class _ControlPanelScreenState extends State<ControlPanelScreen> {
  final DatabaseReference _historyRef =
      FirebaseDatabase.instance.ref('control/history');
  final DatabaseReference _scheduleRef =
      FirebaseDatabase.instance.ref('control/schedule');

  bool _isSending = false;
  DateTime? _scheduledStart;
  DateTime? _scheduledStop;

  Map<dynamic, dynamic> _asMap(dynamic value) {
    if (value is Map) {
      return value;
    }
    return <dynamic, dynamic>{};
  }

  Future<void> _startSession() async {
    setState(() => _isSending = true);
    try {
      await SessionCommands.startSession(source: 'control_panel');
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
      await SessionCommands.stopSession(source: 'control_panel');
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

  Future<void> _logHistory(String action, Map<String, dynamic> payload) async {
    try {
      await _historyRef.push().set({
        'action': action,
        'source': 'control_panel',
        'timestamp': ServerValue.timestamp,
        ...payload,
      });
    } catch (_) {
      // Logging is best-effort.
    }
  }

  Future<void> _openCalibration() async {
    await _logHistory('recalibrate', {});
    if (!mounted) {
      return;
    }
    SessionCommands.openCalibration(
      mode: 'recalibrate',
      source: 'control_panel',
    );
  }

  Future<void> _scheduleSession({required bool isStart}) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Please sign in to schedule a session.')),
        );
      }
      return;
    }
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: now,
      firstDate: now,
      lastDate: now.add(const Duration(days: 365)),
    );
    if (date == null || !mounted) {
      return;
    }
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(now),
    );
    if (time == null || !mounted) {
      return;
    }
    final scheduled = DateTime(
      date.year,
      date.month,
      date.day,
      time.hour,
      time.minute,
    );
    setState(() {
      if (isStart) {
        _scheduledStart = scheduled;
      } else {
        _scheduledStop = scheduled;
      }
    });
    await _scheduleRef.update({
      isStart ? 'startAt' : 'stopAt': scheduled.millisecondsSinceEpoch,
      isStart ? 'startBy' : 'stopBy': user?.uid,
      if (isStart) 'startByEmail': user?.email,
      if (!isStart) 'stopByEmail': user?.email,
      'requestedAt': ServerValue.timestamp,
    });
    await context.read<LocalDataProvider>().logScheduleTask(
      createdAt: DateTime.now().millisecondsSinceEpoch,
      startAt: isStart ? scheduled.millisecondsSinceEpoch : null,
      stopAt: isStart ? null : scheduled.millisecondsSinceEpoch,
      status: isStart ? 'scheduled_start' : 'scheduled_stop',
      source: 'control_panel',
    );
    await _logHistory(isStart ? 'schedule_start' : 'schedule_stop', {
      isStart ? 'startAt' : 'stopAt': scheduled.millisecondsSinceEpoch,
      if (user != null) 'requestedBy': user.uid,
      if (user?.email != null) 'requestedByEmail': user?.email,
    });
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          isStart ? 'Session start scheduled.' : 'Session stop scheduled.',
        ),
      ),
    );
  }

  Future<void> _clearSchedule() async {
    setState(() {
      _scheduledStart = null;
      _scheduledStop = null;
    });
    try {
      await _scheduleRef.update({
        'startAt': null,
        'stopAt': null,
        'startBy': null,
        'stopBy': null,
        'startByEmail': null,
        'stopByEmail': null,
        'requestedAt': ServerValue.timestamp,
      });
      await context.read<LocalDataProvider>().logScheduleTask(
        createdAt: DateTime.now().millisecondsSinceEpoch,
        status: 'schedule_cleared',
        source: 'control_panel',
      );
      await _logHistory('schedule_clear', {});
    } catch (_) {
      // Best-effort.
    }
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Schedule cleared.')),
    );
  }

  String _formatSchedule(DateTime? time) {
    if (time == null) {
      return 'Not scheduled';
    }
    final yyyy = time.year.toString().padLeft(4, '0');
    final mm = time.month.toString().padLeft(2, '0');
    final dd = time.day.toString().padLeft(2, '0');
    final hh = time.hour.toString().padLeft(2, '0');
    final min = time.minute.toString().padLeft(2, '0');
    return '$yyyy-$mm-$dd $hh:$min';
  }

  String _formatTimestamp(dynamic value) {
    if (value is int) {
      final dt = DateTime.fromMillisecondsSinceEpoch(value).toLocal();
      final yyyy = dt.year.toString().padLeft(4, '0');
      final mm = dt.month.toString().padLeft(2, '0');
      final dd = dt.day.toString().padLeft(2, '0');
      final hh = dt.hour.toString().padLeft(2, '0');
      final min = dt.minute.toString().padLeft(2, '0');
      return '$yyyy-$mm-$dd $hh:$min';
    }
    return 'Unknown time';
  }

  String _actionLabel(Map<String, dynamic> entry) {
    final action = entry['action'] as String? ?? 'Action';
    switch (action) {
      case 'session_start':
        return 'Start Session';
      case 'session_calibrate':
        return 'Start Calibration';
      case 'session_stop':
        return 'Stop Session';
      case 'recalibrate':
        return 'Recalibrate';
      case 'schedule_start':
        return 'Schedule Start';
      case 'schedule_stop':
        return 'Schedule Stop';
      case 'schedule_clear':
        return 'Clear Schedule';
      default:
        return action.replaceAll('_', ' ');
    }
  }

  List<Map<String, dynamic>> _historyEntries(Map<dynamic, dynamic> raw) {
    final entries = <Map<String, dynamic>>[];
    for (final item in raw.values) {
      if (item is Map) {
        final mapped = <String, dynamic>{};
        item.forEach((key, value) {
          if (key is String) {
            mapped[key] = value;
          }
        });
        entries.add(mapped);
      }
    }
    entries.sort((a, b) {
      final aTime = a['timestamp'] is int ? a['timestamp'] as int : 0;
      final bTime = b['timestamp'] is int ? b['timestamp'] as int : 0;
      return bTime.compareTo(aTime);
    });
    return entries;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return AppScaffold(
      title: 'Control Panel',
      currentIndex: 2,
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('Session Controls', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 12),
                  ElevatedButton.icon(
                    onPressed: _isSending ? null : _startSession,
                    icon: const Icon(Icons.play_arrow),
                    label: const Text('Start Session'),
                  ),
                  const SizedBox(height: 12),
                  ElevatedButton.icon(
                    onPressed: _isSending ? null : _stopSession,
                    icon: const Icon(Icons.stop),
                    label: const Text('Stop Session'),
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: _openCalibration,
                    icon: const Icon(Icons.tune),
                    label: const Text('Recalibrate'),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: StreamBuilder<DatabaseEvent>(
                stream: _scheduleRef.onValue,
                builder: (context, snapshot) {
                  final payload = _asMap(snapshot.data?.snapshot.value);
                  final scheduledStart = payload['startAt'] is int
                      ? DateTime.fromMillisecondsSinceEpoch(
                          payload['startAt'] as int,
                        )
                      : _scheduledStart;
                  final scheduledStop = payload['stopAt'] is int
                      ? DateTime.fromMillisecondsSinceEpoch(
                          payload['stopAt'] as int,
                        )
                      : _scheduledStop;
                  final startLabel = _formatSchedule(scheduledStart);
                  final stopLabel = _formatSchedule(scheduledStop);
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text('Scheduling', style: theme.textTheme.titleMedium),
                      const SizedBox(height: 8),
                      Text('Start: $startLabel'),
                      const SizedBox(height: 4),
                      Text('Stop: $stopLabel'),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: ElevatedButton.icon(
                              onPressed: () =>
                                  _scheduleSession(isStart: true),
                              icon: const Icon(Icons.play_circle),
                              label: const Text('Schedule Start'),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: ElevatedButton.icon(
                              onPressed: () =>
                                  _scheduleSession(isStart: false),
                              icon: const Icon(Icons.stop_circle),
                              label: const Text('Schedule Stop'),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        onPressed: _clearSchedule,
                        icon: const Icon(Icons.delete),
                        label: const Text('Clear Schedule'),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
          const SizedBox(height: 12),
          Text('Control History', style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          StreamBuilder<DatabaseEvent>(
            stream: _historyRef.orderByChild('timestamp').limitToLast(10).onValue,
            builder: (context, snapshot) {
              final raw = _asMap(snapshot.data?.snapshot.value);
              final entries = _historyEntries(raw);
              if (entries.isEmpty) {
                return const Card(
                  child: ListTile(
                    title: Text('No control actions yet.'),
                  ),
                );
              }
              return Column(
                children: entries.map((entry) {
                  final title = _actionLabel(entry);
                  final time = _formatTimestamp(entry['timestamp']);
                  final source = entry['source'] as String? ?? 'unknown';
                  return Card(
                    child: ListTile(
                      leading: const Icon(Icons.history),
                      title: Text(title),
                      subtitle: Text('$time - $source'),
                    ),
                  );
                }).toList(),
              );
            },
          ),
        ],
      ),
    );
  }
}
