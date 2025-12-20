// screens/eeg_monitor_screen.dart

import 'package:flutter/material.dart';
import 'package:firebase_database/firebase_database.dart';
import '../custom_widgets/scaffold.dart';

class EEGMonitorScreen extends StatelessWidget {
  const EEGMonitorScreen({super.key});

  DatabaseReference get _ref => FirebaseDatabase.instance.ref('live');

  Map<dynamic, dynamic> _asMap(dynamic value) {
    if (value is Map) {
      return value;
    }
    return <dynamic, dynamic>{};
  }

  String _labelFor(
    Map<dynamic, dynamic> electrodes,
    int ch,
    String? sessionStatus,
  ) {
    final key = 'eeg$ch';
    final chObj = electrodes[key];
    if (chObj is Map) {
      final label = chObj['label'];
      if (label is String && label.isNotEmpty) {
        return label;
      }
    }
    if (sessionStatus != null && sessionStatus.toLowerCase() == 'stopped') {
      return 'Stopped';
    }
    return 'Unknown';
  }

  double _bandValue(Map<dynamic, dynamic> bands, String key) {
    final value = bands[key];
    if (value is num) {
      return value.toDouble();
    }
    return 0.0;
  }

  Widget _bandCard(BuildContext context, String title, double value) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            Text(
              value.toStringAsFixed(3),
              style: Theme.of(context).textTheme.headlineSmall,
            ),
          ],
        ),
      ),
    );
  }

  Color _qualityColor(String label) {
    final lower = label.toLowerCase();
    if (lower == 'good') {
      return Colors.green;
    }
    if (lower == 'bad') {
      return Colors.red;
    }
    return Colors.grey;
  }

  @override
  Widget build(BuildContext context) {
    return AppScaffold(
      title: 'EEG Sensor Monitor',
      currentIndex: 1,
      body: StreamBuilder<DatabaseEvent>(
        stream: _ref.onValue,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting &&
              !snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }

          final live = _asMap(snapshot.data?.snapshot.value);
          var electrodes = _asMap(live['electrodes']);
          if (electrodes.containsKey('electrodes')) {
            electrodes = _asMap(electrodes['electrodes']);
          }
          final bands = _asMap(live['bands']);
          final session = _asMap(live['session']);
          final sessionStatus = session['status'] is String
              ? session['status'] as String
              : null;
          final isStopped =
              sessionStatus != null && sessionStatus.toLowerCase() == 'stopped';
          final stateObj = _asMap(live['state']);
          final stateLabel = stateObj['label'] is String
              ? stateObj['label'] as String
              : 'Unknown';
          final hasLiveData = live.isNotEmpty;

          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    children: [
                      Text(
                        'Electrode Map (1-8)',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 12),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: SizedBox(
                          height: 260,
                          child: Image.asset(
                            'assets/channels.png',
                            fit: BoxFit.contain,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              if (!hasLiveData)
                const Padding(
                  padding: EdgeInsets.only(bottom: 12),
                  child: Text('Waiting for live EEG data...'),
                ),
              if (isStopped)
                const Padding(
                  padding: EdgeInsets.only(bottom: 12),
                  child: Text('Session is stopped. Start it from Control Panel.'),
                ),
              Text(
                'Channel Quality',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  mainAxisSpacing: 12,
                  crossAxisSpacing: 12,
                  childAspectRatio: 2.2,
                ),
                itemCount: 8,
                itemBuilder: (context, index) {
                  final ch = index + 1;
                  final label = _labelFor(electrodes, ch, sessionStatus);
                  final color = _qualityColor(label);

                  return Card(
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: Row(
                        children: [
                          CircleAvatar(
                            child: Text('$ch'),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Channel $ch',
                                  style: Theme.of(context).textTheme.titleSmall,
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  label,
                                  style: Theme.of(context)
                                      .textTheme
                                      .titleMedium
                                      ?.copyWith(
                                        fontWeight: FontWeight.bold,
                                        color: color,
                                      ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
              const SizedBox(height: 16),
              Card(
                child: ListTile(
                  leading: const Icon(Icons.psychology),
                  title: const Text('Mental State'),
                  subtitle: Text(stateLabel),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                'Band Powers',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              GridView.count(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                crossAxisCount: 2,
                mainAxisSpacing: 12,
                crossAxisSpacing: 12,
                childAspectRatio: 1.6,
                children: [
                  _bandCard(context, 'Delta', _bandValue(bands, 'delta')),
                  _bandCard(context, 'Theta', _bandValue(bands, 'theta')),
                  _bandCard(context, 'Alpha', _bandValue(bands, 'alpha')),
                  _bandCard(context, 'Beta', _bandValue(bands, 'beta')),
                  _bandCard(context, 'Gamma', _bandValue(bands, 'gamma')),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}
