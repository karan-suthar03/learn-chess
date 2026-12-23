// Engine checks for the stage 4 endgame units (s4u05-s4u08): pawn endings,
// the Lucena position, the Philidor defence and bishop endings.
//
// - findMove: king and pawn against king is checked exactly with the table
//   (the solutions keep the result, every other move spoils it). Everything
//   else: every solution is the engine's best move or within 40 centipawns
//   of it, and every other move is at least 150 centipawns worse.
// - quiz / tapSquare: the claims named in [_claims] are checked.
// - playout: every playout is played through against the defender bot, with
//   the textbook first moves where the method matters (Rd1+ and Rd4 in the
//   Lucena, Rb6 in the Philidor) and the engine as the learner after that.
//   Goals "promote" must be reached in maxMoves; goal "draw" must never be
//   judged lost.
// - The engine changes made for these units (wrong-coloured bishop draws,
//   no quiescence delta pruning for the worse side with few pieces) are
//   checked directly.

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:learn_chess/chess/position.dart';
import 'package:learn_chess/engine/bot.dart';
import 'package:learn_chess/engine/kpk.dart';
import 'package:learn_chess/engine/search.dart';
import 'package:learn_chess/lessons/model.dart';
import 'package:learn_chess/lessons/rules.dart';

const _files = [
  'assets/course/stage4/u05_pawn_endings.json',
  'assets/course/stage4/u06_lucena.json',
  'assets/course/stage4/u07_philidor.json',
  'assets/course/stage4/u08_bishop_endings.json',
];

/// Claims checked for quizzes and tapSquare exercises:
/// - 'keySquares': the tapped squares are key squares of the only pawn;
/// - 'protectedPassed': the tapped squares are exactly the protected passed
///   pawns of the side to move;
/// - 'reachable': a piece of the side to move can move to each square;
/// - 'bishop': each square holds a bishop;
/// - `choices:m1,m2,...`: the quiz choices as moves (in choice order); the
///   right choice is the engine's best of them by at least 100 centipawns.
const Map<String, String> _claims = {
  's4u05-l1-e3': 'keySquares',
  's4u05-l2-e6': 'protectedPassed',
  's4u05-l4-e4': 'choices:h5h4,d6e6,d6d7',
  's4u07-l1-e3': 'reachable',
  's4u07-l4-e3': 'reachable',
  's4u08-l3-e2': 'bishop',
  's4u08-l5-e3': 'bishop',
};

/// Textbook first learner moves for playouts (played while legal; the
/// engine takes over after them).
const Map<String, List<String>> _scripts = {
  '1K1k4/1P6/8/8/8/8/r7/2R5 w - - 0 1': ['c1d1', 'd1d4'],
  '4k1K1/6P1/8/8/8/8/7r/5R2 w - - 0 1': ['f1e1', 'e1e4'],
  '4k3/7R/8/3KP3/8/8/8/1r6 b - - 0 1': ['b1b6'],
  '3k4/R7/8/3PK3/8/8/8/6r1 b - - 0 1': ['g1g6'],
  '4k3/7R/1r2P3/3K4/8/8/8/8 b - - 0 1': ['b6b1'],
  '8/8/3k4/1p5p/1P1K4/8/7P/8 w - - 0 1': ['h2h4'],
  '8/8/3k3p/6p1/P2K4/6P1/8/8 w - - 0 1': ['g3g4'],
};

final Map<String, Exercise> _all = {};

void main() {
  for (final f in _files) {
    final unit = Unit.fromJson(
      jsonDecode(File(f).readAsStringSync()) as Map<String, dynamic>,
    );
    for (final l in unit.lessons) {
      for (final e in l.exercises) {
        _all[e.id] = e;
      }
    }
  }

  test('every claim names an exercise', () {
    for (final id in _claims.keys) {
      expect(_all.containsKey(id), isTrue, reason: id);
    }
  });

  test('every position is legal', () {
    for (final e in _all.values) {
      final fen = e.fen;
      if (fen == null) continue;
      final p = Position.fromFen(fen);
      final wk = p.kingSquare(Side.white), bk = p.kingSquare(Side.black);
      if (wk == null || bk == null) continue;
      expect(_cheb(wk, bk), greaterThan(1), reason: '${e.id}: kings touch');
      expect(
        p.inCheck(p.turn.opposite),
        isFalse,
        reason: '${e.id}: the side not to move is in check',
      );
      for (var sq = 0; sq < 64; sq++) {
        final pc = p.pieceAt(sq);
        if (pc != null && pc.type == PieceType.pawn) {
          expect(
            rankOf(sq),
            inInclusiveRange(1, 6),
            reason: '${e.id}: pawn on the first or last row',
          );
        }
      }
    }
  });

  // Same position and goal: check and play it once.
  final seenFind = <String>{};
  final seenPlay = <String>{};
  for (final e in _all.values) {
    switch (e.type) {
      case ExerciseType.findMove:
        if (seenFind.add('${e.fen}|${e.solutions.join(',')}')) {
          test('${e.id} findMove', () => _checkFindMove(e));
        }
      case ExerciseType.playout:
        if (seenPlay.add('${e.fen}|${e.goal}')) {
          test(
            '${e.id} playout played through',
            () => _simulatePlayout(e),
            timeout: const Timeout(Duration(seconds: 60)),
          );
        }
      case ExerciseType.quiz:
      case ExerciseType.tapSquare:
        final claim = _claims[e.id];
        if (claim != null) test('${e.id} $claim', () => _checkClaim(e, claim));
      default:
        break;
    }
  }

  group('engine knowledge', () {
    test('wrong-coloured bishop with the king in the corner is a draw', () {
      for (final fen in [
        '7k/8/8/5K1P/8/3B4/8/8 w - - 0 1',
        '8/6k1/8/5K1P/8/3B4/8/8 w - - 0 1',
        '1k6/8/8/P2K4/8/4B3/8/8 w - - 0 1',
      ]) {
        final p = Position.fromFen(fen);
        expect(evaluatePosition(p), 0, reason: fen);
        final r = search(p, maxDepth: 10, nodeLimit: 300000);
        expect(r.score.abs(), lessThan(50), reason: fen);
      }
    });

    test('the right bishop, or a king outside the corner, still wins', () {
      for (final fen in [
        '7k/8/8/5K1P/8/4B3/8/8 w - - 0 1', // dark bishop controls h8
        '8/8/3k4/5K1P/8/3B4/8/8 w - - 0 1', // king too far from h8
      ]) {
        final p = Position.fromFen(fen);
        expect(evaluatePosition(p), greaterThan(300), reason: fen);
      }
    });

    test('search stays consistent in a corner fortress', () {
      // Before the fix, delta pruning in quiescence skipped the capture
      // that leaves too little material and scored this as a White win.
      final p = Position.fromFen('7k/7P/6B1/7K/8/8/8/8 w - - 0 1');
      for (var d = 6; d <= 9; d++) {
        final r = search(p, maxDepth: d, nodeLimit: 400000);
        expect(r.score.abs(), lessThan(50), reason: 'depth $d: ${r.score}');
      }
    });
  });
}

// ---------------------------------------------------------------------------

int _cheb(int a, int b) =>
    math.max((fileOf(a) - fileOf(b)).abs(), (rankOf(a) - rankOf(b)).abs());

int _pieces(Position p) => p.board.where((x) => x != null).length;

/// Result after [m] for king and pawn against king: true if the pawn's
/// side wins.
bool _kpkWinAfter(Position p, Move m) {
  final after = p.play(m);
  if (after.isStalemate || after.hasInsufficientMaterial) return false;
  if (!isKpk(after)) {
    return m.promotion != null && !after.legalMoves().any((x) => x.to == m.to);
  }
  return kpkWinner(after) != null;
}

String _describe(Position p, SearchResult r) =>
    r.rootMoves.map((x) => '${p.san(x.move)}:${x.score}').join(' ');

final Map<String, SearchResult> _cache = {};

/// Pawn endings need a deep search (zugzwang decides them); endings with
/// pieces are searched less deeply.
SearchResult _analyse(Position p) => _cache.putIfAbsent(p.fen, () {
  final pawnsOnly = p.board.every(
    (x) => x == null || x.type == PieceType.pawn || x.type == PieceType.king,
  );
  return search(
    p,
    maxDepth: pawnsOnly ? 18 : (_pieces(p) <= 5 ? 12 : 10),
    nodeLimit: pawnsOnly ? 1500000 : 700000,
    exactRootScores: true,
  );
});

void _checkFindMove(Exercise e) {
  final p = Position.fromFen(e.fen!);
  final sols = e.solutions.map(Move.parseUci).toList();
  expect(sols, isNotEmpty, reason: e.id);
  if (isKpk(p)) {
    final before = kpkWinner(p) != null;
    for (final m in p.legalMoves()) {
      final good = _kpkWinAfter(p, m) == before;
      expect(
        good,
        sols.contains(m),
        reason: '${e.id}: ${p.san(m)} ${good ? 'keeps' : 'spoils'} the result',
      );
    }
    return;
  }
  final r = _analyse(p);
  expect(r.depth, greaterThanOrEqualTo(5), reason: '${e.id}: too shallow');
  _expectClearlyBest(p, r, sols, e.id);
}

void _expectClearlyBest(
  Position p,
  SearchResult r,
  List<Move> sols,
  String id,
) {
  final best = r.score;
  var worstSol = 1 << 30;
  for (final m in sols) {
    final s = r.scoreOf(m);
    expect(s, isNotNull, reason: '$id: ${m.uci} not legal');
    final ok =
        s! >= best - 40 ||
        (isMateScore(s) && isMateScore(best) && s > 0);
    expect(
      ok,
      isTrue,
      reason: '$id: ${p.san(m)} ($s) is not best: ${_describe(p, r)}',
    );
    worstSol = math.min(worstSol, s);
  }
  for (final x in r.rootMoves) {
    if (sols.contains(x.move)) continue;
    final clearlyWorse =
        x.score <= worstSol - 150 ||
        (isMateScore(worstSol) && worstSol > 0 && !isMateScore(x.score));
    expect(
      clearlyWorse,
      isTrue,
      reason:
          '$id: ${p.san(x.move)} (${x.score}) is about as good: '
          '${_describe(p, r)}',
    );
  }
}

void _checkClaim(Exercise e, String claim) {
  final p = Position.fromFen(e.fen!);
  final squares = e.squares.map(parseSquare).toSet();
  switch (claim) {
    case 'keySquares':
      _checkKeySquares(e, p);
    case 'protectedPassed':
      final found = <int>{};
      for (var s = 0; s < 64; s++) {
        final pc = p.pieceAt(s);
        if (pc == null || pc.type != PieceType.pawn || pc.side != p.turn) {
          continue;
        }
        if (_isPassed(p, s) && _isGuardedByPawn(p, s)) found.add(s);
      }
      expect(found, squares, reason: '${e.id}: ${found.map(squareName)}');
    case 'reachable':
      for (final s in squares) {
        expect(
          p.legalMoves().any((m) => m.to == s),
          isTrue,
          reason: '${e.id}: nothing can move to ${squareName(s)}',
        );
      }
    case 'bishop':
      for (final s in squares) {
        expect(p.pieceAt(s)?.type, PieceType.bishop, reason: e.id);
      }
    default:
      if (claim.startsWith('choices:')) {
        final moves = claim.substring(8).split(',').map(Move.parseUci).toList();
        expect(moves.length, e.choices.length, reason: e.id);
        final r = _analyse(p);
        final right = r.scoreOf(moves[e.answer!])!;
        expect(right, greaterThanOrEqualTo(r.score - 40), reason: e.id);
        for (var i = 0; i < moves.length; i++) {
          if (i == e.answer) continue;
          expect(
            r.scoreOf(moves[i])!,
            lessThanOrEqualTo(right - 100),
            reason: '${e.id}: ${_describe(p, r)}',
          );
        }
      } else {
        fail('unknown claim $claim');
      }
  }
}

bool _isPassed(Position p, int s) {
  final side = p.pieceAt(s)!.side;
  final dir = side == Side.white ? 1 : -1;
  for (var r = rankOf(s) + dir; r >= 0 && r < 8; r += dir) {
    for (var f = fileOf(s) - 1; f <= fileOf(s) + 1; f++) {
      if (f < 0 || f > 7) continue;
      final pc = p.pieceAt(r * 8 + f);
      if (pc != null && pc.type == PieceType.pawn && pc.side != side) {
        return false;
      }
    }
  }
  return true;
}

bool _isGuardedByPawn(Position p, int s) {
  final side = p.pieceAt(s)!.side;
  final r = rankOf(s) - (side == Side.white ? 1 : -1);
  for (final f in [fileOf(s) - 1, fileOf(s) + 1]) {
    if (f < 0 || f > 7 || r < 0 || r > 7) continue;
    final pc = p.pieceAt(r * 8 + f);
    if (pc != null && pc.type == PieceType.pawn && pc.side == side) {
      return true;
    }
  }
  return false;
}

/// A key square: with the attacking king there, the pawn's side wins for
/// every placement of the defending king that can't simply take the pawn,
/// with the defender to move.
Set<int> _keySquaresOf(int pawn, Side strong) {
  final keys = <int>{};
  for (var k = 0; k < 64; k++) {
    if (k == pawn) continue;
    var all = true, any = false;
    for (var d = 0; d < 64 && all; d++) {
      if (d == k || d == pawn || _cheb(d, k) < 2 || _cheb(d, pawn) < 2) {
        continue;
      }
      final dir = strong == Side.white ? 1 : -1;
      if (rankOf(d) == rankOf(pawn) + dir &&
          (fileOf(d) - fileOf(pawn)).abs() == 1) {
        continue;
      }
      any = true;
      if (!kpkIsWin(
        strongKing: k,
        pawn: pawn,
        weakKing: d,
        pawnIsWhite: strong == Side.white,
        strongToMove: false,
      )) {
        all = false;
      }
    }
    if (all && any) keys.add(k);
  }
  return keys;
}

void _checkKeySquares(Exercise e, Position p) {
  final pawn = p.board.indexWhere((x) => x != null && x.type == PieceType.pawn);
  final keys = _keySquaresOf(pawn, p.board[pawn]!.side);
  final claimed = e.squares.map(parseSquare).toSet();
  for (final s in claimed) {
    expect(
      keys.contains(s),
      isTrue,
      reason: '${e.id}: ${squareName(s)} is not a key square',
    );
  }
  final rows = claimed.map(rankOf).toSet();
  for (final k in keys) {
    if (rows.contains(rankOf(k)) && _cheb(k, pawn) <= 3) {
      expect(
        claimed.contains(k),
        isTrue,
        reason: '${e.id}: ${squareName(k)} is also a key square',
      );
    }
  }
}

// ---------------------------------------------------------------------------

/// Plays the exercise against the defender bot: the learner plays the
/// textbook first moves from [_scripts], then the engine's choice. The bot
/// is limited by nodes only, so the game is the same on every run.
Future<void> _simulatePlayout(Exercise e) async {
  final start = Position.fromFen(e.fen!);
  final learner = start.turn;
  final script = _scripts[e.fen] ?? const <String>[];
  final bot = DefenderBot(
    timeLimit: const Duration(seconds: 30),
    endgameTimeLimit: const Duration(seconds: 30),
    nodeLimit: 25000,
  );
  final learnerSearch = Searcher();
  var p = start;
  final history = <Position>[p];
  final played = <String>[];
  for (var n = 1; n <= e.maxMoves!; n++) {
    Move? m;
    if (n <= script.length) {
      final s = Move.parseUci(script[n - 1]);
      if (p.isLegal(s)) m = s;
    }
    final rooks = p.board.any((x) => x != null && x.type == PieceType.rook);
    m ??= learnerSearch
        .search(
          p,
          maxDepth: 16,
          nodeLimit: rooks ? 150000 : 60000,
          history: history.sublist(0, history.length - 1),
        )
        .bestMove!;
    final before = p;
    played.add(before.san(m));
    p = p.play(m);
    history.add(p);
    if (e.goal == 'draw') {
      final h = drawGoalResult(
        start: start,
        now: p,
        learner: learner,
        learnerMoves: n,
        maxMoves: e.maxMoves!,
        seen: [for (final x in history) x.repetitionKey],
      );
      expect(h, isNot(HoldResult.lost), reason: '${e.id}: ${played.join(' ')}');
      if (h == HoldResult.held) return;
    } else {
      if (playoutGoalMet(e.goal!, before, m, learner)) return;
      expect(p.legalMoves(), isNotEmpty, reason: '${e.id}: ${played.join(' ')}');
    }
    final reply = await bot.chooseMove(
      p,
      history: history.sublist(0, history.length - 1),
    );
    played.add(p.san(reply));
    p = p.play(reply);
    history.add(p);
    if (e.goal == 'draw') {
      final h = drawGoalResult(
        start: start,
        now: p,
        learner: learner,
        learnerMoves: n,
        maxMoves: e.maxMoves!,
        seen: [for (final x in history) x.repetitionKey],
      );
      expect(h, isNot(HoldResult.lost), reason: '${e.id}: ${played.join(' ')}');
      if (h == HoldResult.held) return;
    } else {
      expect(p.legalMoves(), isNotEmpty, reason: '${e.id}: ${played.join(' ')}');
    }
  }
  if (e.goal != 'draw') {
    fail('${e.id}: goal not reached in ${e.maxMoves} moves: ${played.join(' ')}');
  }
}
