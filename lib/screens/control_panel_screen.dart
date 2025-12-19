import 'package:flutter/material.dart';
import '../custom_widgets/scaffold.dart';
import '../routes.dart';

class ControlPanelScreen extends StatelessWidget {
  const ControlPanelScreen({super.key});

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
              onPressed: () {},
              icon: const Icon(Icons.play_arrow),
              label: const Text('Start Session'),
            ),
            const SizedBox(height: 20),
            ElevatedButton.icon(
              onPressed: () {},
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