import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/user_model.dart';
import 'data_cache.dart';

class AuthException implements Exception {
  const AuthException(this.message);

  final String message;

  @override
  String toString() => message;
}

class AuthResult {
  const AuthResult({required this.user, required this.sessionToken});

  final UserModel user;
  final String sessionToken;
}

abstract interface class ProfileDataService {
  Future<Set<DateTime>> loginDates();
  Future<int> learnerPoints();
  Future<int?> weeklyRanking();
}

class AuthService implements ProfileDataService {
  AuthService({
    SupabaseClient? client,
    FlutterSecureStorage? storage,
    String sessionStorageKey = _sessionKey,
  }) : _client = client ?? Supabase.instance.client,
       _storage = storage ?? const FlutterSecureStorage(),
       _sessionStorageKey = sessionStorageKey;

  static const _sessionKey = 'custom_session_token';
  final SupabaseClient _client;
  final FlutterSecureStorage _storage;
  final String _sessionStorageKey;

  static String _cachePrefixForToken(String token) => 'auth:$token:';

  static void invalidateProfileCache(String token) {
    DataCache.invalidatePrefix(_cachePrefixForToken(token));
  }

  String _cacheKey(String token, String name) =>
      '${_cachePrefixForToken(token)}$name';

  String _cachePrefix(String token) => _cachePrefixForToken(token);

  Future<String?> getSessionToken() => _storage.read(key: _sessionStorageKey);

  Future<void> register({
    required String fullName,
    required String email,
    required String password,
    required String role,
  }) async {
    try {
      await _client.rpc<void>(
        'register_user',
        params: {
          'p_full_name': fullName.trim(),
          'p_email': email.trim().toLowerCase(),
          'p_password': password,
          'p_role': role,
        },
      );
    } on PostgrestException catch (error) {
      throw AuthException(_messageFor(error));
    } on Exception {
      throw const AuthException('Unable to connect. Please try again.');
    }
  }

  Future<AuthResult> login({required String email, required String password}) =>
      _login('login_user', {
        'p_email': email.trim().toLowerCase(),
        'p_password': password,
      });

  Future<AuthResult> loginAdmin({
    required String username,
    required String password,
  }) => _login('login_admin_user', {
    'p_username': username.trim().toLowerCase(),
    'p_password': password,
  });

  Future<AuthResult> _login(
    String functionName,
    Map<String, dynamic> params,
  ) async {
    try {
      final response = await _client.rpc<Map<String, dynamic>>(
        functionName,
        params: params,
      );
      final result = AuthResult(
        user: UserModel.fromJson(response['user'] as Map<String, dynamic>),
        sessionToken: response['session_token'] as String,
      );
      await _storage.write(key: _sessionStorageKey, value: result.sessionToken);
      return result;
    } on PostgrestException catch (error) {
      throw AuthException(_messageFor(error));
    } on AuthException {
      rethrow;
    } on Exception {
      throw const AuthException('Unable to connect. Please try again.');
    }
  }

  Future<UserModel?> restoreSession() async {
    final token = await _storage.read(key: _sessionStorageKey);
    if (token == null || token.isEmpty) return null;

    try {
      final response = await _client.rpc<Map<String, dynamic>>(
        'verify_session',
        params: {'p_session_token': token},
      );
      return UserModel.fromJson(response);
    } on PostgrestException {
      await _storage.delete(key: _sessionStorageKey);
      return null;
    } on Exception {
      rethrow;
    }
  }

  @override
  Future<Set<DateTime>> loginDates() async {
    final token = await _storage.read(key: _sessionStorageKey);
    if (token == null || token.isEmpty) {
      throw const AuthException('Please sign in again to view your streak.');
    }

    return DataCache.read<Set<DateTime>>(
      key: _cacheKey(token, 'login_dates'),
      loader: () async {
        try {
          final response = await _client.rpc<Map<String, dynamic>>(
            'get_login_activity',
            params: {'p_session_token': token},
          );
          final dates = response['login_dates'] as List<dynamic>;
          return dates.map((date) => DateTime.parse(date as String)).toSet();
        } on PostgrestException {
          throw const AuthException(
            'Unable to load your learning streak. Please try again.',
          );
        }
      },
    );
  }

  @override
  Future<int> learnerPoints() async {
    final token = await _storage.read(key: _sessionStorageKey);
    if (token == null || token.isEmpty) {
      throw const AuthException(
        'Please sign in again to view your learner points.',
      );
    }

    return DataCache.read<int>(
      key: _cacheKey(token, 'learner_points'),
      loader: () async {
        try {
          return await _client.rpc<int>(
            'get_learner_points',
            params: {'p_session_token': token},
          );
        } on PostgrestException {
          throw const AuthException(
            'Unable to load your learner points. Please try again.',
          );
        }
      },
    );
  }

  @override
  Future<int?> weeklyRanking() async {
    final token = await _storage.read(key: _sessionStorageKey);
    if (token == null || token.isEmpty) {
      throw const AuthException(
        'Please sign in again to view your weekly ranking.',
      );
    }

    return DataCache.read<int?>(
      key: _cacheKey(token, 'weekly_ranking'),
      loader: () async {
        try {
          return await _client.rpc<int?>(
            'get_my_weekly_learner_rank',
            params: {'p_session_token': token},
          );
        } on PostgrestException {
          throw const AuthException(
            'Unable to load your weekly ranking. Please try again.',
          );
        }
      },
    );
  }

  Future<void> logout() async {
    final token = await _storage.read(key: _sessionStorageKey);
    if (token != null) {
      DataCache.invalidatePrefix(_cachePrefix(token));
    }
    try {
      if (token != null && token.isNotEmpty) {
        await _client.rpc<void>(
          'logout_user',
          params: {'p_session_token': token},
        );
      }
    } finally {
      await _storage.delete(key: _sessionStorageKey);
      DataCache.clear();
    }
  }

  String _messageFor(PostgrestException error) {
    if (error.message.contains('Account deactivated')) {
      return 'Your account has been deactivated. Contact an administrator for help.';
    }
    if (error.message.contains('Invalid email or password')) {
      return 'Invalid email or password.';
    }
    if (error.message.contains('Invalid username or password')) {
      return 'Invalid username or password.';
    }
    if (error.message.contains('Email is already registered')) {
      return 'An account with this email already exists.';
    }
    if (error.message.contains('role')) {
      return 'Please choose a valid account type.';
    }
    return 'Something went wrong. Please try again.';
  }
}
