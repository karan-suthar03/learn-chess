// Engine checks for stage 3, units 10-13 (simple plans, opening repertoire,
// learning from your games, stage check).
//
// Two kinds of findMove exercise are checked differently:
// - tactics: the accepted move is the engine's best and at least
//   [_tacticMargin] centipawns better than every other move (or the only
//   mate);
// - plans and openings: several moves may be accepted, and each accepted
//   move must be within [_planWindow] centipawns of the engine's best.
// Moves listed under `wrong` must be clearly worse than the best move.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:learn_chess/chess/position.dart';
import 'package:learn_chess/engine/search.dart';

const _files = [
  'assets/course/stage3/u10_simple_plans.json',
  'assets/course/stage3/u11_opening_repertoire.json',
  'assets/course/stage3/u12_learn_from_games.json',
  'assets/course/stage3/u13_checkpoint.json',
];

const _depth = 5;
const _nodes = 600000;
const _tacticMargin = 150;
const _planWindow = 80;

/// Patterns whose exercises accept any move close to the engine's best.
const _planPatterns = {
  'open-file',
  'weak-pawn',
  'worst-piece',
  'trade-when-ahead',
  'passed-pawn',
  'italian-game',
  'qgd-setup',
  'king-safety',
  'defend-threat',
  'blunder-check',
  'counting-trades',
  'rook-behind-pawn',
  'review-own-game',
};

/// Plan exercises where the accepted moves must also stand out: the best
/// accepted move is at least this much better than every other move.
const _clearPlans = {
  's3u10-l1-e5': 50,
  's3u10-l2-e3': 50,
  's3u10-l4-e6': 150,
  's3u13-l1-e4': 150,
  's3u13-l1-e11': 150,
};

SearchResult _search(Position p) =>
    search(p, maxDepth: _depth, nodeLimit: _nodes, exactRootScores: true);

String _top(Position p, SearchResult r) => r.rootMoves
    .take(6)
    .map((x) => '${p.san(x.move)}=${x.score}')
    .join(' ');

void main() {
  for (final path in _files) {
    final file = File(path);
    if (!file.existsSync()) continue;
    final unit = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    group(path, () {
      for (final l in unit['lessons'] as List) {
        for (final e in (l as Map<String, dynamic>)['exercises'] as List) {
          final ex = e as Map<String, dynamic>;
          if (ex['type'] != 'findMove') continue;
          test(ex['id'] as String, () => _checkFindMove(ex));
        }
      }
    });
  }

  test('quiz and show claims hold', () {
    // u13: taking the knight on d7 lets Black mate on e1.
    _expectMateAfter('4r1k1/1p1n1ppp/pq6/8/8/2N5/PPQ2PPP/3R2K1 w - - 0 22',
        'd1d7', 1);
    // u11: Elephant trap, after Nxd5 Bxd8 Bb4+ Black wins a piece.
    final trap = Position.fromFen(
        'r1bqkb1r/pppn1ppp/5n2/3N2B1/3P4/8/PP2PPPP/R2QKBNR b KQkq - 0 6');
    final r = _search(trap);
    expect(r.bestMove?.uci, 'f6d5');
    expect(r.score, greaterThan(200));
    // u12: after 6.Bc3? Bb4 Black is winning.
    final englund = Position.fromFen(
        'r1b1k1nr/pppp1ppp/2n5/4P3/1b6/2B2N2/PqP1PPPP/RN1QKB1R w KQkq - 2 7');
    expect(_search(englund).score, lessThan(-200));
    // u12: Scholar's mate, after 3...Nf6 Qxf7 is mate.
    _expectMateAfter(
        'r1bqkbnr/pppp1ppp/2n5/4p2Q/2B1P3/8/PPPP1PPP/RNB1K1NR b KQkq - 3 3',
        'g8f6',
        1);
  });

  test('king and pawn claims hold (exact)', () {
    final kpk = _Kpk();
    // u13 opposition quiz: White to move only draws; Black to move loses.
    expect(kpk.whiteWins('8/4k3/8/4K3/4P3/8/8/8 w - - 0 1'), isFalse);
    expect(kpk.whiteWins('8/4k3/8/4K3/4P3/8/8/8 b - - 0 1'), isTrue);
    // u13 square quiz: the king can't catch the a-pawn.
    expect(kpk.whiteWins('8/8/8/5k2/P7/8/8/7K w - - 0 1'), isTrue);
    // u13 playout: the king on a key square wins.
    expect(kpk.whiteWins('8/4k3/8/4K3/8/4P3/8/8 w - - 0 1'), isTrue);
  });
}

/// Exact king and pawn against king: solved by repeated passes until
/// nothing changes. White has the pawn.
class _Kpk {
  _Kpk() {
    _solve();
  }

  // Index: ((wk * 64 + bk) * 64 + pawn) * 2 + side (0 = White to move).
  final _win = List<bool>.filled(64 * 64 * 64 * 2, false);

  static int _idx(int wk, int bk, int p, int side) =>
      ((wk * 64 + bk) * 64 + p) * 2 + side;

  static bool _adj(int a, int b) =>
      a != b && ((a >> 3) - (b >> 3)).abs() <= 1 && ((a & 7) - (b & 7)).abs() <= 1;

  static bool _pawnHits(int p, int sq) =>
      (sq >> 3) == (p >> 3) + 1 && ((sq & 7) - (p & 7)).abs() == 1;

  static Iterable<int> _around(int sq) sync* {
    for (var dr = -1; dr <= 1; dr++) {
      for (var df = -1; df <= 1; df++) {
        if (dr == 0 && df == 0) continue;
        final r = (sq >> 3) + dr, f = (sq & 7) + df;
        if (r >= 0 && r < 8 && f >= 0 && f < 8) yield r * 8 + f;
      }
    }
  }

  static bool _valid(int wk, int bk, int p, int side) {
    if (wk == bk || wk == p || bk == p) return false;
    if (p < 8 || p >= 56) return false;
    if (_adj(wk, bk)) return false;
    // The side not to move can't be in check.
    if (side == 0 && _pawnHits(p, bk)) return false;
    return true;
  }

  List<int> _blackMoves(int wk, int bk, int p) => [
        for (final s in _around(bk))
          if (!_adj(s, wk) && !_pawnHits(p, s) && s != wk) s,
      ];

  /// White to move: does some move win at once or lead to a known win?
  bool _whiteWinsNow(int wk, int bk, int p) {
    for (final s in _around(wk)) {
      if (s == p || _adj(s, bk)) continue;
      if (_win[_idx(s, bk, p, 1)]) return true;
    }
    final one = p + 8;
    if (one != wk && one != bk) {
      if (one >= 56) {
        // Promotion: wins unless the queen is taken or it's stalemate.
        final taken = _adj(bk, one) && !_adj(wk, one);
        if (!taken && !_stalemateAfterQueen(wk, bk, one)) return true;
      } else {
        if (_win[_idx(wk, bk, one, 1)]) return true;
        final two = p + 16;
        if (p >> 3 == 1 && two != wk && two != bk) {
          if (_win[_idx(wk, bk, two, 1)]) return true;
        }
      }
    }
    return false;
  }

  bool _stalemateAfterQueen(int wk, int bk, int q) {
    bool hitsQ(int s) {
      final dr = (s >> 3) - (q >> 3), df = (s & 7) - (q & 7);
      if (s == q) return false;
      if (dr != 0 && df != 0 && dr.abs() != df.abs()) return false;
      final sr = dr.sign, sf = df.sign;
      var r = (q >> 3) + sr, f = (q & 7) + sf;
      while (r * 8 + f != s) {
        if (r * 8 + f == wk || r * 8 + f == bk) return false;
        r += sr;
        f += sf;
      }
      return true;
    }

    if (hitsQ(bk)) return false;
    for (final s in _around(bk)) {
      if (_adj(s, wk)) continue;
      if (s == q && !_adj(q, wk)) return false;
      if (!hitsQ(s)) return false;
    }
    return true;
  }

  void _solve() {
    var changed = true;
    while (changed) {
      changed = false;
      for (var wk = 0; wk < 64; wk++) {
        for (var bk = 0; bk < 64; bk++) {
          for (var p = 8; p < 56; p++) {
            for (var side = 0; side < 2; side++) {
              final i = _idx(wk, bk, p, side);
              if (_win[i] || !_valid(wk, bk, p, side)) continue;
              bool w;
              if (side == 0) {
                w = _whiteWinsNow(wk, bk, p);
              } else {
                final moves = _blackMoves(wk, bk, p);
                if (moves.isEmpty) {
                  w = _pawnHits(p, bk); // mate wins, stalemate draws
                } else {
                  w = moves.every((s) =>
                      !(s == p && !_adj(p, wk)) && _win[_idx(wk, s, p, 0)]);
                }
              }
              if (w) {
                _win[i] = true;
                changed = true;
              }
            }
          }
        }
      }
    }
  }

  bool whiteWins(String fen) {
    final pos = Position.fromFen(fen);
    int? wk, bk, p;
    for (var sq = 0; sq < 64; sq++) {
      final pc = pos.pieceAt(sq);
      if (pc == null) continue;
      if (pc.type == PieceType.king) {
        if (pc.side == Side.white) {
          wk = sq;
        } else {
          bk = sq;
        }
      } else {
        expect(pc.type == PieceType.pawn && pc.side == Side.white, isTrue);
        p = sq;
      }
    }
    return _win[_idx(wk!, bk!, p!, pos.turn == Side.white ? 0 : 1)];
  }
}

/// After [uci], the side that did not move mates in [n].
void _expectMateAfter(String fen, String uci, int n) {
  final p = Position.fromFen(fen).play(Move.parseUci(uci));
  final r = _search(p);
  expect(r.mateIn, n, reason: 'after $uci: ${_top(p, r)}');
}

void _checkFindMove(Map<String, dynamic> ex) {
  final id = ex['id'] as String;
  final pattern = ex['pattern'] as String?;
  final goal = ex['goal'] as String?;
  final line = ((ex['line'] as List?) ?? const []).cast<String>();
  final solutions = ((ex['solutions'] as List?) ?? const []).cast<String>();
  final wrong = ((ex['wrong'] as Map?) ?? const {}).cast<String, String>();
  final plan = _planPatterns.contains(pattern);
  var p = Position.fromFen(ex['fen'] as String);

  if (line.isEmpty) {
    final r = _search(p);
    final top = _top(p, r);
    if (goal == 'mate') {
      expect(r.isMate && r.score > 0, isTrue, reason: '$id: no mate. $top');
      return;
    }
    _checkStep(id, p, r, solutions.toSet(), plan, top);
    final best = r.rootMoves.first.score;
    for (final w in wrong.keys) {
      final s = r.scoreOf(Move.parseUci(w))!;
      // A game's real mistake must be a real mistake; other wrong moves in
      // plans only need to be clearly worse than the best.
      final need = pattern == 'review-own-game' || !plan ? _tacticMargin : 40;
      expect(best - s, greaterThanOrEqualTo(need),
          reason: '$id: wrong move $w is not clearly worse ($s). $top');
    }
    return;
  }

  // A line: learner, reply, learner, ...
  if (goal == 'mate') {
    final learnerMoves = (line.length + 1) ~/ 2;
    for (var i = 0; i < line.length; i++) {
      final r = _search(p);
      final top = _top(p, r);
      final m = Move.parseUci(line[i]);
      if (i.isEven) {
        final left = learnerMoves - i ~/ 2;
        expect(r.mateIn, left, reason: '$id step $i: mate in $left? $top');
        expect(r.scoreOf(m), r.rootMoves.first.score,
            reason: '$id step $i: ${line[i]} is not the fastest mate. $top');
      } else {
        // The defence must last as long as possible.
        expect(r.scoreOf(m), r.rootMoves.first.score,
            reason: '$id step $i: ${line[i]} is not the best defence. $top');
      }
      p = p.play(m);
    }
    expect(p.isCheckmate, isTrue);
    return;
  }

  for (var i = 0; i < line.length; i++) {
    final r = _search(p);
    final top = _top(p, r);
    final m = Move.parseUci(line[i]);
    if (i.isEven) {
      _checkStep('$id step $i', p, r, {line[i]}, plan, top);
    } else {
      final best = r.rootMoves.first.score;
      expect(r.scoreOf(m)!, greaterThanOrEqualTo(best - _planWindow),
          reason: '$id step $i: reply ${line[i]} is not a reasonable '
              'defence. $top');
    }
    p = p.play(m);
  }
  if (!plan) {
    // A tactic line must end clearly ahead for the learner (the opponent
    // is to move now).
    final r = _search(p);
    expect(r.score, lessThan(-_tacticMargin),
        reason: '$id: line does not end clearly ahead. ${_top(p, r)}');
  }
}

void _checkStep(String id, Position p, SearchResult r, Set<String> accepted,
    bool plan, String top) {
  final best = r.rootMoves.first.score;
  final acc = r.rootMoves.where((x) => accepted.contains(x.move.uci));
  final rest = r.rootMoves.where((x) => !accepted.contains(x.move.uci));
  expect(acc.length, accepted.length, reason: '$id: illegal solution');
  if (plan) {
    for (final a in acc) {
      expect(a.score, greaterThanOrEqualTo(best - _planWindow),
          reason: '$id: ${p.san(a.move)} (${a.score}) is too far from the '
              'best move. $top');
    }
    final margin = _clearPlans[id.split(' ').first];
    if (margin != null && rest.isNotEmpty) {
      final bestAcc = acc.map((x) => x.score).reduce((a, b) => a > b ? a : b);
      expect(bestAcc - rest.first.score, greaterThanOrEqualTo(margin),
          reason: '$id: the plan move does not stand out. $top');
    }
    return;
  }
  expect(accepted, contains(r.bestMove!.uci),
      reason: '$id: engine prefers ${p.san(r.bestMove!)}. $top');
  if (isMateScore(best) && best > 0) {
    for (final x in rest) {
      expect(x.score, lessThan(best), reason: '$id: another mate. $top');
    }
    return;
  }
  if (rest.isNotEmpty) {
    expect(best - rest.first.score, greaterThanOrEqualTo(_tacticMargin),
        reason: '$id: solution is not clearly best. $top');
  }
}
