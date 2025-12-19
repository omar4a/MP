import 'package:flutter/material.dart';

enum SystemMode { recording, monitoring, offline, neurofeedback }

class SystemStatus extends StatelessWidget {
  final SystemMode mode;

  const SystemStatus({super.key, required this.mode});

  String get _label {
    switch (mode) {
      case SystemMode.recording:
        return 'Recording';
      case SystemMode.monitoring:
        return 'Real-time Monitoring';
      case SystemMode.offline:
        return 'Offline';
      case SystemMode.neurofeedback:
        return 'Neurofeedback';
    }
  }

  IconData get _icon {
    switch (mode) {
      case SystemMode.recording:
        return Icons.fiber_manual_record;
      case SystemMode.monitoring:
        return Icons.monitor_heart;
      case SystemMode.offline:
        return Icons.cloud_off;
      case SystemMode.neurofeedback:
        return Icons.psychology;
    }
  }

  Color _color(BuildContext context) {
    switch (mode) {
      case SystemMode.recording:
        return Colors.red;
      case SystemMode.monitoring:
        return Colors.green;
      case SystemMode.offline:
        return Colors.grey;
      case SystemMode.neurofeedback:
        return Theme.of(context).colorScheme.primary;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Card(
      color: _color(context).withOpacity(0.1),
      child: ListTile(
        leading: Icon(_icon, color: _color(context)),
        title: Text(
          'System Status: $_label',
          style: TextStyle(
            fontWeight: FontWeight.bold,
            color: _color(context),
          ),
        ),
      ),
    );
  }
}