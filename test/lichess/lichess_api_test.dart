// Tests for the Lichess client: ndjson parsing, the requests it sends
// (paths, headers, form bodies) and how errors read. HTTP is mocked; these
// follow the documented API at https://lichess.org/api.
import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:learn_chess/chess/position.dart';
import 'package:learn_chess/lichess/lichess_api.dart';

Stream<List<int>> chunks(List<String> parts) => Stream.fromIterable(parts.map(utf8.encode));

void main() {
  group('ndjson', () {
    test('joins lines split across chunks and skips keep-alives', () async {
      final out = await ndjson(chunks([
        '{"type":"gameSt',
        'ate","moves":"e2e4"}\n',
        '\n',
        '\n{"type":"chatLine","text":"hi"}\n{"a"',
        ':1}',
      ])).toList();
      expect(out, [
        {'type': 'gameState', 'moves': 'e2e4'},
        {'type': 'chatLine', 'text': 'hi'},
        {'a': 1},
      ]);
    });

    test('keeps a character split between two chunks', () async {
      final bytes = utf8.encode('{"text":"Café ♞"}\n');
      final cut = bytes.length - 6; // inside the knight's three bytes
      final out = await ndjson(Stream.fromIterable([bytes.sublist(0, cut), bytes.sublist(cut)])).toList();
      expect(out.single['text'], 'Café ♞');
    });

    test('handles CRLF, blank lines only, and lines that are not objects', () async {
      final out = await ndjson(chunks(['\r\n', '  \n', '[1,2]\n', 'not json\n', '{"ok":true}\r\n'])).toList();
      expect(out, [
        {'ok': true},
      ]);
    });
  });

  group('requests', () {
    late List<http.Request> seen;
    MockClient mock(Object? Function(http.Request r) answer, {int status = 200}) {
      seen = [];
      return MockClient((r) async {
        seen.add(r);
        final body = answer(r);
        return http.Response(body is String ? body : jsonEncode(body), status,
            headers: {'content-type': 'application/json; charset=utf-8'});
      });
    }

    test('account sends the bearer token and reads ratings', () async {
      final api = LichessApi(
        token: 'lio_abc',
        client: mock((_) => {
              'id': 'karan',
              'username': 'Karan',
              'perfs': {
                'rapid': {'rating': 1432, 'rd': 80, 'prog': 12, 'games': 30},
                'classical': {'rating': 1510, 'prov': true},
              },
            }),
      );
      final a = await api.account();
      expect(seen.single.method, 'GET');
      expect(seen.single.url.toString(), 'https://lichess.org/api/account');
      expect(seen.single.headers['Authorization'], 'Bearer lio_abc');
      expect(a.username, 'Karan');
      expect(a.id, 'karan');
      expect(a.ratings, {'rapid': 1432, 'classical': 1510});
    });

    test('playing lists games in progress', () async {
      final api = LichessApi(
        token: 't',
        client: mock((_) => {
              'nowPlaying': [
                {
                  'fullId': 'abcd1234wxyz',
                  'gameId': 'abcd1234',
                  'fen': startFen,
                  'color': 'black',
                  'lastMove': '',
                  'source': 'lobby',
                  'variant': {'key': 'standard', 'name': 'Standard'},
                  'speed': 'rapid',
                  'perf': 'rapid',
                  'rated': false,
                  'hasMoved': false,
                  'opponent': {'id': 'friend', 'username': 'Friend', 'rating': 1500},
                  'isMyTurn': false,
                  'secondsLeft': 600,
                },
                {
                  'gameId': 'zzzz9999',
                  'color': 'white',
                  'variant': {'key': 'chess960'},
                  'speed': 'correspondence',
                  'opponent': {'ai': 3},
                },
              ],
            }),
      );
      final games = await api.playing();
      expect(seen.single.url.path, '/api/account/playing');
      expect(games, hasLength(2));
      expect(games[0].gameId, 'abcd1234');
      expect(games[0].color, Side.black);
      expect(games[0].opponentName, 'Friend');
      expect(games[0].opponentRating, 1500);
      expect(games[0].standard && games[0].realTime, isTrue);
      expect(games[1].standard, isFalse);
      expect(games[1].realTime, isFalse);
      expect(games[1].opponentName, 'Lichess computer, level 3');
    });

    test('board calls use the documented paths and forms', () async {
      final api = LichessApi(token: 't', client: mock((_) => {'ok': true}));
      await api.move('g1', 'e2e4');
      await api.move('g1', 'e7e8q');
      await api.resign('g1');
      await api.abort('g1');
      await api.draw('g1', true);
      await api.draw('g1', false);
      await api.claimVictory('g1');
      await api.chat('g1', 'Good luck!');
      await api.acceptChallenge('c1');
      await api.declineChallenge('c1');
      await api.cancelChallenge('c1');
      expect(seen.map((r) => '${r.method} ${r.url.path}'), [
        'POST /api/board/game/g1/move/e2e4',
        'POST /api/board/game/g1/move/e7e8q',
        'POST /api/board/game/g1/resign',
        'POST /api/board/game/g1/abort',
        'POST /api/board/game/g1/draw/yes',
        'POST /api/board/game/g1/draw/no',
        'POST /api/board/game/g1/claim-victory',
        'POST /api/board/game/g1/chat',
        'POST /api/challenge/c1/accept',
        'POST /api/challenge/c1/decline',
        'POST /api/challenge/c1/cancel',
      ]);
      final chat = seen[7];
      expect(chat.headers['content-type'], startsWith('application/x-www-form-urlencoded'));
      expect(chat.bodyFields, {'room': 'player', 'text': 'Good luck!'});
      expect(seen.every((r) => r.headers['Authorization'] == 'Bearer t'), isTrue);
    });

    test('errors read in plain words', () async {
      Future<LichessException> failWith(int status, String body) async {
        final api = LichessApi(token: 't', client: MockClient((_) async => http.Response(body, status)));
        try {
          await api.move('g', 'e2e4');
        } on LichessException catch (e) {
          return e;
        }
        throw StateError('no exception');
      }

      final unauthorized = await failWith(401, '{"error":"No such token"}');
      expect(unauthorized.kind, LichessError.unauthorized);
      expect(unauthorized.message, contains('sign in again'));

      final notFound = await failWith(404, '{"error":"Not found"}');
      expect(notFound.kind, LichessError.notFound);
      expect(notFound.message, 'Lichess couldn\'t find that.');

      final bad = await failWith(400, '{"error":"Not your turn, or game already over"}');
      expect(bad.kind, LichessError.invalid);
      expect(bad.message, 'Lichess said: Not your turn, or game already over.');

      final form = await failWith(400, '{"error":{"clock.limit":["Must be at least 0"]}}');
      expect(form.message, 'Lichess said: Must be at least 0.');

      final slow = await failWith(429, '');
      expect(slow.kind, LichessError.tooMany);

      final down = await failWith(503, '<html>');
      expect(down.kind, LichessError.server);

      final api = LichessApi(client: MockClient((_) async => throw http.ClientException('no route')));
      await expectLater(api.account(),
          throwsA(isA<LichessException>().having((e) => e.kind, 'kind', LichessError.offline)));
    });
  });

  group('streams', () {
    test('seek posts the form, keeps the request open, and closes on cancel', () async {
      final body = StreamController<List<int>>();
      late http.BaseRequest sent;
      var cancelled = false;
      body.onCancel = () => cancelled = true;
      final api = LichessApi(
        token: 't',
        client: MockClient.streaming((r, bytes) async {
          sent = r;
          final form = Uri.splitQueryString(await bytes.bytesToString());
          expect(form, {'rated': 'false', 'time': '10', 'increment': '5', 'variant': 'standard'});
          return http.StreamedResponse(body.stream, 200);
        }),
      );
      final sub = api.seek(minutes: 10, increment: 5).listen((_) {});
      await pumpEventQueue();
      expect(sent.method, 'POST');
      expect(sent.url.path, '/api/board/seek');
      expect(sent.headers['Accept'], 'application/x-ndjson');
      body.add(utf8.encode('\n\n'));
      await pumpEventQueue();
      await sub.cancel();
      expect(cancelled, isTrue);
    });

    test('a game stream yields its lines and ends when Lichess closes it', () async {
      final api = LichessApi(
        token: 't',
        client: MockClient.streaming((r, _) async {
          expect(r.url.path, '/api/board/game/stream/abc');
          return http.StreamedResponse(
              chunks(['{"type":"gameFull","id":"abc"}\n', '\n', '{"type":"gameState","moves":"e2e4"}\n']), 200);
        }),
      );
      final lines = await api.gameStream('abc').toList();
      expect(lines.map((l) => l['type']), ['gameFull', 'gameState']);
    });

    test('an error answer arrives as an error on the stream', () async {
      final api = LichessApi(
        token: 't',
        client: MockClient.streaming((r, _) async =>
            http.StreamedResponse(chunks(['{"error":"Not found"}']), 404)),
      );
      await expectLater(api.events(),
          emitsError(isA<LichessException>().having((e) => e.kind, 'kind', LichessError.notFound)));
    });

    test('challenge sends the clock, colour and keep-alive', () async {
      late Map<String, String> form;
      late Uri url;
      final api = LichessApi(
        token: 't',
        client: MockClient.streaming((r, bytes) async {
          url = r.url;
          form = Uri.splitQueryString(await bytes.bytesToString());
          return http.StreamedResponse(
              chunks(['{"id":"ch1","status":"created","challenger":{"id":"me","name":"Me"}}\n', '{"done":"accepted"}\n']),
              200);
        }),
      );
      final lines = await api
          .challenge('Some_Friend', limitSeconds: 600, incrementSeconds: 5, rated: false, color: 'white')
          .toList();
      expect(url.path, '/api/challenge/Some_Friend');
      expect(form, {
        'rated': 'false',
        'clock.limit': '600',
        'clock.increment': '5',
        'color': 'white',
        'variant': 'standard',
        'keepAliveStream': 'true',
      });
      expect(lines.last['done'], 'accepted');
    });
  });

  group('games export', () {
    Map<String, dynamic> game(String id, String moves,
            {String? winner, String variant = 'standard', String? initialFen, bool meWhite = true}) =>
        {
          'id': id,
          'rated': true,
          'variant': variant,
          'speed': 'rapid',
          'perf': 'rapid',
          'createdAt': 1766400000000,
          'lastMoveAt': 1766400900000,
          'status': winner == null ? 'draw' : 'mate',
          'players': {
            'white': meWhite
                ? {'user': {'name': 'Karan', 'id': 'karan'}, 'rating': 1450, 'ratingDiff': 7}
                : {'user': {'name': 'Rival', 'id': 'rival'}, 'rating': 1500},
            'black': meWhite
                ? {'user': {'name': 'Rival', 'id': 'rival'}, 'rating': 1500}
                : {'user': {'name': 'Karan', 'id': 'karan'}, 'rating': 1450},
          },
          'winner': ?winner,
          'initialFen': ?initialFen,
          'opening': {'eco': 'C50', 'name': 'Italian Game', 'ply': 5},
          'moves': moves,
          'clock': {'initial': 600, 'increment': 5, 'totalTime': 800},
        };

    test('asks for ndjson with moves and parses SAN, skipping what review can\'t show', () async {
      late http.BaseRequest sent;
      final lines = [
        game('g1', 'e4 e5 Bc4 Nc6 Qh5 Nf6 Qxf7#', winner: 'white'),
        game('g2', 'e4 e5', variant: 'chess960'),
        game('g3', 'e4 e5', initialFen: 'rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1'),
        game('g4', 'd4 d5 c4 e6', meWhite: false),
        game('g5', 'e4 Ke7 Qh5 Zz9'),
        game('g6', ''),
      ];
      final api = LichessApi(
        token: 't',
        client: MockClient.streaming((r, _) async {
          sent = r;
          return http.StreamedResponse(chunks([for (final l in lines) '${jsonEncode(l)}\n']), 200);
        }),
      );
      final games = await api.recentGames('Karan');
      expect(sent.url.path, '/api/games/user/Karan');
      expect(sent.url.queryParameters, {
        'max': '20',
        'moves': 'true',
        'clocks': 'false',
        'evals': 'false',
        'opening': 'true',
      });
      expect(sent.headers['Accept'], 'application/x-ndjson');
      expect(games.map((g) => g.id), ['g1', 'g4']);
      final g1 = games.first;
      expect(g1.mySide, Side.white);
      expect(g1.opponentName, 'Rival');
      expect(g1.opponentRating, 1500);
      expect(g1.myScore, 1);
      expect(g1.moves.map((m) => m.uci), ['e2e4', 'e7e5', 'f1c4', 'b8c6', 'd1h5', 'g8f6', 'h5f7']);
      expect(g1.opening, 'Italian Game');
      final g4 = games[1];
      expect(g4.mySide, Side.black);
      expect(g4.myScore, 0.5);
      expect(g4.resultWord, 'Draw');
    });
  });
}
