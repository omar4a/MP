import 'package:flutter/material.dart';
import '../custom_widgets/scaffold.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return AppScaffold(
      title: 'Settings',
      currentIndex: 5,
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text('Profile'),
          const SizedBox(height: 8),
          const TextField(decoration: InputDecoration(labelText: 'Name')),
          const SizedBox(height: 12),
          const TextField(decoration: InputDecoration(labelText: 'Email')),
          const SizedBox(height: 20),
          const Text('Notifications'),
          SwitchListTile(
            title: const Text('Enable session alerts'),
            value: true,
            onChanged: (_) {},
          ),
          const SizedBox(height: 20),
          const Text('Thresholds'),
          DropdownButtonFormField<String>(
            value: 'Moderate',
            items: const [
              DropdownMenuItem(value: 'Low', child: Text('Low')),
              DropdownMenuItem(value: 'Moderate', child: Text('Moderate')),
              DropdownMenuItem(value: 'High', child: Text('High')),
            ],
            onChanged: (_) {},
          ),
        ],
      ),
    );
  }
}