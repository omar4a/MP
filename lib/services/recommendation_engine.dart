import '../core/models.dart';

/// Generates personalized recommendations based on historical analytics data.
class RecommendationEngine {
  RecommendationEngine();

  /// Generate recommendations from daily insights.
  List<Recommendation> generate(List<DailyInsight> insights) {
    if (insights.isEmpty) return _defaultRecommendations();

    final recommendations = <Recommendation>[];
    final now = DateTime.now();

    // Analyze workload patterns
    final avgWorkload = insights.fold(0.0, (s, i) => s + i.avgWorkload) / insights.length;

    // High workload recommendation
    if (avgWorkload > 0.7) {
      recommendations.add(Recommendation(
        title: 'Take More Breaks',
        description: 'Your cognitive workload has been consistently high. '
            'Consider scheduling 15-minute breaks every 90 minutes.',
        category: 'break',
        icon: '☕',
        timestamp: now,
      ));
    }

    // Low engagement recommendation
    if (avgWorkload < 0.2 && insights.length > 3) {
      recommendations.add(Recommendation(
        title: 'Challenge Yourself',
        description: 'Your mental engagement is lower than usual. '
            'Try tackling more challenging tasks to stay sharp.',
        category: 'study',
        icon: '🧠',
        timestamp: now,
      ));
    }

    // Emotion-based recommendations
    final stressedDays = insights.where((i) => i.dominantEmotion == 'Stressed').length;
    if (stressedDays > insights.length * 0.4) {
      recommendations.add(Recommendation(
        title: 'Stress Management',
        description: 'You\'ve been experiencing elevated stress levels. '
            'Try meditation, deep breathing, or a short walk.',
        category: 'exercise',
        icon: '🧘',
        timestamp: now,
      ));
    }

    // Session duration recommendations
    final avgSession = insights.fold(0, (s, i) => s + i.sessionMinutes) / insights.length;
    if (avgSession < 30) {
      recommendations.add(Recommendation(
        title: 'Longer Sessions',
        description: 'Your average session is ${avgSession.round()} minutes. '
            'For better data quality, aim for 45+ minute sessions.',
        category: 'study',
        icon: '⏱️',
        timestamp: now,
      ));
    }

    // Alpha/Beta ratio insight
    final avgAlphaBeta = insights.fold(0.0, (s, i) {
      final a = i.avgBands.alpha;
      final b = i.avgBands.beta;
      return s + (b > 0 ? a / b : 0);
    }) / insights.length;

    if (avgAlphaBeta > 1.5) {
      recommendations.add(Recommendation(
        title: 'Optimize Focus Time',
        description: 'Your alpha/beta ratio suggests you\'re most relaxed '
            'during sessions. Schedule demanding work earlier in the day.',
        category: 'study',
        icon: '📊',
        timestamp: now,
      ));
    }

    if (recommendations.isEmpty) {
      recommendations.add(Recommendation(
        title: 'Keep It Up! 🎉',
        description: 'Your cognitive patterns look balanced. '
            'Keep maintaining your current routine.',
        category: 'study',
        icon: '✨',
        timestamp: now,
      ));
    }

    return recommendations;
  }

  List<Recommendation> _defaultRecommendations() {
    final now = DateTime.now();
    return [
      Recommendation(
        title: 'Get Started',
        description: 'Connect your headset and complete a few sessions '
            'to receive personalized recommendations.',
        category: 'study',
        icon: '🚀',
        timestamp: now,
      ),
    ];
  }
}
