// Tests for signing in with Lichess: PKCE (RFC 7636), the authorize URL, the
// token exchange, state checking, storage and signing out. The browser step
// and Lichess are both faked.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:learn_chess/lichess/lichess_api.dart';
import 'package:learn_chess/lichess/lichess_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('PKCE', () {
    test('matches the RFC 7636 appendix B example', () {
      expect(pkceChallenge('dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk'),
          'E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM');
    });

    test('verifiers are long enough and use only unreserved characters', () {
      final a = pkceVerifier(), b = pkceVerifier();
      expect(a, isNot(b));
      expect(a.length, inInclusiveRange(43, 128));
      expect(RegExp(r'^[A-Za-z0-9\-._~]+$').hasMatch(a), isTrue);
    });
  });

  group('sign in', () {
    late List<http.Request> requests;
    late Uri? opened;

    http.Client lichess({int tokenStatus = 200}) {
      requests = [];
      return MockClient((r) async {
        requests.add(r);
        if (r.url.path == '/api/token' && r.method == 'POST') {
          return http.Response(
              tokenStatus == 200
                  ? jsonEncode({'token_type': 'Bearer', 'access_token': 'lio_TOKEN', 'expires_in': 31536000})
                  : jsonEncode({'error': 'invalid_grant', 'error_description': 'bad code'}),
              tokenStatus);
        }
        if (r.url.path == '/api/token' && r.method == 'DELETE') return http.Response('', 204);
        if (r.url.path == '/api/account') {
          expect(r.headers['Authorization'], 'Bearer lio_TOKEN');
          return http.Response(jsonEncode({'id': 'karan', 'username': 'Karan'}), 200);
        }
        return http.Response('{"error":"Not found"}', 404);
      });
    }

    AuthBrowser browserReplying(String Function(Uri url) reply) => (url, scheme) async {
          opened = url;
          expect(scheme, 'learnchess');
          return reply(url);
        };

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      opened = null;
    });

    test('opens the authorize page, swaps the code, and keeps the token on this device', () async {
      final auth = LichessAuth(
        client: lichess(),
        redirectUri: Uri.parse('learnchess://lichess-auth'),
        browser: browserReplying((url) {
          final state = url.queryParameters['state'];
          return 'learnchess://lichess-auth?code=liu_CODE&state=$state';
        }),
      );
      final session = await auth.signIn();

      final q = opened!.queryParameters;
      expect(opened!.host, 'lichess.org');
      expect(opened!.path, '/oauth');
      expect(q['response_type'], 'code');
      expect(q['client_id'], 'learn-chess');
      expect(q['redirect_uri'], 'learnchess://lichess-auth');
      expect(q['code_challenge_method'], 'S256');
      expect(q['scope'], 'board:play challenge:read challenge:write');
      expect(q['state'], isNotEmpty);

      final exchange = requests.firstWhere((r) => r.url.path == '/api/token');
      final form = exchange.bodyFields;
      expect(form['grant_type'], 'authorization_code');
      expect(form['code'], 'liu_CODE');
      expect(form['redirect_uri'], 'learnchess://lichess-auth');
      expect(form['client_id'], 'learn-chess');
      expect(pkceChallenge(form['code_verifier']!), q['code_challenge']);

      expect(session.token, 'lio_TOKEN');
      expect(session.username, 'Karan');
      expect(session.expiresAt!.isAfter(DateTime.now().add(const Duration(days: 300))), isTrue);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('lichess.token'), 'lio_TOKEN');
      expect(prefs.getString('lichess.username'), 'Karan');
      expect(prefs.getKeys().every((k) => k.startsWith('lichess.')), isTrue);

      final again = await auth.load();
      expect(again!.username, 'Karan');
    });

    test('refuses an answer whose state does not match', () async {
      final auth = LichessAuth(
        client: lichess(),
        browser: browserReplying((_) => 'learnchess://lichess-auth?code=liu_CODE&state=someone-else'),
      );
      await expectLater(auth.signIn(), throwsA(isA<LichessException>()));
      expect(requests.where((r) => r.url.path == '/api/token'), isEmpty);
      expect(await auth.load(), isNull);
    });

    test('a refusal on the Lichess page counts as cancelled', () async {
      final auth = LichessAuth(
        client: lichess(),
        browser: browserReplying((url) =>
            'learnchess://lichess-auth?error=access_denied&state=${url.queryParameters['state']}'),
      );
      await expectLater(auth.signIn(), throwsA(isA<LichessSignInCancelled>()));
    });

    test('a failed token exchange reads as a message', () async {
      final auth = LichessAuth(
        client: lichess(tokenStatus: 400),
        browser: browserReplying((url) => 'learnchess://lichess-auth?code=x&state=${url.queryParameters['state']}'),
      );
      await expectLater(
          auth.signIn(),
          throwsA(isA<LichessException>()
              .having((e) => e.kind, 'kind', LichessError.invalid)
              .having((e) => e.message, 'message', contains('sign-in'))));
    });

    test('signing out revokes the token and forgets it', () async {
      SharedPreferences.setMockInitialValues({'lichess.token': 'lio_TOKEN', 'lichess.username': 'Karan', 'progress': '{}'});
      final auth = LichessAuth(client: lichess(), browser: (_, _) async => '');
      expect((await auth.load())!.token, 'lio_TOKEN');
      await auth.signOut();
      final revoke = requests.single;
      expect(revoke.method, 'DELETE');
      expect(revoke.url.path, '/api/token');
      expect(revoke.headers['Authorization'], 'Bearer lio_TOKEN');
      expect(await auth.load(), isNull);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('progress'), '{}');
    });

    test('an expired token is forgotten on load', () async {
      SharedPreferences.setMockInitialValues({
        'lichess.token': 'old',
        'lichess.username': 'Karan',
        'lichess.expiresAt': DateTime.now().subtract(const Duration(days: 1)).millisecondsSinceEpoch,
      });
      final auth = LichessAuth(client: lichess(), browser: (_, _) async => '');
      expect(await auth.load(), isNull);
    });
  });
}
