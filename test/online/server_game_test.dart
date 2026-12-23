// ServerGame: the game's state from server records, clocks lined up with the
// server's clock, daily deadlines, results, draw offers, presence, and moves
// shown at once and taken back when refused.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:learn_chess/chess/position.dart';
import 'package:learn_chess/online/live_game.dart';
import 'package:learn_chess/online/online_api.dart';
import 'package:learn_chess/online/server_game.dart';

import 'fixtures.dart';

/// Answers requests with whatever the test sets.
class Server {
  http.Response Function(http.Request r)? handler;
  final requests = <String>[];

  http.Client client() => MockClient((r) async {
        requests.add('${r.method} ${r.url.path}');
        final h = handler;
        if (h == null) return http.Response('{"serverNow": 0}', 200);
        return h(r);
      });
}

http.Response json(Object body, [int code = 200]) =>
    http.Response(jsonEncode(body), code, headers: {'content-type': 'application/json'});

void main() {
  late Server server;
  late DateTime local;
  late OnlineApi api;

  setUp(() {
    server = Server();
    local = DateTime.utc(2026, 12, 23, 12);
    api = OnlineApi('http://server', token: () => 't', client: server.client(), now: () => local);
  });

  ServerGame gameFrom(Map<String, dynamic> j) =>
      ServerGame(api: api, id: j['id'] as String, myUserId: 'u_me', initial: OnlineGameData.fromJson(j), connect: false);

  int serverMs([int plus = 0]) => api.serverNowMs + plus;

  test('reads the game: sides, players, moves and time control', () {
    final g = gameFrom(gameJson(meWhite: false, moves: ['e2e4', 'e7e5', 'g1f3'], rated: true));
    expect(g.serverName, 'Learn Chess');
    expect(g.mySide, Side.black);
    expect(g.me.name, 'Karan');
    expect(g.me.ratingText, '1500?');
    expect(g.opponent.name, 'Rival');
    expect(g.opponent.ratingText, '1620');
    expect(g.moves.map((m) => m.uci), ['e2e4', 'e7e5', 'g1f3']);
    expect(g.position.turn, Side.black);
    expect(g.status, LiveStatus.active);
    expect(g.timeControl, '10 + 5');
    expect(g.rated, isTrue);
    expect(g.canAbort, isFalse);
    g.close();
  });

  test('clocks count down from turnStartedAt on the server\'s clock', () {
    api.serverOffset = const Duration(seconds: 5); // the server is 5 s ahead
    final g = gameFrom(gameJson(
      moves: ['e2e4', 'e7e5'],
      whiteMs: 60000,
      blackMs: 50000,
      turnStartedAt: serverMs(-3000),
    ));
    expect(g.clockRunning, Side.white);
    expect(g.timeLeft(Side.white), const Duration(milliseconds: 57000));
    expect(g.timeLeft(Side.black), const Duration(milliseconds: 50000));
    local = local.add(const Duration(seconds: 1));
    expect(g.timeLeft(Side.white), const Duration(milliseconds: 56000));
    local = local.add(const Duration(minutes: 5));
    expect(g.timeLeft(Side.white), Duration.zero);
    g.close();
  });

  test('before both first moves no clock runs; the first-move limit shows', () {
    final g = gameFrom(gameJson(moves: ['e2e4'], turnStartedAt: serverMs(-10000), deadlineAt: serverMs(20000)));
    expect(g.clockRunning, isNull);
    expect(g.timeLeft(Side.black), const Duration(minutes: 10));
    expect(g.moveDeadline, const Duration(seconds: 20));
    expect(g.canAbort, isTrue);
    g.close();
  });

  test('daily games: no clock, days left to move', () {
    final g = gameFrom(gameJson(
      daysPerMove: 3,
      initialMs: 0,
      incrementMs: 0,
      whiteMs: 0,
      blackMs: 0,
      moves: ['e2e4', 'e7e5'],
      deadlineAt: serverMs(const Duration(days: 2, hours: 5).inMilliseconds),
    ));
    expect(g.daily, isTrue);
    expect(g.timeControl, '3 days a move');
    expect(g.timeLeft(Side.white), isNull);
    expect(g.clockRunning, isNull);
    expect(g.moveDeadline, const Duration(days: 2, hours: 5));
    expect(g.canClaimVictory, isFalse);
    g.close();
  });

  test('results, rating change and the ratings the game was played at', () {
    final g = gameFrom(gameJson(
      moves: ['f2f3', 'e7e5', 'g2g4', 'd8h4'],
      status: 'finished',
      result: '0-1',
      termination: 'checkmate',
      rated: true,
      ratingChange: {'white': -11, 'black': 6, 'whiteBefore': 1500, 'blackBefore': 1620},
    ));
    expect(g.status, LiveStatus.finished);
    expect(g.myScore, 0);
    expect(g.resultText, 'Checkmate. Black wins.');
    expect(g.myRatingChange, -11);
    expect(g.me.rating, 1500);
    expect(g.clockRunning, isNull);
    expect(g.canRematch, isTrue);
    g.close();

    final d = gameFrom(gameJson(status: 'finished', result: '1/2-1/2', termination: 'agreement', moves: ['e2e4', 'e7e5']));
    expect(d.myScore, 0.5);
    expect(d.resultText, 'Both players agreed to a draw.');
    expect(d.myRatingChange, isNull);
    d.close();

    final a = gameFrom(gameJson(status: 'aborted', termination: 'aborted'));
    expect(a.status, LiveStatus.aborted);
    expect(a.myScore, isNull);
    expect(a.resultText, contains('called off'));
    a.close();

    expect(describeServerResult('finished', '1-0', 'timeout', daily: true), 'Black didn\'t move in time. White wins.');
    expect(describeServerResult('finished', '1-0', 'abandoned'), 'Black left the game. White wins.');
    expect(describeServerResult('finished', '1/2-1/2', 'timeout'), contains('only a king'));
  });

  test('draw offers', () {
    final g = gameFrom(gameJson(moves: ['e2e4', 'e7e5'], drawOffer: 'black'));
    expect(g.opponentOffersDraw, isTrue);
    expect(g.iOfferDraw, isFalse);
    g.applyServer(OnlineGameData.fromJson(gameJson(moves: ['e2e4', 'e7e5'], drawOffer: 'white', updated: '2026-12-23 12:00:01.000Z')));
    expect(g.opponentOffersDraw, isFalse);
    expect(g.iOfferDraw, isTrue);
    g.close();
  });

  test('a move shows at once, then the server\'s answer replaces it', () async {
    final g = gameFrom(gameJson(moves: ['e2e4', 'e7e5'], whiteMs: 60000, turnStartedAt: serverMs(-2000)));
    var shown = <String>[];
    server.handler = (r) {
      shown = g.moves.map((m) => m.uci).toList();
      final body = jsonDecode(r.body) as Map<String, dynamic>;
      expect(body, {'uci': 'g1f3', 'ply': 2});
      return json({
        'game': gameJson(
            moves: ['e2e4', 'e7e5', 'g1f3'],
            whiteMs: 63000,
            turnStartedAt: serverMs(),
            updated: '2026-12-23 12:00:02.000Z'),
        'serverNow': serverMs(),
      });
    };
    final f = g.move(Move.parseUci('g1f3'));
    // Shown before the answer, with our clock stopped (plus the increment).
    expect(g.moves.last.uci, 'g1f3');
    expect(g.clockRunning, Side.black);
    expect(g.timeLeft(Side.white), const Duration(milliseconds: 63000));
    await f;
    expect(shown, ['e2e4', 'e7e5', 'g1f3']);
    expect(g.moves.length, 3);
    expect(g.problem, isNull);
    expect(server.requests.single, 'POST /api/online/games/g1/move');
    g.close();
  });

  test('a refused move is taken back with the server\'s reason', () async {
    final g = gameFrom(gameJson(moves: ['e2e4', 'e7e5']));
    server.handler = (r) => json({'status': 400, 'message': 'It\'s not your turn.'}, 400);
    final f = g.move(Move.parseUci('g1f3'));
    expect(g.moves.length, 3);
    await f;
    expect(g.moves.map((m) => m.uci), ['e2e4', 'e7e5']);
    expect(g.position.turn, Side.white);
    expect(g.problem, 'It\'s not your turn.');
    g.close();
  });

  test('a stale move (409) reads the game again', () async {
    final g = gameFrom(gameJson(meWhite: false, moves: ['e2e4']));
    server.handler = (r) {
      if (r.url.path.endsWith('/move')) return json({'status': 409, 'message': 'The game moved on.'}, 409);
      // The game was aborted meanwhile.
      return json(gameJson(meWhite: false, moves: ['e2e4'], status: 'aborted', termination: 'aborted',
          updated: '2026-12-23 12:00:05.000Z'));
    };
    await g.move(Move.parseUci('e7e5'));
    expect(server.requests, ['POST /api/online/games/g1/move', 'GET /api/collections/games/records/g1']);
    expect(g.moves.length, 1);
    expect(g.status, LiveStatus.aborted);
    expect(g.problem, contains('moved on'));
    g.close();
  });

  test('no connection: the move is taken back and the game says it is reconnecting', () async {
    final g = gameFrom(gameJson(moves: ['e2e4', 'e7e5']));
    server.handler = (r) => throw http.ClientException('offline');
    await g.move(Move.parseUci('d2d4'));
    expect(g.moves.length, 2);
    expect(g.reconnecting, isTrue);
    expect(g.problem, contains('didn\'t reach'));
    g.close();
  });

  test('older copies of the game are ignored', () {
    final g = gameFrom(gameJson(moves: ['e2e4', 'e7e5'], updated: '2026-12-23 12:00:05.000Z'));
    g.applyServer(OnlineGameData.fromJson(gameJson(moves: ['e2e4'], updated: '2026-12-23 12:00:01.000Z')));
    expect(g.moves.length, 2);
    // A realtime update without expand keeps the players.
    g.applyServer(OnlineGameData.fromJson(
        gameJson(moves: ['e2e4', 'e7e5', 'g1f3'], updated: '2026-12-23 12:00:06.000Z', expand: false)));
    expect(g.moves.length, 3);
    expect(g.opponent.name, 'Rival');
    g.close();
  });

  test('the opponent gone 30 s on their move: the win can be claimed', () async {
    final seen = DateTime.fromMillisecondsSinceEpoch(serverMs(-40000), isUtc: true).toIso8601String().replaceFirst('T', ' ');
    final g = gameFrom(gameJson(moves: ['e2e4', 'e7e5', 'g1f3'], rivalSeen: seen));
    expect(g.position.turn, Side.black);
    expect(g.opponentConnected, isFalse);
    expect(g.canClaimVictory, isTrue);
    server.handler = (r) => json({
          'game': gameJson(
              moves: ['e2e4', 'e7e5', 'g1f3'],
              status: 'finished',
              result: '1-0',
              termination: 'abandoned',
              updated: '2026-12-23 12:00:09.000Z'),
          'serverNow': serverMs(),
        });
    await g.claimVictory();
    expect(server.requests.single, 'POST /api/online/games/g1/claim');
    expect(g.myScore, 1);
    expect(g.resultText, 'Black left the game. White wins.');
    g.close();

    // Seen just now: connected, nothing to claim.
    final here = gameFrom(gameJson(
        moves: ['e2e4', 'e7e5', 'g1f3'],
        rivalSeen: DateTime.fromMillisecondsSinceEpoch(serverMs(-5000), isUtc: true).toIso8601String().replaceFirst('T', ' ')));
    expect(here.opponentConnected, isTrue);
    expect(here.canClaimVictory, isFalse);
    here.close();
  });

  test('chat lines show at once', () async {
    final g = gameFrom(gameJson(moves: ['e2e4']));
    server.handler = (r) => json({
          'game': gameJson(moves: ['e2e4'], chat: [
            {'side': 'white', 'key': 'gl', 'at': 1}
          ], updated: '2026-12-23 12:00:03.000Z'),
          'serverNow': serverMs(),
        });
    final f = g.sendChat('gl');
    expect(g.chat.single.text, 'Good luck!');
    await f;
    expect(g.chat.single.text, 'Good luck!');
    expect(g.chat.single.side, Side.white);
    g.close();
  });

  test('a rematch the opponent already asked for starts at once', () async {
    server.handler = (r) {
      if (r.url.path.startsWith('/api/collections/challenges')) {
        return json(challengeJson(id: 'c9', from: 'p_rival', fromUser: 'u_rival', to: 'p_me'));
      }
      return json({'game': gameJson(id: 'g2', meWhite: false), 'serverNow': serverMs()});
    };
    final g = gameFrom(gameJson(status: 'finished', result: '1-0', termination: 'resign', moves: ['e2e4', 'e7e5']));
    g.applyServer(OnlineGameData.fromJson(gameJson(
        status: 'finished', result: '1-0', termination: 'resign', moves: ['e2e4', 'e7e5'], rematch: 'c9',
        updated: '2026-12-23 12:00:10.000Z')));
    await Future<void>.delayed(Duration.zero);
    expect(g.opponentWantsRematch, isTrue);
    final next = await g.rematch();
    expect(next, isA<ServerGame>());
    expect(next!.id, 'g2');
    expect(next.mySide, Side.black);
    expect(g.canRematch, isFalse);
    next.close();
    g.close();
  });
}
