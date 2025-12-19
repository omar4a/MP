import 'package:flutter/material.dart';
import '../custom_widgets/scaffold.dart';

class EEGMonitorScreen extends StatelessWidget {
  const EEGMonitorScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return AppScaffold(
      title: 'EEG Sensor Monitor',
      currentIndex: 1,
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            // 👇 Update button
            ElevatedButton.icon(
              onPressed: () {
                // to be implemented
              },
              icon: const Icon(Icons.refresh),
              label: const Text('Update'),
            ),
            const SizedBox(height: 20),

            // EEG sensor placeholders
            Expanded(
              child: ListView(
                children: const [
                  Card(
                    child: ListTile(
                      leading: CircleAvatar(child: Text('Fp1')),
                      title: Text('μV: 10.8'),
                      subtitle: Text('Impedance: 12 kΩ'),
                    ),
                  ),
                  Card(
                    child: ListTile(
                      leading: CircleAvatar(child: Text('Fp2')),
                      title: Text('μV: 9.4'),
                      subtitle: Text('Impedance: 14.5 kΩ'),
                    ),
                  ),
                  // Add more mock channels here
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}