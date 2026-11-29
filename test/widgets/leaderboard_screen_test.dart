import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:thesis_repo_renew/screens/leaderboard_screen.dart';
import 'package:thesis_repo_renew/services/leaderboard_service.dart';

void main() {
  testWidgets('reload button invalidates and fetches weekly standings', (
    tester,
  ) async {
    final repository = _FakeLeaderboardRepository();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: LeaderboardScreen(repository: repository)),
      ),
    );
    await tester.pumpAndSettle();

    expect(repository.requestedWeeks, [0]);
    expect(find.text('Learner'), findsOneWidget);

    await tester.tap(find.byTooltip('Reload leaderboard'));
    await tester.pumpAndSettle();

    expect(repository.invalidationCalls, 1);
    expect(repository.requestedWeeks, [0, 0]);
  });
}

class _FakeLeaderboardRepository implements LeaderboardRepository {
  final List<int> requestedWeeks = [];
  int invalidationCalls = 0;

  @override
  Future<void> invalidateLeaderboardCache() async {
    invalidationCalls++;
  }

  @override
  Future<List<WeeklyLeaderboardEntry>> weeklyLeaderboard({
    required int weekOffset,
  }) async {
    requestedWeeks.add(weekOffset);
    return const [
      WeeklyLeaderboardEntry(
        rank: 1,
        userId: 7,
        fullName: 'Learner',
        points: 240,
      ),
    ];
  }
}
