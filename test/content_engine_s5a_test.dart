// Engine checks for stage 5 units 1-4 (s5u01-s5u04): candidate moves,
// calculation, triangulation and pawn breakthroughs.
//
// - findMove with solutions: every solution is among the engine's best
//   moves and every other move is clearly worse (150 centipawns or more, or
//   not a mate where the solution mates). With the goal "mate", any move
//   that mates at once is accepted by the app, so such moves are fine too.
// - findMove with a line: each learner move is clearly best (a mate in one
//   is always fine when the goal is mate, as the app accepts it), each
//   reply is the engine's best defence (within 50 centipawns), and a mate
//   line ends in mate.
// - quiz / tapSquare: the claims in [_claims] are checked.
// - playout: the start is won for the learner (king and pawn table, or a
//   deep search for a few pawns), and some are played through against the
//   defender bot.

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
  'assets/course/stage5/u01_candidate_moves.json',
  'assets/course/stage5/u02_calculation.json',
  'assets/course/stage5/u03_triangulation.json',
  'assets/course/stage5/u04_breakthroughs.json',
];

/// Claims checked for quizzes and tapSquare exercises:
/// - 'checks' / 'captures': the squares are exactly the destination squares
///   of the side to move's checking moves / captures;
/// - 'better:A>B': move A scores at least 150 more than move B;
/// - 'only:M:A': after move M, A is the only legal reply;
/// - 'after:M1 M2 ...:white|black|draw': the result after the moves (king
///   and pawn table when only one pawn is left, otherwise a search);
///   'blackBetter': Black is at least 150 centipawns better after them;
/// - 'white' / 'black' / 'draw': the result of the position itself;
/// - 'mutual': mutual zugzwang: the side to move only draws, and with the
///   other side to move White wins;
/// - 'hold': the tapped squares are exactly the king moves that keep the
///   draw for the side to move;
/// - 'candidate': the tapped squares are exactly the side to move's pawns
///   on that wing with no enemy pawn in front on the same file;
/// - 'candidate:SQ': SQ is the only pawn of the side to move with no enemy
///   pawn in front on its file;
/// - 'far:SQ': SQ is a passed pawn of the side to move, at least three files
///   from every other pawn;
/// - 'wings:a,b,c,d': White and Black pawns on the queenside (files a-d)
///   and White and Black pawns on the kingside (files e-h).
const Map<String, String> _claims = {
  's5u01-l1-e4': 'checks',
  's5u01-l1-e5': 'captures',
  's5u01-l4-e2': 'better:g5f7>c4g8',
  's5u01-l4-e4': 'better:d5e7>d5f6',
  's5u01-l4-e5': 'better:d5f6>d5c7',
  's5u01-l5-e5': 'better:e1e8>d2d7',
  's5u02-l2-e2': 'reply:c4g8:h8g8>e8g8',
  's5u02-l2-e3': 'only:e2e8:d7e8',
  's5u02-l2-e4': 'only:e1e8:d7f8',
  's5u02-l3-e2': 'after:d1d7 e8d7:white',
  's5u02-l3-e4': 'after:h6e6 f7e6:draw',
  's5u02-l3-e5': 'after:h6e6 f7e6:white',
  's5u02-l3-e6': 'after:d5c7 d7c7:blackBetter',
  's5u02-l4-e6': 'better:d2h6>d2a5',
  's5u03-l1-e3': 'mutual',
  's5u03-l1-e4': 'white',
  's5u03-l3-e4': 'hold',
  's5u03-l3-e5': 'mutual',
  's5u03-l5-e5': 'white',
  's5u04-l2-e5': 'candidate:c4',
  's5u04-l3-e3': 'far:a5',
  's5u04-l3-e4': 'white',
  's5u04-l4-e3': 'wings:2,2,3,3',
  's5u04-l4-e4': 'wings:3,2,2,3',
  's5u04-l4-e5': 'candidate',
  's5u04-l5-e4': 'white',
};

/// Playouts played through in the test (learner = engine search).
const Set<String> _simulate = {'s5u04-l3-e5', 's5u04-l5-e7'};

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
        expect(wk, isNotNull, reason: e.id);
        expect(bk, isNotNull, reason: e.id);
        expect(_cheb(wk!, bk!), greaterThan(1), reason: '${e.id}: kings touch');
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
// Searching.

int _pieces(Position p) => p.board.where((x) => x != null).length;

bool _pawnsOnly(Position p) => p.board.every(
  (x) => x == null || x.type == PieceType.pawn || x.type == PieceType.king,
);

/// Pawn endings need deep searches (they are cheap with so few pieces);
/// middlegame tactics here are short and forcing.
SearchResult _search(Position p) {
  if (_pawnsOnly(p)) {
    return search(p, maxDepth: 18, nodeLimit: 700000, exactRootScores: true);
  }
  if (_pieces(p) <= 8) {
    return search(p, maxDepth: 10, nodeLimit: 500000, exactRootScores: true);
  }
  return search(p, maxDepth: 6, nodeLimit: 300000, exactRootScores: true);
}

String _describe(Position p, SearchResult r) =>
    r.rootMoves.take(8).map((x) => '${p.san(x.move)}:${x.score}').join(' ');

bool _matesNow(Position p, Move m) => p.play(m).isCheckmate;

void _checkFindMove(Exercise e) {
  var p = Position.fromFen(e.fen!);
  if (e.line.isNotEmpty) {
    for (var i = 0; i < e.line.length; i++) {
      final m = Move.parseUci(e.line[i]);
      if (i == e.line.length - 1 && e.goal == 'mate') {
        expect(_matesNow(p, m), isTrue, reason: '${e.id}: last move must mate');
        return;
      }
      final r = _search(p);
      if (i.isEven) {
        _expectClearlyBest(p, r, [m], e.id, mateGoal: e.goal == 'mate');
      } else {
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
  if (isKpk(p)) {
    final before = kpkWinner(p);
    for (final m in p.legalMoves()) {
      final q = p.play(m);
      final after = isKpk(q) ? kpkWinner(q) : null;
      expect(after == before, sols.contains(m),
          reason: '${e.id}: ${p.san(m)} result does not match the solutions');
    }
    return;
  }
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
        (best >= 400 && s >= 400) ||
        (mateGoal && _matesNow(p, m));
    expect(ok, isTrue,
        reason: '$id: ${p.san(m)} ($s) is not best: ${_describe(p, r)}');
    worstSol = math.min(worstSol, s);
  }
  for (final x in r.rootMoves) {
    if (sols.contains(x.move)) continue;
    if (mateGoal && _matesNow(p, x.move)) continue; // accepted by the app
    final clearlyWorse =
        x.score <= worstSol - 150 ||
        (isMateScore(worstSol) && worstSol > 0 && !isMateScore(x.score));
    expect(clearlyWorse, isTrue,
        reason: '$id: ${p.san(x.move)} (${x.score}) is about as good: '
            '${_describe(p, r)}');
  }
}

// ---------------------------------------------------------------------------
// Results.

final Map<String, int> _resultCache = {};

/// Result from White's view: 1 win, 0 draw, -1 loss.
int _result(Position p) => _resultCache[p.fen] ??= _computeResult(p);

int _computeResult(Position p) {
  if (p.isCheckmate) return p.turn == Side.white ? -1 : 1;
  if (p.isStalemate || p.hasInsufficientMaterial) return 0;
  if (isKpk(p)) {
    final w = kpkWinner(p);
    return w == null ? 0 : (w == Side.white ? 1 : -1);
  }
  final r = _pawnsOnly(p)
      ? search(p, maxDepth: 24, nodeLimit: 900000)
      : search(p, maxDepth: 6, nodeLimit: 300000);
  final white = p.turn == Side.white ? r.score : -r.score;
  if (white > 400) return 1;
  if (white < -400) return -1;
  if (white.abs() < 80) return 0;
  throw StateError('unclear result $white for ${p.fen}');
}

void _checkPlayoutStart(Exercise e) {
  final p = Position.fromFen(e.fen!);
  final res = _result(p);
  final learnerView = p.turn == Side.white ? res : -res;
  if (e.goal == 'draw') {
    expect(learnerView, 0, reason: '${e.id}: start should be a draw');
  } else {
    expect(learnerView, 1, reason: '${e.id}: start should be won');
  }
}

Position _flipTurn(Position p) {
  final parts = p.fen.split(' ');
  parts[1] = parts[1] == 'w' ? 'b' : 'w';
  parts[3] = '-';
  return Position.fromFen(parts.join(' '));
}

void _checkClaim(Exercise e, String claim) {
  final p = Position.fromFen(e.fen!);
  final parts = claim.split(':');
  switch (parts[0]) {
    case 'checks':
    case 'captures':
      final want = <int>{};
      for (final m in p.legalMoves()) {
        final hit = parts[0] == 'checks'
            ? p.play(m).inCheck()
            : p.capturedBy(m) != null;
        if (hit) want.add(m.to);
      }
      expect(e.squares.map(parseSquare).toSet(), want,
          reason: '${e.id}: ${want.map(squareName).join(' ')}');
    case 'better':
      final ms = parts[1].split('>').map(Move.parseUci).toList();
      final r = _search(p);
      final a = r.scoreOf(ms[0])!, b = r.scoreOf(ms[1])!;
      expect(a, greaterThanOrEqualTo(b + 150),
          reason: '${e.id}: ${_describe(p, r)}');
    case 'reply':
      final q = p.play(Move.parseUci(parts[1]));
      final rs = parts[2].split('>');
      final good = Move.parseUci(rs[0]);
      final r = _search(q);
      final g = r.scoreOf(good)!;
      expect(g, greaterThanOrEqualTo(r.score - 40),
          reason: '${e.id}: ${_describe(q, r)}');
      for (final u in rs[1].split(',')) {
        final s = r.scoreOf(Move.parseUci(u))!;
        expect(s, lessThanOrEqualTo(g - 150),
            reason: '${e.id}: $u is about as good: ${_describe(q, r)}');
      }
    case 'only':
      final q = p.play(Move.parseUci(parts[1]));
      expect(q.legalMoves().map((m) => m.uci).toList(), [parts[2]],
          reason: e.id);
    case 'after':
      var q = p;
      for (final u in parts[1].split(' ')) {
        final m = Move.parseUci(u);
        expect(q.isLegal(m), isTrue, reason: '${e.id}: $u');
        q = q.play(m);
      }
      if (parts[2] == 'blackBetter') {
        final r = _search(q);
        final white = q.turn == Side.white ? r.score : -r.score;
        expect(white, lessThanOrEqualTo(-150), reason: e.id);
      } else {
        expect(_result(q), {'white': 1, 'draw': 0, 'black': -1}[parts[2]],
            reason: e.id);
      }
    case 'white':
      expect(_result(p), 1, reason: e.id);
    case 'black':
      expect(_result(p), -1, reason: e.id);
    case 'draw':
      expect(_result(p), 0, reason: e.id);
    case 'mutual':
      expect(_result(p), 0, reason: '${e.id}: side to move should only draw');
      expect(_result(_flipTurn(p)), 1,
          reason: '${e.id}: with the other side to move White should win');
    case 'hold':
      final k = p.kingSquare(p.turn)!;
      final good = <int>{};
      for (final m in p.legalMoves()) {
        if (m.from == k && _result(p.play(m)) == 0) good.add(m.to);
      }
      expect(e.squares.map(parseSquare).toSet(), good,
          reason: '${e.id}: holding squares ${good.map(squareName)}');
    case 'candidate':
      final open = _openPawns(p, p.turn);
      if (parts.length > 1) {
        expect(open, {parseSquare(parts[1])}, reason: e.id);
      } else {
        final tapped = e.squares.map(parseSquare).toSet();
        final wing = tapped.map((s) => fileOf(s) < 4).toSet();
        expect(wing.length, 1, reason: e.id);
        expect(
          tapped,
          open.where((s) => (fileOf(s) < 4) == wing.first).toSet(),
          reason: e.id,
        );
      }
    case 'far':
      final sq = parseSquare(parts[1]);
      final pc = p.pieceAt(sq);
      expect(pc?.type, PieceType.pawn, reason: e.id);
      expect(pc!.side, p.turn, reason: e.id);
      for (var s = 0; s < 64; s++) {
        final x = p.pieceAt(s);
        if (s == sq || x == null || x.type != PieceType.pawn) continue;
        expect((fileOf(s) - fileOf(sq)).abs(), greaterThanOrEqualTo(3),
            reason: '${e.id}: ${squareName(s)} is too close');
      }
    case 'wings':
      final want = parts[1].split(',').map(int.parse).toList();
      int count(Side side, bool queenside) => [
        for (var s = 0; s < 64; s++)
          if (p.pieceAt(s)?.type == PieceType.pawn &&
              p.pieceAt(s)!.side == side &&
              (fileOf(s) < 4) == queenside)
            s,
      ].length;
      expect([
        count(Side.white, true),
        count(Side.black, true),
        count(Side.white, false),
        count(Side.black, false),
      ], want, reason: e.id);
    default:
      fail('unknown claim $claim');
  }
}

/// Pawns of [side] with no enemy pawn in front of them on the same file.
Set<int> _openPawns(Position p, Side side) {
  final out = <int>{};
  final dir = side == Side.white ? 1 : -1;
  for (var s = 0; s < 64; s++) {
    final x = p.pieceAt(s);
    if (x == null || x.type != PieceType.pawn || x.side != side) continue;
    var blocked = false;
    for (var r = rankOf(s) + dir; r >= 0 && r < 8; r += dir) {
      final y = p.pieceAt(r * 8 + fileOf(s));
      if (y != null && y.type == PieceType.pawn && y.side != side) {
        blocked = true;
      }
    }
    if (!blocked) out.add(s);
  }
  return out;
}

int _cheb(int a, int b) =>
    math.max((fileOf(a) - fileOf(b)).abs(), (rankOf(a) - rankOf(b)).abs());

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
      maxDepth: 16,
      nodeLimit: 120000,
      history: history.sublist(0, history.length - 1),
    );
    final m = r.bestMove!;
    final before = p;
    p = p.play(m);
    history.add(p);
    if (playoutGoalMet(e.goal!, before, m, learner)) return;
    expect(p.legalMoves(), isNotEmpty, reason: '${e.id}: game ended');
    final reply = await bot.chooseMove(
      p,
      history: history.sublist(0, history.length - 1),
    );
    p = p.play(reply);
    history.add(p);
  }
  fail('${e.id}: goal not reached in ${e.maxMoves} moves');
}
