// King and pawn against king: an exact win/draw table.
//
// Built once, on first use, by retrograde analysis (about 200,000
// positions). The strong side is normalised to White with the pawn on files
// a-d; promotion is treated as a win unless the new queen is lost at once.

import 'dart:typed_data';

import '../chess/position.dart';

const int _unknown = 0, _draw = 1, _win = 2;

Uint8List? _table;

// Index: side to move (0 = strong side) x pawn (24: files a-d, ranks 2-7)
// x strong king x weak king.
int _index(int stm, int pawnIdx, int wk, int bk) =>
    ((stm * 24 + pawnIdx) * 64 + wk) * 64 + bk;

int _pawnIndex(int psq) => ((psq >> 3) - 1) * 4 + (psq & 7);
int _pawnSquare(int idx) => ((idx >> 2) + 1) * 8 + (idx & 3);

bool _adjacent(int a, int b) {
  final df = ((a & 7) - (b & 7)).abs();
  final dr = ((a >> 3) - (b >> 3)).abs();
  return df <= 1 && dr <= 1;
}

final List<List<int>> _kingSteps = List.generate(64, (s) {
  final out = <int>[];
  for (var df = -1; df <= 1; df++) {
    for (var dr = -1; dr <= 1; dr++) {
      if (df == 0 && dr == 0) continue;
      final f = (s & 7) + df, r = (s >> 3) + dr;
      if (f >= 0 && f < 8 && r >= 0 && r < 8) out.add(r * 8 + f);
    }
  }
  return out;
});

bool _pawnAttacks(int psq, int t) {
  if ((t >> 3) != (psq >> 3) + 1) return false;
  return ((t & 7) - (psq & 7)).abs() == 1;
}

Uint8List _build() {
  final t = Uint8List(2 * 24 * 64 * 64);
  // Initial classification.
  for (var stm = 0; stm < 2; stm++) {
    for (var pi = 0; pi < 24; pi++) {
      final psq = _pawnSquare(pi);
      for (var wk = 0; wk < 64; wk++) {
        for (var bk = 0; bk < 64; bk++) {
          final i = _index(stm, pi, wk, bk);
          if (wk == bk || wk == psq || bk == psq || _adjacent(wk, bk)) {
            t[i] = _draw; // impossible
            continue;
          }
          if (stm == 0) {
            if (_pawnAttacks(psq, bk)) {
              t[i] = _draw; // impossible: weak king in check, strong to move
              continue;
            }
            if ((psq >> 3) == 6) {
              final promo = psq + 8;
              if (wk != promo &&
                  bk != promo &&
                  (!_adjacent(bk, promo) || _adjacent(wk, promo))) {
                t[i] = _win;
              }
            }
          } else {
            // Weak side to move: stalemate, or the pawn can be taken.
            var hasMove = false;
            for (final s in _kingSteps[bk]) {
              if (_adjacent(s, wk) || _pawnAttacks(psq, s)) continue;
              if (s == psq) {
                t[i] = _draw; // pawn is undefended (s not next to wk)
                break;
              }
              hasMove = true;
            }
            if (t[i] == _unknown && !hasMove) t[i] = _draw;
          }
        }
      }
    }
  }
  // Iterate until nothing changes.
  var changed = true;
  while (changed) {
    changed = false;
    for (var stm = 0; stm < 2; stm++) {
      for (var pi = 0; pi < 24; pi++) {
        final psq = _pawnSquare(pi);
        for (var wk = 0; wk < 64; wk++) {
          for (var bk = 0; bk < 64; bk++) {
            final i = _index(stm, pi, wk, bk);
            if (t[i] != _unknown) continue;
            final r = stm == 0
                ? _classifyStrong(t, psq, pi, wk, bk)
                : _classifyWeak(t, psq, pi, wk, bk);
            if (r != _unknown) {
              t[i] = r;
              changed = true;
            }
          }
        }
      }
    }
  }
  // Whatever is left can never be forced: a draw.
  for (var i = 0; i < t.length; i++) {
    if (t[i] == _unknown) t[i] = _draw;
  }
  return t;
}

int _classifyStrong(Uint8List t, int psq, int pi, int wk, int bk) {
  var allDraw = true;
  for (final s in _kingSteps[wk]) {
    if (s == psq || _adjacent(s, bk)) continue;
    final r = t[_index(1, pi, s, bk)];
    if (r == _win) return _win;
    if (r != _draw) allDraw = false;
  }
  final rank = psq >> 3;
  if (rank < 6) {
    final one = psq + 8;
    if (one != wk && one != bk) {
      final r = t[_index(1, _pawnIndex(one), wk, bk)];
      if (r == _win) return _win;
      if (r != _draw) allDraw = false;
      final two = psq + 16;
      if (rank == 1 && two != wk && two != bk) {
        final r2 = t[_index(1, _pawnIndex(two), wk, bk)];
        if (r2 == _win) return _win;
        if (r2 != _draw) allDraw = false;
      }
    }
  }
  return allDraw ? _draw : _unknown;
}

int _classifyWeak(Uint8List t, int psq, int pi, int wk, int bk) {
  var allWin = true;
  for (final s in _kingSteps[bk]) {
    if (s == psq || _adjacent(s, wk) || _pawnAttacks(psq, s)) continue;
    final r = t[_index(0, pi, wk, s)];
    if (r == _draw) return _draw;
    if (r != _win) allWin = false;
  }
  return allWin ? _win : _unknown;
}

/// Whether the side with the pawn wins with best play. Squares are 0..63
/// (a1 = 0). [pawnIsWhite] says which side owns the pawn; [strongToMove]
/// whether that side is to move. The position must be legal.
bool kpkIsWin({
  required int strongKing,
  required int pawn,
  required int weakKing,
  required bool pawnIsWhite,
  required bool strongToMove,
}) {
  var wk = strongKing, p = pawn, bk = weakKing;
  if (!pawnIsWhite) {
    wk ^= 56;
    p ^= 56;
    bk ^= 56;
  }
  if ((p & 7) > 3) {
    wk ^= 7;
    p ^= 7;
    bk ^= 7;
  }
  final r = p >> 3;
  if (r < 1 || r > 6) return false;
  final table = _table ??= _build();
  return table[_index(strongToMove ? 0 : 1, _pawnIndex(p), wk, bk)] == _win;
}

/// For a position with only two kings and one pawn: the side that wins with
/// best play (the pawn's side), or null for a draw. Throws if [p] is not
/// such a position; check with [isKpk] first.
Side? kpkWinner(Position p) {
  final pawn = p.board.indexWhere(
    (x) => x != null && x.type == PieceType.pawn,
  );
  final strong = p.board[pawn]!.side;
  final win = kpkIsWin(
    strongKing: p.kingSquare(strong)!,
    pawn: pawn,
    weakKing: p.kingSquare(strong.opposite)!,
    pawnIsWhite: strong == Side.white,
    strongToMove: p.turn == strong,
  );
  return win ? strong : null;
}

/// Whether [p] has exactly two kings and one pawn.
bool isKpk(Position p) {
  var pieces = 0, pawns = 0, kings = 0;
  for (final x in p.board) {
    if (x == null) continue;
    pieces++;
    if (x.type == PieceType.pawn) pawns++;
    if (x.type == PieceType.king) kings++;
  }
  return pieces == 3 && pawns == 1 && kings == 2;
}
