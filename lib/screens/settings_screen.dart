import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../custom_widgets/scaffold.dart';
import '../routes.dart';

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
          const SizedBox(height: 20),
          const Text('System Calibration'),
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
