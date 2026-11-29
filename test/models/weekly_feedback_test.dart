import 'package:flutter_test/flutter_test.dart';
import 'package:thesis_repo_renew/models/weekly_feedback.dart';

void main() {
  test('parses a generated weekly feedback payload', () {
    final snapshot = WeeklyFeedbackSnapshot.fromJson({
      'week_start': '2026-11-23',
      'week_end': '2026-11-29',
      'metrics': {
        'accuracy': 43.2,
        'retention': 55.0,
        'improvement': 15.0,
        'consistency': 18.0,
        'focus': 38.0,
      },
      'week_context': {'attempts': 3, 'active_days': 2, 'quizzes_practiced': 1},
      'deltas': {'accuracy': 4.5, 'retention': null},
      'feedback': {
        'summary': 'You are building a steady habit.',
        'strengths': ['Accuracy is trending up'],
        'focus': {
          'metric': 'consistency',
          'current': '18.0%',
          'target': '+10 points',
          'why': 'Practice is still spread thin across the month.',
          'tips': ['Study on three set days', 'Use short retrieval sessions'],
        },
        'goal': 'Practice on three days next week.',
      },
      'generated_at': '2026-11-30T08:15:00Z',
      'next_update_at': '2026-11-30T20:15:00Z',
      'cached': false,
      'reason': 'generated',
    });

    expect(snapshot.weekStart, '2026-11-23');
    expect(snapshot.weekEnd, '2026-11-29');
    expect(snapshot.metrics['accuracy'], 43.2);
    expect(snapshot.metrics['retention'], 55);
    expect(snapshot.weekContext['attempts'], 3);
    expect(snapshot.deltas['accuracy'], 4.5);
    expect(snapshot.deltas['retention'], isNull);
    expect(snapshot.reason, 'generated');
    expect(snapshot.generatedAt, isNotNull);
    expect(snapshot.nextUpdateAt, DateTime.utc(2026, 11, 30, 20, 15));

    final feedback = snapshot.feedback!;
    expect(feedback.isValid, isTrue);
    expect(feedback.strengths, hasLength(1));
    expect(feedback.focus.metric, 'consistency');
    expect(feedback.focus.tips, hasLength(2));
    expect(feedback.goal, contains('three days'));
  });

  test('keeps a no-activity response usable without feedback', () {
    final snapshot = WeeklyFeedbackSnapshot.fromJson({
      'week_start': '2026-11-23',
      'week_end': '2026-11-29',
      'metrics': {'accuracy': 50},
      'week_context': {'attempts': 0, 'active_days': 0, 'quizzes_practiced': 0},
      'deltas': {},
      'feedback': null,
      'reason': 'no_activity',
      'cached': false,
    });

    expect(snapshot.feedback, isNull);
    expect(snapshot.reason, 'no_activity');
    expect(snapshot.metrics['accuracy'], 50);
    expect(snapshot.weekContext['active_days'], 0);
  });
}
