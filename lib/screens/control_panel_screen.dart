import 'package:flutter/material.dart';
import 'package:firebase_database/firebase_database.dart';
import '../custom_widgets/scaffold.dart';
import '../routes.dart';

class ControlPanelScreen extends StatelessWidget {
  const ControlPanelScreen({super.key});

  Future<void> _sendCommand(BuildContext context, String command) async {
    final ref = FirebaseDatabase.instance.ref('control/session');
    try {
      await ref.set({
        'command': command,
        'requestedAt': ServerValue.timestamp,
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Session command sent: $command')),
      );
    } catch (error) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to send command: $error')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return AppScaffold(
      title: 'Control Panel',
      currentIndex: 2,
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ElevatedButton.icon(
              onPressed: () async {
                await _sendCommand(context, 'start');
                if (!context.mounted) {
                  return;
                }
                Navigator.pushNamed(context, Routes.calibration);
              },
              icon: const Icon(Icons.play_arrow),
              label: const Text('Start Session'),
            ),
            const SizedBox(height: 20),
            ElevatedButton.icon(
              onPressed: () => _sendCommand(context, 'stop'),
              icon: const Icon(Icons.stop),
              label: const Text('Stop Session'),
            ),
            const SizedBox(height: 40),
            ElevatedButton(
              onPressed: () => Navigator.pushNamed(context, Routes.neurofeedback),
              child: const Text('Go to Neurofeedback'),
            ),
          ],
        ),
      ),
    );
  }
}
