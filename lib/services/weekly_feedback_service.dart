import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/weekly_feedback.dart';
import 'auth_service.dart';
import 'data_cache.dart';

abstract interface class WeeklyFeedbackRepository {
  /// Loads the feedback snapshot for the week containing [weekStart], or the
  /// current week when omitted. The server refreshes it at most once per UTC
  /// day, and only when there was new quiz activity since the last check.
  Future<WeeklyFeedbackSnapshot> loadFeedback({DateTime? weekStart});
}

class WeeklyFeedbackService implements WeeklyFeedbackRepository {
  WeeklyFeedbackService({SupabaseClient? client, AuthService? authService})
    : _client = client,
      _authService = authService;

  final SupabaseClient? _client;
  final AuthService? _authService;

  SupabaseClient get _supabase => _client ?? Supabase.instance.client;
  AuthService get _auth => _authService ?? AuthService();

  @override
  Future<WeeklyFeedbackSnapshot> loadFeedback({DateTime? weekStart}) async {
    final token = await _requireSessionToken();
    final week = weekStart == null ? null : _formatDate(weekStart);
    final day = _formatDate(DateTime.now().toUtc());
    final key =
        'weekly_feedback_${week ?? 'current'}_${day}_${token.substring(0, token.length < 8 ? token.length : 8)}';

    return DataCache.read(
      key: key,
      // No value cache: every profile open asks the server, which decides
      // from the actual attempt data whether a refresh is needed. The cache
      // still de-duplicates in-flight calls within the same frame.
      ttl: Duration.zero,
      loader: () async {
        FunctionResponse response;
        try {
          response = await _supabase.functions.invoke(
            'generate-weekly-feedback',
            body: {'sessionToken': token, 'weekStart': week},
          );
        } on FunctionException catch (error) {
          throw WeeklyFeedbackException(
            error.status == 0
                ? 'Could not connect to the feedback service. Please try again.'
                : 'Your weekly feedback could not be loaded. Please try again.',
          );
        }

        final data = response.data;
        final message = data is Map ? data['error'] : null;
        if (response.status < 200 || response.status >= 300) {
          throw WeeklyFeedbackException(
            message is String && message.isNotEmpty
                ? message
                : 'Your weekly feedback could not be loaded. Please try again.',
          );
        }
        if (data is! Map) {
          throw const WeeklyFeedbackException(
            'The feedback service returned an invalid response.',
          );
        }
        try {
          return WeeklyFeedbackSnapshot.fromJson(
            Map<String, dynamic>.from(data),
          );
        } on Object {
          throw const WeeklyFeedbackException(
            'Your weekly feedback could not be read. Please try again.',
          );
        }
      },
    );
  }

  Future<String> _requireSessionToken() async {
    final token = await _auth.getSessionToken();
    if (token == null || token.isEmpty) {
      throw const WeeklyFeedbackException(
        'Your session has expired. Please log in again.',
      );
    }
    return token;
  }

  String _formatDate(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';
}

class WeeklyFeedbackException implements Exception {
  const WeeklyFeedbackException(this.message);

  final String message;

  @override
  String toString() => message;
}
