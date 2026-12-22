import 'package:flutter_test/flutter_test.dart';
import 'package:learn_chess/chess/position.dart';
import 'package:learn_chess/engine/search.dart';

void main() {
  test('finds mate in 1', () {
    for (final (fen, uci) in [
      ('6k1/5ppp/8/8/8/8/8/R5K1 w - - 0 1', 'a1a8'),
      ('7k/8/5K2/8/8/8/8/6Q1 w - - 0 1', 'g1g7'),
      (
        'r1bqkb1r/pppp1ppp/2n2n2/4p2Q/2B1P3/8/PPPP1PPP/RNB1K1NR w KQkq - 4 4',
        'h5f7',
      ),
    ]) {
      final r = search(Position.fromFen(fen), maxDepth: 3);
      expect(r.bestMove?.uci, uci, reason: fen);
      expect(r.mateIn, 1);
    }
  });

  test('finds mate in 2', () {
    // Two rooks: cut off the seventh rank, then mate on the eighth.
    final r = search(
      Position.fromFen('7k/8/8/8/8/8/R7/1R4K1 w - - 0 1'),
      maxDepth: 4,
    );
    expect(r.mateIn, 2);
    final p = Position.fromFen('7k/8/8/8/8/8/R7/1R4K1 w - - 0 1');
    expect(p.isLegal(r.bestMove!), isTrue);
    // Queen and king: mate in 2 found by a deeper search too.
    final r2 = search(
      Position.fromFen('7k/8/6K1/8/8/8/8/1Q6 w - - 0 1'),
      maxDepth: 5,
    );
    expect(r2.mateIn, lessThanOrEqualTo(2));
  });

  test('sees being mated', () {
    // Black to move is mated in 1 whatever it does.
    final r = search(Position.fromFen('7k/5Q2/6K1/8/8/8/8/8 b - - 0 1'));
    // Stalemate actually: no legal moves and not in check.
    expect(r.bestMove, isNull);
    expect(r.score, 0);
    final mated = search(Position.fromFen('7k/6Q1/6K1/8/8/8/8/8 b - - 0 1'));
    expect(mated.bestMove, isNull);
    expect(mated.score, -mateValue);
  });

  test('returns legal moves with scores for every root move', () {
    for (final fen in [
      startFen,
      'r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1',
      'rnbq1k1r/pp1Pbppp/2p5/8/2B5/8/PPP1NnPP/RNBQK2R w KQ - 1 8',
      '8/8/8/8/8/8/8/R7 w - - 0 1', // no kings (mini-board)
    ]) {
      final p = Position.fromFen(fen);
      final r = search(p, maxDepth: 3, exactRootScores: true);
      expect(p.isLegal(r.bestMove!), isTrue, reason: fen);
      expect(r.rootMoves.length, p.legalMoves().length);
      expect(r.rootMoves.every((x) => x.exact), isTrue);
      for (var i = 1; i < r.rootMoves.length; i++) {
        expect(r.rootMoves[i - 1].score >= r.rootMoves[i].score, isTrue);
      }
      // PV starts with the best move and is a legal line.
      var q = p;
      for (final m in r.pv) {
        expect(q.isLegal(m), isTrue);
        q = q.play(m);
      }
    }
  });

  test('wins a hanging queen and avoids losing its own', () {
    // Black queen on d5 is attacked by the e4 pawn.
    final r = search(
      Position.fromFen(
        'rnb1kbnr/ppp1pppp/8/3q4/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 3',
      ),
    );
    expect(r.bestMove?.uci, 'e4d5');
    expect(r.score, greaterThan(700));
  });

  test('respects node and time budgets', () {
    final p = Position.fromFen(
      'r1bq1rk1/pp2bppp/2n1pn2/3p4/2PP4/2N1PN2/PP1B1PPP/R2QKB1R w KQ - 0 8',
    );
    final r = search(p, maxDepth: 30, nodeLimit: 20000);
    expect(r.nodes, lessThan(25000));
    expect(r.depth, greaterThanOrEqualTo(2));
    final t = search(
      p,
      maxDepth: 30,
      nodeLimit: 100000000,
      timeLimit: const Duration(milliseconds: 150),
    );
    expect(t.elapsed.inMilliseconds, lessThan(600));
    // Depth 4 in a middlegame is quick (loose bound for slow CI machines).
    final d4 = search(p, maxDepth: 4, nodeLimit: 1000000);
    expect(d4.depth, 4);
    expect(d4.elapsed.inMilliseconds, lessThan(1500));
  });

  test('async search yields and agrees with the sync search', () async {
    final p = Position.fromFen(
      'r1bqkb1r/pppp1ppp/2n2n2/4p3/2B1P3/5N2/PPPP1PPP/RNBQK2R w KQkq - 4 4',
    );
    final a = await searchAsync(p, maxDepth: 3);
    final s = search(p, maxDepth: 3);
    expect(a.bestMove, s.bestMove);
    expect(a.score, s.score);
  });

  test('repetition in game history is a draw', () {
    // White has a bare king against king and queen. Kh1 repeats a position
    // from the game, which the search treats as a draw.
    final x = Position.fromFen('6k1/8/8/8/8/8/q7/7K b - - 10 30');
    final y = x.play(Move.parseUci('a2a3'));
    final z = y.play(Move.parseUci('h1g1'));
    final p = z.play(Move.parseUci('a3a2'));
    final withHistory = search(p, maxDepth: 4, history: [x, y, z]);
    expect(withHistory.bestMove?.uci, 'g1h1');
    expect(withHistory.score, 0);
    final without = search(p, maxDepth: 4);
    expect(without.score, lessThan(-500));
  });

  test('static evaluation is symmetric', () {
    final w = Position.fromFen(
      'r1bqkb1r/pppp1ppp/2n2n2/4p3/2B1P3/5N2/PPPP1PPP/RNBQK2R w KQkq - 4 4',
    );
    final b = Position.fromFen(
      'rnbqk2r/pppp1ppp/5n2/2b1p3/4P3/2N2N2/PPPP1PPP/R1BQKB1R b KQkq - 4 4',
    );
    expect(evaluatePosition(w), evaluatePosition(b));
  });
}
