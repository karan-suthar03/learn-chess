import 'package:flutter_test/flutter_test.dart';
import 'package:learn_chess/chess/position.dart';
import 'package:learn_chess/engine/bot.dart';
import 'package:learn_chess/engine/kpk.dart';
import 'package:learn_chess/engine/search.dart';
import 'package:learn_chess/lessons/rules.dart';

bool _kpkWin(Position p) {
  final white = p.board.any(
    (x) => x != null && x.type == PieceType.pawn && x.side == Side.white,
  );
  final strong = white ? Side.white : Side.black;
  final pawn = p.board.indexWhere((x) => x != null && x.type == PieceType.pawn);
  return kpkIsWin(
    strongKing: p.kingSquare(strong)!,
    pawn: pawn,
    weakKing: p.kingSquare(strong.opposite)!,
    pawnIsWhite: white,
    strongToMove: p.turn == strong,
  );
}

bool _isKpk(Position p) =>
    p.board.where((x) => x != null).length == 3 &&
    p.board.any((x) => x != null && x.type == PieceType.pawn);

void main() {
  test('king and pawn against king table', () {
    const wins = [
      '4k3/8/4K3/4P3/8/8/8/8 w - - 0 1', // king on a key square
      '4k3/8/4K3/4P3/8/8/8/8 b - - 0 1',
      '8/8/8/8/4p3/4k3/8/4K3 b - - 0 1', // the same for Black
      '8/8/6k1/8/8/8/P7/7K w - - 0 1', // the king can't catch the pawn
      '3k4/8/3K4/8/3P4/8/8/8 w - - 0 1', // king two squares in front
    ];
    const draws = [
      '8/8/8/8/8/4k3/4P3/4K3 w - - 0 1', // defender has the opposition
      '4k3/4p3/4K3/8/8/8/8/8 b - - 0 1',
      'k7/8/8/8/8/1K6/P7/8 w - - 0 1', // rook pawn, defender in the corner
      '8/8/8/8/8/3k4/4P3/7K w - - 0 1', // the pawn falls
      '8/8/8/8/8/k7/P7/K7 w - - 0 1', // rook pawn, strong king stuck
    ];
    for (final f in wins) {
      expect(_kpkWin(Position.fromFen(f)), isTrue, reason: f);
      final s = search(Position.fromFen(f), maxDepth: 8).score;
      final strongToMove =
          Position.fromFen(f).turn ==
          (f.contains('P') ? Side.white : Side.black);
      expect(strongToMove ? s : -s, greaterThan(300), reason: f);
    }
    for (final f in draws) {
      final p = Position.fromFen(f);
      if (_isKpk(p) && p.legalMoves().isNotEmpty) {
        expect(_kpkWin(p), isFalse, reason: f);
        expect(search(p, maxDepth: 8).score.abs(), lessThan(50), reason: f);
      }
    }
  });

  test('DefenderBot converts a won king and pawn ending', () async {
    final bot = DefenderBot(
      endgameTimeLimit: const Duration(milliseconds: 250),
    );
    var p = Position.fromFen('8/8/8/4k3/8/3K4/3P4/8 w - - 0 1');
    expect(_kpkWin(p), isTrue);
    var promoted = false;
    for (var i = 0; i < 60 && !promoted; i++) {
      final m = await bot.chooseMove(p);
      promoted = m.promotion != null;
      p = p.play(m);
      if (_isKpk(p)) expect(_kpkWin(p), isTrue, reason: '${p.fen} after $m');
    }
    expect(promoted, isTrue);
  });

  test('DefenderBot holds a drawn king and pawn ending', () async {
    final bot = DefenderBot(
      endgameTimeLimit: const Duration(milliseconds: 250),
    );
    var p = Position.fromFen('8/8/8/8/4k3/8/4P3/4K3 w - - 0 1');
    expect(_kpkWin(p), isFalse);
    for (var i = 0; i < 24 && _isKpk(p); i++) {
      final m = await bot.chooseMove(p);
      p = p.play(m);
      if (_isKpk(p)) expect(_kpkWin(p), isFalse, reason: '${p.fen} after $m');
    }
  });

  test('DefenderBot playing to win keeps asking questions', () async {
    // Drawn: every move scores 0, but some leave the defender ways to slip.
    final p = Position.fromFen('8/8/8/4k3/8/4K3/4P3/8 b - - 0 1');
    final q = p.play((await DefenderBot().chooseMove(p)));
    final m = await DefenderBot().chooseMove(q);
    expect(q.isLegal(m), isTrue);
  });

  test('playout goals', () {
    // A queen the lone king takes back at once doesn't count.
    final p = Position.fromFen('8/3kP3/8/8/8/8/8/K7 w - - 0 1');
    expect(
      playoutGoalMet('promote', p, Move.parseUci('e7e8q'), Side.white),
      isFalse,
    );
    final q = Position.fromFen('8/4P3/3K4/8/8/8/8/k7 w - - 0 1');
    expect(
      playoutGoalMet('promote', q, Move.parseUci('e7e8q'), Side.white),
      isTrue,
    );
    final r = Position.fromFen('8/3kPK2/8/8/8/8/8/8 w - - 0 1');
    expect(
      playoutGoalMet('promote', r, Move.parseUci('e7e8q'), Side.white),
      isTrue,
      reason: 'defended by the king',
    );
    // "win" counts checkmate too.
    final m = Position.fromFen('k7/8/1K6/8/8/8/6p1/7Q w - - 0 1');
    expect(
      playoutGoalMet('win', m, Move.parseUci('h1a1'), Side.white),
      isFalse,
    );
    expect(playoutGoalMet('win', m, Move.parseUci('h1h8'), Side.white), isTrue);
  });

  group('drawGoalResult', () {
    final start = Position.fromFen('8/8/8/8/8/4k3/4P3/4K3 b - - 0 1');
    HoldResult judge(String fen, {int moves = 1, int max = 20}) =>
        drawGoalResult(
          start: start,
          now: Position.fromFen(fen),
          learner: Side.black,
          learnerMoves: moves,
          maxMoves: max,
        );

    test('taking the pawn holds', () {
      expect(judge('8/8/8/8/8/8/4k3/2K5 w - - 0 1'), HoldResult.held);
    });
    test('stalemate holds', () {
      expect(judge('4k3/4P3/4K3/8/8/8/8/8 b - - 0 1'), HoldResult.held);
    });
    test('a promotion that is not won back loses', () {
      expect(
        judge('2Q5/8/8/8/k7/8/8/4K3 b - - 0 1'),
        HoldResult.ongoing,
        reason: 'only judged after the learner moves',
      );
      expect(judge('2Q5/8/8/8/8/k7/8/4K3 w - - 0 1'), HoldResult.lost);
    });
    test('surviving the moves holds; checkmate loses', () {
      expect(
        judge('8/8/8/8/4k3/8/4P3/4K3 w - - 0 1', moves: 20),
        HoldResult.held,
      );
      expect(
        judge('8/8/8/8/4k3/8/4P3/4K3 w - - 0 1', moves: 5),
        HoldResult.ongoing,
      );
      expect(
        drawGoalResult(
          start: Position.fromFen('k7/8/8/8/8/8/8/K6Q b - - 0 1'),
          now: Position.fromFen('k7/1Q6/1K6/8/8/8/8/8 b - - 0 1'),
          learner: Side.black,
          learnerMoves: 3,
          maxMoves: 20,
        ),
        HoldResult.lost,
      );
    });
    test('threefold repetition holds', () {
      const fen = '8/8/8/8/4k3/8/4P3/4K3 w - - 0 1';
      final key = Position.fromFen(fen).repetitionKey;
      expect(
        drawGoalResult(
          start: start,
          now: Position.fromFen(fen),
          learner: Side.black,
          learnerMoves: 4,
          maxMoves: 20,
          seen: [key, key, key],
        ),
        HoldResult.held,
      );
    });
  });
}
