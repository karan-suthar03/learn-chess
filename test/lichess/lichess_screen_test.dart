// Widget tests for the Lichess screen, signed out and signed in, with a fake
// Lichess behind http's MockClient and a fake sign-in browser.
import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:learn_chess/app/theme.dart';
import 'package:learn_chess/lichess/lichess_auth.dart';
import 'package:learn_chess/lichess/lichess_screen.dart';
import 'package:learn_chess/online/live_game.dart';
import 'package:learn_chess/ui/widgets.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A pretend lichess.org.
class FakeLichess {
  final requests = <String>[];
  final forms = <String, Map<String, String>>{};
  final events = StreamController<List<int>>.broadcast();
  StreamController<List<int>>? seek;
  StreamController<List<int>>? challenge;
  final gameStreams = <StreamController<List<int>>>[];

  void event(Map<String, dynamic> e) => events.add(utf8.encode('${jsonEncode(e)}\n'));

  http.Client client() => MockClient.streaming((r, body) async {
        final key = '${r.method} ${r.url.path}';
        requests.add(key);
        final text = await body.bytesToString();
        if (text.isNotEmpty) forms[key] = Uri.splitQueryString(text);
        http.StreamedResponse json(Object j, [int status = 200]) =>
            http.StreamedResponse(Stream.value(utf8.encode(jsonEncode(j))), status);
        switch (key) {
          case 'POST /api/token':
            return json({'token_type': 'Bearer', 'access_token': 'lio_T', 'expires_in': 3600});
          case 'GET /api/account':
            return json({
              'id': 'karan',
              'username': 'Karan',
              'perfs': {
                'rapid': {'rating': 1432},
              },
            });
          case 'GET /api/account/playing':
            return json({'nowPlaying': []});
          case 'GET /api/stream/event':
            return http.StreamedResponse(events.stream, 200);
          case 'POST /api/board/seek':
            seek = StreamController<List<int>>();
            return http.StreamedResponse(seek!.stream, 200);
          case 'POST /api/challenge/Friend':
            challenge = StreamController<List<int>>();
            challenge!.add(utf8.encode('${jsonEncode({'id': 'out1', 'status': 'created', 'challenger': {'id': 'karan', 'name': 'Karan'}})}\n'));
            return http.StreamedResponse(challenge!.stream, 200);
          case 'GET /api/games/user/Karan':
            final g = {
              'id': 'old1',
              'rated': false,
              'variant': 'standard',
              'speed': 'rapid',
              'status': 'mate',
              'players': {
                'white': {
                  'user': {'name': 'Karan', 'id': 'karan'},
                  'rating': 1432,
                },
                'black': {
                  'user': {'name': 'Rival', 'id': 'rival'},
                  'rating': 1470,
                },
              },
              'winner': 'white',
              'opening': {'name': 'Italian Game'},
              'moves': 'e4 e5 Bc4 Nc6 Qh5 Nf6 Qxf7#',
            };
            return http.StreamedResponse(Stream.value(utf8.encode('${jsonEncode(g)}\n')), 200);
        }
        if (r.url.path.startsWith('/api/board/game/stream/')) {
          final c = StreamController<List<int>>();
          gameStreams.add(c);
          return http.StreamedResponse(c.stream, 200);
        }
        return json({'ok': true});
      });

  Future<void> close() async {
    await events.close();
    for (final c in gameStreams) {
      await c.close();
    }
  }
}

void main() {
  late FakeLichess lichess;
  final opened = <LiveGame>[];

  Future<void> show(WidgetTester tester, {AuthBrowser? browser}) async {
    tester.view.physicalSize = const Size(390, 844) * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final client = lichess.client();
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(Brightness.light),
      home: LichessScreen(
        client: client,
        auth: LichessAuth(client: client, browser: browser ?? (_, _) async => ''),
        gameScreen: (g) {
          opened.add(g);
          return Scaffold(body: Text('Game ${g.id} on ${g.serverName}'));
        },
      ),
    ));
    await settle(tester);
  }

  setUp(() {
    lichess = FakeLichess();
    opened.clear();
  });

  tearDown(() => lichess.close());

  testWidgets('signed out: explains Lichess and signs in', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await show(tester, browser: (url, scheme) async {
      expect(url.path, '/oauth');
      return 'learnchess://lichess-auth?code=liu_C&state=${url.queryParameters['state']}';
    });
    expect(find.text('Play real people on Lichess.'), findsOneWidget);
    expect(find.textContaining('sign up for free at lichess.org'), findsOneWidget);
    expect(find.byKey(const Key('lichess-username')), findsNothing);

    await tester.tap(find.byKey(const Key('lichess-sign-in')));
    await settle(tester);
    expect(lichess.requests, contains('POST /api/token'));
    expect(find.byKey(const Key('lichess-username')), findsOneWidget);
    expect(find.text('Karan'), findsOneWidget);
    expect((await SharedPreferences.getInstance()).getString('lichess.token'), 'lio_T');

    await tester.pumpWidget(const SizedBox());
    await settle(tester);
  });

  testWidgets('signed in: games, seeking, challenges and opening a game', (tester) async {
    SharedPreferences.setMockInitialValues({'lichess.token': 'lio_T', 'lichess.username': 'Karan'});
    await show(tester);

    expect(find.text('Karan'), findsOneWidget);
    expect(find.textContaining('Rapid 1432'), findsOneWidget);
    expect(lichess.requests, containsAll(['GET /api/stream/event', 'GET /api/account/playing']));

    // Recent games, ready for review.
    await tester.scrollUntilVisible(find.byKey(const Key('lichess-recent-old1')), 200, scrollable: list);
    expect(find.text('Against Rival (1470)'), findsOneWidget);
    expect(find.text('Won'), findsOneWidget);

    // Only rapid and classical presets, casual by default.
    await tester.scrollUntilVisible(find.byKey(const Key('lichess-seek')), -200, scrollable: list);
    for (final t in ['10 + 0', '10 + 5', '15 + 10', '30 + 0']) {
      expect(find.text(t), findsWidgets);
    }
    await tester.tap(find.text('15 + 10').first);
    await tester.pump();
    await tester.tap(find.byKey(const Key('lichess-seek')));
    await settle(tester);
    expect(find.byKey(const Key('lichess-seeking')), findsOneWidget);
    expect(lichess.forms['POST /api/board/seek'],
        {'rated': 'false', 'time': '15', 'increment': '10', 'variant': 'standard'});
    await tester.tap(find.byKey(const Key('lichess-stop-seek')));
    await settle(tester);
    expect(find.byKey(const Key('lichess-seeking')), findsNothing);

    // An incoming challenge, then a variant one that is left out.
    Map<String, dynamic> challenge(String id, {String variant = 'standard'}) => {
          'type': 'challenge',
          'challenge': {
            'id': id,
            'status': 'created',
            'challenger': {'id': 'friend', 'name': 'Friend', 'rating': 1390},
            'destUser': {'id': 'karan', 'name': 'Karan', 'rating': 1432},
            'variant': {'key': variant},
            'rated': false,
            'speed': 'rapid',
            'timeControl': {'type': 'clock', 'limit': 600, 'increment': 5, 'show': '10+5'},
            'color': 'white',
          },
        };
    lichess.event(challenge('ch1'));
    lichess.event(challenge('ch2', variant: 'chess960'));
    await settle(tester);
    await tester.scrollUntilVisible(find.byKey(const Key('lichess-challenge-ch1')), -200, scrollable: list);
    expect(find.text('Friend (1390) asks for a game.'), findsOneWidget);
    expect(find.textContaining('you play Black'), findsOneWidget);
    expect(find.byKey(const Key('lichess-challenge-ch2')), findsNothing);

    await tester.tap(find.text('ACCEPT'));
    await settle(tester);
    expect(lichess.requests, contains('POST /api/challenge/ch1/accept'));

    // Lichess starts the game: the game screen opens with a LichessGame.
    lichess.event({
      'type': 'gameStart',
      'game': {
        'gameId': 'newgame1',
        'fullId': 'newgame1abcd',
        'color': 'black',
        'source': 'friend',
        'variant': {'key': 'standard'},
        'speed': 'rapid',
        'rated': false,
        'opponent': {'id': 'friend', 'username': 'Friend', 'rating': 1390},
        'isMyTurn': false,
        'compat': {'board': true},
      },
    });
    await settle(tester);
    expect(find.text('Game newgame1 on Lichess'), findsOneWidget);
    expect(opened.single.mySide.name, 'Black');
    expect(lichess.requests, contains('GET /api/board/game/stream/newgame1'));

    // Back from the game, then away from the screen.
    final nav = tester.state<NavigatorState>(find.byType(Navigator));
    nav.pop();
    await settle(tester, seconds: 3);
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
  });

  testWidgets('challenging someone by username', (tester) async {
    SharedPreferences.setMockInitialValues({'lichess.token': 'lio_T', 'lichess.username': 'Karan'});
    await show(tester);
    await tester.ensureVisible(find.byKey(const Key('lichess-challenge-open')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('lichess-challenge-open')));
    await settle(tester);
    // Presses the button directly (it sits low in a long list).
    void send() => tester.widget<BigButton>(find.byKey(const Key('lichess-challenge-send'))).onPressed!();
    await tester.enterText(find.byKey(const Key('lichess-challenge-name')), 'karan');
    send();
    await settle(tester);
    expect(find.textContaining('That\'s you!'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('lichess-challenge-name')), 'Friend');
    send();
    await settle(tester);
    expect(lichess.forms['POST /api/challenge/Friend']!['keepAliveStream'], 'true');
    expect(lichess.forms['POST /api/challenge/Friend']!['clock.limit'], '600');
    expect(find.byKey(const Key('lichess-challenge-waiting')), findsOneWidget);
    expect(find.text('Waiting for Friend to answer…'), findsOneWidget);

    // They say no: a calm note, and the form is back.
    lichess.challenge!.add(utf8.encode('{"done":"declined"}\n'));
    await settle(tester);
    expect(find.byKey(const Key('lichess-challenge-waiting')), findsNothing);
    expect(find.text('Friend said no this time. You can ask someone else, or find a game.'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await settle(tester);
  });
}

final list = find.byType(Scrollable).first;

Future<void> settle(WidgetTester tester, {int seconds = 1}) async {
  for (var i = 0; i < seconds * 10; i++) {
    // Some stream endings are delivered on the real event loop.
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
    await tester.pump(const Duration(milliseconds: 100));
  }
}
