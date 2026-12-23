// Engine checks for the stage 3 endgame units (s3u05-s3u09).
//
// - findMove: every solution is among the engine's best moves and every
//   other move is clearly worse (150 centipawns or more), or loses a win /
//   a draw where the king and pawn table says so.
// - quiz / tapSquare: the claims named in [_claims] are checked with the
//   king and pawn table or a search.
// - playout: the start position has the intended result (king and pawn
//   table where it applies), and a few playouts are played through against
//   the defender bot.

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
  'assets/course/stage3/u05_king_and_pawn.json',
  'assets/course/stage3/u06_opposition.json',
  'assets/course/stage3/u07_square_of_pawn.json',
  'assets/course/stage3/u08_queen_vs_pawn.json',
  'assets/course/stage3/u09_rook_basics.json',
];

/// Claims checked for quizzes and tapSquare exercises:
/// - 'white' / 'black' / 'draw': the result of the exercise position;
/// - 'stalemate': the side to move is stalemated;
/// - 'keySquares': the squares are key squares of the only pawn;
/// - 'kingBest': the engine's best move is a king move;
/// - `stalemateAfter:e2e4` (any move in UCI): that move stalemates the
///   opponent;
/// - 'kingMove': moving the side to move's king to each square is a
///   winning (or, for the defender, drawing) move, and the only such king
///   moves.
const Map<String, String> _claims = {
  's3u05-l2-e3': 'keySquares',
  's3u05-l2-e4': 'keySquares',
  's3u05-l2-e8': 'keySquares',
  's3u05-l3-e4': 'stalemate',
  's3u05-l3-e5': 'white',
  's3u05-l4-e2': 'stalemate',
  's3u05-l4-e3': 'draw',
  's3u05-l5-e2': 'keySquares',
  's3u05-l5-e5': 'draw',
  's3u06-l1-e5': 'kingMove',
  's3u06-l3-e5': 'draw',
  's3u06-l4-e4': 'kingMove',
  's3u07-l1-e4': 'white',
  's3u07-l2-e3': 'draw',
  's3u07-l3-e3': 'black',
  's3u07-l5-e2': 'draw',
  's3u08-l2-e4': 'kingBest',
  's3u08-l4-e2': 'stalemate',
  's3u08-l4-e3': 'stalemateAfter:b3c2',
  's3u08-l5-e2': 'kingBest',
  's3u08-l5-e3': 'stalemateAfter:b3c2',
  's3u09-l2-e3': 'white',
  's3u09-l5-e3': 'white',
};

/// Playouts played through in the test (learner = engine search).
const Set<String> _simulate = {
  's3u07-l4-e4',
  's3u08-l2-e6',
  's3u08-l3-e3',
  's3u08-l3-e4',
  's3u08-l4-e6',
  's3u08-l5-e4',
  's3u08-l5-e5',
  's3u09-l1-e6',
  's3u09-l3-e4',
  's3u09-l3-e5',
  's3u09-l5-e4',
  's3u09-l5-e5',
};

final Map<String, Exercise> _all = {};

void main() {
  for (final f in _files) {
    if (!File(f).existsSync()) continue;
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
    for (final id in [..._claims.keys, ..._simulate]) {
      expect(_all.containsKey(id), isTrue, reason: id);
    }
  });

  test('every position is legal', () {
    for (final e in _all.values) {
      for (final fen in [e.fen, e.helper?.fen]) {
        if (fen == null) continue;
        final p = Position.fromFen(fen);
        final wk = p.kingSquare(Side.white), bk = p.kingSquare(Side.black);
        if (wk == null || bk == null) continue;
        expect(_cheb(wk, bk), greaterThan(1), reason: '${e.id}: kings touch');
        expect(p.inCheck(p.turn.opposite), isFalse,
            reason: '${e.id}: the side not to move is in check');
        for (var sq = 0; sq < 64; sq++) {
          final pc = p.pieceAt(sq);
          if (pc != null && pc.type == PieceType.pawn) {
            expect(rankOf(sq), inInclusiveRange(1, 6),
                reason: '${e.id}: pawn on the first or last row');
          }
        }
      }
    }
  });

  for (final e in _all.values) {
    switch (e.type) {
      case ExerciseType.findMove:
        test('${e.id} findMove', () => _checkFindMove(e));
      case ExerciseType.playout:
        test('${e.id} playout start', () => _checkPlayoutStart(e));
        if (_simulate.contains(e.id)) {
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
}

// ---------------------------------------------------------------------------

bool _isKpk(Position p) => isKpk(p);

/// For a king and pawn ending: whether the side with the pawn wins.
bool _kpkWin(Position p) => kpkWinner(p) != null;

/// Result from White's view: 1 win, 0 draw, -1 loss (null if unknown).
int _result(Position p, {int depth = 12}) {
  if (p.isCheckmate) return p.turn == Side.white ? -1 : 1;
  if (p.isStalemate || p.hasInsufficientMaterial) return 0;
  if (_isKpk(p)) {
    if (!_kpkWin(p)) return 0;
    final strong = p.board
        .firstWhere((x) => x != null && x.type == PieceType.pawn)!
        .side;
    return strong == Side.white ? 1 : -1;
  }
  final r = search(p, maxDepth: depth, nodeLimit: 600000);
  final white = p.turn == Side.white ? r.score : -r.score;
  if (white > 300) return 1;
  if (white < -300) return -1;
  if (white.abs() < 80) return 0;
  throw StateError('unclear result $white for ${p.fen}');
}

int _depthFor(Position p) =>
    p.board.where((x) => x != null).length <= 5 ? 10 : 9;

String _describe(Position p, SearchResult r) =>
    r.rootMoves.map((x) => '${p.san(x.move)}:${x.score}').join(' ');

void _checkFindMove(Exercise e) {
  var p = Position.fromFen(e.fen!);
  if (e.line.isNotEmpty) {
    for (var i = 0; i < e.line.length; i++) {
      final m = Move.parseUci(e.line[i]);
      final r = search(
        p,
        maxDepth: _depthFor(p),
        nodeLimit: 800000,
        exactRootScores: true,
      );
      final s = r.scoreOf(m)!;
      if (i.isEven) {
        _expectClearlyBest(p, r, [m], e.id);
      } else {
        expect(
          s,
          greaterThanOrEqualTo(r.score - 50),
          reason:
              '${e.id}: reply ${p.san(m)} is not a good defence: '
              '${_describe(p, r)}',
        );
      }
      p = p.play(m);
    }
    return;
  }
  final sols = e.solutions.map(Move.parseUci).toList();
  if (_isKpk(p)) {
    // Exact: solutions keep the best result, every other move spoils it.
    final before = _result(p);
    final strong = p.board
        .firstWhere((x) => x != null && x.type == PieceType.pawn)!
        .side;
    final us = p.turn;
    for (final m in p.legalMoves()) {
      final after = _result(p.play(m));
      final good = after == before;
      expect(
        good,
        sols.contains(m),
        reason:
            '${e.id}: ${p.san(m)} ${good ? 'keeps' : 'spoils'} the '
            'result (${us == strong ? 'attacker' : 'defender'} to move)',
      );
    }
    return;
  }
  final r = search(
    p,
    maxDepth: _depthFor(p),
    nodeLimit: 1500000,
    exactRootScores: true,
  );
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
    // Several mates count equally, and so do several clearly winning moves
    // (the other moves then have to be far worse, checked below).
    final ok =
        s! >= best - 40 ||
        (isMateScore(s) && isMateScore(best) && s > 0) ||
        (best >= 400 && s >= 400);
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

void _checkPlayoutStart(Exercise e) {
  final p = Position.fromFen(e.fen!);
  final learner = p.turn;
  if (e.goal == 'draw' && _simulate.contains(e.id) && !_isKpk(p)) return;
  final res = _result(p, depth: 10);
  final learnerView = learner == Side.white ? res : -res;
  if (e.goal == 'draw') {
    if (_simulate.contains(e.id) && !_isKpk(p)) return; // checked by play
    expect(learnerView, 0, reason: '${e.id}: start should be a draw');
  } else {
    expect(learnerView, 1, reason: '${e.id}: start should be won');
  }
}

void _checkClaim(Exercise e, String claim) {
  final p = Position.fromFen(e.fen!);
  switch (claim) {
    case 'white':
      expect(_result(p), 1, reason: e.id);
    case 'black':
      expect(_result(p), -1, reason: e.id);
    case 'draw':
      expect(_result(p), 0, reason: e.id);
    case 'stalemate':
      expect(p.isStalemate, isTrue, reason: e.id);
    case 'keySquares':
      _checkKeySquares(e, p);
    case 'kingMove':
      _checkKingMoves(e, p);
    case 'kingBest':
      final r = search(p, maxDepth: 9, nodeLimit: 600000);
      expect(r.bestMove!.from, p.kingSquare(p.turn), reason: '${e.id}: $r');
    default:
      if (claim.startsWith('stalemateAfter:')) {
        final m = Move.parseUci(claim.substring(15));
        expect(p.isLegal(m), isTrue, reason: e.id);
        expect(p.play(m).isStalemate, isTrue, reason: e.id);
      } else {
        fail('unknown claim $claim');
      }
  }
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
      // Not attacked by the pawn.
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

int _cheb(int a, int b) =>
    math.max((fileOf(a) - fileOf(b)).abs(), (rankOf(a) - rankOf(b)).abs());

void _checkKeySquares(Exercise e, Position p) {
  final pawn = p.board.indexWhere((x) => x != null && x.type == PieceType.pawn);
  final strong = p.board[pawn]!.side;
  final keys = _keySquaresOf(pawn, strong);
  final claimed = e.squares.map(parseSquare).toSet();
  for (final s in claimed) {
    expect(
      keys.contains(s),
      isTrue,
      reason:
          '${e.id}: ${squareName(s)} is not a key square '
          '(${keys.map(squareName).join(' ')})',
    );
  }
  // Nothing missing on the rows the exercise talks about.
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

void _checkKingMoves(Exercise e, Position p) {
  expect(_isKpk(p), isTrue, reason: e.id);
  final k = p.kingSquare(p.turn)!;
  final before = _result(p);
  final good = <int>{};
  for (final m in p.legalMoves()) {
    if (m.from != k) continue;
    if (_result(p.play(m)) == before) good.add(m.to);
  }
  expect(
    good,
    e.squares.map(parseSquare).toSet(),
    reason: '${e.id}: good king squares are ${good.map(squareName)}',
  );
}

// ---------------------------------------------------------------------------

/// Plays the exercise with the engine as the learner against the defender
/// bot and checks that the goal is reached within maxMoves.
Future<void> _simulatePlayout(Exercise e) async {
  final start = Position.fromFen(e.fen!);
  final learner = start.turn;
  // A node limit, not a time limit, so the defender plays the same moves on
  // a busy machine (a time limit made this test flaky under load).
  final bot = DefenderBot(
    timeLimit: const Duration(seconds: 30),
    endgameTimeLimit: const Duration(seconds: 30),
    nodeLimit: 25000,
  );
  final learnerSearch = Searcher();
  var p = start;
  final history = <Position>[p];
  for (var n = 1; n <= e.maxMoves!; n++) {
    final r = learnerSearch.search(
      p,
      maxDepth: 14,
      nodeLimit: 80000,
      history: history.sublist(0, history.length - 1),
    );
    final m = r.bestMove!;
    final before = p;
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
      expect(
        h,
        isNot(HoldResult.lost),
        reason: '${e.id} after ${before.san(m)}',
      );
      if (h == HoldResult.held) return;
    } else {
      final done = playoutGoalMet(e.goal!, before, m, learner);
      if (done) return;
      expect(p.legalMoves(), isNotEmpty, reason: '${e.id}: game ended');
    }
    final reply = await bot.chooseMove(
      p,
      history: history.sublist(0, history.length - 1),
    );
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
      expect(h, isNot(HoldResult.lost), reason: e.id);
      if (h == HoldResult.held) return;
    }
  }
  if (e.goal != 'draw') {
    fail('${e.id}: goal not reached in ${e.maxMoves} moves');
  }
}
