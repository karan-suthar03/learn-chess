// Engine checks for stage 4, units 9-13 (outposts, pawn weaknesses, good
// and bad trades, opening plans, stage check).
//
// findMove exercises are checked in three ways:
// - tactics (listed in [_tactics]): the accepted move is the engine's best
//   and at least [_tacticMargin] centipawns better than every other move
//   (or the only mate);
// - plans (everything else): several moves may be accepted, and each one
//   must be within [_planWindow] centipawns of the engine's best move;
// - endgame theory the engine can't see to the end (listed in [_theory]):
//   the accepted move must be within [_theoryWindow] of the best.
// Moves listed under `wrong` must be clearly worse than the best move.
// King and pawn claims are checked exactly.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:learn_chess/chess/position.dart';
import 'package:learn_chess/engine/search.dart';

const _files = [
  'assets/course/stage4/u09_outposts.json',
  'assets/course/stage4/u10_pawn_weaknesses.json',
  'assets/course/stage4/u11_good_bad_trades.json',
  'assets/course/stage4/u12_repertoire_plans.json',
  'assets/course/stage4/u13_checkpoint.json',
];

const _depth = 5;
const _nodes = 600000;
const _tacticMargin = 150;
const _planWindow = 60;
const _theoryWindow = 70;

/// Exercises whose solution must stand out like a tactic.
const _tactics = {
  's4u09-l3-e4', // Nf6+ into the hole, forking king and queen
  's4u09-l3-e5', // ...Nf3+ into the hole
  's4u09-l5-e5',
  's4u11-l3-e3', // Qe5+ forces the queens off or wins the bishop
  's4u11-l4-e3', // Rxe6+ into a won pawn ending
  's4u11-l5-e3',
  's4u13-l1-e1', // decoy Rh8+
  's4u13-l1-e6', // Lucena: Rb4
  's4u13-l1-e11', // Rxd7+ into a won pawn ending
};

/// Textbook endgame moves our engine can't calculate to the end.
const _theory = {
  's4u13-l1-e7', // Philidor: rook to the sixth row
};

/// Plan exercises where the accepted moves must also stand out: the best
/// accepted move is at least this much better than every other move.
const _clearPlans = {
  's4u10-l4-e3': 100, // Nd2 blockade
  's4u10-l4-e5': 60, // ...g6 against the mate threat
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

  test('king and pawn claims hold (exact)', () {
    final kpk = _Kpk();
    // u11 quizzes: won and drawn pawn endings.
    expect(kpk.whiteWins('8/8/4k3/8/2K5/3P4/8/8 w - - 0 1'), isTrue);
    expect(kpk.whiteWins('8/3k4/8/3K4/3P4/8/8/8 w - - 0 1'), isFalse);
    // u11: after Rxe6+ Kxe6 the pawn ending is won.
    expect(
        kpk.whiteWins(_after('8/8/3kr3/8/2K5/2P5/8/4R3 w - - 0 1',
            ['e1e6', 'd6e6'])),
        isTrue);
    // u13: after Rxd7+ Kxd7 the pawn ending is won.
    expect(
        kpk.whiteWins(_after('8/3rk3/8/5K2/4P3/8/8/3R4 w - - 0 1',
            ['d1d7', 'e7d7'])),
        isTrue);
    // u13 key squares: with the king on d6, e6 or f6 the e4 pawn wins even
    // with Black to move and the black king close by.
    for (final k in ['d6', 'e6', 'f6']) {
      final fen = _kpkFen(k, 'e4', k == 'd6' ? 'f7' : 'c7', 'b');
      expect(kpk.whiteWins(fen), isTrue, reason: 'king on $k: $fen');
    }
  });

  test('quiz and show claims hold', () {
    // u13 threat quiz: with Black to move, ...Nf3+ wins the queen.
    final p = Position.fromFen(
        'r2q1rk1/pb3ppp/1p1p4/2p5/2PnP3/2N3P1/PP1Q1P1P/R1B2RK1 b - - 0 18');
    final r = _search(p);
    expect(r.bestMove?.uci, 'd4f3', reason: _top(p, r));
    expect(r.score, greaterThan(400), reason: _top(p, r));
  });
}

String _after(String fen, List<String> moves) {
  var p = Position.fromFen(fen);
  for (final u in moves) {
    final m = Move.parseUci(u);
    expect(p.isLegal(m), isTrue, reason: '$u in $fen');
    p = p.play(m);
  }
  return p.fen;
}

/// A king and pawn position: white king, white pawn, black king.
String _kpkFen(String wk, String pawn, String bk, String turn) {
  final board = List.generate(8, (_) => List.filled(8, '.'));
  void put(String sq, String c) =>
      board[7 - (sq.codeUnitAt(1) - 49)][sq.codeUnitAt(0) - 97] = c;
  put(wk, 'K');
  put(pawn, 'P');
  put(bk, 'k');
  final rows = board.map((r) {
    final b = StringBuffer();
    var n = 0;
    for (final c in r) {
      if (c == '.') {
        n++;
      } else {
        if (n > 0) b.write(n);
        n = 0;
        b.write(c);
      }
    }
    if (n > 0) b.write(n);
    return b.toString();
  });
  return '${rows.join('/')} $turn - - 0 1';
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

void _checkFindMove(Map<String, dynamic> ex) {
  final id = ex['id'] as String;
  final goal = ex['goal'] as String?;
  final line = ((ex['line'] as List?) ?? const []).cast<String>();
  final solutions = ((ex['solutions'] as List?) ?? const []).cast<String>();
  final wrong = ((ex['wrong'] as Map?) ?? const {}).cast<String, String>();
  final tactic = _tactics.contains(id);
  final window = _theory.contains(id) ? _theoryWindow : _planWindow;
  var p = Position.fromFen(ex['fen'] as String);

  if (line.isEmpty) {
    final r = _search(p);
    final top = _top(p, r);
    _checkStep(id, p, r, solutions.toSet(), tactic, window, top);
    final best = r.rootMoves.first.score;
    for (final w in wrong.keys) {
      final s = r.scoreOf(Move.parseUci(w))!;
      final need = tactic ? _tacticMargin : 40;
      expect(best - s, greaterThanOrEqualTo(need),
          reason: '$id: wrong move $w is not clearly worse ($s). $top');
    }
    return;
  }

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
        if (i == 0) {
          // The first move is the only one that mates this fast.
          final others = r.rootMoves
              .where((x) => x.move != m && x.score == r.rootMoves.first.score);
          expect(others, isEmpty, reason: '$id: another first move. $top');
        }
      } else {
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
      _checkStep('$id step $i', p, r, {line[i]}, tactic, window, top);
    } else {
      final best = r.rootMoves.first.score;
      expect(r.scoreOf(m)!, greaterThanOrEqualTo(best - _planWindow),
          reason: '$id step $i: reply ${line[i]} is not a reasonable '
              'defence. $top');
    }
    p = p.play(m);
  }
}

void _checkStep(String id, Position p, SearchResult r, Set<String> accepted,
    bool tactic, int window, String top) {
  final best = r.rootMoves.first.score;
  final acc = r.rootMoves.where((x) => accepted.contains(x.move.uci));
  final rest = r.rootMoves.where((x) => !accepted.contains(x.move.uci));
  expect(acc.length, accepted.length, reason: '$id: illegal solution');
  if (!tactic) {
    for (final a in acc) {
      expect(a.score, greaterThanOrEqualTo(best - window),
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
