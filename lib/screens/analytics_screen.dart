import 'package:flutter/material.dart';
import '../custom_widgets/scaffold.dart';

class AnalyticsScreen extends StatelessWidget {
  const AnalyticsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return AppScaffold(
      title: 'Analytics & History',
      currentIndex: 3,
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // Chart
          SizedBox(
            height: 200,
            child: Placeholder(),
          ),
          const SizedBox(height: 20),

          // Trend analysis
          Card(
            color: Colors.blue.shade50,
            child: const ListTile(
              leading: Icon(Icons.trending_up, color: Colors.blue),
              title: Text('Trend Analysis'),
              subtitle: Text(
                  'Focus ↑ 15% • Workload ↓ 10% over last 5 sessions'),
            ),
          ),
          const SizedBox(height: 20),

          // Export options
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton.icon(
                onPressed: () {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Export CSV coming soon')),
                  );
                },
                icon: const Icon(Icons.download),
                label: const Text('Export CSV'),
              ),
            ],
          ),
          const SizedBox(height: 20),

          // Historical sessions
          const Card(
            child: ListTile(
              leading: Icon(Icons.history),
              title: Text('Session • 17 min'),
              subtitle: Text('2025-10-17 • Workload low'),
            ),
          ),
          const Card(
            child: ListTile(
              leading: Icon(Icons.history),
              title: Text('Session • 22 min'),
              subtitle: Text('2025-10-16 • Workload moderate'),
            ),
          ),
        ],
      ),
    );
  }
}