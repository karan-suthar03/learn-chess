// Tests for LichessGame: turning the Board API game stream (gameFull,
// gameState, chatLine, opponentGone) into the app's LiveGame. The JSON
// follows the shapes in the Lichess API docs.
import 'dart:async';
import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:learn_chess/chess/position.dart';
import 'package:learn_chess/lichess/lichess_api.dart';
import 'package:learn_chess/lichess/lichess_game.dart';
import 'package:learn_chess/online/live_game.dart';

Map<String, dynamic> gameFull({
  String moves = '',
  int wtime = 600000,
  int btime = 600000,
  String status = 'started',
  bool rated = false,
  Map<String, dynamic>? white,
  Map<String, dynamic>? black,
}) =>
    {
      'type': 'gameFull',
      'id': 'game1234',
      'rated': rated,
      'variant': {'key': 'standard', 'name': 'Standard', 'short': 'Std'},
      'clock': {'initial': 600000, 'increment': 5000},
      'speed': 'rapid',
      'perf': {'name': 'Rapid'},
      'createdAt': 1766400000000,
      'white': white ?? {'id': 'rival', 'name': 'Rival', 'title': null, 'rating': 1520, 'provisional': false},
      'black': black ?? {'id': 'karan', 'name': 'Karan', 'title': null, 'rating': 1480, 'provisional': true},
      'initialFen': 'startpos',
      'state': state(moves: moves, wtime: wtime, btime: btime, status: status),
    };

Map<String, dynamic> state({
  String moves = '',
  int wtime = 600000,
  int btime = 600000,
  String status = 'started',
  String? winner,
  bool wdraw = false,
  bool bdraw = false,
}) =>
    {
      'type': 'gameState',
      'moves': moves,
      'wtime': wtime,
      'btime': btime,
      'winc': 5000,
      'binc': 5000,
      'status': status,
      'winner': ?winner,
      'wdraw': wdraw,
      'bdraw': bdraw,
      'wtakeback': false,
      'btakeback': false,
    };

void main() {
  late DateTime now;
  LichessGame make({http.Client? client, bool showChat = false}) => LichessGame(
        api: LichessApi(token: 't', client: client ?? MockClient((_) async => http.Response('{"ok":true}', 200))),
        id: 'game1234',
        myUsername: 'Karan',
        connect: false,
        showOpponentChat: showChat,
        now: () => now,
      );

  setUp(() => now = DateTime(2026, 12, 23, 10));

  test('gameFull sets the players, side, moves and time control', () {
    final g = make();
    expect(g.status, LiveStatus.connecting);
    g.handleLine(gameFull(moves: 'e2e4 c7c5 g1f3'));
    expect(g.status, LiveStatus.active);
    expect(g.serverName, 'Lichess');
    expect(g.mySide, Side.black);
    expect(g.me.name, 'Karan');
    expect(g.me.ratingText, '1480?');
    expect(g.opponent.name, 'Rival');
    expect(g.opponent.rating, 1520);
    expect(g.timeControl, '10 + 5');
    expect(g.rated, isFalse);
    expect(g.moves.map((m) => m.uci), ['e2e4', 'c7c5', 'g1f3']);
    expect(g.position.turn, Side.black);
    expect(g.canAbort, isFalse);
    expect(g.canRematch, isFalse);
  });

  test('clocks count down from when the state arrived, only once both sides moved', () {
    final g = make();
    g.handleLine(gameFull(moves: 'e2e4', wtime: 600000, btime: 600000));
    expect(g.clockRunning, isNull);
    expect(g.canAbort, isTrue);
    g.handleLine(state(moves: 'e2e4 e7e5 g1f3', wtime: 590000, btime: 597000));
    expect(g.clockRunning, Side.black);
    now = now.add(const Duration(seconds: 7));
    expect(g.timeLeft(Side.black), const Duration(seconds: 590));
    expect(g.timeLeft(Side.white), const Duration(seconds: 590));
    now = now.add(const Duration(hours: 1));
    expect(g.timeLeft(Side.black), Duration.zero);
  });

  test('reads castling, also written king-takes-rook', () {
    final g = make();
    g.handleLine(gameFull(moves: 'e2e4 e7e5 g1f3 b8c6 f1c4 g8f6 e1h1'));
    expect(g.moves.last, Move(parseSquare('e1'), parseSquare('g1')));
    expect(g.position.pieceAt(parseSquare('f1'))?.type, PieceType.rook);
    g.handleLine(state(moves: 'e2e4 e7e5 g1f3 b8c6 f1c4 g8f6 e1g1 f8c5'));
    expect(g.moves, hasLength(8));
  });

  group('results', () {
    test('checkmate against me', () {
      final g = make();
      g.handleLine(gameFull(moves: 'f2f3 e7e5 g2g4'));
      g.handleLine(state(moves: 'f2f3 e7e5 g2g4 d8h4', status: 'mate', winner: 'black'));
      expect(g.status, LiveStatus.finished);
      expect(g.myScore, 1);
      expect(g.resultText, 'Checkmate. Black wins.');
      expect(g.clockRunning, isNull);
    });

    test('resign, time, draws and aborts in plain words', () {
      final g = make();
      g.handleLine(gameFull(moves: 'e2e4 e7e5'));
      g.handleLine(state(moves: 'e2e4 e7e5', status: 'resign', winner: 'black'));
      expect(g.resultText, 'White resigned. Black wins.');
      expect(g.myScore, 1);

      g.handleLine(state(moves: 'e2e4 e7e5', status: 'outoftime', winner: 'white'));
      expect(g.resultText, 'Black ran out of time. White wins.');
      expect(g.myScore, 0);

      g.handleLine(state(moves: 'e2e4 e7e5', status: 'outoftime'));
      expect(g.myScore, 0.5);
      expect(g.resultText, contains('draw'));

      g.handleLine(state(moves: 'e2e4 e7e5', status: 'draw'));
      expect(g.resultText, 'It\'s a draw.');

      g.handleLine(state(moves: 'e2e4 e7e5', status: 'stalemate'));
      expect(g.resultText, startsWith('Stalemate'));

      g.handleLine(state(moves: 'e2e4 e7e5', status: 'timeout', winner: 'black'));
      expect(g.resultText, 'White left the game. Black wins.');

      g.handleLine(state(moves: 'e2e4', status: 'aborted'));
      expect(g.status, LiveStatus.aborted);
      expect(g.myScore, isNull);

      g.handleLine(state(status: 'noStart'));
      expect(g.status, LiveStatus.aborted);
      expect(g.resultText, contains('called off'));
    });

    test('rating change from the gameFinish event', () {
      final g = make();
      g.handleLine(gameFull(moves: 'e2e4 e7e5', rated: true));
      expect(g.myRatingChange, isNull);
      g.applyFinishEvent({'gameId': 'game1234', 'ratingDiff': -6});
      expect(g.myRatingChange, -6);
    });
  });

  test('draw offers from either side', () {
    final g = make();
    g.handleLine(gameFull(moves: 'e2e4 e7e5'));
    expect(g.opponentOffersDraw, isFalse);
    g.handleLine(state(moves: 'e2e4 e7e5', wdraw: true));
    expect(g.opponentOffersDraw, isTrue);
    expect(g.iOfferDraw, isFalse);
    g.handleLine(state(moves: 'e2e4 e7e5', bdraw: true));
    expect(g.opponentOffersDraw, isFalse);
    expect(g.iOfferDraw, isTrue);
  });

  test('opponent gone: claim the win once Lichess allows it', () {
    fakeAsync((async) {
      final g = make();
      g.handleLine(gameFull(moves: 'e2e4 e7e5 g1f3'));
      g.handleLine({'type': 'opponentGone', 'gone': true, 'claimWinInSeconds': 3});
      expect(g.opponentConnected, isFalse);
      expect(g.canClaimVictory, isFalse);
      async.elapse(const Duration(seconds: 3));
      expect(g.canClaimVictory, isTrue);
      g.handleLine({'type': 'opponentGone', 'gone': false});
      expect(g.opponentConnected, isTrue);
      expect(g.canClaimVictory, isFalse);
      g.handleLine({'type': 'opponentGone', 'gone': true, 'claimWinInSeconds': 0});
      expect(g.canClaimVictory, isTrue);
      g.close();
    });
  });

  group('chat', () {
    test('opponent lines are hidden unless turned on; Lichess notes show', () {
      final g = make();
      g.handleLine(gameFull());
      g.handleLine({'type': 'chatLine', 'username': 'Rival', 'text': 'something unkind', 'room': 'player'});
      g.handleLine({'type': 'chatLine', 'username': 'lichess', 'text': 'Rival offers draw', 'room': 'player'});
      g.handleLine({'type': 'chatLine', 'username': 'someone', 'text': 'hello', 'room': 'spectator'});
      expect(g.chat.map((c) => c.text), ['Rival offers draw']);
      expect(g.chat.single.side, isNull);

      final shown = make(showChat: true);
      shown.handleLine(gameFull());
      shown.handleLine({'type': 'chatLine', 'username': 'Rival', 'text': 'gl hf', 'room': 'player'});
      expect(shown.chat.single.side, Side.white);
    });

    test('only presets are sent, and their echo is not shown twice', () async {
      final sent = <http.Request>[];
      final g = make(client: MockClient((r) async {
        sent.add(r);
        return http.Response('{"ok":true}', 200);
      }));
      g.handleLine(gameFull());
      await g.sendChat('gl');
      await g.sendChat('not-a-preset');
      expect(sent.single.url.path, '/api/board/game/game1234/chat');
      expect(sent.single.bodyFields, {'room': 'player', 'text': 'Good luck!'});
      g.handleLine({'type': 'chatLine', 'username': 'Karan', 'text': 'Good luck!', 'room': 'player'});
      expect(g.chat.map((c) => c.text), ['Good luck!']);
      expect(g.chat.single.side, Side.black);
    });
  });

  group('moves', () {
    test('a move shows at once and stays when Lichess confirms it', () async {
      final posted = <String>[];
      final done = Completer<void>();
      final g = make(client: MockClient((r) async {
        posted.add(r.url.path);
        await done.future;
        return http.Response('{"ok":true}', 200);
      }));
      g.handleLine(gameFull(moves: 'e2e4'));
      final m = Move(parseSquare('e7'), parseSquare('e5'));
      final sending = g.move(m);
      expect(g.moves, hasLength(2));
      expect(g.position.turn, Side.white);
      // A state from before the move arrives: the move stays shown.
      g.handleLine(state(moves: 'e2e4', bdraw: false));
      expect(g.moves.map((x) => x.uci), ['e2e4', 'e7e5']);
      done.complete();
      await sending;
      g.handleLine(state(moves: 'e2e4 e7e5'));
      expect(posted, ['/api/board/game/game1234/move/e7e5']);
      expect(g.moves.map((x) => x.uci), ['e2e4', 'e7e5']);
      expect(g.problem, isNull);
    });

    test('a refused move is taken back with a calm note', () async {
      final g = make(client: MockClient((r) async => http.Response('{"error":"Not your turn"}', 400)));
      g.handleLine(gameFull(moves: 'e2e4'));
      await g.move(Move(parseSquare('e7'), parseSquare('e5')));
      expect(g.moves.map((x) => x.uci), ['e2e4']);
      expect(g.position.turn, Side.black);
      expect(g.problem, contains('didn\'t take that move'));
    });

    test('moves out of turn or illegal are ignored', () async {
      var calls = 0;
      final g = make(client: MockClient((r) async {
        calls++;
        return http.Response('{"ok":true}', 200);
      }));
      g.handleLine(gameFull(moves: ''));
      await g.move(Move(parseSquare('e2'), parseSquare('e4'))); // white's move, I'm black
      g.handleLine(state(moves: 'e2e4'));
      await g.move(Move(parseSquare('e7'), parseSquare('e3'))); // illegal
      expect(calls, 0);
    });

    test('actions hit the right endpoints', () async {
      final paths = <String>[];
      final g = make(client: MockClient((r) async {
        paths.add(r.url.path);
        return http.Response('{"ok":true}', 200);
      }));
      g.handleLine(gameFull(moves: 'e2e4 e7e5'));
      await g.offerDraw();
      expect(g.iOfferDraw, isTrue);
      await g.answerDraw(false);
      await g.resign();
      await g.abort();
      await g.claimVictory();
      expect(await g.rematch(), isNull);
      expect(paths, [
        '/api/board/game/game1234/draw/yes',
        '/api/board/game/game1234/draw/no',
        '/api/board/game/game1234/resign',
        '/api/board/game/game1234/abort',
        '/api/board/game/game1234/claim-victory',
      ]);
    });
  });

  test('reconnects with a pause when the stream drops mid-game', () async {
    var connections = 0;
    final client = MockClient.streaming((r, _) async {
      connections++;
      expect(r.url.path, '/api/board/game/stream/game1234');
      final line = '${jsonEncode(gameFull(moves: connections == 1 ? 'e2e4' : 'e2e4 e7e5'))}\n';
      return http.StreamedResponse(Stream.value(utf8.encode(line)), 200);
    });
    final g = LichessGame(api: LichessApi(token: 't', client: client), id: 'game1234', myUsername: 'karan');
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(connections, 1);
    expect(g.moves, hasLength(1));
    expect(g.problem, contains('Trying again'));
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    expect(connections, 2);
    expect(g.moves, hasLength(2));
    g.close();
    await Future<void>.delayed(const Duration(milliseconds: 2500));
    expect(connections, 2);
  });
}
