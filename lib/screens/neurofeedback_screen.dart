import 'package:flutter/material.dart';
import '../custom_widgets/scaffold.dart';

class NeurofeedbackScreen extends StatelessWidget {
  const NeurofeedbackScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return AppScaffold(
      title: 'Neurofeedback',
      currentIndex: 3,
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Regulation progress (Placeholder)',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: const LinearProgressIndicator(
                value: 0.45, // between 0.0 and 1.0
                minHeight: 12,
              ),
            ),
            const SizedBox(height: 8),
            const Align(
              alignment: Alignment.centerRight,
              child: Text('45%'),
            ),
            const SizedBox(height: 20),
            const Card(
              child: SwitchListTile(
                title: Text('Visual feedback'),
                value: true,
                onChanged: null,
              ),
            ),
          ],
        ),
      ),
    );
  }
}