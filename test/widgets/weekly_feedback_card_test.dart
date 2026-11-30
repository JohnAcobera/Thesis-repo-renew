import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:thesis_repo_renew/models/weekly_feedback.dart';
import 'package:thesis_repo_renew/widgets/weekly_feedback_card.dart';

WeeklyFeedbackSnapshot _snapshot({
  required bool generated,
  String? reason,
  Map<String, int> sinceLastCheck = const {},
  DateTime? nextUpdateAt,
}) => WeeklyFeedbackSnapshot(
  weekStart: '2026-11-23',
  weekEnd: '2026-11-29',
  metrics: const {'accuracy': 43.0},
  weekContext: const {'attempts': 3, 'active_days': 2},
  deltas: const {},
  feedback: generated
      ? const WeeklyFeedbackContent(
          summary: 'You are building a steady habit.',
          strengths: ['Accuracy is trending up'],
          focus: WeeklyFeedbackFocus(
            metric: 'consistency',
            current: '18.0%',
            target: '+10 points',
            why: 'Practice is spread thin across the month.',
            tips: ['Study on three set days', 'Use short retrieval sessions'],
          ),
          goal: 'Practice on three days next week.',
        )
      : null,
  reason: reason ?? (generated ? 'generated' : 'no_activity'),
  cached: false,
  sinceLastCheck: sinceLastCheck,
  nextUpdateAt: nextUpdateAt,
);

void main() {
  testWidgets('shows the generated feedback and its single focus area', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: WeeklyFeedbackCard(
              future: Future.value(
                _snapshot(
                  generated: true,
                  sinceLastCheck: const {'attempts': 1},
                  nextUpdateAt: DateTime.now().add(const Duration(hours: 4)),
                ),
              ),
              onRetry: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Your study feedback'), findsOneWidget);
    expect(find.text('You are building a steady habit.'), findsOneWidget);
    expect(find.text('ONE THING TO WORK ON · CONSISTENCY'), findsOneWidget);
    expect(find.text('Current: 18.0%'), findsOneWidget);
    expect(find.text('Suggested target: +10 points'), findsOneWidget);
    expect(find.text('Study on three set days'), findsOneWidget);
    expect(find.textContaining('Your next goal:'), findsOneWidget);
    expect(find.textContaining('new quiz recorded'), findsOneWidget);
    expect(find.text('Based on your 28-day stats'), findsOneWidget);
  });

  testWidgets('shows a friendly state when there was no weekly activity', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: WeeklyFeedbackCard(
              future: Future.value(_snapshot(generated: false)),
              onRetry: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Your study feedback'), findsOneWidget);
    expect(
      find.textContaining('No new quiz activity since your last check'),
      findsOneWidget,
    );
    expect(find.text('Regenerate'), findsNothing);
  });
}
