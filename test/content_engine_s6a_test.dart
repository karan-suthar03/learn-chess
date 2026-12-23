// Engine checks for stage 6 units s6u01 (elimination), s6u02 (deep
// calculation) and s6u10 (time management).
//
// - findMove with solutions: every solution is among the engine's best
//   moves and every other move is clearly worse (150 centipawns or more, or
//   not a mate where the solution mates).
// - findMove with a line: each learner move (or a lineAccept alternative)
//   is clearly best; a mate in one is always fine when the goal is mate, as
//   the app accepts it. Each reply is the engine's best defence (within 50
//   centipawns), and a mate line ends in mate.
// - quiz: the claims in [_claims] are checked; quizzes in [_noClaim] are
//   general advice or simple sums and have nothing for the engine to check.
//
// Middlegame positions are searched with exact root scores to depth 5 in
// the regular run (depth 6 with S6A_DEEP=1); endings with few pieces go
// deeper. Results are cached in memory only, as
// some positions appear in more than one exercise.

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:learn_chess/chess/position.dart';
import 'package:learn_chess/engine/kpk.dart';
import 'package:learn_chess/engine/search.dart';
import 'package:learn_chess/lessons/model.dart';

const _files = [
  'assets/course/stage6/u01_elimination.json',
  'assets/course/stage6/u02_deep_calculation.json',
  'assets/course/stage6/u10_time_management.json',
];

/// Claims checked for quizzes:
/// - 'better:A>B,C': move A scores at least 150 more than each of B, C;
/// - 'faster:A>B': A mates, and faster than B;
/// - 'best:A': A is clearly the best move (150 or more ahead of the rest);
/// - 'reply:M:good>bad1,bad2': after M, good is the best reply and each bad
///   reply is at least 150 worse;
/// - 'stalemate:M1 M2 ...': the moves are legal and end in stalemate;
/// - 'mates:M1 M2 ...': the moves are legal and the last one mates;
/// - 'onlymove': the side to move has exactly one legal move;
/// - 'after:M1 M2 ...:white|black|draw': the result after the moves.
const Map<String, String> _claims = {
  's6u01-l1-e2': 'better:e3f5>e3d5,d7b7',
  's6u01-l1-e4': 'better:d5d6>g3h4,c4f4',
  's6u01-l2-e2': 'reply:e7c8:g4g2>b8c6,g4e4',
  's6u01-l2-e4': 'reply:d3e1:a4c6>a1e1',
  's6u01-l2-e6': 'reply:e7d7:h4f2>a8a4,h5g5',
  's6u01-l3-e2': 'better:e3d4>g5f7',
  's6u01-l3-e4': 'better:e3e6>b3b6',
  's6u01-l3-e6': 'faster:e6e5>b2c3',
  's6u01-l4-e6': 'reply:d7e7:e1e7>f5f6',
  's6u01-l5-e1': 'better:c8c2>d3e2,a4b5',
  's6u01-l5-e6': 'reply:d3e1:a4c6>a1e1',
  's6u02-l2-e3': 'stalemate:c7c8q d4c4 c8c4',
  's6u02-l3-e2': 'mates:g8f8 c4f7',
  's6u02-l4-e3': 'better:e8g8>a8b8,e8d7',
  's6u02-l4-e6': 'stalemate:c7c8q d4c4 c8c4',
  's6u02-l5-e4': 'mates:g8f8 c4f7',
  's6u10-l1-e3': 'best:d1d4',
  's6u10-l2-e2': 'onlymove',
  's6u10-l3-e2': 'after:d1d8 e7d8:white',
  's6u10-l3-e3': 'after:d1d8 e7d8:black',
  's6u10-l5-e2': 'after:d1d8 e7d8:black',
  's6u10-l5-e6': 'after:d1d8 e7d8:white',
};

/// Quizzes whose content is general advice or a simple sum.
const Set<String> _noClaim = {
  's6u02-l3-e6',
  's6u10-l1-e2',
  's6u10-l1-e5',
  's6u10-l1-e6',
  's6u10-l2-e4',
  's6u10-l2-e5',
  's6u10-l3-e5',
  's6u10-l4-e2',
  's6u10-l4-e3',
  's6u10-l4-e4',
  's6u10-l4-e5',
  's6u10-l4-e6',
  's6u10-l5-e3',
  's6u10-l5-e5',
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

  test('all three units are present', () {
    expect(_all.keys.where((k) => k.startsWith('s6u01-')), isNotEmpty);
    expect(_all.keys.where((k) => k.startsWith('s6u02-')), isNotEmpty);
    expect(_all.keys.where((k) => k.startsWith('s6u10-')), isNotEmpty);
  });

  test('every claim names a quiz, and every quiz is covered', () {
    for (final id in [..._claims.keys, ..._noClaim]) {
      expect(_all[id]?.type, ExerciseType.quiz, reason: id);
    }
    for (final e in _all.values) {
      if (e.type != ExerciseType.quiz) continue;
      expect(
        _claims.containsKey(e.id) || _noClaim.contains(e.id),
        isTrue,
        reason: '${e.id} has no claim',
      );
    }
  });

  test('every position is legal', () {
    for (final e in _all.values) {
      final fen = e.fen;
      if (fen == null) continue;
      final p = Position.fromFen(fen);
      final wk = p.kingSquare(Side.white), bk = p.kingSquare(Side.black);
      expect(wk, isNotNull, reason: e.id);
      expect(bk, isNotNull, reason: e.id);
      expect(_cheb(wk!, bk!), greaterThan(1), reason: '${e.id}: kings touch');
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

  for (final e in _all.values) {
    switch (e.type) {
      case ExerciseType.findMove:
        test('${e.id} findMove', () => _checkFindMove(e));
      case ExerciseType.quiz:
        final claim = _claims[e.id];
        if (claim != null) test('${e.id} $claim', () => _checkClaim(e, claim));
      default:
        break;
    }
  }
}

// ---------------------------------------------------------------------------
// Searching.

int _pieces(Position p) => p.board.where((x) => x != null).length;

bool _pawnsOnly(Position p) => p.board.every(
  (x) => x == null || x.type == PieceType.pawn || x.type == PieceType.king,
);

final Map<String, SearchResult> _cache = {};

SearchResult _search(Position p) => _cache[p.fen] ??= _doSearch(p);

SearchResult _doSearch(Position p) {
  if (_pawnsOnly(p)) {
    return search(p, maxDepth: 20, nodeLimit: 700000, exactRootScores: true);
  }
  if (_pieces(p) <= 6) {
    return search(p, maxDepth: 10, nodeLimit: 500000, exactRootScores: true);
  }
  // The regular run stops at 450k nodes (depth 5 completes for every
  // middlegame here, with check extensions and quiescence on top). Set
  // S6A_DEEP=1 to re-check everything with full depth-6 searches (a few
  // minutes).
  return _deep
      ? search(p, maxDepth: 6, nodeLimit: 6000000, exactRootScores: true)
      : search(p, maxDepth: 6, nodeLimit: 450000, exactRootScores: true);
}

final bool _deep = Platform.environment['S6A_DEEP'] == '1';

String _describe(Position p, SearchResult r) =>
    'd${r.depth} ${r.rootMoves.take(8).map((x) => '${p.san(x.move)}:${x.score}').join(' ')}';

bool _matesNow(Position p, Move m) => p.play(m).isCheckmate;

void _checkFindMove(Exercise e) {
  var p = Position.fromFen(e.fen!);
  if (e.line.isNotEmpty) {
    for (var i = 0; i < e.line.length; i++) {
      final m = Move.parseUci(e.line[i]);
      expect(p.isLegal(m), isTrue, reason: '${e.id}: ${e.line[i]} illegal');
      if (i == e.line.length - 1 && e.goal == 'mate') {
        expect(_matesNow(p, m), isTrue, reason: '${e.id}: last move must mate');
        return;
      }
      if (i.isEven) {
        final alts = (e.lineAccept[i ~/ 2] ?? const <String>[]).map(
          Move.parseUci,
        );
        _expectClearlyBest(
          p,
          _search(p),
          [m, ...alts],
          e.id,
          mateGoal: e.goal == 'mate',
        );
      } else {
        final r = _search(p);
        final s = r.scoreOf(m)!;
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
  _expectClearlyBest(p, _search(p), sols, e.id, mateGoal: e.goal == 'mate');
}

void _expectClearlyBest(
  Position p,
  SearchResult r,
  List<Move> sols,
  String id, {
  bool mateGoal = false,
}) {
  final best = r.score;
  var worstSol = 1 << 30;
  for (final m in sols) {
    final s = r.scoreOf(m);
    expect(s, isNotNull, reason: '$id: ${m.uci} not legal');
    final ok =
        s! >= best - 40 ||
        (isMateScore(s) && isMateScore(best) && s > 0) ||
        (mateGoal && _matesNow(p, m));
    expect(
      ok,
      isTrue,
      reason: '$id: ${p.san(m)} ($s) is not best: ${_describe(p, r)}',
    );
    worstSol = math.min(worstSol, s);
  }
  for (final x in r.rootMoves) {
    if (sols.contains(x.move)) continue;
    if (mateGoal && _matesNow(p, x.move)) continue; // accepted by the app
    // A slower mate is fine where the prompt asks for a mate in N.
    if (mateGoal &&
        isMateScore(worstSol) &&
        worstSol > 0 &&
        isMateScore(x.score) &&
        x.score > 0 &&
        x.score < worstSol) {
      continue;
    }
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

// ---------------------------------------------------------------------------
// Results.

/// Result from White's view: 1 win, 0 draw, -1 loss.
int _result(Position p) {
  if (p.isCheckmate) return p.turn == Side.white ? -1 : 1;
  if (p.isStalemate || p.hasInsufficientMaterial) return 0;
  if (isKpk(p)) {
    final w = kpkWinner(p);
    return w == null ? 0 : (w == Side.white ? 1 : -1);
  }
  final r = _search(p);
  final white = p.turn == Side.white ? r.score : -r.score;
  if (white > 400) return 1;
  if (white < -400) return -1;
  if (white.abs() < 80) return 0;
  throw StateError('unclear result $white for ${p.fen}');
}

Position _playAll(Exercise e, Position p, String moves) {
  var q = p;
  for (final u in moves.split(' ')) {
    final m = Move.parseUci(u);
    expect(q.isLegal(m), isTrue, reason: '${e.id}: $u');
    q = q.play(m);
  }
  return q;
}

void _checkClaim(Exercise e, String claim) {
  final p = Position.fromFen(e.fen!);
  final parts = claim.split(':');
  switch (parts[0]) {
    case 'better':
      final ab = parts[1].split('>');
      final r = _search(p);
      final a = r.scoreOf(Move.parseUci(ab[0]))!;
      for (final u in ab[1].split(',')) {
        final b = r.scoreOf(Move.parseUci(u));
        expect(b, isNotNull, reason: '${e.id}: $u not legal');
        expect(
          a,
          greaterThanOrEqualTo(b! + 150),
          reason: '${e.id}: $u: ${_describe(p, r)}',
        );
      }
    case 'faster':
      final ab = parts[1].split('>');
      final r = _search(p);
      final a = r.scoreOf(Move.parseUci(ab[0]))!;
      final b = r.scoreOf(Move.parseUci(ab[1]))!;
      expect(isMateScore(a) && a > 0, isTrue, reason: '${e.id}: no mate');
      expect(a, greaterThan(b), reason: '${e.id}: ${_describe(p, r)}');
    case 'best':
      _expectClearlyBest(p, _search(p), [Move.parseUci(parts[1])], e.id);
    case 'reply':
      final q = _playAll(e, p, parts[1]);
      final rs = parts[2].split('>');
      final good = Move.parseUci(rs[0]);
      final r = _search(q);
      final g = r.scoreOf(good)!;
      expect(
        g,
        greaterThanOrEqualTo(r.score - 40),
        reason: '${e.id}: ${_describe(q, r)}',
      );
      for (final u in rs[1].split(',')) {
        final s = r.scoreOf(Move.parseUci(u));
        expect(s, isNotNull, reason: '${e.id}: $u not legal');
        expect(
          s!,
          lessThanOrEqualTo(g - 150),
          reason: '${e.id}: $u is about as good: ${_describe(q, r)}',
        );
      }
    case 'stalemate':
      expect(_playAll(e, p, parts[1]).isStalemate, isTrue, reason: e.id);
    case 'mates':
      expect(_playAll(e, p, parts[1]).isCheckmate, isTrue, reason: e.id);
    case 'onlymove':
      expect(p.legalMoves().length, 1, reason: e.id);
    case 'after':
      final q = _playAll(e, p, parts[1]);
      expect(
        _result(q),
        {'white': 1, 'draw': 0, 'black': -1}[parts[2]],
        reason: e.id,
      );
    default:
      fail('unknown claim $claim');
  }
}

int _cheb(int a, int b) =>
    math.max((fileOf(a) - fileOf(b)).abs(), (rankOf(a) - rankOf(b)).abs());
