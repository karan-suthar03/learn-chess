// Plays an online game between two accounts on a real server. Skipped
// unless LEARN_CHESS_SERVER is set, for example:
//
//   (cd server && go build -o /tmp/lcs . && /tmp/lcs serve --http 127.0.0.1:8090 --dir /tmp/lcs-data) &
//   LEARN_CHESS_SERVER=http://127.0.0.1:8090 flutter test test/online/online_integration_test.dart
//
// Logins are rate limited on the server (2 every 3 seconds), so the test
// waits between sign-ups.

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:learn_chess/chess/position.dart';
import 'package:learn_chess/online/live_game.dart';
import 'package:learn_chess/online/online_api.dart';
import 'package:learn_chess/online/realtime.dart';
import 'package:learn_chess/online/server_game.dart';
import 'package:learn_chess/sync/api.dart';

final url = Platform.environment['LEARN_CHESS_SERVER'];

Future<void> until(bool Function() ok, {Duration timeout = const Duration(seconds: 10)}) async {
  final end = DateTime.now().add(timeout);
  while (!ok()) {
    if (DateTime.now().isAfter(end)) throw TimeoutException('condition not met');
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
}

void main() {
  test('two accounts pair up, play, resign and see ratings change', () async {
    final stamp = DateTime.now().microsecondsSinceEpoch;
    const password = 'a good password';
    final accounts = ChessApi(url!, client: http.Client());

    final a = await accounts.signUp('it-a-$stamp@example.test', password);
    await Future<void>.delayed(const Duration(milliseconds: 3200));
    final b = await accounts.signUp('it-b-$stamp@example.test', password);

    final apiA = OnlineApi(url!, token: () => a.token);
    final apiB = OnlineApi(url!, token: () => b.token);
    final realtimeA = Realtime.http(url!, token: () => a.token);
    addTearDown(() async {
      realtimeA.dispose();
      for (final s in [a, b]) {
        try {
          await accounts.deleteAccount(s);
        } catch (_) {}
      }
    });

    // Profiles.
    expect(await apiA.me(), isNull);
    final short = (stamp % 100000000).toString();
    final meA = await apiA.setUsername('ita$short');
    final meB = await apiB.setUsername('itb$short');
    expect(meA.username, 'ita$short');
    expect(meA.rating('rapid').provisional, isTrue);
    expect(apiA.serverOffset.inSeconds.abs(), lessThan(5));
    await expectLater(
        apiB.setUsername('ita$short'), throwsA(isA<ApiException>().having((e) => e.message, 'message', contains('taken'))));

    // Seek and match: 10 + 5, rated.
    final first = await apiA.seek(initialMs: 600000, incrementMs: 5000, rated: true);
    expect(first.status, 'waiting');
    final second = await apiB.seek(initialMs: 600000, incrementMs: 5000, rated: true);
    expect(second.status, 'matched');
    final data = second.game!;
    expect(data.speed, 'rapid');
    expect(data.white?.username, isNotNull);
    expect((await apiA.seekStatus()).status, 'matched');

    // A follows the game through ServerGame and realtime; B plays by API.
    final game = ServerGame(api: apiA, realtime: realtimeA, id: data.id, myUserId: a.userId, initial: data);
    addTearDown(game.close);
    await until(() => realtimeA.state.value == RealtimeState.live);
    final aWhite = game.mySide == Side.white;
    expect(game.status, LiveStatus.active);
    expect(game.canAbort, isTrue);
    expect(game.timeControl, '10 + 5');

    Future<void> aMoves(String uci) async {
      await game.move(Move.parseUci(uci));
      expect(game.problem, isNull);
    }

    var ply = 0;
    Future<void> bMoves(String uci) async {
      await apiB.move(data.id, uci, ply);
      // Arrives over realtime.
      await until(() => game.moves.length == ply + 1);
    }

    final line = ['e2e4', 'e7e5', 'g1f3', 'b8c6'];
    for (final uci in line) {
      final whiteToMove = ply.isEven;
      if (whiteToMove == aWhite) {
        await aMoves(uci);
      } else {
        await bMoves(uci);
      }
      ply++;
    }
    expect(game.moves.map((m) => m.uci), line);
    expect(game.canAbort, isFalse);
    expect(game.clockRunning, Side.white);
    final whiteLeft = game.timeLeft(Side.white)!;
    expect(whiteLeft, lessThanOrEqualTo(const Duration(minutes: 10, seconds: 5)));
    expect(whiteLeft, greaterThan(const Duration(minutes: 9)));

    // A refused move rolls back: a stale ply.
    await expectLater(apiB.move(data.id, 'a7a6', 1), throwsA(isA<ApiException>().having((e) => e.status, 'status', 409)));

    // Chat and a draw offer that is declined.
    await game.sendChat('gl');
    expect(game.chat.single.text, 'Good luck!');
    await apiB.draw(data.id, true);
    await until(() => game.opponentOffersDraw);
    await game.answerDraw(false);
    expect(game.opponentOffersDraw, isFalse);

    // B resigns.
    await apiB.resign(data.id);
    await until(() => game.status == LiveStatus.finished);
    expect(game.myScore, 1);
    expect(game.resultText, contains('resigned'));
    expect(game.myRatingChange, isNotNull);
    expect(game.myRatingChange, greaterThan(0));
    expect(game.canRematch, isTrue);

    // The games list and ratings agree.
    final finished = await apiA.games(status: 'finished');
    expect(finished.first.id, data.id);
    expect(finished.first.white?.username, isNotNull);
    final after = await apiA.me();
    final rapid = after!.rating('rapid');
    expect(rapid.games, 1);
    expect(rapid.value, 1500 + game.myRatingChange!);

    // Rematch: A asks, B accepts by asking too.
    final waiting = game.rematch();
    await until(() => game.iWantRematch);
    final r = await apiB.rematch(data.id);
    expect(r.game, isNotNull);
    final next = await waiting.timeout(const Duration(seconds: 10));
    expect(next, isNotNull);
    expect(next!.id, r.game!.id);
    expect(next.mySide, game.mySide.opposite);
    next.close();
    await apiA.abort(r.game!.id);

    // A daily game from a link, accepted by B.
    final link = await apiA.challenge(daysPerMove: 3, color: 'white');
    expect(link.isLink, isTrue);
    expect((await apiB.getChallenge(link.id)).open, isTrue);
    final daily = await apiB.acceptChallenge(link.id);
    expect(daily.daily, isTrue);
    final dailyGame = ServerGame(api: apiA, id: daily.id, myUserId: a.userId, initial: daily, connect: false);
    expect(dailyGame.daily, isTrue);
    expect(dailyGame.timeLeft(Side.white), isNull);
    expect(dailyGame.moveDeadline!.inHours, inInclusiveRange(71, 72));
    expect((await apiA.games(status: 'active')).first.myTurn, isTrue);
    dailyGame.close();

    // Friends.
    final f = await apiA.addFriend(meB.username);
    expect(f.accepted, isFalse);
    final g = await apiB.acceptFriend(f.id);
    expect(g.accepted, isTrue);
    expect((await apiA.friends()).single.other(a.userId)?.username, meB.username);
    expect((await apiA.leaderboard('rapid')), isA<List<OnlinePlayer>>());
  }, skip: url == null ? 'Set LEARN_CHESS_SERVER to run against a server' : null, timeout: const Timeout(Duration(minutes: 2)));
}
