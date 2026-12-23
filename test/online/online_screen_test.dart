// The online page: without a server, logged out, picking a username, and the
// main view (games, challenges, links, friends, ratings, quick game).

import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:learn_chess/app/app_scope.dart';
import 'package:learn_chess/app/sound.dart';
import 'package:learn_chess/app/theme.dart';
import 'package:learn_chess/lessons/model.dart';
import 'package:learn_chess/online/live_game.dart';
import 'package:learn_chess/online/online_api.dart';
import 'package:learn_chess/online/online_local.dart';
import 'package:learn_chess/online/online_screen.dart';
import 'package:learn_chess/progress/progress.dart';
import 'package:learn_chess/sync/api.dart';
import 'package:learn_chess/sync/sync_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../sync/fake_server.dart';
import 'fixtures.dart';

/// A pretend Learn Chess server for the online routes.
class FakeOnline {
  Map<String, dynamic>? me;
  final requests = <String>[];
  final bodies = <String, Map<String, dynamic>>{};
  List<Map<String, dynamic>> active = [];
  List<Map<String, dynamic>> finished = [];
  List<Map<String, dynamic>> challenges = [];
  List<Map<String, dynamic>> friends = [];
  int seeks = 0;

  /// The seek matches on this try (1-based), or never.
  int? matchOn;

  http.Client client() => MockClient((r) async {
        final key = '${r.method} ${r.url.path}';
        requests.add(key);
        if (r.body.isNotEmpty) bodies[key] = jsonDecode(r.body) as Map<String, dynamic>;
        http.Response ok(Map<String, dynamic> j) =>
            http.Response(jsonEncode({...j, 'serverNow': DateTime.utc(2026, 12, 23, 12).millisecondsSinceEpoch}), 200);
        http.Response bad(int code, String msg) => http.Response(jsonEncode({'status': code, 'message': msg}), code);
        switch (key) {
          case 'GET /api/online/me':
            return ok({'player': me});
          case 'POST /api/online/profile':
            final name = bodies[key]!['username'] as String;
            if (name == 'taken') return bad(400, 'That username is taken. Try another one.');
            me = playerJson('p_me', name, user: 'u_me');
            return ok({'player': me});
          case 'POST /api/online/ping':
            return ok({});
          case 'GET /api/online/games':
            final status = r.url.queryParameters['status'];
            return ok({'games': status == 'active' ? active : finished});
          case 'GET /api/collections/challenges/records':
            return http.Response(jsonEncode({'items': challenges}), 200);
          case 'GET /api/collections/friends/records':
            return http.Response(jsonEncode({'items': friends}), 200);
          case 'POST /api/online/seek':
            seeks++;
            if (matchOn != null && seeks >= matchOn!) return ok({'status': 'matched', 'game': gameJson(id: 'gm')});
            return ok({'status': 'waiting'});
          case 'DELETE /api/online/seek':
            return ok({});
          case 'POST /api/online/challenges':
            final b = bodies[key]!;
            final to = b['to'] as String?;
            return ok({
              'challenge': challengeJson(
                  id: 'out1',
                  from: 'p_me',
                  fromUser: 'u_me',
                  to: to == null ? '' : 'p_rival',
                  toUser: to == null ? '' : 'u_rival',
                  daysPerMove: (b['daysPerMove'] as int?) ?? 0),
            });
          case 'POST /api/online/friends':
            return ok({'friend': friendJson(id: 'f9', status: 'pending')});
        }
        if (key.startsWith('POST /api/online/challenges/') && key.endsWith('/accept')) {
          return ok({'game': gameJson(id: 'g5')});
        }
        if (key.startsWith('GET /api/collections/challenges/records/')) {
          final id = r.url.pathSegments.last;
          if (id == 'missing1') return bad(404, 'The requested resource wasn\'t found.');
          return http.Response(jsonEncode(challengeJson(id: id, to: '', toUser: '')), 200);
        }
        return bad(404, 'Not here.');
      });
}

Widget scoped(Widget child, {SyncService? sync}) => AppScope(
      course: Course(const []),
      progress: Progress(),
      sounds: Sounds(),
      sync: sync,
      child: MaterialApp(theme: buildTheme(Brightness.light), home: child),
    );

/// Lets answers arrive and pages move (spinners never settle).
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void pop(WidgetTester tester) => tester.state<NavigatorState>(find.byType(Navigator).last).pop();

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    OnlineLocal.instance.reset();
  });

  void phone(WidgetTester tester) {
    tester.view.physicalSize = const Size(430, 1600) * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
  }

  testWidgets('without a server: says why and still offers Lichess', (tester) async {
    phone(tester);
    await tester.pumpWidget(scoped(OnlineScreen(lichessScreen: () => const Scaffold(body: Text('LICHESS')))));
    await tester.pump();
    expect(find.textContaining('needs the app\'s server'), findsOneWidget);
    await tester.tap(find.byKey(const Key('online-lichess')));
    await settle(tester);
    expect(find.text('LICHESS'), findsOneWidget);
  });

  testWidgets('logged out: explains and opens the account screen', (tester) async {
    phone(tester);
    final sync = SyncService(api: ChessApi('http://server', client: FakeServer().client()), progress: Progress());
    await tester.pumpWidget(scoped(const OnlineScreen(), sync: sync));
    await tester.pump();
    expect(find.text('Log in to play people on Learn Chess.'), findsOneWidget);
    expect(find.byKey(const Key('online-lichess')), findsOneWidget);
    await tester.tap(find.byKey(const Key('online-log-in')));
    await settle(tester);
    expect(find.text('Create account'), findsWidgets);
  });

  testWidgets('picking a username', (tester) async {
    phone(tester);
    final server = FakeOnline();
    final api = OnlineApi('http://server', token: () => 't', client: server.client());
    await tester.pumpWidget(scoped(OnlineScreen(api: api, userId: 'u_me')));
    await settle(tester);
    expect(find.text('Pick a name for online games.'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('online-username')), 'ab');
    await tester.tap(find.byKey(const Key('online-username-save')));
    await settle(tester);
    expect(find.text('A username has 3 to 20 letters, digits, _ or -.'), findsOneWidget);
    expect(server.requests.where((r) => r.contains('profile')), isEmpty);

    await tester.enterText(find.byKey(const Key('online-username')), 'taken');
    await tester.tap(find.byKey(const Key('online-username-save')));
    await settle(tester);
    expect(find.text('That username is taken. Try another one.'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('online-username')), 'Karan');
    await tester.tap(find.byKey(const Key('online-username-save')));
    await settle(tester);
    expect(find.byKey(const Key('online-me')), findsOneWidget);
    expect(find.text('Karan'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the main view: games, challenges, friends, ratings and history', (tester) async {
    phone(tester);
    final server = FakeOnline()
      ..me = playerJson('p_me', 'Karan', user: 'u_me', rapid: 1532, rd: 90, n: 14)
      ..active = [
        gameJson(id: 'gd', daysPerMove: 2, initialMs: 0, incrementMs: 0, myTurn: true, moves: ['e2e4', 'e7e5'],
            deadlineAt: DateTime.utc(2026, 12, 25, 12).millisecondsSinceEpoch),
        gameJson(id: 'gl', myTurn: false, moves: ['e2e4']),
      ]
      ..finished = [
        gameJson(id: 'gf', status: 'finished', result: '1-0', termination: 'resign', moves: ['e2e4', 'e7e5'], rated: true),
        gameJson(id: 'ga', status: 'aborted', termination: 'aborted'),
      ]
      ..challenges = [
        challengeJson(id: 'cin', color: 'white'),
        challengeJson(id: 'cout', from: 'p_me', fromUser: 'u_me', to: '', toUser: '', daysPerMove: 3),
      ]
      ..friends = [
        friendJson(id: 'f1', rivalSeen: '2026-12-23 11:59:50.000Z'),
        friendJson(id: 'f2', status: 'pending', requestedBy: 'u_rival'),
      ];
    final api = OnlineApi('http://server', token: () => 't', client: server.client());
    final opened = <String>[];
    await tester.pumpWidget(scoped(OnlineScreen(
      api: api,
      userId: 'u_me',
      gameScreen: (LiveGame g) {
        opened.add(g.id);
        return Scaffold(body: Text('GAME ${g.id}'));
      },
    )));
    await settle(tester);

    expect(find.text('Your turn'), findsOneWidget);
    expect(find.text('Your move · 2 days left'), findsOneWidget);
    expect(find.text('Games in progress'), findsOneWidget);
    expect(find.text('Their move · 10 + 5'), findsOneWidget);
    expect(find.text('Rival (1500?) asks for a game.'), findsOneWidget);
    expect(find.text('10 + 5 · casual · you play Black'), findsOneWidget);
    expect(find.text('Waiting for a friend to open your link…'), findsOneWidget);
    expect(find.text('Code: cout'), findsOneWidget);
    expect(find.text('https://learn-chess.karansuthar.me/?challenge=cout'), findsOneWidget);
    expect(find.text('Online now'), findsOneWidget);
    expect(find.text('Wants to be friends'), findsOneWidget);
    expect(find.byKey(const Key('online-rating-rapid')), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const Key('online-rating-rapid'))).data, '1532');
    expect(tester.widget<Text>(find.byKey(const Key('online-rating-blitz'))).data, '1500?');
    expect(find.text('Won'), findsOneWidget);
    expect(find.text('Called off'), findsOneWidget);

    // Accepting the challenge opens the game.
    await tester.tap(find.byKey(const Key('online-accept-cin')));
    await settle(tester);
    expect(find.text('GAME g5'), findsOneWidget);
    pop(tester);
    await settle(tester);

    // Opening a game in progress.
    await tester.tap(find.byKey(const Key('online-game-gd')));
    await settle(tester);
    expect(opened, ['g5', 'gd']);
    pop(tester);
    await settle(tester);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('sending challenges, a link, a code and a friend request', (tester) async {
    phone(tester);
    final server = FakeOnline()..me = playerJson('p_me', 'Karan', user: 'u_me');
    final api = OnlineApi('http://server', token: () => 't', client: server.client());
    await tester.pumpWidget(scoped(OnlineScreen(api: api, userId: 'u_me')));
    await settle(tester);

    // A daily game by link: no name.
    await tester.tap(find.text('Daily game'));
    await settle(tester);
    await tester.tap(find.byKey(const Key('online-form-days-5')));
    await settle(tester);
    await tester.ensureVisible(find.byKey(const Key('online-form-send')));
    await tester.tap(find.byKey(const Key('online-form-send')));
    await settle(tester);
    expect(server.bodies['POST /api/online/challenges'],
        {'initialMs': 0, 'incrementMs': 0, 'rated': false, 'color': 'random', 'daysPerMove': 5});
    expect(find.text('Code: out1'), findsOneWidget);

    // A live game by name.
    await tester.tap(find.text('Live game'));
    await settle(tester);
    await tester.enterText(find.byKey(const Key('online-challenge-name')), 'Rival');
    await tester.tap(find.byKey(const Key('online-form-preset-5 + 3')));
    await settle(tester);
    await tester.ensureVisible(find.byKey(const Key('online-form-send')));
    await tester.tap(find.byKey(const Key('online-form-send')));
    await settle(tester);
    expect(server.bodies['POST /api/online/challenges'],
        {'to': 'Rival', 'initialMs': 300000, 'incrementMs': 3000, 'rated': false, 'color': 'random'});

    // A pasted link opens the challenge.
    await tester.enterText(find.byKey(const Key('online-code')), 'https://learn-chess.karansuthar.me/?challenge=abc12345');
    await tester.tap(find.byKey(const Key('online-code-open')));
    await settle(tester);
    expect(server.requests, contains('GET /api/collections/challenges/records/abc12345'));
    expect(find.text('A friend sent you a game'), findsOneWidget);

    // A code that doesn't exist.
    await tester.enterText(find.byKey(const Key('online-code')), 'missing1');
    await tester.tap(find.byKey(const Key('online-code-open')));
    await settle(tester);
    expect(find.textContaining('no challenge with that code'), findsOneWidget);

    // A friend request.
    await tester.enterText(find.byKey(const Key('online-friend-name')), 'Rival');
    await tester.ensureVisible(find.byKey(const Key('online-friend-add')));
    await tester.tap(find.byKey(const Key('online-friend-add')));
    await settle(tester);
    expect(server.bodies['POST /api/online/friends'], {'username': 'Rival'});
    expect(find.text('Asked, waiting for a yes'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('quick game: searching, a gentle note, then a match', (tester) async {
    phone(tester);
    final server = FakeOnline()
      ..me = playerJson('p_me', 'Karan', user: 'u_me')
      ..matchOn = 4;
    final api = OnlineApi('http://server', token: () => 't', client: server.client());
    await tester.pumpWidget(scoped(OnlineScreen(
      api: api,
      userId: 'u_me',
      seekEvery: const Duration(seconds: 10),
      seekPatience: const Duration(seconds: 25),
      gameScreen: (LiveGame g) => Scaffold(body: Text('GAME ${g.id}')),
    )));
    await settle(tester);

    // Default: 10 + 5, casual.
    final chip = tester.widget<ChoiceChip>(find.byKey(const Key('online-preset-10 + 5')));
    expect(chip.selected, isTrue);
    await tester.tap(find.byKey(const Key('online-seek')));
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const Key('online-seeking')), findsOneWidget);
    expect(server.bodies['POST /api/online/seek'], {'initialMs': 600000, 'incrementMs': 5000, 'rated': false});

    // Renewed every 10 s; after the patience time, a gentle note.
    await tester.pump(const Duration(seconds: 10));
    await tester.pump();
    expect(server.seeks, 2);
    await tester.pump(const Duration(seconds: 16));
    await tester.pump();
    expect(find.byKey(const Key('online-seek-note')), findsOneWidget);
    await tester.tap(find.byKey(const Key('online-keep-waiting')));
    await tester.pump();
    expect(find.byKey(const Key('online-seek-note')), findsNothing);

    // Matched on the fourth try: the game opens.
    await tester.pump(const Duration(seconds: 10));
    await settle(tester);
    expect(server.seeks, 4);
    expect(find.text('GAME gm'), findsOneWidget);
    pop(tester);
    await settle(tester);
    expect(find.byKey(const Key('online-seeking')), findsNothing);

    // Stopping a search tells the server.
    server.matchOn = null;
    await tester.tap(find.byKey(const Key('online-seek')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('online-stop-seek')));
    await tester.pump();
    expect(server.requests.last, 'DELETE /api/online/seek');
    await tester.pumpWidget(const SizedBox());
  });

  test('readChallengeCode', () {
    expect(readChallengeCode('abc12345'), 'abc12345');
    expect(readChallengeCode(' https://learn-chess.karansuthar.me/?challenge=k3j4h5g6f7d8s9a '), 'k3j4h5g6f7d8s9a');
    expect(readChallengeCode('Play me! https://x.y/?challenge=abcdef1'), 'abcdef1');
    expect(readChallengeCode('not a code!'), isNull);
    expect(readChallengeCode(''), isNull);
  });

  // Keep the clipboard quiet in tests.
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async => null);
  });
}
