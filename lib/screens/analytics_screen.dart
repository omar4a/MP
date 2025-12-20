import 'dart:convert';
import 'dart:io';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../custom_widgets/scaffold.dart';

enum AnalyticsRange {
  week(7, '7D'),
  month(30, '30D'),
  quarter(90, '90D');

  const AnalyticsRange(this.days, this.label);

  final int days;
  final String label;
}

class DaySummary {
  DaySummary({
    required this.dayKey,
    required this.date,
    required this.count,
    required this.avgBands,
    required this.stateCounts,
    required this.stateLabels,
  });

  final String dayKey;
  final DateTime date;
  final int count;
  final Map<String, double> avgBands;
  final Map<String, int> stateCounts;
  final Map<String, String> stateLabels;

  bool get hasData => count > 0;

  String get dominantState {
    if (stateCounts.isEmpty) {
      return 'No data';
    }
    final sorted = stateCounts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final key = sorted.first.key;
    return stateLabels[key] ?? key;
  }

  double get alphaBetaRatio {
    final alpha = avgBands['alpha'] ?? 0.0;
    final beta = avgBands['beta'] ?? 0.0;
    if (beta <= 0) {
      return 0.0;
    }
    return alpha / beta;
  }

  static DaySummary empty(String dayKey, DateTime date) {
    return DaySummary(
      dayKey: dayKey,
      date: date,
      count: 0,
      avgBands: const {
        'delta': 0.0,
        'theta': 0.0,
        'alpha': 0.0,
        'beta': 0.0,
        'gamma': 0.0,
      },
      stateCounts: const {},
      stateLabels: const {},
    );
  }
}

class AnalyticsScreen extends StatefulWidget {
  const AnalyticsScreen({super.key});

  @override
  State<AnalyticsScreen> createState() => _AnalyticsScreenState();
}

class _AnalyticsScreenState extends State<AnalyticsScreen> {
  AnalyticsRange _range = AnalyticsRange.month;
  bool _loading = false;
  String? _error;
  List<DaySummary> _series = [];
  List<DaySummary> _available = [];
  Map<String, int> _stateTotals = {};
  Map<String, String> _stateLabels = {};
  final Set<String> _visibleBands = {'alpha', 'beta', 'theta'};

  @override
  void initState() {
    super.initState();
    _loadSummaries();
  }

  List<String> _dayKeysForRange(AnalyticsRange range) {
    final now = DateTime.now().toUtc();
    final start = now.subtract(Duration(days: range.days - 1));
    final keys = <String>[];
    for (int i = 0; i < range.days; i += 1) {
      final day = start.add(Duration(days: i));
      keys.add(_formatDayKey(day));
    }
    return keys;
  }

  String _formatDayKey(DateTime date) {
    final yyyy = date.year.toString().padLeft(4, '0');
    final mm = date.month.toString().padLeft(2, '0');
    final dd = date.day.toString().padLeft(2, '0');
    return '$yyyy$mm$dd';
  }

  DateTime _parseDayKey(String key) {
    if (key.length != 8) {
      return DateTime.now().toUtc();
    }
    final year = int.tryParse(key.substring(0, 4)) ?? 0;
    final month = int.tryParse(key.substring(4, 6)) ?? 1;
    final day = int.tryParse(key.substring(6, 8)) ?? 1;
    return DateTime.utc(year, month, day);
  }

  Future<DaySummary> _fetchSummary(String uid, String dayKey) async {
    final ref = FirebaseDatabase.instance
        .ref('history/$uid/days/$dayKey/summary');
    final snapshot = await ref.get();
    final data = snapshot.value;
    if (data is! Map) {
      return DaySummary.empty(dayKey, _parseDayKey(dayKey));
    }
    final count = data['count'];
    final countValue = count is num ? count.toInt() : 0;
    final bandSums = data['bandSums'] is Map ? data['bandSums'] as Map : {};
    final stateCounts = data['stateCounts'] is Map
        ? data['stateCounts'] as Map
        : {};
    final stateLabels = data['stateLabels'] is Map
        ? data['stateLabels'] as Map
        : {};

    final avgBands = <String, double>{};
    for (final band in ['delta', 'theta', 'alpha', 'beta', 'gamma']) {
      final sum = bandSums[band];
      final sumValue = sum is num ? sum.toDouble() : 0.0;
      avgBands[band] = countValue > 0 ? sumValue / countValue : 0.0;
    }

    final parsedCounts = <String, int>{};
    stateCounts.forEach((key, value) {
      if (key is String && value is num) {
        parsedCounts[key] = value.toInt();
      }
    });
    final parsedLabels = <String, String>{};
    stateLabels.forEach((key, value) {
      if (key is String && value is String) {
        parsedLabels[key] = value;
      }
    });

    return DaySummary(
      dayKey: dayKey,
      date: _parseDayKey(dayKey),
      count: countValue,
      avgBands: avgBands,
      stateCounts: parsedCounts,
      stateLabels: parsedLabels,
    );
  }

  Future<void> _loadSummaries() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) {
      setState(() {
        _error = 'Please sign in to view analytics.';
        _series = [];
        _available = [];
        _stateTotals = {};
        _stateLabels = {};
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final keys = _dayKeysForRange(_range);
      final summaries = <DaySummary>[];
      for (final key in keys) {
        summaries.add(await _fetchSummary(uid, key));
      }
      final available = summaries.where((s) => s.hasData).toList()
        ..sort((a, b) => b.date.compareTo(a.date));
      final stateTotals = <String, int>{};
      final stateLabels = <String, String>{};
      for (final summary in summaries) {
        summary.stateLabels.forEach((key, label) {
          stateLabels[key] = label;
        });
        summary.stateCounts.forEach((key, count) {
          stateTotals[key] = (stateTotals[key] ?? 0) + count;
        });
      }
      setState(() {
        _series = summaries;
        _available = available;
        _stateTotals = stateTotals;
        _stateLabels = stateLabels;
      });
    } catch (error) {
      setState(() => _error = 'Failed to load analytics: $error');
    } finally {
      setState(() => _loading = false);
    }
  }

  Color _bandColor(String band) {
    switch (band) {
      case 'delta':
        return Colors.indigo;
      case 'theta':
        return Colors.teal;
      case 'alpha':
        return Colors.green;
      case 'beta':
        return Colors.orange;
      case 'gamma':
        return Colors.red;
    }
    return Colors.blueGrey;
  }

  String _formatDate(DateTime date) {
    final yyyy = date.year.toString().padLeft(4, '0');
    final mm = date.month.toString().padLeft(2, '0');
    final dd = date.day.toString().padLeft(2, '0');
    return '$yyyy-$mm-$dd';
  }

  double _trendPercent() {
    if (_series.isEmpty) {
      return 0.0;
    }
    final data = _series.where((s) => s.hasData).toList();
    if (data.length < 2) {
      return 0.0;
    }
    final midpoint = data.length ~/ 2;
    final firstHalf = data.take(midpoint).toList();
    final secondHalf = data.skip(midpoint).toList();
    double avgRatio(List<DaySummary> list) {
      if (list.isEmpty) {
        return 0.0;
      }
      final total =
          list.fold(0.0, (sum, item) => sum + item.alphaBetaRatio);
      return total / list.length;
    }
    final firstAvg = avgRatio(firstHalf);
    final secondAvg = avgRatio(secondHalf);
    if (firstAvg <= 0) {
      return 0.0;
    }
    return ((secondAvg - firstAvg) / firstAvg) * 100.0;
  }

  List<LineChartBarData> _lineSeries() {
    final lines = <LineChartBarData>[];
    final series = _series;
    if (series.isEmpty) {
      return lines;
    }
    for (final band in _visibleBands) {
      final spots = <FlSpot>[];
      for (int i = 0; i < series.length; i += 1) {
        final value = series[i].avgBands[band] ?? 0.0;
        spots.add(FlSpot(i.toDouble(), value));
      }
      lines.add(
        LineChartBarData(
          spots: spots,
          isCurved: true,
          color: _bandColor(band),
          barWidth: 2,
          dotData: const FlDotData(show: false),
        ),
      );
    }
    return lines;
  }

  double _maxBandValue() {
    double maxValue = 0.0;
    for (final summary in _series) {
      for (final band in _visibleBands) {
        final value = summary.avgBands[band] ?? 0.0;
        if (value > maxValue) {
          maxValue = value;
        }
      }
    }
    return maxValue <= 0 ? 1.0 : maxValue * 1.2;
  }

  List<BarChartGroupData> _stateBars(List<String> keys) {
    final bars = <BarChartGroupData>[];
    for (int i = 0; i < keys.length; i += 1) {
      final key = keys[i];
      final value = _stateTotals[key] ?? 0;
      bars.add(
        BarChartGroupData(
          x: i,
          barRods: [
            BarChartRodData(
              toY: value.toDouble(),
              color: Colors.blueGrey,
              width: 14,
              borderRadius: BorderRadius.circular(4),
            ),
          ],
        ),
      );
    }
    return bars;
  }

  Future<void> _exportCsv() async {
    if (_series.where((s) => s.hasData).isEmpty) {
      _showSnack('No data available to export.');
      return;
    }
    final buffer = StringBuffer();
    buffer.writeln(
        'date,count,delta,theta,alpha,beta,gamma,dominant_state,alpha_beta_ratio');
    for (final summary in _series.where((s) => s.hasData)) {
      buffer.writeln(
        '${_formatDate(summary.date)},'
        '${summary.count},'
        '${summary.avgBands['delta']?.toStringAsFixed(6)},'
        '${summary.avgBands['theta']?.toStringAsFixed(6)},'
        '${summary.avgBands['alpha']?.toStringAsFixed(6)},'
        '${summary.avgBands['beta']?.toStringAsFixed(6)},'
        '${summary.avgBands['gamma']?.toStringAsFixed(6)},'
        '${summary.dominantState},'
        '${summary.alphaBetaRatio.toStringAsFixed(3)}',
      );
    }
    await _writeExport(buffer.toString(), 'csv');
  }

  Future<void> _exportJson() async {
    if (_series.where((s) => s.hasData).isEmpty) {
      _showSnack('No data available to export.');
      return;
    }
    final payload = _series
        .where((s) => s.hasData)
        .map((summary) => {
              'date': _formatDate(summary.date),
              'count': summary.count,
              'avgBands': summary.avgBands,
              'dominantState': summary.dominantState,
              'alphaBetaRatio': summary.alphaBetaRatio,
              'stateCounts': summary.stateCounts,
            })
        .toList();
    final jsonText = const JsonEncoder.withIndent('  ').convert(payload);
    await _writeExport(jsonText, 'json');
  }

  Future<void> _writeExport(String content, String extension) async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final timestamp = DateTime.now().millisecondsSinceEpoch;
      final file = File(
        '${dir.path}/mind_metric_analytics_${_range.label}_$timestamp.$extension',
      );
      await file.writeAsString(content);
      await Share.shareXFiles([XFile(file.path)],
          text: 'Mind Metric analytics export');
      _showSnack('Exported ${file.path}');
    } catch (error) {
      _showSnack('Export failed: $error');
    }
  }

  void _showSnack(String message) {
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final trend = _trendPercent();
    final trendLabel =
        trend == 0.0 ? 'No trend data' : '${trend.abs().toStringAsFixed(1)}%';
    final trendArrow = trend > 0
        ? Icons.trending_up
        : (trend < 0 ? Icons.trending_down : Icons.show_chart);
    final trendColor = trend > 0
        ? Colors.green
        : (trend < 0 ? Colors.red : Colors.blueGrey);
    final stateKeys = _stateTotals.keys.toList()
      ..sort(
        (a, b) =>
            (_stateTotals[b] ?? 0).compareTo(_stateTotals[a] ?? 0),
      );

    return AppScaffold(
      title: 'Analytics & History',
      currentIndex: 3,
      body: RefreshIndicator(
        onRefresh: _loadSummaries,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Row(
              children: [
                Text('Range', style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(width: 12),
                SegmentedButton<AnalyticsRange>(
                  segments: AnalyticsRange.values
                      .map(
                        (range) => ButtonSegment(
                          value: range,
                          label: Text(range.label),
                        ),
                      )
                      .toList(),
                  selected: {_range},
                  onSelectionChanged: (value) {
                    setState(() => _range = value.first);
                    _loadSummaries();
                  },
                ),
                const Spacer(),
                IconButton(
                  onPressed: _loadSummaries,
                  icon: const Icon(Icons.refresh),
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (_loading) const LinearProgressIndicator(),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            const SizedBox(height: 12),
            Text('Band Powers Trend',
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: ['delta', 'theta', 'alpha', 'beta', 'gamma']
                  .map(
                    (band) => FilterChip(
                      selected: _visibleBands.contains(band),
                      label: Text(band.toUpperCase()),
                      onSelected: (selected) {
                        setState(() {
                          if (selected) {
                            _visibleBands.add(band);
                          } else {
                            _visibleBands.remove(band);
                          }
                        });
                      },
                    ),
                  )
                  .toList(),
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 220,
              child: _series.isEmpty
                  ? const Center(child: Text('No history yet.'))
                  : _visibleBands.isEmpty
                      ? const Center(child: Text('Select at least one band.'))
                      : LineChart(
                          LineChartData(
                            minY: 0,
                            maxY: _maxBandValue(),
                            gridData: const FlGridData(show: false),
                            titlesData: FlTitlesData(
                              leftTitles: const AxisTitles(
                                sideTitles:
                                    SideTitles(showTitles: true, reservedSize: 36),
                              ),
                              rightTitles: const AxisTitles(
                                sideTitles: SideTitles(showTitles: false),
                              ),
                              topTitles: const AxisTitles(
                                sideTitles: SideTitles(showTitles: false),
                              ),
                              bottomTitles: AxisTitles(
                                sideTitles: SideTitles(
                                  showTitles: true,
                                  interval: (_series.length / 4)
                                      .clamp(1, 20)
                                      .toDouble(),
                                  getTitlesWidget: (value, meta) {
                                    final index = value.toInt();
                                    if (index < 0 || index >= _series.length) {
                                      return const SizedBox.shrink();
                                    }
                                    final day = _series[index].date;
                                    return Padding(
                                      padding: const EdgeInsets.only(top: 4),
                                      child: Text(
                                        '${day.month}/${day.day}',
                                        style: const TextStyle(fontSize: 10),
                                      ),
                                    );
                                  },
                                ),
                              ),
                            ),
                            lineBarsData: _lineSeries(),
                          ),
                        ),
            ),
            const SizedBox(height: 20),
            Card(
              color: trendColor.withOpacity(0.08),
              child: ListTile(
                leading: Icon(trendArrow, color: trendColor),
                title: const Text('Trend Analysis'),
                subtitle: Text(
                  trend == 0.0
                      ? 'Not enough data to calculate trend.'
                      : 'Alpha/Beta ratio changed by $trendLabel.',
                ),
              ),
            ),
            const SizedBox(height: 20),
            Text('Mental State Distribution',
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            SizedBox(
              height: 200,
              child: _stateTotals.isEmpty
                  ? const Center(child: Text('No state data yet.'))
                  : BarChart(
                      BarChartData(
                        barGroups: _stateBars(stateKeys),
                        gridData: const FlGridData(show: false),
                        titlesData: FlTitlesData(
                          leftTitles: const AxisTitles(
                            sideTitles: SideTitles(showTitles: true, reservedSize: 36),
                          ),
                          rightTitles: const AxisTitles(
                            sideTitles: SideTitles(showTitles: false),
                          ),
                          topTitles: const AxisTitles(
                            sideTitles: SideTitles(showTitles: false),
                          ),
                          bottomTitles: AxisTitles(
                            sideTitles: SideTitles(
                              showTitles: true,
                              getTitlesWidget: (value, meta) {
                                final index = value.toInt();
                                if (index < 0 || index >= stateKeys.length) {
                                  return const SizedBox.shrink();
                                }
                                final key = stateKeys[index];
                                final label = _stateLabels[key] ?? key;
                                return Padding(
                                  padding: const EdgeInsets.only(top: 4),
                                  child: Text(
                                    label.split(' ').first,
                                    style: const TextStyle(fontSize: 10),
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                      ),
                    ),
            ),
            const SizedBox(height: 20),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton.icon(
                  onPressed: _exportCsv,
                  icon: const Icon(Icons.download),
                  label: const Text('Export CSV'),
                ),
                const SizedBox(width: 8),
                TextButton.icon(
                  onPressed: _exportJson,
                  icon: const Icon(Icons.code),
                  label: const Text('Export JSON'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text('Historical Data',
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            if (_available.isEmpty)
              const Card(
                child: ListTile(
                  leading: Icon(Icons.history),
                  title: Text('No history yet.'),
                ),
              ),
            for (final summary in _available.take(10))
              Card(
                child: ListTile(
                  leading: const Icon(Icons.history),
                  title: Text(_formatDate(summary.date)),
                  subtitle: Text(
                    '${summary.dominantState} · '
                    '${summary.count} samples · '
                    'α/β ${summary.alphaBetaRatio.toStringAsFixed(2)}',
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
