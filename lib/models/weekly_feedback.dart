// Parsed response from the `generate-weekly-feedback` edge function.
//
// The metrics are the student's rolling 28-day values (what they see on their
// dashboard). `weekContext` describes what happened inside the generation
// week, and `deltas` compares the 28-day values with last week's snapshot.

class WeeklyFeedbackFocus {
  const WeeklyFeedbackFocus({
    required this.metric,
    required this.current,
    required this.target,
    required this.why,
    required this.tips,
  });

  final String metric;
  final String current;
  final String target;
  final String why;
  final List<String> tips;

  factory WeeklyFeedbackFocus.fromJson(Map<String, dynamic> json) {
    return WeeklyFeedbackFocus(
      metric: json['metric'] as String? ?? '',
      current: json['current'] as String? ?? '',
      target: json['target'] as String? ?? '',
      why: json['why'] as String? ?? '',
      tips: (json['tips'] as List<dynamic>? ?? const [])
          .map((tip) => tip.toString())
          .toList(growable: false),
    );
  }
}

class WeeklyFeedbackContent {
  const WeeklyFeedbackContent({
    required this.summary,
    required this.strengths,
    required this.focus,
    required this.goal,
  });

  final String summary;
  final List<String> strengths;
  final WeeklyFeedbackFocus focus;
  final String goal;

  factory WeeklyFeedbackContent.fromJson(Map<String, dynamic> json) {
    final focusJson = json['focus'];
    return WeeklyFeedbackContent(
      summary: json['summary'] as String? ?? '',
      strengths: (json['strengths'] as List<dynamic>? ?? const [])
          .map((item) => item.toString())
          .toList(growable: false),
      focus: focusJson is Map<String, dynamic>
          ? WeeklyFeedbackFocus.fromJson(focusJson)
          : const WeeklyFeedbackFocus(
              metric: '',
              current: '',
              target: '',
              why: '',
              tips: [],
            ),
      goal: json['goal'] as String? ?? '',
    );
  }

  bool get isValid =>
      summary.isNotEmpty && goal.isNotEmpty && focus.metric.isNotEmpty;
}

class WeeklyFeedbackSnapshot {
  const WeeklyFeedbackSnapshot({
    required this.weekStart,
    required this.weekEnd,
    required this.metrics,
    required this.weekContext,
    required this.deltas,
    required this.feedback,
    required this.reason,
    required this.cached,
    this.sinceLastCheck = const {},
    this.generatedAt,
    this.nextUpdateAt,
  });

  final String weekStart;
  final String weekEnd;
  final Map<String, double?> metrics;
  final Map<String, int> weekContext;
  final Map<String, int> sinceLastCheck;
  final Map<String, double?> deltas;
  final WeeklyFeedbackContent? feedback;
  final String reason;
  final bool cached;
  final DateTime? generatedAt;
  final DateTime? nextUpdateAt;

  factory WeeklyFeedbackSnapshot.fromJson(Map<String, dynamic> json) {
    return WeeklyFeedbackSnapshot(
      weekStart: json['week_start'] as String? ?? '',
      weekEnd: json['week_end'] as String? ?? '',
      metrics: _parseDoubles(json['metrics']),
      weekContext: _parseInts(json['week_context']),
      sinceLastCheck: _parseInts(json['since_last_check']),
      deltas: _parseDoubles(json['deltas']),
      feedback: json['feedback'] is Map<String, dynamic>
          ? WeeklyFeedbackContent.fromJson(
              Map<String, dynamic>.from(json['feedback'] as Map),
            )
          : null,
      reason: json['reason'] as String? ?? '',
      cached: json['cached'] as bool? ?? false,
      generatedAt: json['generated_at'] == null
          ? null
          : DateTime.tryParse(json['generated_at'].toString()),
      nextUpdateAt: json['next_update_at'] == null
          ? null
          : DateTime.tryParse(json['next_update_at'].toString()),
    );
  }

  static Map<String, double?> _parseDoubles(Object? value) {
    if (value is! Map) return const {};
    return {
      for (final entry in value.entries)
        entry.key.toString(): (entry.value is num)
            ? (entry.value as num).toDouble()
            : null,
    };
  }

  static Map<String, int> _parseInts(Object? value) {
    if (value is! Map) return const {};
    return {
      for (final entry in value.entries)
        entry.key.toString(): (entry.value is num)
            ? (entry.value as num).toInt()
            : 0,
    };
  }
}
