import 'package:material_ui/material_ui.dart';

import '../models/weekly_feedback.dart';
import 'app_glass_surface.dart';

const Map<String, String> weeklyFeedbackMetricLabels = {
  'accuracy': 'Accuracy',
  'retention': 'Retention',
  'improvement': 'Improvement',
  'consistency': 'Consistency',
  'focus': 'Focus',
};

class WeeklyFeedbackCard extends StatelessWidget {
  const WeeklyFeedbackCard({
    required this.future,
    required this.onRetry,
    super.key,
  });

  final Future<WeeklyFeedbackSnapshot> future;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => FutureBuilder<WeeklyFeedbackSnapshot>(
    future: future,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return AppGlassSurface(
          width: double.infinity,
          borderRadius: 20,
          padding: const EdgeInsets.all(20),
          child: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              const Text(
                'Could not load your feedback.',
                style: TextStyle(color: Color(0xFF765C4F)),
              ),
              TextButton.icon(
                onPressed: onRetry,
                icon: const Icon(Icons.refresh),
                label: const Text('Try again'),
              ),
            ],
          ),
        );
      }
      if (!snapshot.hasData) {
        return const AppGlassSurface(
          width: double.infinity,
          borderRadius: 20,
          padding: EdgeInsets.all(24),
          child: Center(
            child: CircularProgressIndicator(color: Color(0xFFF4773C)),
          ),
        );
      }
      return _FeedbackContent(snapshot: snapshot.data!);
    },
  );
}

class _FeedbackContent extends StatelessWidget {
  const _FeedbackContent({required this.snapshot});

  final WeeklyFeedbackSnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    final feedback = snapshot.feedback;
    if (feedback == null || !feedback.isValid) {
      return AppGlassSurface(
        width: double.infinity,
        borderRadius: 20,
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _heading(context),
            const SizedBox(height: 12),
            const Text(
              'No new quiz activity since your last check. Your 28-day stats '
              'are still shown above — take a quiz to get fresh, personalized '
              'feedback.',
              style: TextStyle(
                color: Color(0xFF765C4F),
                fontSize: 14,
                height: 1.45,
              ),
            ),
          ],
        ),
      );
    }

    final focus = feedback.focus;
    final focusLabel = weeklyFeedbackMetricLabels[focus.metric] ?? focus.metric;

    return AppGlassSurface(
      width: double.infinity,
      borderRadius: 20,
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _heading(context),
          const SizedBox(height: 12),
          Text(
            feedback.summary,
            style: const TextStyle(
              color: Color(0xFF3B2419),
              fontSize: 14,
              height: 1.5,
            ),
          ),
          if (feedback.strengths.isNotEmpty) ...[
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final strength in feedback.strengths)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEAF6EE),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: const Color(0xFFC4E7D0)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.check_circle_outline,
                          size: 14,
                          color: Color(0xFF42A765),
                        ),
                        const SizedBox(width: 5),
                        Text(
                          strength,
                          style: const TextStyle(
                            color: Color(0xFF2E6E44),
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 16),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFFFFF4EC),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFFF2D1B8)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'ONE THING TO WORK ON · ${focusLabel.toUpperCase()}',
                  style: const TextStyle(
                    color: Color(0xFFC4571F),
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.6,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Current: ${focus.current}',
                  style: const TextStyle(
                    color: Color(0xFF3B2419),
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  'Suggested target: ${focus.target}',
                  style: const TextStyle(
                    color: Color(0xFFA85622),
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  focus.why,
                  style: const TextStyle(
                    color: Color(0xFF765C4F),
                    fontSize: 13,
                    height: 1.45,
                  ),
                ),
                if (focus.tips.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  for (final tip in focus.tips)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 5),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Padding(
                            padding: EdgeInsets.only(top: 5),
                            child: Icon(
                              Icons.arrow_right,
                              size: 16,
                              color: Color(0xFFF4773C),
                            ),
                          ),
                          const SizedBox(width: 2),
                          Expanded(
                            child: Text(
                              tip,
                              style: const TextStyle(
                                color: Color(0xFF4A3327),
                                fontSize: 13,
                                height: 1.4,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 14),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(
                Icons.flag_outlined,
                size: 18,
                color: Color(0xFF2F8AB9),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Your next goal: ${feedback.goal}',
                  style: const TextStyle(
                    color: Color(0xFF245872),
                    fontSize: 13,
                    height: 1.4,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _RefreshStatus(snapshot: snapshot),
          const SizedBox(height: 4),
          const Text(
            'Based on your 28-day stats',
            style: TextStyle(color: Color(0xFF9C8476), fontSize: 11),
          ),
        ],
      ),
    );
  }

  Widget _heading(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.center,
    children: [
      Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFFFFF1E5), Color(0xFFFFE1CC)],
          ),
          borderRadius: BorderRadius.circular(13),
          border: Border.all(color: const Color(0xFFF2D1B8)),
        ),
        child: const Icon(
          Icons.auto_awesome_outlined,
          color: Color(0xFFF4773C),
          size: 21,
        ),
      ),
      const SizedBox(width: 12),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Your study feedback',
              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                color: const Color(0xFF3B2419),
                fontSize: 19,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 2),
            const Text(
              'Personalized from your recent quiz activity',
              style: TextStyle(color: Color(0xFF765C4F), fontSize: 12),
            ),
          ],
        ),
      ),
    ],
  );
}

class _RefreshStatus extends StatelessWidget {
  const _RefreshStatus({required this.snapshot});

  final WeeklyFeedbackSnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    final label = _label();
    if (label == null) return const SizedBox.shrink();
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Icon(Icons.schedule_outlined, size: 14, color: Color(0xFFC4571F)),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            label,
            style: const TextStyle(
              color: Color(0xFF9A5B30),
              fontSize: 11.5,
              height: 1.35,
            ),
          ),
        ),
      ],
    );
  }

  String? _label() {
    final pending = snapshot.sinceLastCheck['attempts'] ?? 0;
    if (pending == 0) return 'Up to date · no new activity';

    final noun = pending == 1 ? 'quiz' : 'quizzes';
    final next = snapshot.nextUpdateAt;
    if (next == null) return '$pending new $noun recorded · refresh pending';

    final remaining = next.difference(DateTime.now());
    if (remaining <= Duration.zero) {
      return '$pending new $noun recorded · refreshing soon';
    }
    final when = remaining.inHours > 0
        ? '${remaining.inHours}h ${remaining.inMinutes % 60}m'
        : '${remaining.inMinutes + 1} min';
    return '$pending new $noun recorded · next refresh in $when';
  }
}
