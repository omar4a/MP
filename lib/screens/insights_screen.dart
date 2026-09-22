import 'package:flutter/material.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:provider/provider.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../core/theme.dart';
import '../core/models.dart';
import '../state/app_state.dart';
import '../widgets/glass_card.dart';

/// Insights screen showing historical analytics, trends, and recommendations.
class InsightsScreen extends StatefulWidget {
  const InsightsScreen({super.key});

  @override
  State<InsightsScreen> createState() => _InsightsScreenState();
}

class _InsightsScreenState extends State<InsightsScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<AppState>().fetchHistory();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Consumer<AppState>(
      builder: (context, appState, _) {
        if (appState.isLoadingHistory) {
          return const Center(
            child: CircularProgressIndicator(color: kAccentCyan),
          );
        }

        final sessions = appState.sessionHistory;

        return RefreshIndicator(
          onRefresh: () => appState.fetchHistory(),
          color: kAccentCyan,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            children: [
              _HistoricalWorkloadTrendCard(sessions: sessions),
              const SizedBox(height: 16),
              _DominantEmotionsCard(sessions: sessions),
              const SizedBox(height: 16),
              _SessionHistoryListCard(sessions: sessions),
              const SizedBox(height: 16),
              _RecommendationsCard(recommendations: appState.recommendations),
              const SizedBox(height: 16),
              _LabelingCard(appState: appState),
            ],
          ),
        );
      },
    );
  }
}

class _HistoricalWorkloadTrendCard extends StatelessWidget {
  const _HistoricalWorkloadTrendCard({required this.sessions});
  final List<Map<String, dynamic>> sessions;

  @override
  Widget build(BuildContext context) {
    // Show sessions sorted chronologically (oldest to newest for trend line)
    final chronologicalSessions = List<Map<String, dynamic>>.from(sessions).reversed.toList();

    return GlassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.trending_up, size: 16, color: kAccentCyan),
              const SizedBox(width: 8),
              Text('Historical Workload Trend',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: kTextPrimary)),
            ],
          ),
          const SizedBox(height: 16),
          SizedBox(
            height: 160,
            child: chronologicalSessions.isEmpty
                ? Center(child: Text('No session history found', style: TextStyle(color: kTextMuted, fontSize: 12)))
                : LineChart(
                    LineChartData(
                      gridData: const FlGridData(show: false),
                      titlesData: const FlTitlesData(show: false),
                      borderData: FlBorderData(show: false),
                      lineBarsData: [
                        LineChartBarData(
                          spots: List.generate(
                            chronologicalSessions.length,
                            (i) {
                              final score = (chronologicalSessions[i]['avgWorkload'] as num?)?.toDouble() ?? 0.0;
                              return FlSpot(i.toDouble(), score);
                            },
                          ),
                          isCurved: chronologicalSessions.length > 1,
                          color: kAccentCyan,
                          barWidth: 2,
                          dotData: const FlDotData(show: true),
                          belowBarData: BarAreaData(
                            show: true,
                            color: kAccentCyan.withValues(alpha: 0.08),
                          ),
                        ),
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class _DominantEmotionsCard extends StatelessWidget {
  const _DominantEmotionsCard({required this.sessions});
  final List<Map<String, dynamic>> sessions;

  @override
  Widget build(BuildContext context) {
    final counts = <String, int>{
      'Excited': 0,
      'Relaxed': 0,
      'Sad': 0,
      'Stressed': 0,
    };

    for (var session in sessions) {
      final emotion = session['dominantEmotion'] as String?;
      if (emotion != null && counts.containsKey(emotion)) {
        counts[emotion] = counts[emotion]! + 1;
      }
    }

    final total = sessions.length;

    return GlassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.insights, size: 16, color: kAccentPurple),
              const SizedBox(width: 8),
              Text('Dominant Emotion Distribution',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: kTextPrimary)),
            ],
          ),
          const SizedBox(height: 16),
          if (total == 0)
            SizedBox(
              height: 120,
              child: Center(
                child: Text('No session history found',
                  style: TextStyle(color: kTextMuted, fontSize: 12)),
              ),
            )
          else
            Column(
              children: counts.entries.map((entry) {
                final percentage = total > 0 ? (entry.value / total) : 0.0;
                final color = _getEmotionColor(entry.key);
                return Padding(
                  padding: const EdgeInsets.only(bottom: 10.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(entry.key, style: const TextStyle(fontSize: 12, color: kTextSecondary)),
                          Text('${(percentage * 100).round()}% (${entry.value})',
                            style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: color)),
                        ],
                      ),
                      const SizedBox(height: 4),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: percentage,
                          backgroundColor: kBorderSubtle,
                          valueColor: AlwaysStoppedAnimation<Color>(color),
                          minHeight: 6,
                        ),
                      ),
                    ],
                  ),
                );
              }).toList(),
            ),
        ],
      ),
    );
  }

  Color _getEmotionColor(String label) => switch (label.toLowerCase()) {
    'excited'  => kAccentCyan,
    'relaxed'  => kAccentGreen,
    'stressed' => kAccentPurple,
    'sad'      => kAccentRed,
    _          => kTextMuted,
  };
}

class _SessionHistoryListCard extends StatelessWidget {
  const _SessionHistoryListCard({required this.sessions});
  final List<Map<String, dynamic>> sessions;

  @override
  Widget build(BuildContext context) {
    return GlassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.history, size: 16, color: kAccentGreen),
              const SizedBox(width: 8),
              Text('Recent Session Log',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: kTextPrimary)),
            ],
          ),
          const SizedBox(height: 12),
          if (sessions.isEmpty)
            Text('Completed sessions will appear here.',
              style: TextStyle(fontSize: 12, color: kTextMuted))
          else
            ListView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: sessions.length.clamp(0, 10), // Limit to 10 recent sessions
              itemBuilder: (context, index) {
                final session = sessions[index];
                
                // Parse date
                DateTime date = DateTime.now();
                if (session['timestamp'] != null) {
                  if (session['timestamp'] is Timestamp) {
                    date = (session['timestamp'] as Timestamp).toDate();
                  } else if (session['timestamp'] is String) {
                    date = DateTime.tryParse(session['timestamp'] as String) ?? DateTime.now();
                  }
                }
                
                final durationSecs = session['durationSeconds'] as int? ?? 0;
                final minutes = durationSecs ~/ 60;
                final seconds = durationSecs % 60;
                final avgWorkload = (session['avgWorkload'] as num?)?.toDouble() ?? 0.0;
                final emotion = session['dominantEmotion'] as String? ?? 'Relaxed';
                final valence = session['labeledValence'] as int?;
                final arousal = session['labeledArousal'] as int?;

                final dateStr = '${date.month}/${date.day} ${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
                
                return Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: kSurfaceElevated,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    children: [
                      // Emotion Indicator
                      Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(
                          color: _getEmotionColor(emotion).withValues(alpha: 0.1),
                          shape: BoxShape.circle,
                        ),
                        child: Center(
                          child: Text(_getEmotionEmoji(emotion),
                            style: const TextStyle(fontSize: 18)),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(emotion,
                              style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: _getEmotionColor(emotion))),
                            const SizedBox(height: 2),
                            Text('$dateStr | Duration: ${minutes}m ${seconds}s',
                              style: TextStyle(fontSize: 10, color: kTextMuted)),
                          ],
                        ),
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text('Workload: ${avgWorkload.toStringAsFixed(2)}',
                            style: TextStyle(fontSize: 11, color: kTextSecondary, fontWeight: FontWeight.w500)),
                          if (valence != null && arousal != null)
                            const SizedBox(height: 2),
                          if (valence != null && arousal != null)
                            Text('SAM V:$valence A:$arousal',
                              style: TextStyle(fontSize: 9, color: kAccentCyan, fontWeight: FontWeight.bold)),
                        ],
                      ),
                    ],
                  ),
                );
              },
            ),
        ],
      ),
    );
  }

  Color _getEmotionColor(String label) => switch (label.toLowerCase()) {
    'excited'  => kAccentCyan,
    'relaxed'  => kAccentGreen,
    'stressed' => kAccentPurple,
    'sad'      => kAccentRed,
    _          => kTextMuted,
  };

  String _getEmotionEmoji(String label) => switch (label.toLowerCase()) {
    'excited'  => '😃',
    'relaxed'  => '😌',
    'stressed' => '😰',
    'sad'      => '😔',
    _          => '😐',
  };
}

class _RecommendationsCard extends StatelessWidget {
  const _RecommendationsCard({required this.recommendations});
  final List<Recommendation> recommendations;

  @override
  Widget build(BuildContext context) {
    return GlassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.lightbulb_outline, size: 16, color: kAccentAmber),
              const SizedBox(width: 8),
              Text('Recommendations',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: kTextPrimary)),
            ],
          ),
          const SizedBox(height: 12),
          if (recommendations.isEmpty)
            Text('Complete more sessions to unlock recommendations.',
              style: TextStyle(fontSize: 12, color: kTextMuted)),
          for (final rec in recommendations)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: kSurfaceElevated,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(rec.icon, style: const TextStyle(fontSize: 20)),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(rec.title,
                          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: kTextPrimary)),
                        const SizedBox(height: 2),
                        Text(rec.description,
                          style: TextStyle(fontSize: 11, color: kTextSecondary)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _LabelingCard extends StatelessWidget {
  const _LabelingCard({required this.appState});
  final AppState appState;

  @override
  Widget build(BuildContext context) {
    return GlassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.label_outline, size: 16, color: kAccentGreen),
              const SizedBox(width: 8),
              Text('Help Improve Accuracy',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: kTextPrimary)),
            ],
          ),
          const SizedBox(height: 8),
          Text('How are you feeling right now?',
            style: TextStyle(fontSize: 12, color: kTextSecondary)),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8, runSpacing: 8,
            children: [
              for (final (label, emoji) in [
                ('Happy', '😊'), ('Sad', '😔'), ('Stressed', '😰'),
                ('Relaxed', '😌'), ('Focused', '🎯'), ('Tired', '😴'),
              ])
                GestureDetector(
                  onTap: () {
                    appState.labelCurrentEmotion(label);
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Labeled as $label – thanks!')),
                    );
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: kSurfaceElevated,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: kBorderSubtle),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(emoji, style: const TextStyle(fontSize: 16)),
                        const SizedBox(width: 6),
                        Text(label, style: TextStyle(fontSize: 12, color: kTextSecondary)),
                      ],
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text('${appState.labeledSampleCount} labels collected',
            style: TextStyle(fontSize: 10, color: kTextMuted)),
        ],
      ),
    );
  }
}
