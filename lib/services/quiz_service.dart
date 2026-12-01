import 'dart:convert';
import 'dart:math';

import 'package:supabase_flutter/supabase_flutter.dart';

import 'auth_service.dart';

enum QuizQuestionType {
  multipleChoice('generate-quiz'),
  trueOrFalse('generate-true-or-false');

  const QuizQuestionType(this.functionName);

  final String functionName;
}

List<QuizQuestion> shuffledQuizQuestions(
  List<QuizQuestion> questions, {
  Random? random,
}) {
  final randomizer = random ?? Random();
  final shuffled = List<QuizQuestion>.of(questions)..shuffle(randomizer);
  if (shuffled.length > 1 &&
      List<int>.generate(
        shuffled.length,
        (index) => index,
      ).every((index) => identical(shuffled[index], questions[index]))) {
    final offset = randomizer.nextInt(shuffled.length - 1) + 1;
    return [...shuffled.skip(offset), ...shuffled.take(offset)];
  }
  return shuffled;
}

List<QuizQuestion> randomizedQuizAnswers(
  List<QuizQuestion> questions, {
  Random? random,
}) {
  final randomizer = random ?? Random();
  final correctAnswerPositions = <int>[];
  final correctPositionCounts = List<int>.filled(4, 0);
  var previousCorrectPosition = -1;

  for (final question in questions) {
    if (question.options.length != 4) continue;

    final lowestCount = correctPositionCounts.reduce(
      (current, next) => current < next ? current : next,
    );
    var candidates = List<int>.generate(
      4,
      (index) => index,
    ).where((index) => correctPositionCounts[index] == lowestCount).toList();
    if (candidates.length > 1) {
      candidates.remove(previousCorrectPosition);
    }
    final position = candidates[randomizer.nextInt(candidates.length)];
    correctPositionCounts[position]++;
    correctAnswerPositions.add(position);
    previousCorrectPosition = position;
  }

  var multipleChoiceIndex = 0;
  return questions
      .map((question) {
        if (question.options.length != 4) return question;

        final correctPosition = correctAnswerPositions[multipleChoiceIndex++];
        final correctAnswer = question.options[question.answerIndex];
        final distractors = List<String>.of(question.options)
          ..removeAt(question.answerIndex)
          ..shuffle(randomizer);
        final options = distractors..insert(correctPosition, correctAnswer);
        return QuizQuestion(
          question: question.question,
          options: options,
          answerIndex: correctPosition,
          explanation: question.explanation,
        );
      })
      .toList(growable: false);
}

class QuizQuestion {
  const QuizQuestion({
    required this.question,
    required this.options,
    required this.answerIndex,
    required this.explanation,
  });

  final String question;
  final List<String> options;
  final int answerIndex;
  final String explanation;

  Map<String, dynamic> toJson() => {
    'question': question,
    'options': options,
    'answerIndex': answerIndex,
    'explanation': explanation,
  };

  factory QuizQuestion.fromJson(Map<String, dynamic> json) {
    final options = (json['options'] as List<dynamic>)
        .map((option) => option as String)
        .toList(growable: false);
    final answerIndex = (json['answerIndex'] as num).toInt();
    final question = json['question'] as String;
    final explanation = json['explanation'] as String;
    if (question.trim().isEmpty ||
        explanation.trim().isEmpty ||
        (options.length != 2 && options.length != 4) ||
        options.any((option) => option.trim().isEmpty) ||
        (options.length == 2 &&
            (options[0].trim().toLowerCase() != 'true' ||
                options[1].trim().toLowerCase() != 'false')) ||
        answerIndex < 0 ||
        answerIndex >= options.length) {
      throw const FormatException(
        'The generated quiz contains an invalid question.',
      );
    }

    return QuizQuestion(
      question: question,
      options: options,
      answerIndex: answerIndex,
      explanation: explanation,
    );
  }
}

class QuizActivity {
  const QuizActivity({
    required this.id,
    required this.title,
    required this.sourceFile,
    required this.createdAt,
    required this.questions,
    required this.attempts,
    this.classroomName,
  });

  final String id;
  final String title;
  final String sourceFile;
  final DateTime createdAt;
  final List<QuizQuestion> questions;
  final List<QuizScore> attempts;
  final String? classroomName;

  int get totalQuestions => questions.length;

  QuizScore? get latestAttempt {
    if (attempts.isEmpty) return null;

    return attempts.reduce(
      (latest, attempt) =>
          attempt.createdAt.isAfter(latest.createdAt) ? attempt : latest,
    );
  }

  QuizScore? get firstAttempt {
    if (attempts.isEmpty) return null;

    return attempts.reduce(
      (first, attempt) =>
          attempt.createdAt.isBefore(first.createdAt) ? attempt : first,
    );
  }

  double? get retentionPercentage => _retentionPercentage(attempts);

  double? get improvementPercentage => _improvementPercentage(attempts);

  int get highestPercentage => attempts.fold(0, (highest, attempt) {
    final percentage = (attempt.score / attempt.totalQuestions * 100).round();
    return percentage > highest ? percentage : highest;
  });

  factory QuizActivity.fromJson(Map<String, dynamic> json) {
    final questions = (json['questions'] as List<dynamic>)
        .map(
          (question) =>
              QuizQuestion.fromJson(Map<String, dynamic>.from(question as Map)),
        )
        .toList(growable: false);
    final attempts = (json['attempts'] as List<dynamic>)
        .map(
          (attempt) =>
              QuizScore.fromJson(Map<String, dynamic>.from(attempt as Map)),
        )
        .toList(growable: false);
    if (questions.isEmpty || attempts.isEmpty) {
      throw const FormatException('The saved quiz is incomplete.');
    }
    return QuizActivity(
      id: json['id'] as String,
      title: json['title'] as String,
      sourceFile: json['source_file'] as String,
      createdAt: DateTime.parse(json['created_at'] as String),
      questions: questions,
      attempts: attempts,
      classroomName: json['classroom_name'] as String?,
    );
  }
}

/// Retention per quiz, keyed by quiz id.
///
/// Uses the two most recent attempts inside [windowDays] when the quiz has at
/// least two attempts in that window. Otherwise it falls back to the two most
/// recent attempts on record, so a quiet month does not erase the metric.
Map<String, double> quizRetentionPercentages(
  Iterable<QuizActivity> quizzes, {
  int? windowDays,
  DateTime? now,
}) {
  final result = <String, double>{};
  for (final quiz in quizzes) {
    final inWindow = windowDays == null
        ? quiz.attempts
        : _attemptsInRecentWindow(
            quiz.attempts,
            windowDays: windowDays,
            now: now,
          );
    final attempts = inWindow.length >= 2 ? inWindow : quiz.attempts;
    final value = _retentionPercentage(attempts);
    if (value != null) result[quiz.id] = value;
  }
  return result;
}

double? averageQuizRetentionPercentage(
  Iterable<QuizActivity> quizzes, {
  int? windowDays,
  DateTime? now,
}) {
  final values = quizRetentionPercentages(
    quizzes,
    windowDays: windowDays,
    now: now,
  ).values;
  if (values.isEmpty) return null;
  return values.reduce((sum, value) => sum + value) / values.length;
}

double? quizLearningWindowAccuracyPercentage({
  required Iterable<QuizActivity> quizzes,
  required DateTime? accountCreatedAt,
  int windowDays = 28,
  DateTime? now,
}) {
  final firstEligibleDate = _firstEligibleQuizActivityDate(
    accountCreatedAt: accountCreatedAt,
    now: now,
    windowDays: windowDays,
  );
  if (firstEligibleDate == null) return null;

  DateTime calendarDate(DateTime date) =>
      DateTime.utc(date.year, date.month, date.day);
  final today = calendarDate((now ?? DateTime.now()).toLocal());
  var totalScore = 0;
  var totalQuestions = 0;
  for (final quiz in quizzes) {
    for (final attempt in quiz.attempts) {
      final attemptDate = calendarDate(attempt.createdAt.toLocal());
      if (attemptDate.isBefore(firstEligibleDate) ||
          attemptDate.isAfter(today)) {
        continue;
      }

      totalScore += attempt.score;
      totalQuestions += attempt.totalQuestions;
    }
  }
  if (totalQuestions == 0) return null;

  return totalScore / totalQuestions * 100;
}

double? firstQuizAttemptFocusPercentage(
  Iterable<QuizActivity> quizzes, {
  int? windowDays,
  DateTime? now,
}) {
  var totalScore = 0;
  var totalQuestions = 0;
  for (final quiz in quizzes) {
    final attempts = _attemptsInRecentWindow(
      quiz.attempts,
      windowDays: windowDays,
      now: now,
    );
    if (attempts.isEmpty) continue;

    final attempt = attempts.reduce(
      (first, next) => next.createdAt.isBefore(first.createdAt) ? next : first,
    );

    totalScore += attempt.score;
    totalQuestions += attempt.totalQuestions;
  }
  if (totalQuestions == 0) return null;

  return totalScore / totalQuestions * 100;
}

double? quizLearningConsistencyPercentage({
  required Iterable<QuizActivity> quizzes,
  required DateTime? accountCreatedAt,
  int windowDays = 28,
  DateTime? now,
}) {
  DateTime calendarDate(DateTime date) =>
      DateTime.utc(date.year, date.month, date.day);

  final today = calendarDate((now ?? DateTime.now()).toLocal());
  final firstEligibleDate = _firstEligibleQuizActivityDate(
    accountCreatedAt: accountCreatedAt,
    now: now,
    windowDays: windowDays,
  );
  if (firstEligibleDate == null) return null;

  final activeQuizDays = <DateTime>{};
  for (final quiz in quizzes) {
    for (final attempt in quiz.attempts) {
      final date = calendarDate(attempt.createdAt.toLocal());
      if (!date.isBefore(firstEligibleDate) && !date.isAfter(today)) {
        activeQuizDays.add(date);
      }
    }
  }

  final eligibleDays = today.difference(firstEligibleDate).inDays + 1;
  return activeQuizDays.length / eligibleDays * 100;
}

DateTime? _firstEligibleQuizActivityDate({
  required DateTime? accountCreatedAt,
  required DateTime? now,
  required int windowDays,
}) {
  if (windowDays < 1) {
    throw ArgumentError.value(windowDays, 'windowDays', 'Must be positive.');
  }

  if (accountCreatedAt == null) return null;

  DateTime calendarDate(DateTime date) =>
      DateTime.utc(date.year, date.month, date.day);

  final today = calendarDate((now ?? DateTime.now()).toLocal());
  final creationDate = calendarDate(accountCreatedAt.toLocal());
  if (creationDate.isAfter(today)) return null;

  final windowStart = today.subtract(Duration(days: windowDays - 1));
  return creationDate.isAfter(windowStart) ? creationDate : windowStart;
}

/// Improvement per quiz, keyed by quiz id. Same window/fallback rule as
/// retention: two or more attempts in the window are preferred, older attempts
/// are used only when the window is too sparse.
Map<String, double> quizImprovementPercentages(
  Iterable<QuizActivity> quizzes, {
  int? windowDays,
  DateTime? now,
}) {
  final result = <String, double>{};
  for (final quiz in quizzes) {
    final inWindow = windowDays == null
        ? quiz.attempts
        : _attemptsInRecentWindow(
            quiz.attempts,
            windowDays: windowDays,
            now: now,
          );
    final attempts = inWindow.length >= 2 ? inWindow : quiz.attempts;
    final value = _improvementPercentage(attempts);
    if (value != null) result[quiz.id] = value;
  }
  return result;
}

double? averageQuizImprovementPercentage(
  Iterable<QuizActivity> quizzes, {
  int? windowDays,
  DateTime? now,
}) {
  final values = quizImprovementPercentages(
    quizzes,
    windowDays: windowDays,
    now: now,
  ).values;
  if (values.isEmpty) return null;
  return values.reduce((sum, value) => sum + value) / values.length;
}

/// First-attempt score per quiz, keyed by quiz id, for the given window.
Map<String, double> quizFocusPercentages(
  Iterable<QuizActivity> quizzes, {
  int? windowDays,
  DateTime? now,
}) {
  final result = <String, double>{};
  for (final quiz in quizzes) {
    final attempts = windowDays == null
        ? quiz.attempts
        : _attemptsInRecentWindow(
            quiz.attempts,
            windowDays: windowDays,
            now: now,
          );
    if (attempts.isEmpty) continue;
    final first = attempts.reduce(
      (earliest, attempt) =>
          attempt.createdAt.isBefore(earliest.createdAt) ? attempt : earliest,
    );
    result[quiz.id] = first.percentage;
  }
  return result;
}

List<QuizScore> _attemptsInRecentWindow(
  Iterable<QuizScore> attempts, {
  required int? windowDays,
  required DateTime? now,
}) {
  if (windowDays == null) return attempts.toList(growable: false);
  if (windowDays < 1) {
    throw ArgumentError.value(windowDays, 'windowDays', 'Must be positive.');
  }

  DateTime calendarDate(DateTime date) =>
      DateTime.utc(date.year, date.month, date.day);
  final today = calendarDate((now ?? DateTime.now()).toLocal());
  final firstEligibleDate = today.subtract(Duration(days: windowDays - 1));
  return attempts
      .where((attempt) {
        final date = calendarDate(attempt.createdAt.toLocal());
        return !date.isBefore(firstEligibleDate) && !date.isAfter(today);
      })
      .toList(growable: false);
}

double? _retentionPercentage(Iterable<QuizScore> attempts) {
  final orderedAttempts = attempts.toList(growable: false)
    ..sort((first, second) => second.createdAt.compareTo(first.createdAt));
  if (orderedAttempts.length < 2) return null;
  return (orderedAttempts[0].percentage + orderedAttempts[1].percentage) / 2;
}

double? _improvementPercentage(Iterable<QuizScore> attempts) {
  final chronologicalAttempts = attempts.toList(growable: false)
    ..sort((first, second) => first.createdAt.compareTo(second.createdAt));
  if (chronologicalAttempts.length < 2) return null;

  var totalChange = 0.0;
  for (var index = 1; index < chronologicalAttempts.length; index++) {
    totalChange +=
        chronologicalAttempts[index].percentage -
        chronologicalAttempts[index - 1].percentage;
  }
  return totalChange / (chronologicalAttempts.length - 1);
}

class QuizScore {
  const QuizScore({
    required this.score,
    required this.totalQuestions,
    required this.createdAt,
    this.classroomName,
  });

  final int score;
  final int totalQuestions;
  final DateTime createdAt;
  final String? classroomName;

  double get percentage => score / totalQuestions * 100;

  factory QuizScore.fromJson(Map<String, dynamic> json) => QuizScore(
    score: (json['score'] as num).toInt(),
    totalQuestions: (json['total_questions'] as num).toInt(),
    createdAt: DateTime.parse(json['created_at'] as String),
    classroomName: json['classroom_name'] as String?,
  );
}

abstract interface class QuizRepository {
  Future<List<QuizActivity>> recentAttempts();
}

class QuizService implements QuizRepository {
  QuizService({SupabaseClient? client, AuthService? authService})
    : _client = client ?? Supabase.instance.client,
      _authService = authService ?? AuthService();

  final SupabaseClient _client;
  final AuthService _authService;

  // The dashboard renders the quiz list in two panels and the profile screen
  // renders it again. All of them instantiate their own QuizService, so the
  // de-duplication has to live at class level. Keyed by client + token so
  // tests and account switches never share cached data.
  static final Map<(SupabaseClient, String), _RecentAttemptsEntry>
  _recentAttemptsCache = {};
  static const _recentAttemptsTtl = Duration(seconds: 30);

  void _invalidateRecentAttempts() =>
      _recentAttemptsCache.removeWhere((key, _) => key.$1 == _client);

  Future<void> invalidateRecentAttemptsCache() async {
    final token = await _requireSessionToken();
    _recentAttemptsCache.remove((_client, token));
  }

  Future<int> learnerPointsForAttempt({required String quizId}) async {
    final token = await _requireSessionToken();
    try {
      return await _client.rpc<int>(
        'get_quiz_attempt_learner_points',
        params: {'p_session_token': token, 'p_quiz_id': quizId},
      );
    } on PostgrestException catch (error) {
      throw QuizServiceException(
        _databaseMessage(
          error,
          failureMessage: error.code == 'PGRST202' || error.code == '42883'
              ? 'Learner points are not configured. Run the learner-points '
                    'SQL migrations, then try again.'
              : 'Learner points could not be loaded.',
        ),
      );
    }
  }

  Future<String> saveDraft({
    required String title,
    required String sourceFile,
    required List<QuizQuestion> questions,
  }) async {
    final token = await _requireSessionToken();
    try {
      final quizId = await _client.rpc<String>(
        'save_quiz_draft',
        params: {
          'p_session_token': token,
          'p_title': title,
          'p_source_file': sourceFile,
          'p_questions': questions
              .map((question) => question.toJson())
              .toList(),
        },
      );
      _invalidateRecentAttempts();
      AuthService.invalidateProfileCache(token);
      return quizId;
    } on PostgrestException catch (error) {
      throw QuizServiceException(
        _databaseMessage(
          error,
          failureMessage: 'The quiz could not be saved. Please try again.',
        ),
      );
    }
  }

  Future<String> extractSourceText({
    required String fileName,
    required String fileBase64,
    required String mimeType,
  }) async {
    final token = await _requireSessionToken();
    FunctionResponse response;
    try {
      response = await _client.functions.invoke(
        'extract-source-text',
        body: {
          'sessionToken': token,
          'fileName': fileName,
          'fileBase64': fileBase64,
          'mimeType': mimeType,
        },
      );
    } on FunctionException catch (error) {
      final body = _functionErrorBody(error.details);
      final message = body?['error'];
      if (message is String && message.isNotEmpty) {
        throw QuizServiceException(message);
      }
      throw QuizServiceException(
        error.status == 0
            ? 'Could not connect to the document service. Please try again.'
            : 'The document text could not be extracted. Please try again.',
      );
    }
    final payload = response.data;
    if (payload is! Map || payload['text'] is! String) {
      throw const QuizServiceException(
        'The extraction service returned an invalid response.',
      );
    }
    final text = (payload['text'] as String).trim();
    if (text.isEmpty) {
      throw const QuizServiceException(
        'No readable text was found in the selected file.',
      );
    }
    return text;
  }

  Future<List<QuizQuestion>> generateQuiz({
    required int questionCount,
    required String fileName,
    required String sourceText,
    Set<QuizQuestionType> questionTypes = const {
      QuizQuestionType.multipleChoice,
    },
  }) async {
    if (questionCount < 1 || questionCount > 30) {
      throw const QuizServiceException('Choose between 1 and 30 questions.');
    }
    if (questionTypes.isEmpty) {
      throw const QuizServiceException('Choose at least one question type.');
    }

    final token = await _requireSessionToken();
    final functionName = questionTypes.length > 1
        ? 'generate-mixed-quiz'
        : questionTypes.single.functionName;
    final response = await _invokeFunction(functionName, {
      'sessionToken': token,
      'questionCount': questionCount,
      'sourceFileName': fileName,
      'sourceText': sourceText,
    }, failureMessage: 'The quiz could not be generated. Please try again.');

    final payload = response.data;
    if (response.status < 200 || response.status >= 300) {
      throw const QuizServiceException(
        'The quiz could not be generated. Please try again.',
      );
    }
    if (payload is! Map || payload['questions'] is! List) {
      throw const QuizServiceException(
        'The quiz service returned an invalid response.',
      );
    }

    try {
      final questions = (payload['questions'] as List<dynamic>)
          .map(
            (question) => QuizQuestion.fromJson(
              Map<String, dynamic>.from(question as Map),
            ),
          )
          .toList(growable: false);
      if (questions.length != questionCount) {
        throw const FormatException('The question count does not match.');
      }
      return questions;
    } on FormatException {
      throw const QuizServiceException(
        'The generated quiz was incomplete. Please generate it again.',
      );
    } on TypeError {
      throw const QuizServiceException(
        'The generated quiz response was invalid. Please try again.',
      );
    }
  }

  Map<String, dynamic>? _functionErrorBody(Object? details) {
    if (details is Map) return Map<String, dynamic>.from(details);
    if (details is String) {
      try {
        final decoded = jsonDecode(details);
        if (decoded is Map) return Map<String, dynamic>.from(decoded);
      } on Object {
        return null;
      }
    }
    return null;
  }

  Future<FunctionResponse> _invokeFunction(
    String name,
    Map<String, dynamic> body, {
    required String failureMessage,
  }) async {
    try {
      return await _client.functions.invoke(name, body: body);
    } on FunctionException catch (error) {
      throw QuizServiceException(
        error.status == 0
            ? 'Could not connect to the quiz service. Please try again.'
            : failureMessage,
      );
    }
  }

  Future<String> saveAttempt({
    required String title,
    required String sourceFile,
    required int score,
    required int totalQuestions,
    required List<QuizQuestion> questions,
    String? quizId,
  }) async {
    final token = await _requireSessionToken();
    try {
      final savedQuizId = await _client.rpc<String>(
        'save_quiz_attempt',
        params: {
          'p_session_token': token,
          'p_title': title,
          'p_score': score,
          'p_total_questions': totalQuestions,
          'p_source_file': sourceFile,
          'p_quiz_id': quizId,
          'p_questions': quizId == null
              ? questions.map((question) => question.toJson()).toList()
              : null,
        },
      );
      _invalidateRecentAttempts();
      AuthService.invalidateProfileCache(token);
      return savedQuizId;
    } on PostgrestException catch (error) {
      throw QuizServiceException(
        _databaseMessage(
          error,
          failureMessage:
              'Your quiz activity could not be saved. Please try again.',
        ),
      );
    }
  }

  @override
  Future<List<QuizActivity>> recentAttempts() async {
    final token = await _requireSessionToken();
    final key = (_client, token);
    final cached = _recentAttemptsCache[key];
    if (cached != null) {
      final completedAt = cached.completedAt;
      if (completedAt != null &&
          DateTime.now().difference(completedAt) < _recentAttemptsTtl) {
        return cached.value!;
      }
      if (completedAt == null) {
        // Another widget is already loading the same list; share that call.
        return cached.future;
      }
    }

    final future = _fetchRecentAttempts(token);
    final entry = _RecentAttemptsEntry(future);
    _recentAttemptsCache[key] = entry;
    try {
      final activities = await future;
      entry.value = activities;
      entry.completedAt = DateTime.now();
      return activities;
    } on Object {
      if (identical(_recentAttemptsCache[key], entry)) {
        _recentAttemptsCache.remove(key);
      }
      rethrow;
    }
  }

  Future<List<QuizActivity>> _fetchRecentAttempts(String token) async {
    try {
      final response = await _client.rpc<List<dynamic>>(
        'list_saved_quizzes',
        params: {'p_session_token': token},
      );
      return response
          .map(
            (activity) => QuizActivity.fromJson(
              Map<String, dynamic>.from(activity as Map),
            ),
          )
          .toList(growable: false);
    } on PostgrestException catch (error) {
      throw QuizServiceException(
        _databaseMessage(
          error,
          failureMessage:
              'Your quiz activity could not be loaded. Please try again.',
        ),
      );
    } on FormatException {
      throw const QuizServiceException(
        'Recent quiz activity could not be read.',
      );
    } on TypeError {
      throw const QuizServiceException(
        'Recent quiz activity could not be read.',
      );
    }
  }

  Future<String> _requireSessionToken() async {
    final token = await _authService.getSessionToken();
    if (token == null || token.isEmpty) {
      throw const QuizServiceException(
        'Your session has expired. Please log in again.',
      );
    }
    return token;
  }

  String _databaseMessage(
    PostgrestException error, {
    required String failureMessage,
  }) {
    if (error.message.contains('Invalid or expired session')) {
      return 'Your session has expired. Please log in again.';
    }
    return failureMessage;
  }
}

class _RecentAttemptsEntry {
  _RecentAttemptsEntry(this.future);

  final Future<List<QuizActivity>> future;
  List<QuizActivity>? value;
  DateTime? completedAt;
}

class QuizServiceException implements Exception {
  const QuizServiceException(this.message);

  final String message;

  @override
  String toString() => message;
}
