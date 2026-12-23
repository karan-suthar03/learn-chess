// The online API client: requests, parsing the server's records, errors and
// the server clock.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:learn_chess/online/online_api.dart';

import 'fixtures.dart';

void main() {
  final seen = <String>[];
  Map<String, dynamic>? lastBody;
  String? lastAuth;

  OnlineApi apiWith(Future<http.Response> Function(http.Request r) handler,
      {String? token = 'TOKEN', DateTime Function()? now}) {
    seen.clear();
    return OnlineApi('http://server/',
        token: () => token,
        now: now,
        client: MockClient((r) async {
          seen.add('${r.method} ${r.url.path}${r.url.hasQuery ? '?${r.url.query}' : ''}');
          lastAuth = r.headers['Authorization'];
          lastBody = r.body.isEmpty ? null : jsonDecode(r.body) as Map<String, dynamic>;
          return handler(r);
        }));
  }

  http.Response json(Object body, [int code = 200]) =>
      http.Response(jsonEncode(body), code, headers: {'content-type': 'application/json'});

  test('reads me, with ratings and presence', () async {
    final api = apiWith((r) async => json({
          'player': {
            'id': 'p1',
            'username': 'Karan',
            'ratings': {
              'blitz': {'r': 1532.4, 'rd': 95.0, 'v': 0.06, 'n': 12},
              'rapid': {'r': 1500, 'rd': 350, 'v': 0.06, 'n': 0},
            },
            'seenAt': '2026-12-23 12:00:00.000Z',
            'online': true,
          },
          'serverNow': 1000,
        }));
    final me = (await api.me())!;
    expect(seen.single, 'GET /api/online/me');
    expect(lastAuth, 'TOKEN');
    expect(me.username, 'Karan');
    expect(me.rating('blitz').text, '1532');
    expect(me.rating('blitz').games, 12);
    expect(me.rating('rapid').text, '1500?');
    expect(me.rating('bullet').provisional, isTrue); // missing speeds start fresh
    expect(me.seenAt, DateTime.utc(2026, 12, 23, 12));
    expect(me.online, isTrue);
  });

  test('no player yet is null', () async {
    final api = apiWith((r) async => json({'player': null, 'serverNow': 1}));
    expect(await api.me(), isNull);
  });

  test('a game record, with players, clocks and rating change', () async {
    final api = apiWith((r) async => json(gameJson(
          moves: ['e2e4', 'e7e5'],
          status: 'finished',
          result: '1-0',
          termination: 'resign',
          rated: true,
          ratingChange: {'white': 9, 'black': -9, 'whiteBefore': 1500, 'blackBefore': 1620},
          chat: [
            {'side': 'black', 'key': 'gg', 'at': 5}
          ],
          whiteMs: 590000,
          blackMs: 595000,
        )));
    final g = await api.game('g1');
    expect(seen.single, 'GET /api/collections/games/records/g1?expand=white,black');
    expect(g.white!.username, 'Karan');
    expect(g.black!.rating('rapid').text, '1620');
    expect(g.moves, ['e2e4', 'e7e5']);
    expect(g.sideOf('u_me'), 'white');
    expect(g.sideOf('nobody'), isNull);
    expect(g.toMove, 'white');
    expect(g.whiteMs, 590000);
    expect(g.ratingChange!.white, 9);
    expect(g.ratingChange!.blackBefore, 1620);
    expect(g.chat.single.key, 'gg');
    expect(g.active, isFalse);
  });

  test('moves and actions post the right bodies', () async {
    final api = apiWith((r) async => json({'game': gameJson(moves: ['e2e4']), 'serverNow': 1}));
    await api.move('g1', 'e2e4', 0);
    expect(seen.last, 'POST /api/online/games/g1/move');
    expect(lastBody, {'uci': 'e2e4', 'ply': 0});
    await api.draw('g1', false);
    expect(lastBody, {'accept': false});
    await api.chat('g1', 'gl');
    expect(lastBody, {'key': 'gl'});
    for (final (call, path) in [
      (api.resign, 'resign'),
      (api.abort, 'abort'),
      (api.claim, 'claim'),
    ]) {
      await call('g1');
      expect(seen.last, 'POST /api/online/games/g1/$path');
    }
  });

  test('seek answers', () async {
    var n = 0;
    final api = apiWith((r) async {
      n++;
      if (n == 1) return json({'status': 'waiting', 'serverNow': 1});
      return json({'status': 'matched', 'game': gameJson(), 'serverNow': 2});
    });
    final w = await api.seek(initialMs: 600000, incrementMs: 5000, rated: false);
    expect(w.status, 'waiting');
    expect(w.game, isNull);
    expect(lastBody, {'initialMs': 600000, 'incrementMs': 5000, 'rated': false});
    final m = await api.seekStatus();
    expect(m.status, 'matched');
    expect(m.game!.id, 'g1');
    expect(seen.last, 'GET /api/online/seek');
  });

  test('games list with paging and myTurn', () async {
    final api = apiWith((r) async => json({
          'games': [gameJson(myTurn: true), gameJson(id: 'g2', myTurn: false)],
          'serverNow': 1,
        }));
    final list = await api.games(status: 'finished', before: 12345);
    expect(seen.single, 'GET /api/online/games?status=finished&before=12345');
    expect(list.map((g) => g.id), ['g1', 'g2']);
    expect(list.first.myTurn, isTrue);
    expect(list.last.myTurn, isFalse);
  });

  test('challenges: daily, link and records list', () async {
    final api = apiWith((r) async {
      if (r.method == 'GET') return json({'items': [challengeJson(), challengeJson(id: 'c2', status: 'open')]});
      return json({'challenge': challengeJson(from: 'p_me', fromUser: 'u_me', to: '', toUser: '', daysPerMove: 3)});
    });
    final c = await api.challenge(daysPerMove: 3, color: 'black');
    expect(lastBody, {'initialMs': 0, 'incrementMs': 0, 'rated': false, 'color': 'black', 'daysPerMove': 3});
    expect(c.isLink, isTrue);
    expect(c.daily, isTrue);
    await api.challenge(to: ' Rival ', initialMs: 300000, incrementMs: 3000);
    expect(lastBody!['to'], 'Rival');
    expect(lastBody!.containsKey('daysPerMove'), isFalse);
    final open = await api.openChallenges();
    expect(open.first.from!.username, 'Rival');
    expect(seen.last, startsWith('GET /api/collections/challenges/records?filter='));
  });

  test('friends', () async {
    final api = apiWith((r) async =>
        r.method == 'GET' ? json({'items': [friendJson()]}) : json({'friend': friendJson(status: 'pending')}));
    final list = await api.friends();
    expect(list.single.other('u_me')!.username, 'Rival');
    expect(list.single.other('u_rival')!.username, 'Karan');
    final f = await api.addFriend('Rival');
    expect(f.accepted, isFalse);
    expect(lastBody, {'username': 'Rival'});
  });

  test('errors carry the server\'s words', () async {
    Future<ApiException> failWith(int code, Object body) async {
      final api = apiWith((r) async => json(body, code));
      try {
        await api.move('g1', 'e2e4', 0);
      } on ApiException catch (e) {
        return e;
      }
      throw StateError('no error');
    }

    var e = await failWith(400, {'status': 400, 'message': 'That move isn\'t allowed in this position.', 'data': {}});
    expect(e.kind, ApiError.invalid);
    expect(e.message, 'That move isn\'t allowed in this position.');
    e = await failWith(409, {'status': 409, 'message': 'The game moved on. Refresh and try again.'});
    expect(e.kind, ApiError.conflict);
    expect(e.status, 409);
    e = await failWith(401, {'status': 401, 'message': 'The request requires valid record authorization token.'});
    expect(e.kind, ApiError.loggedOut);
    e = await failWith(404, {'status': 404, 'message': 'The requested resource wasn\'t found.'});
    expect(e.kind, ApiError.invalid);
    expect(e.message, contains('couldn\'t find'));
    e = await failWith(404, {'status': 404, 'message': 'Nobody is called Bob.'});
    expect(e.message, 'Nobody is called Bob.');
    e = await failWith(500, {'status': 500, 'message': 'boom'});
    expect(e.kind, ApiError.server);
    e = await failWith(429, {});
    expect(e.kind, ApiError.tooMany);
  });

  test('no connection and no session', () async {
    final api = apiWith((r) async => throw http.ClientException('down'));
    await expectLater(api.ping(), throwsA(isA<ApiException>().having((e) => e.kind, 'kind', ApiError.offline)));
    final none = apiWith((r) async => json({}), token: null);
    await expectLater(none.ping(), throwsA(isA<ApiException>().having((e) => e.kind, 'kind', ApiError.loggedOut)));
    expect(seen, isEmpty);
  });

  test('lines its clock up with serverNow', () async {
    var local = DateTime.fromMillisecondsSinceEpoch(1000000);
    final api = apiWith((r) async {
      // The server is 5 s ahead; the answer takes 200 ms.
      final at = local.millisecondsSinceEpoch + 100 + 5000;
      local = local.add(const Duration(milliseconds: 200));
      return json({'serverNow': at});
    }, now: () => local);
    await api.ping();
    expect(api.serverOffset, const Duration(seconds: 5));
    expect(api.serverNowMs, local.millisecondsSinceEpoch + 5000);
  });
}
