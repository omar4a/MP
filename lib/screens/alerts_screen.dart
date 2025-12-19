import 'package:flutter/material.dart';
import '../custom_widgets/scaffold.dart';

enum AlertSeverity { info, warning, critical }

class AlertsScreen extends StatefulWidget {
  const AlertsScreen({super.key});

  @override
  State<AlertsScreen> createState() => _AlertsScreenState();
}

class _AlertsScreenState extends State<AlertsScreen> {
  AlertSeverity? _filter; // null = show all

  // Mock notification list
  final List<Map<String, dynamic>> _alerts = [
    {
      'severity': AlertSeverity.critical,
      'message': 'EEG signal lost',
      'time': '21:45',
      'ack': false,
    },
    {
      'severity': AlertSeverity.warning,
      'message': 'High impedance detected on Fp1',
      'time': '21:30',
      'ack': true,
    },
    {
      'severity': AlertSeverity.info,
      'message': 'Session started',
      'time': '21:00',
      'ack': true,
    },
  ];

  Color _severityColor(AlertSeverity s) {
    switch (s) {
      case AlertSeverity.critical:
        return Colors.red;
      case AlertSeverity.warning:
        return Colors.orange;
      case AlertSeverity.info:
        return Colors.blue;
    }
  }

  String _severityLabel(AlertSeverity s) {
    switch (s) {
      case AlertSeverity.critical:
        return 'Critical';
      case AlertSeverity.warning:
        return 'Warning';
      case AlertSeverity.info:
        return 'Info';
    }
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _filter == null
        ? _alerts
        : _alerts.where((a) => a['severity'] == _filter).toList();

    return AppScaffold(
      title: 'Alerts & Notifications',
      currentIndex: 4,
      body: Column(
        children: [
          // 🔎 Severity filter
          Padding(
            padding: const EdgeInsets.all(8.0),
            child: DropdownButton<AlertSeverity?>(
              value: _filter,
              hint: const Text('Filter by severity'),
              isExpanded: true,
              items: const [
                DropdownMenuItem(value: null, child: Text('All')),
                DropdownMenuItem(
                    value: AlertSeverity.info, child: Text('Info')),
                DropdownMenuItem(
                    value: AlertSeverity.warning, child: Text('Warning')),
                DropdownMenuItem(
                    value: AlertSeverity.critical, child: Text('Critical')),
              ],
              onChanged: (val) => setState(() => _filter = val),
            ),
          ),

          // 📜 Notification history
          Expanded(
            child: ListView.builder(
              itemCount: filtered.length,
              itemBuilder: (context, index) {
                final alert = filtered[index];
                final severity = alert['severity'] as AlertSeverity;
                return Card(
                  child: ListTile(
                    leading: Icon(Icons.notification_important,
                        color: _severityColor(severity)),
                    title: Text(alert['message']),
                    subtitle: Text(
                        '${_severityLabel(severity)} • ${alert['time']}'),
                    trailing: alert['ack']
                        ? const Icon(Icons.check, color: Colors.green)
                        : TextButton(
                      onPressed: () {
                        setState(() {
                          alert['ack'] = true;
                        });
                      },
                      child: const Text('Acknowledge'),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}