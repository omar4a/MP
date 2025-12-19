import 'package:flutter/material.dart';
import '../custom_widgets/scaffold.dart';
import '../custom_widgets/eeg_card.dart';
import '../custom_widgets/system_status.dart';

class DashboardScreen extends StatelessWidget {
  const DashboardScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return AppScaffold(
      title: 'Cognitive KPIs',
      currentIndex: 0,
      body: Column(
        children: [
          const Padding(
            padding: EdgeInsets.all(16.0),
            child: SystemStatus(mode: SystemMode.neurofeedback), // 👈 only here
          ),
          Expanded(
            child: GridView.count(
              crossAxisCount: 2,
              padding: const EdgeInsets.all(16),
              children: const [
                EEGCard(title: 'Focus', value: 'High'),
                EEGCard(title: 'Fatigue', value: 'Low'),
                EEGCard(title: 'Emotional Valence', value: 'Neutral'),
                EEGCard(title: 'Arousal', value: 'Low'),
              ],
            ),
          ),
        ],
      ),
    );
  }
}