// A small client for the Learn Chess server (PocketBase, see server/).
//
// Only the handful of calls the app needs: sign up, log in, refresh a
// session, ask for a password reset, delete an account, and read and save the
// account's one progress record.

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

/// The server address, set at build time:
/// `flutter build web --dart-define=SYNC_URL=https://chess-api.example.com`.
/// Empty means accounts are off and the app works on this device only.
const syncUrl = String.fromEnvironment('SYNC_URL');

/// Why a call failed, in words the learner can act on.
class ApiException implements Exception {
  ApiException(this.kind, this.message, {this.status});

  final ApiError kind;
  final String message;
  final int? status;

  @override
  String toString() => 'ApiException($kind, $status): $message';
}

enum ApiError {
  /// No connection, or the server didn't answer.
  offline,

  /// The session ended; log in again.
  loggedOut,

  /// Wrong email or password.
  badLogin,

  /// Something in the form needs fixing ([ApiException.message] says what).
  invalid,

  /// Another device saved first; merge and try again.
  conflict,

  /// Too many tries in a short time.
  tooMany,

  /// Anything else.
  server,
}

/// A logged-in session.
class Session {
  const Session({required this.token, required this.userId, required this.email});

  final String token;
  final String userId;
  final String email;

  Map<String, dynamic> toJson() => {'token': token, 'id': userId, 'email': email};

  static Session? fromJson(Object? j) {
    if (j is! Map) return null;
    final token = j['token'], id = j['id'], email = j['email'];
    if (token is! String || id is! String || email is! String) return null;
    return Session(token: token, userId: id, email: email);
  }
}

/// The account's saved progress and its version number.
class RemoteProgress {
  const RemoteProgress({required this.id, required this.rev, required this.data});

  final String id;
  final int rev;
  final Map<String, dynamic> data;
}

class ChessApi {
  ChessApi(String baseUrl, {http.Client? client, this.timeout = const Duration(seconds: 20)})
      : _base = baseUrl.endsWith('/') ? baseUrl.substring(0, baseUrl.length - 1) : baseUrl,
        _client = client ?? http.Client();

  final String _base;
  final http.Client _client;
  final Duration timeout;

  static const _users = '/api/collections/users';
  static const _progress = '/api/collections/progress/records';

  // Accounts ------------------------------------------------------------------

  Future<Session> signUp(String email, String password) async {
    await _send('POST', '$_users/records',
        body: {'email': email, 'password': password, 'passwordConfirm': password},
        signUp: true);
    return logIn(email, password);
  }

  Future<Session> logIn(String email, String password) async {
    final j = await _send('POST', '$_users/auth-with-password',
        body: {'identity': email, 'password': password}, login: true);
    return _session(j, email);
  }

  /// A fresh token for a session that is still valid.
  Future<Session> refresh(Session s) async {
    final j = await _send('POST', '$_users/auth-refresh', token: s.token);
    return _session(j, s.email);
  }

  /// Sends a reset link, if the server can send email. The answer is the same
  /// whether or not the address has an account.
  Future<void> requestPasswordReset(String email) =>
      _send('POST', '$_users/request-password-reset', body: {'email': email});

  /// Deletes the account and, with it, its saved progress.
  Future<void> deleteAccount(Session s) =>
      _send('DELETE', '$_users/records/${s.userId}', token: s.token);

  // Progress ------------------------------------------------------------------

  Future<RemoteProgress?> fetchProgress(Session s) async {
    final filter = Uri.encodeQueryComponent("user='${s.userId}'");
    final j = await _send('GET', '$_progress?filter=$filter&perPage=1', token: s.token);
    final items = j['items'];
    if (items is! List || items.isEmpty) return null;
    return _remote(items.first as Map);
  }

  /// Saves progress for the first time.
  Future<RemoteProgress> createProgress(Session s, Map<String, dynamic> data) async {
    final j = await _send('POST', _progress,
        token: s.token, body: {'user': s.userId, 'rev': 1, 'data': data});
    return _remote(j);
  }

  /// Replaces the saved progress. Fails with [ApiError.conflict] when another
  /// device saved since [current] was read.
  Future<RemoteProgress> updateProgress(
      Session s, RemoteProgress current, Map<String, dynamic> data) async {
    final j = await _send('PATCH', '$_progress/${current.id}',
        token: s.token, body: {'rev': current.rev + 1, 'data': data});
    return _remote(j);
  }

  void close() => _client.close();

  // Plumbing ------------------------------------------------------------------

  Session _session(Map<String, dynamic> j, String email) {
    final token = j['token'];
    final record = j['record'];
    if (token is! String || record is! Map || record['id'] is! String) {
      throw ApiException(ApiError.server, 'The server sent an answer the app doesn\'t understand.');
    }
    final e = record['email'];
    return Session(token: token, userId: record['id'] as String, email: e is String && e.isNotEmpty ? e : email);
  }

  RemoteProgress _remote(Map j) {
    final data = j['data'];
    return RemoteProgress(
      id: j['id'] as String,
      rev: (j['rev'] as num?)?.toInt() ?? 1,
      data: data is Map ? data.map((k, v) => MapEntry('$k', v)) : <String, dynamic>{},
    );
  }

  Future<Map<String, dynamic>> _send(
    String method,
    String path, {
    String? token,
    Map<String, dynamic>? body,
    bool login = false,
    bool signUp = false,
  }) async {
    final req = http.Request(method, Uri.parse('$_base$path'));
    req.headers['Accept'] = 'application/json';
    if (token != null) req.headers['Authorization'] = token;
    if (body != null) {
      req.headers['Content-Type'] = 'application/json';
      req.body = jsonEncode(body);
    }
    http.Response res;
    try {
      res = await http.Response.fromStream(await _client.send(req).timeout(timeout));
    } on TimeoutException {
      throw ApiException(ApiError.offline, 'The server took too long to answer. Try again in a moment.');
    } catch (_) {
      throw ApiException(ApiError.offline, 'Can\'t reach the server. Check your connection and try again.');
    }
    Map<String, dynamic> j = {};
    if (res.body.isNotEmpty) {
      try {
        final d = jsonDecode(res.body);
        if (d is Map) j = d.map((k, v) => MapEntry('$k', v));
      } catch (_) {}
    }
    final code = res.statusCode;
    if (code >= 200 && code < 300) return j;
    throw _error(code, j, login: login, signUp: signUp, hadToken: token != null);
  }

  ApiException _error(int code, Map<String, dynamic> j,
      {required bool login, required bool signUp, required bool hadToken}) {
    if (code == 429) {
      return ApiException(ApiError.tooMany, 'Too many tries in a short time. Wait a moment and try again.',
          status: code);
    }
    if (code == 409) {
      return ApiException(ApiError.conflict, 'Your progress changed on another device.', status: code);
    }
    if (login && code == 400) {
      return ApiException(ApiError.badLogin, 'That email and password don\'t match.', status: code);
    }
    if (hadToken && code == 401) {
      return ApiException(ApiError.loggedOut, 'Please log in again.', status: code);
    }
    if (code == 400) {
      final data = j['data'];
      if (data is Map) {
        final email = data['email'];
        if (email is Map) {
          if (email['code'] == 'validation_not_unique') {
            return ApiException(ApiError.invalid,
                'There\'s already an account with that email. Try logging in instead.', status: code);
          }
          return ApiException(ApiError.invalid, 'That email doesn\'t look right.', status: code);
        }
        if (data['password'] is Map) {
          return ApiException(ApiError.invalid, 'Use a password of at least 8 characters.', status: code);
        }
      }
      if (signUp) {
        return ApiException(ApiError.invalid, 'Check your email and password and try again.', status: code);
      }
    }
    if (code >= 500) {
      return ApiException(ApiError.server, 'The server had a problem. Try again in a moment.', status: code);
    }
    return ApiException(ApiError.server, 'Something went wrong (error $code). Try again in a moment.',
        status: code);
  }
}
