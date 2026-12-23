// Engine checks for stage 5, units 9-13 (isolated queen's pawn, Carlsbad
// and hanging pawns, fortresses, deeper repertoire, stage check).
//
// findMove exercises are checked in one of four ways:
// - tactics: the accepted move is the engine's best and at least
//   [_tacticMargin] centipawns better than every other move (or a mate);
// - wrong-bishop endings: checked exactly with a small solver ([Kbpk]):
//   every accepted move holds the draw and every other move loses;
// - lines (opening move orders): every learner move is within
//   [_lineWindow] of the engine's best, every reply within [_replyWindow]
//   of the best reply, and the learner is not worse than [_lineFloor] at
//   the end;
// - plans (everything else): the engine's best move is accepted, every
//   accepted move is within [_planWindow] of it, and every move that is
//   not accepted is more than [_planGap] worse.
// Moves listed under `wrong` must be at least [_planGap] worse than the
// best move.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:learn_chess/chess/position.dart';
import 'package:learn_chess/engine/kpk.dart';
import 'package:learn_chess/engine/search.dart';

const _files = [
  'assets/course/stage5/u09_iqp.json',
  'assets/course/stage5/u10_carlsbad_hanging.json',
  'assets/course/stage5/u11_fortresses.json',
  'assets/course/stage5/u12_repertoire_deeper.json',
  'assets/course/stage5/u13_checkpoint.json',
];

const _depth = 5;
const _nodes = 600000;
const _tacticMargin = 150;
const _planWindow = 60;
const _planGap = 40;
const _lineWindow = 75;
const _replyWindow = 80;
const _lineFloor = -80;

const _tactics = {
  's5u09-l2-e3',
  's5u09-l5-e1',
  's5u09-l5-e4',
  's5u11-l1-e6',
  's5u11-l4-e5',
  's5u13-l1-e2',
};

/// Exercises that need a deeper search (pawn races).
const _deeper = {'s5u13-l1-e2': 9};

/// Wrong-bishop endings, solved exactly.
const _kbpkExercises = {
  's5u11-l1-e4',
  's5u11-l1-e5',
  's5u11-l4-e4',
  's5u11-l5-e1',
  's5u13-l1-e7',
};

final Kbpk _kbpk = Kbpk();

SearchResult _search(Position p, [int depth = _depth]) =>
    search(p, maxDepth: depth, nodeLimit: _nodes, exactRootScores: true);

String _top(Position p, SearchResult r) => r.rootMoves
    .take(6)
    .map((x) => '${p.san(x.move)}=${x.score}')
    .join(' ');

int _scoreOf(SearchResult r, String uci) =>
    r.rootMoves.firstWhere((x) => x.move.uci == uci).score;

void main() {
  for (final path in _files) {
    final unit =
        jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;
    group(path, () {
      for (final l in unit['lessons'] as List) {
        for (final e in (l as Map<String, dynamic>)['exercises'] as List) {
          final ex = e as Map<String, dynamic>;
          final id = ex['id'] as String;
          if (ex['type'] == 'findMove') {
            test(id, () => _checkFindMove(ex));
          }
          if (ex['type'] == 'playout' && ex['goal'] == 'draw') {
            test('$id start is a draw', () => _checkDrawStart(ex));
          }
        }
      }
    });
  }

  test('claims in explanations hold', () {
    // u09: after Bxf6 Bxf6, Qxh7 is mate.
    _expectMateAfter(
        'r2q1rk1/pb2bppp/1pn1pn2/6B1/3P4/P1NQ1N2/1PB2PPP/R3R1K1 w - - 0 15',
        ['g5f6', 'e7f6'],
        'd3h7');
    // u09: d5 exd5 Bxf6 Bxf6 Qxh7+ Kf8 Qh8 mate.
    _expectMateAfter(
        '2rqr1k1/pb2bppp/1pn1pn2/6B1/3P4/P1NQ1N2/1PB2PPP/3RR1K1 w - - 0 16',
        ['d4d5', 'e6d5', 'g5f6', 'e7f6', 'd3h7', 'g8f8'],
        'h7h8');
    // u09/u13: after Bxf6 Bxf6 the bishop takes h7 with check, and the
    // king can't take it back.
    final h7 = _play(
        '2rqr1k1/pp1bbppp/2n1pn2/6B1/3P4/2NB1N2/PPQ2PPP/3RR1K1 w - - 0 15',
        ['g5f6', 'e7f6', 'd3h7']);
    expect(h7.inCheck(), isTrue);
    expect(h7.legalMoves().any((m) => m.to == parseSquare('h7')), isFalse);
    // u12: in the Spanish, Bxc6 dxc6 Nxe5 is met by ...Qd4.
    final ruy = _play(
        'r1bqkbnr/1ppp1ppp/p1n5/1B2p3/4P3/5N2/PPPP1PPP/RNBQK2R w KQkq - 0 4',
        ['b5c6', 'd7c6', 'f3e5']);
    final r = _search(ruy);
    expect(r.rootMoves.take(3).map((x) => x.move.uci), contains('d8d4'));
    expect(_scoreOf(r, 'd8d4'), greaterThan(-60));
    // u11: Qxc2 with the king on a1 is stalemate; the show is stalemate.
    expect(_play('7K/8/8/8/2Q5/8/2p5/k7 w - - 0 1', ['c4c2']).isStalemate,
        isTrue);
    expect(Position.fromFen('8/8/8/8/8/1Q6/p7/k1K5 b - - 0 1').isStalemate,
        isTrue);
  });

  test('wrong-bishop claims hold (exact)', () {
    // u11 show: a draw.
    expect(_kbpk.whiteWins('7k/8/5K2/7P/2B5/8/8/8 b - - 0 1'), isFalse);
    // u11: after ...Kf8? h6 White wins.
    expect(_kbpk.whiteWins('5k2/8/7P/8/4K3/1B6/8/8 b - - 0 1'), isTrue);
    // After ...Nxb7 Bxb7 it's a draw (both colours).
    expect(_kbpk.whiteWins('8/1B4k1/8/7P/8/8/5K2/8 b - - 0 1'), isFalse);
    // Sanity: with the king far away White wins.
    expect(_kbpk.whiteWins('k7/8/8/7P/8/3B4/8/7K b - - 0 1'), isTrue);
  });
}

Position _play(String fen, List<String> moves) {
  var p = Position.fromFen(fen);
  for (final u in moves) {
    final m = Move.parseUci(u);
    expect(p.isLegal(m), isTrue, reason: '$u in ${p.fen}');
    p = p.play(m);
  }
  return p;
}

void _expectMateAfter(String fen, List<String> moves, String mate) {
  final p = _play(fen, [...moves, mate]);
  expect(p.isCheckmate, isTrue, reason: 'not mate: ${p.fen}');
}

/// Normalised colour flip so the solver always sees White as the strong
/// side.
String _asWhiteStrong(Position p) {
  final strongIsWhite = p.board
      .any((x) => x != null && x.side == Side.white && x.type != PieceType.king);
  if (strongIsWhite) return p.fen;
  final parts = p.fen.split(' ');
  final rows = parts[0].split('/').reversed.map((r) => r
      .split('')
      .map((c) => c == c.toUpperCase() ? c.toLowerCase() : c.toUpperCase())
      .join());
  return '${rows.join('/')} ${parts[1] == 'w' ? 'b' : 'w'} - - 0 1';
}

void _checkDrawStart(Map<String, dynamic> ex) {
  final p = Position.fromFen(ex['fen'] as String);
  final pieces = p.board.where((x) => x != null).map((x) => x!.type).toList();
  if (pieces.contains(PieceType.bishop)) {
    expect(_kbpk.whiteWins(_asWhiteStrong(p)), isFalse,
        reason: '${ex['id']} is not a draw');
  }
  // Queen against a rook pawn on the seventh with the strong king far
  // away is a book draw; here we only check the shape of the position.
  if (pieces.contains(PieceType.queen)) {
    final pawn = p.board.indexWhere((x) => x?.type == PieceType.pawn);
    expect(fileOf(pawn) == 0 || fileOf(pawn) == 7, isTrue);
    final wk = p.kingSquare(Side.white)!;
    expect((fileOf(wk) - fileOf(pawn)).abs(), greaterThanOrEqualTo(6));
  }
}

void _checkFindMove(Map<String, dynamic> ex) {
  final id = ex['id'] as String;
  final p = Position.fromFen(ex['fen'] as String);
  final solutions = ((ex['solutions'] as List?) ?? []).cast<String>();
  final line = ((ex['line'] as List?) ?? []).cast<String>();

  if (_kbpkExercises.contains(id)) {
    for (final m in p.legalMoves()) {
      final after = p.play(m);
      final lost = _kbpk.whiteWins(_asWhiteStrong(after));
      if (solutions.contains(m.uci)) {
        expect(lost, isFalse, reason: '$id: ${p.san(m)} should hold');
      } else {
        expect(lost, isTrue, reason: '$id: ${p.san(m)} also holds');
      }
    }
    return;
  }

  if (line.isNotEmpty) {
    var q = p;
    for (var i = 0; i < line.length; i++) {
      final r = _search(q);
      final s = _scoreOf(r, line[i]);
      final window = i.isEven ? _lineWindow : _replyWindow;
      expect(s, greaterThanOrEqualTo(r.score - window),
          reason: '$id move ${i + 1} ${q.san(Move.parseUci(line[i]))}: ${_top(q, r)}');
      q = q.play(Move.parseUci(line[i]));
    }
    final end = _search(q);
    expect(-end.score, greaterThanOrEqualTo(_lineFloor),
        reason: '$id ends badly: ${end.score}');
    return;
  }

  final r = _search(p, _deeper[id] ?? _depth);
  final best = r.score;
  final info = '$id: ${_top(p, r)}';

  if (ex['goal'] == 'mate') {
    expect(isMateScore(best), isTrue, reason: info);
    return;
  }

  expect(solutions, contains(r.bestMove!.uci), reason: info);
  final others = r.rootMoves.where((x) => !solutions.contains(x.move.uci));
  final second = others.isEmpty ? -100000 : others.first.score;
  if (_tactics.contains(id)) {
    expect(solutions.length, 1, reason: info);
    if (!isMateScore(best)) {
      expect(best - second, greaterThanOrEqualTo(_tacticMargin), reason: info);
    }
  } else {
    for (final s in solutions) {
      expect(_scoreOf(r, s), greaterThanOrEqualTo(best - _planWindow),
          reason: '$info ($s)');
    }
    expect(second, lessThan(best - _planGap), reason: info);
  }
  final wrong = ((ex['wrong'] as Map?) ?? {}).keys.cast<String>();
  for (final w in wrong) {
    expect(_scoreOf(r, w), lessThan(best - _planGap), reason: '$info wrong $w');
  }
  if (id == 's5u11-l1-e6' || id == 's5u11-l4-e5') {
    // Trading into the wrong bishop: after the capture and the recapture
    // the ending is a draw.
    final after = p.play(Move.parseUci(solutions.first));
    final recapture = after.legalMoves().firstWhere(
        (m) => m.to == Move.parseUci(solutions.first).to);
    expect(_kbpk.whiteWins(_asWhiteStrong(after.play(recapture))), isFalse,
        reason: id);
  }
}

/// Exact solver for king, bishop and rook pawn against king where the
/// bishop does not control the promotion square (the "wrong bishop").
/// Normalised: White is strong, the pawn is on the h-file, the bishop on
/// light squares. Black draws as soon as the king reaches g7, g8, h7 or h8
/// (from there it can always step back to h8 or g8, which a light bishop
/// never controls). Everything not proved won for White is a draw.
class Kbpk {
  Kbpk() {
    _solve();
  }

  static const _zone = {54, 55, 62, 63}; // g7 h7 g8 h8
  final _win = Uint8List(2 * 6 * 64 * 64 * 64);

  static int _idx(int side, int pi, int wk, int bk, int b) =>
      (((side * 6 + pi) * 64 + wk) * 64 + bk) * 64 + b;
  static int _psq(int pi) => (pi + 1) * 8 + 7; // h2..h7
  static bool _light(int sq) => ((sq >> 3) + (sq & 7)) % 2 == 1;
  static bool _adj(int a, int b) =>
      ((a >> 3) - (b >> 3)).abs() <= 1 && ((a & 7) - (b & 7)).abs() <= 1;

  static const _kd = [
    [1, 0], [-1, 0], [0, 1], [0, -1], [1, 1], [1, -1], [-1, 1], [-1, -1]
  ];
  static const _bd = [
    [1, 1], [1, -1], [-1, 1], [-1, -1]
  ];

  static Iterable<int> _steps(int sq) sync* {
    final r = sq >> 3, f = sq & 7;
    for (final d in _kd) {
      final rr = r + d[0], ff = f + d[1];
      if (rr >= 0 && rr < 8 && ff >= 0 && ff < 8) yield rr * 8 + ff;
    }
  }

  /// Squares a bishop on [b] attacks, with [block] occupied squares.
  static bool _bishopHits(int b, int target, int x1, int x2) {
    final r = b >> 3, f = b & 7;
    for (final d in _bd) {
      var rr = r + d[0], ff = f + d[1];
      while (rr >= 0 && rr < 8 && ff >= 0 && ff < 8) {
        final s = rr * 8 + ff;
        if (s == target) return true;
        if (s == x1 || s == x2) break;
        rr += d[0];
        ff += d[1];
      }
    }
    return false;
  }

  static bool _valid(int side, int p, int wk, int bk, int b) {
    if (wk == bk || wk == p || bk == p || b == wk || b == bk || b == p) {
      return false;
    }
    if (_adj(wk, bk)) return false;
    if (side == 0) {
      // Black, not to move, can't be in check.
      if (bk == p + 7) return false; // pawn on h attacks g-file square
      if (_bishopHits(b, bk, wk, p)) return false;
    }
    return true;
  }

  /// Black king moves from bk: list of results. Each result is either a
  /// target square (normal move) or a capture code.
  bool _blackWinForWhite(int pi, int wk, int bk, int b) {
    final p = _psq(pi);
    var any = false;
    for (final t in _steps(bk)) {
      if (t == wk || _adj(t, wk)) continue;
      if (t == p + 7) continue; // attacked by the pawn
      if (t != b && _bishopHits(b, t, wk, p)) continue;
      if (t == p) {
        // Capture the pawn: legal if not defended by king or bishop.
        if (_adj(p, wk) || _bishopHits(b, p, wk, -1)) continue;
        any = true;
        return false; // draw
      }
      if (t == b) {
        if (_adj(b, wk) || b == p + 7) continue; // defended
        any = true;
        if (!kpkIsWin(
            strongKing: wk, pawn: p, weakKing: t, pawnIsWhite: true, strongToMove: true)) {
          return false;
        }
        continue;
      }
      any = true;
      if (_zone.contains(t)) return false;
      if (_win[_idx(0, pi, wk, t, b)] == 0) return false;
    }
    if (!any) {
      // Mate or stalemate.
      return bk == p + 7 || _bishopHits(b, bk, wk, p);
    }
    return true;
  }

  bool _whiteWins(int pi, int wk, int bk, int b) {
    final p = _psq(pi);
    // Pawn moves.
    final one = p + 8;
    if (one != wk && one != bk && one != b) {
      if (pi == 5) {
        if (!_stalemateAfterPromotion(wk, bk, b)) return true;
      } else if (_win[_idx(1, pi + 1, wk, bk, b)] == 1) {
        return true;
      }
      if (pi == 0) {
        final two = p + 16;
        if (two != wk && two != bk && two != b &&
            _win[_idx(1, 2, wk, bk, b)] == 1) {
          return true;
        }
      }
    }
    // King moves.
    for (final t in _steps(wk)) {
      if (t == p || t == b || t == bk || _adj(t, bk)) continue;
      if (_win[_idx(1, pi, t, bk, b)] == 1) return true;
    }
    // Bishop moves.
    final r = b >> 3, f = b & 7;
    for (final d in _bd) {
      var rr = r + d[0], ff = f + d[1];
      while (rr >= 0 && rr < 8 && ff >= 0 && ff < 8) {
        final s = rr * 8 + ff;
        if (s == wk || s == p || s == bk) break;
        if (_win[_idx(1, pi, wk, bk, s)] == 1) return true;
        rr += d[0];
        ff += d[1];
      }
    }
    return false;
  }

  bool _stalemateAfterPromotion(int wk, int bk, int b) {
    const q = 63;
    bool queenHits(int t) {
      final r = q >> 3, f = q & 7, tr = t >> 3, tf = t & 7;
      final dr = (tr - r).sign, df = (tf - f).sign;
      if (!(tr == r || tf == f || (tr - r).abs() == (tf - f).abs())) return false;
      var rr = r + dr, ff = f + df;
      while (rr * 8 + ff != t) {
        final s = rr * 8 + ff;
        if (s == wk || s == b) return false;
        rr += dr;
        ff += df;
      }
      return true;
    }
    final inCheck = queenHits(bk) || _bishopHits(b, bk, wk, q);
    if (inCheck) return false;
    for (final t in _steps(bk)) {
      if (t == wk || _adj(t, wk)) continue;
      if (queenHits(t)) continue;
      if (t != b && _bishopHits(b, t, wk, q)) continue;
      if (t == b && (_adj(b, wk) || queenHits(b))) continue;
      return false;
    }
    return true;
  }

  void _solve() {
    final lights = [for (var s = 0; s < 64; s++) if (_light(s)) s];
    var changed = true;
    while (changed) {
      changed = false;
      for (var pi = 0; pi < 6; pi++) {
        final p = _psq(pi);
        for (var wk = 0; wk < 64; wk++) {
          for (var bk = 0; bk < 64; bk++) {
            if (_zone.contains(bk)) continue;
            for (final b in lights) {
              final iw = _idx(0, pi, wk, bk, b);
              if (_win[iw] == 0 && _valid(0, p, wk, bk, b) && _whiteWins(pi, wk, bk, b)) {
                _win[iw] = 1;
                changed = true;
              }
              final ib = _idx(1, pi, wk, bk, b);
              if (_win[ib] == 0 && _valid(1, p, wk, bk, b) && _blackWinForWhite(pi, wk, bk, b)) {
                _win[ib] = 1;
                changed = true;
              }
            }
          }
        }
      }
    }
  }

  /// Whether White (K, bishop, rook pawn) wins in [fen]. The bishop must
  /// not control the promotion square.
  bool whiteWins(String fen) {
    final pos = Position.fromFen(fen);
    int? wk, bk, b, p;
    for (var s = 0; s < 64; s++) {
      final x = pos.board[s];
      if (x == null) continue;
      if (x.side == Side.black) {
        if (x.type != PieceType.king) throw ArgumentError('black has more than a king');
        bk = s;
      } else if (x.type == PieceType.king) {
        wk = s;
      } else if (x.type == PieceType.bishop) {
        b = s;
      } else if (x.type == PieceType.pawn) {
        p = s;
      } else {
        throw ArgumentError('unexpected piece');
      }
    }
    if (p == null) return false;
    if (b == null) {
      return kpkIsWin(
          strongKing: wk!,
          pawn: p,
          weakKing: bk!,
          pawnIsWhite: true,
          strongToMove: pos.turn == Side.white);
    }
    var mirror = (p & 7) == 0;
    if (!mirror && (p & 7) != 7) throw ArgumentError('not a rook pawn');
    int m(int s) => mirror ? (s ^ 7) : s;
    wk = m(wk!);
    bk = m(bk!);
    b = m(b);
    p = m(p);
    if (!_light(b)) throw ArgumentError('bishop controls the promotion square');
    if (_zone.contains(bk)) return false;
    final pi = (p >> 3) - 1;
    return _win[_idx(pos.turn == Side.white ? 0 : 1, pi, wk, bk, b)] == 1;
  }
}
