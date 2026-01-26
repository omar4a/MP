import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../custom_widgets/scaffold.dart';
import '../providers/local_data_provider.dart';

class AlertsScreen extends StatelessWidget {
  const AlertsScreen({super.key});

  String _formatTimestamp(int value) {
    final dt = DateTime.fromMillisecondsSinceEpoch(value).toLocal();
    final yyyy = dt.year.toString().padLeft(4, '0');
    final mm = dt.month.toString().padLeft(2, '0');
    final dd = dt.day.toString().padLeft(2, '0');
    final hh = dt.hour.toString().padLeft(2, '0');
    final min = dt.minute.toString().padLeft(2, '0');
    return '$yyyy-$mm-$dd $hh:$min';
  }

  IconData _iconForType(String type) {
    switch (type) {
      case 'session_start':
        return Icons.play_circle_fill;
      case 'session_stop':
        return Icons.stop_circle;
      case 'schedule_start':
        return Icons.schedule;
      case 'schedule_stop':
        return Icons.schedule_send;
      default:
        return Icons.notifications;
    }
  }

  Color _colorForType(BuildContext context, String type) {
    switch (type) {
      case 'session_start':
        return Colors.green;
      case 'session_stop':
        return Colors.red;
      case 'schedule_start':
        return Colors.blue;
      case 'schedule_stop':
        return Colors.orange;
      default:
        return Theme.of(context).colorScheme.primary;
    }
  }

  @override
  Widget build(BuildContext context) {
    return AppScaffold(
      title: 'Alerts & Notifications',
      currentIndex: 5,
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Consumer<LocalDataProvider>(
          builder: (context, provider, _) {
            if (!provider.hasUser) {
              return const Center(child: Text('Sign in to view alerts.'));
            }
            if (provider.alertsLoading) {
              return const Center(child: CircularProgressIndicator());
            }
            if (provider.alerts.isEmpty) {
              return const Center(child: Text('No notifications yet.'));
            }
            return RefreshIndicator(
              onRefresh: provider.refreshAlerts,
              child: ListView(
                children: provider.alerts.map((alert) {
                  final time = _formatTimestamp(alert.timestamp);
                  final icon = _iconForType(alert.type);
                  final color = _colorForType(context, alert.type);
                  final subtitle =
                      alert.body.isEmpty ? time : '${alert.body}\n$time';
                  return Card(
                    child: ListTile(
                      leading: Icon(icon, color: color),
                      title: Text(alert.title),
                      subtitle: Text(subtitle),
                      isThreeLine: alert.body.isNotEmpty,
                    ),
                  );
                }).toList(),
              ),
            );
          },
        ),
      ),
    );
  }
}
