import 'package:flutter/material.dart';
import 'package:firebase_database/firebase_database.dart';
import '../custom_widgets/scaffold.dart';
import '../routes.dart';

class EEGMonitorScreen extends StatefulWidget {
  const EEGMonitorScreen({super.key});

  @override
  State<EEGMonitorScreen> createState() => _EEGMonitorScreenState();
}

class _EEGMonitorScreenState extends State<EEGMonitorScreen> {
  final DatabaseReference _ref = FirebaseDatabase.instance.ref('live');
  bool _autoUpdate = true;
  bool _isRefreshing = false;
  Map<dynamic, dynamic> _manualLive = <dynamic, dynamic>{};

  @override
  void initState() {
    super.initState();
    _refreshOnce();
  }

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

  String _stageLabel(String? stage) {
    switch (stage) {
      case 'eyes_closed':
        return 'Eyes Closed';
      case 'relaxed':
        return 'Relaxed Fixation';
      case 'focused':
        return 'Focused Task';
      default:
        return 'Unknown';
    }
  }

  String _calibrationStatus(Map<dynamic, dynamic> calibration) {
    final status = calibration['status'] is String
        ? calibration['status'] as String
        : null;
    final stage = calibration['stage'] is String
        ? calibration['stage'] as String
        : null;
    if (status == null || status.isEmpty) {
      return 'Not calibrated.';
    }
    final stageLabel = stage == null ? null : _stageLabel(stage);
    if (stageLabel == null || stageLabel == 'Unknown') {
      return 'Status: $status';
    }
    return 'Status: $status (last: $stageLabel)';
  }

  Future<void> _refreshOnce() async {
    setState(() => _isRefreshing = true);
    try {
      final snapshot = await _ref.get();
      final live = _asMap(snapshot.value);
      if (mounted) {
        setState(() {
          _manualLive = live;
        });
      }
    } catch (_) {
      // Ignore refresh errors for now.
    } finally {
      if (mounted) {
        setState(() => _isRefreshing = false);
      }
    }
  }

  void _toggleAutoUpdate(bool value) {
    setState(() => _autoUpdate = value);
    if (!value) {
      _refreshOnce();
    }
  }

  Widget _buildContent(Map<dynamic, dynamic> live) {
    var electrodes = _asMap(live['electrodes']);
    if (electrodes.containsKey('electrodes')) {
      electrodes = _asMap(electrodes['electrodes']);
    }
    final session = _asMap(live['session']);
    final sessionStatus = session['status'] is String
        ? session['status'] as String
        : null;
    final isStopped =
        sessionStatus != null && sessionStatus.toLowerCase() == 'stopped';
    final calibration = _asMap(live['calibration']);
    final hasLiveData = live.isNotEmpty;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: Column(
            children: [
              SwitchListTile(
                title: const Text('Auto-update'),
                subtitle: Text(_autoUpdate
                    ? 'Live updates enabled'
                    : 'Manual refresh only'),
                value: _autoUpdate,
                onChanged: _toggleAutoUpdate,
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    onPressed: _autoUpdate || _isRefreshing
                        ? null
                        : _refreshOnce,
                    icon: const Icon(Icons.refresh),
                    label: Text(
                      _isRefreshing ? 'Refreshing...' : 'Refresh Now',
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: ListTile(
            leading: const Icon(Icons.tune),
            title: const Text('Calibration'),
            subtitle: Text(_calibrationStatus(calibration)),
            trailing: TextButton(
              onPressed: () => Navigator.pushNamed(
                context,
                Routes.calibration,
                arguments: {'mode': 'recalibrate'},
              ),
              child: const Text('Recalibrate'),
            ),
          ),
        ),
        const SizedBox(height: 16),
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
            child: Text(
              'Session is stopped. Start it from the Dashboard or Control Panel.',
            ),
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
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return AppScaffold(
      title: 'EEG Sensor Monitor',
      currentIndex: 1,
      body: _autoUpdate
          ? StreamBuilder<DatabaseEvent>(
              stream: _ref.onValue,
              builder: (context, snapshot) {
                final live = _asMap(snapshot.data?.snapshot.value);
                return _buildContent(live);
              },
            )
          : _buildContent(_manualLive),
    );
  }
}
