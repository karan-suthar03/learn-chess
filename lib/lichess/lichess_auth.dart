// Signing in with Lichess: OAuth 2 with PKCE (RFC 7636, S256).
//
// Lichess needs no app registration, so the client id is just a name. The
// browser part (opening lichess.org/oauth and catching the redirect) goes
// through flutter_web_auth_2 and can be swapped out in tests.
//
// The token and username are kept in this device's shared preferences under
// "lichess."; they are never part of the progress that syncs to an account.

import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'lichess_api.dart';

const lichessClientId = 'learn-chess';
const lichessScopes = ['board:play', 'challenge:read', 'challenge:write'];
const lichessCallbackScheme = 'learnchess';

/// Opens [authorizeUrl] in a browser and completes with the URL Lichess
/// redirected to (which carries `code` and `state`).
typedef AuthBrowser = Future<String> Function(Uri authorizeUrl, String callbackScheme);

/// The user closed the sign-in page without finishing. Not an error to show.
class LichessSignInCancelled implements Exception {
  const LichessSignInCancelled();
}

/// A signed-in Lichess session on this device.
class LichessSession {
  const LichessSession({required this.token, required this.username, this.expiresAt});

  final String token;
  final String username;
  final DateTime? expiresAt;
}

/// A random PKCE code verifier: 64 random bytes, base64url without padding
/// (86 characters, inside the 43 to 128 that RFC 7636 allows).
String pkceVerifier([Random? random]) {
  final r = random ?? Random.secure();
  return _b64(List<int>.generate(64, (_) => r.nextInt(256)));
}

/// The S256 code challenge for [verifier].
String pkceChallenge(String verifier) => _b64(sha256.convert(ascii.encode(verifier)).bytes);

String _b64(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');

/// Where Lichess sends the browser back to.
Uri defaultRedirectUri() {
  if (kIsWeb) return Uri.base.resolve('lichess-auth.html');
  return Uri.parse('$lichessCallbackScheme://lichess-auth');
}

Future<String> _platformBrowser(Uri url, String scheme) async {
  try {
    return await FlutterWebAuth2.authenticate(
      url: url.toString(),
      callbackUrlScheme: scheme,
      options: const FlutterWebAuth2Options(timeout: 5 * 60),
    );
  } on PlatformException catch (e) {
    if (e.code == 'CANCELED' || e.code == 'CANCELLED') throw const LichessSignInCancelled();
    rethrow;
  }
}

class LichessAuth {
  LichessAuth({
    http.Client? client,
    AuthBrowser? browser,
    Uri? redirectUri,
    Uri? baseUrl,
    this.random,
  })  : _client = client ?? http.Client(),
        _browser = browser ?? _platformBrowser,
        _redirect = redirectUri,
        baseUrl = baseUrl ?? Uri.parse('https://lichess.org');

  static const _tokenKey = 'lichess.token';
  static const _userKey = 'lichess.username';
  static const _expiresKey = 'lichess.expiresAt';

  final http.Client _client;
  final AuthBrowser _browser;
  final Uri? _redirect;
  final Uri baseUrl;

  /// Randomness for the verifier and state (a secure source by default).
  final Random? random;

  http.Client get client => _client;

  Uri get redirectUri => _redirect ?? defaultRedirectUri();

  /// The authorize page for a given challenge and state.
  Uri authorizeUrl({required String challenge, required String state}) => baseUrl.replace(
        path: '/oauth',
        queryParameters: {
          'response_type': 'code',
          'client_id': lichessClientId,
          'redirect_uri': redirectUri.toString(),
          'code_challenge_method': 'S256',
          'code_challenge': challenge,
          'scope': lichessScopes.join(' '),
          'state': state,
        },
      );

  /// The session saved on this device, if it hasn't expired.
  Future<LichessSession?> load() async {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString(_tokenKey);
    final user = prefs.getString(_userKey);
    if (token == null || token.isEmpty || user == null || user.isEmpty) return null;
    final exp = prefs.getInt(_expiresKey);
    final expiresAt = exp == null ? null : DateTime.fromMillisecondsSinceEpoch(exp);
    if (expiresAt != null && expiresAt.isBefore(DateTime.now())) {
      await _forget(prefs);
      return null;
    }
    return LichessSession(token: token, username: user, expiresAt: expiresAt);
  }

  /// Runs the whole sign-in: the browser page, the token exchange and a look
  /// at the account for the username. Throws [LichessSignInCancelled] when
  /// the page was closed, or [LichessException] with a readable message.
  Future<LichessSession> signIn() async {
    final verifier = pkceVerifier(random);
    final state = pkceVerifier(random).substring(0, 24);
    final url = authorizeUrl(challenge: pkceChallenge(verifier), state: state);

    final String result;
    try {
      result = await _browser(url, lichessCallbackScheme);
    } on LichessSignInCancelled {
      rethrow;
    } on PlatformException catch (e) {
      throw LichessException(LichessError.invalid,
          'The sign-in page couldn\'t open (${e.message ?? e.code}). Please try again.');
    } catch (_) {
      throw const LichessSignInCancelled();
    }
    final back = Uri.parse(result);
    final params = {...back.queryParameters};
    if (back.fragment.contains('=')) {
      // Some browsers hand back the parameters after a "#".
      params.addAll(Uri.splitQueryString(back.fragment));
    }
    if (params['error'] == 'access_denied') throw const LichessSignInCancelled();
    if (params['error'] != null) {
      throw LichessException(LichessError.invalid,
          'Lichess didn\'t finish the sign-in (${params['error_description'] ?? params['error']}).');
    }
    if (params['state'] != state) {
      throw LichessException(LichessError.invalid,
          'The sign-in answer didn\'t match. Please try signing in again.');
    }
    final code = params['code'];
    if (code == null || code.isEmpty) {
      throw LichessException(LichessError.invalid, 'Lichess didn\'t send a sign-in code. Please try again.');
    }

    final token = await _exchange(code, verifier);
    final api = LichessApi(client: _client, token: token.$1, baseUrl: baseUrl);
    final account = await api.account();
    final session = LichessSession(
      token: token.$1,
      username: account.username,
      expiresAt: token.$2 == null ? null : DateTime.now().add(Duration(seconds: token.$2!)),
    );
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_tokenKey, session.token);
    await prefs.setString(_userKey, session.username);
    if (session.expiresAt != null) {
      await prefs.setInt(_expiresKey, session.expiresAt!.millisecondsSinceEpoch);
    } else {
      await prefs.remove(_expiresKey);
    }
    return session;
  }

  Future<(String, int?)> _exchange(String code, String verifier) async {
    final http.Response res;
    try {
      res = await _client.post(
        baseUrl.replace(path: '/api/token'),
        headers: {'Accept': 'application/json'},
        body: {
          'grant_type': 'authorization_code',
          'code': code,
          'code_verifier': verifier,
          'redirect_uri': redirectUri.toString(),
          'client_id': lichessClientId,
        },
      ).timeout(const Duration(seconds: 20));
    } on Exception {
      throw LichessException(LichessError.offline, 'Couldn\'t reach Lichess. Check your connection and try again.');
    }
    if (res.statusCode == 400 || res.statusCode == 401) {
      throw LichessException(LichessError.invalid,
          'Lichess didn\'t accept the sign-in. Please try signing in again.',
          status: res.statusCode);
    }
    if (res.statusCode != 200) throw LichessApi.errorFor(res.statusCode, res.body);
    final j = jsonDecode(res.body);
    final token = j is Map ? j['access_token'] : null;
    if (token is! String || token.isEmpty) {
      throw LichessException(LichessError.server, 'Lichess didn\'t send a sign-in token. Please try again.');
    }
    final expires = j['expires_in'];
    return (token, expires is num ? expires.round() : null);
  }

  /// Revokes the token at Lichess (best effort) and forgets it here.
  Future<void> signOut() async {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString(_tokenKey);
    if (token != null) {
      try {
        await _client.delete(baseUrl.replace(path: '/api/token'),
            headers: {'Authorization': 'Bearer $token'}).timeout(const Duration(seconds: 10));
      } catch (_) {
        // Forget it here anyway; the token ends on its own in time.
      }
    }
    await _forget(prefs);
  }

  Future<void> _forget(SharedPreferences prefs) async {
    await prefs.remove(_tokenKey);
    await prefs.remove(_userKey);
    await prefs.remove(_expiresKey);
  }
}
