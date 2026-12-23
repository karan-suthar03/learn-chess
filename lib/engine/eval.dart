// Static evaluation: material, piece-square tables (tapered between middle
// game and endgame), pawn structure, mobility, king safety, and a "mop-up"
// term that drives a lone king to the edge in won endgames (and, from the
// defender's point of view, keeps it central and free).

import 'dart:typed_data';

import 'board.dart';
import 'kpk.dart';

const List<int> _mgValue = [0, 100, 320, 330, 500, 900, 0];
const List<int> _egValue = [0, 120, 300, 320, 520, 920, 0];
const List<int> _phaseInc = [0, 0, 1, 1, 2, 4, 0];

// Tables are written as seen from White with rank 8 on the first line.
// A white piece on square s uses index s ^ 56; a black piece uses s.
const List<int> _pawnMg = [
  0, 0, 0, 0, 0, 0, 0, 0, //
  50, 50, 50, 50, 50, 50, 50, 50,
  10, 10, 20, 30, 30, 20, 10, 10,
  5, 5, 10, 25, 25, 10, 5, 5,
  0, 0, 0, 20, 20, 0, 0, 0,
  5, -5, -10, 0, 0, -10, -5, 5,
  5, 10, 10, -20, -20, 10, 10, 5,
  0, 0, 0, 0, 0, 0, 0, 0,
];
const List<int> _pawnEg = [
  0, 0, 0, 0, 0, 0, 0, 0, //
  80, 80, 80, 80, 80, 80, 80, 80,
  50, 50, 50, 50, 50, 50, 50, 50,
  30, 30, 30, 30, 30, 30, 30, 30,
  15, 15, 15, 15, 15, 15, 15, 15,
  5, 5, 5, 5, 5, 5, 5, 5,
  0, 0, 0, 0, 0, 0, 0, 0,
  0, 0, 0, 0, 0, 0, 0, 0,
];
const List<int> _knight = [
  -50, -40, -30, -30, -30, -30, -40, -50, //
  -40, -20, 0, 0, 0, 0, -20, -40,
  -30, 0, 10, 15, 15, 10, 0, -30,
  -30, 5, 15, 20, 20, 15, 5, -30,
  -30, 0, 15, 20, 20, 15, 0, -30,
  -30, 5, 10, 15, 15, 10, 5, -30,
  -40, -20, 0, 5, 5, 0, -20, -40,
  -50, -40, -30, -30, -30, -30, -40, -50,
];
const List<int> _bishop = [
  -20, -10, -10, -10, -10, -10, -10, -20, //
  -10, 0, 0, 0, 0, 0, 0, -10,
  -10, 0, 5, 10, 10, 5, 0, -10,
  -10, 5, 5, 10, 10, 5, 5, -10,
  -10, 0, 10, 10, 10, 10, 0, -10,
  -10, 10, 10, 10, 10, 10, 10, -10,
  -10, 5, 0, 0, 0, 0, 5, -10,
  -20, -10, -10, -10, -10, -10, -10, -20,
];
const List<int> _rook = [
  0, 0, 0, 0, 0, 0, 0, 0, //
  5, 10, 10, 10, 10, 10, 10, 5,
  -5, 0, 0, 0, 0, 0, 0, -5,
  -5, 0, 0, 0, 0, 0, 0, -5,
  -5, 0, 0, 0, 0, 0, 0, -5,
  -5, 0, 0, 0, 0, 0, 0, -5,
  -5, 0, 0, 0, 0, 0, 0, -5,
  0, 0, 0, 5, 5, 0, 0, 0,
];
const List<int> _queen = [
  -20, -10, -10, -5, -5, -10, -10, -20, //
  -10, 0, 0, 0, 0, 0, 0, -10,
  -10, 0, 5, 5, 5, 5, 0, -10,
  -5, 0, 5, 5, 5, 5, 0, -5,
  0, 0, 5, 5, 5, 5, 0, -5,
  -10, 5, 5, 5, 5, 5, 0, -10,
  -10, 0, 5, 0, 0, 0, 0, -10,
  -20, -10, -10, -5, -5, -10, -10, -20,
];
const List<int> _kingMg = [
  -30, -40, -40, -50, -50, -40, -40, -30, //
  -30, -40, -40, -50, -50, -40, -40, -30,
  -30, -40, -40, -50, -50, -40, -40, -30,
  -30, -40, -40, -50, -50, -40, -40, -30,
  -20, -30, -30, -40, -40, -30, -30, -20,
  -10, -20, -20, -20, -20, -20, -20, -10,
  20, 20, 0, 0, 0, 0, 20, 20,
  20, 30, 10, 0, 0, 10, 30, 20,
];
const List<int> _kingEg = [
  -50, -40, -30, -20, -20, -30, -40, -50, //
  -30, -20, -10, 0, 0, -10, -20, -30,
  -30, -10, 20, 30, 30, 20, -10, -30,
  -30, -10, 30, 40, 40, 30, -10, -30,
  -30, -10, 30, 40, 40, 30, -10, -30,
  -30, -10, 20, 30, 30, 20, -10, -30,
  -30, -30, 0, 0, 0, 0, -30, -30,
  -50, -30, -30, -30, -30, -30, -30, -50,
];

const List<int> _passedMg = [0, 5, 10, 15, 25, 40, 60, 0];
const List<int> _passedEg = [0, 10, 20, 35, 60, 100, 150, 0];

int _centerDistance(int s) {
  final f = s & 7, r = s >> 3;
  final df = f < 4 ? 3 - f : f - 4;
  final dr = r < 4 ? 3 - r : r - 4;
  return df + dr; // 0..6
}

int _chebyshev(int a, int b) {
  final df = ((a & 7) - (b & 7)).abs();
  final dr = ((a >> 3) - (b >> 3)).abs();
  return df > dr ? df : dr;
}

int _manhattan(int a, int b) =>
    ((a & 7) - (b & 7)).abs() + ((a >> 3) - (b >> 3)).abs();

final Int8List _pawnFiles = Int8List(16);

/// Evaluation in centipawns from the point of view of the side to move.
int evaluate(EngineBoard b) {
  final sq = b.sq;
  var mgW = 0, mgB = 0, egW = 0, egB = 0, phase = 0;
  var matW = 0, matB = 0; // non-pawn material in centipawns
  var pawnsW = 0, pawnsB = 0, bishopsW = 0, bishopsB = 0;
  var knightsW = 0, knightsB = 0, heavyW = 0, heavyB = 0;
  final pf = _pawnFiles..fillRange(0, 16, 0);
  var lastPawn = -1;

  for (var s = 0; s < 64; s++) {
    final p = sq[s];
    if (p == 0) continue;
    final t = p > 0 ? p : -p;
    final white = p > 0;
    final idx = white ? s ^ 56 : s;
    var mg = _mgValue[t], eg = _egValue[t];
    switch (t) {
      case kPawn:
        mg += _pawnMg[idx];
        eg += _pawnEg[idx];
        pf[(white ? 0 : 8) + (s & 7)]++;
        lastPawn = s;
        if (white) {
          pawnsW++;
        } else {
          pawnsB++;
        }
      case kKnight:
        mg += _knight[idx];
        eg += _knight[idx];
        final mob = _knightMobility(sq, s, white);
        mg += (mob - 4) * 4;
        eg += (mob - 4) * 4;
        if (white) {
          knightsW++;
        } else {
          knightsB++;
        }
      case kBishop:
        mg += _bishop[idx];
        eg += _bishop[idx];
        final mob = _slideMobility(sq, s, 4, 8, white);
        mg += (mob - 6) * 5;
        eg += (mob - 6) * 5;
        if (white) {
          bishopsW++;
        } else {
          bishopsB++;
        }
      case kRook:
        mg += _rook[idx];
        eg += _rook[idx];
        final mob = _slideMobility(sq, s, 0, 4, white);
        mg += (mob - 7) * 2;
        eg += (mob - 7) * 4;
        if (white) {
          heavyW++;
        } else {
          heavyB++;
        }
      case kQueen:
        mg += _queen[idx];
        eg += _queen[idx];
        final mob = _slideMobility(sq, s, 0, 8, white);
        mg += (mob - 13);
        eg += (mob - 13) * 2;
        if (white) {
          heavyW++;
        } else {
          heavyB++;
        }
      case kKing:
        mg += _kingMg[idx];
        eg += _kingEg[idx];
    }
    phase += _phaseInc[t];
    if (t != kPawn && t != kKing) {
      if (white) {
        matW += _mgValue[t];
      } else {
        matB += _mgValue[t];
      }
    }
    if (white) {
      mgW += mg;
      egW += eg;
    } else {
      mgB += mg;
      egB += eg;
    }
  }

  // Insufficient material: no pawns and at most a minor piece each.
  if (pawnsW == 0 && pawnsB == 0 && matW <= 330 && matB <= 330) return 0;

  // Bishop and rook pawn(s) against a lone king: a draw when the bishop
  // can't control the promotion corner and the defending king is there.
  if (bishopsW > 0 &&
      knightsW == 0 &&
      heavyW == 0 &&
      pawnsW > 0 &&
      matB == 0 &&
      pawnsB == 0 &&
      _wrongBishopDraw(sq, b.kingSq[1], true)) {
    return 0;
  }
  if (bishopsB > 0 &&
      knightsB == 0 &&
      heavyB == 0 &&
      pawnsB > 0 &&
      matW == 0 &&
      pawnsW == 0 &&
      _wrongBishopDraw(sq, b.kingSq[0], false)) {
    return 0;
  }

  // King and pawn against king: known exactly.
  final kpkBonus = matW == 0 && matB == 0 && pawnsW + pawnsB == 1
      ? _kpk(b, lastPawn, pawnsW == 1)
      : null;
  if (kpkBonus == 0) return 0;

  // Pawn structure and rooks on open files.
  for (var s = 0; s < 64; s++) {
    final p = sq[s];
    if (p != kPawn && p != -kPawn && p != kRook && p != -kRook) continue;
    final white = p > 0;
    final f = s & 7;
    final own = white ? 0 : 8;
    final opp = white ? 8 : 0;
    var mg = 0, eg = 0;
    if (p == kRook || p == -kRook) {
      if (pf[own + f] == 0) {
        if (pf[opp + f] == 0) {
          mg += 20;
          eg += 10;
        } else {
          mg += 10;
          eg += 5;
        }
      }
    } else {
      if (pf[own + f] > 1) {
        mg -= 8;
        eg -= 15;
      }
      final leftOwn = f > 0 ? pf[own + f - 1] : 0;
      final rightOwn = f < 7 ? pf[own + f + 1] : 0;
      if (leftOwn == 0 && rightOwn == 0) {
        mg -= 10;
        eg -= 10;
      }
      if (_isPassed(sq, s, white)) {
        final rel = white ? (s >> 3) : 7 - (s >> 3);
        mg += _passedMg[rel];
        eg += _passedEg[rel];
        eg += _passedKingTerm(b, s, white, rel, white ? matB : matW);
      }
    }
    if (white) {
      mgW += mg;
      egW += eg;
    } else {
      mgB += mg;
      egB += eg;
    }
  }

  if (bishopsW >= 2) {
    mgW += 30;
    egW += 50;
  }
  if (bishopsB >= 2) {
    mgB += 30;
    egB += 50;
  }

  // King shelter in the middle game.
  mgW += _kingShelter(sq, b.kingSq[0], true);
  mgB += _kingShelter(sq, b.kingSq[1], false);

  if (phase > 24) phase = 24;
  var score = ((mgW - mgB) * phase + (egW - egB) * (24 - phase)) ~/ 24;

  // Mop-up: one side has only its king (and no pawns) left.
  final wk = b.kingSq[0], bk = b.kingSq[1];
  if (wk >= 0 && bk >= 0) {
    if (matB == 0 &&
        pawnsB == 0 &&
        _canMate(matW, heavyW, bishopsW, knightsW, pawnsW)) {
      score += _mopUp(b, wk, bk, 1);
    } else if (matW == 0 &&
        pawnsW == 0 &&
        _canMate(matB, heavyB, bishopsB, knightsB, pawnsB)) {
      score -= _mopUp(b, bk, wk, 0);
    }
  }

  // Drawish: the stronger side has no pawns and only a minor piece more.
  if (score > 0 && pawnsW == 0 && matW - matB <= 330 && heavyW == 0) {
    score ~/= 8;
  } else if (score < 0 && pawnsB == 0 && matB - matW <= 330 && heavyB == 0) {
    score ~/= 8;
  }

  score += kpkBonus ?? 0;
  return (b.side == 0 ? score : -score) + 10; // small tempo bonus
}

/// For king, bishop(s) and pawns against a lone king: true when every pawn
/// of the strong side ([white]) is on the same rook file, no bishop stands on
/// the colour of the promotion square, and the defending king [weakK] stands
/// on or next to that square. The defender then just shuffles in the corner.
bool _wrongBishopDraw(Int8List sq, int weakK, bool white) {
  if (weakK < 0) return false;
  final pawn = white ? kPawn : -kPawn;
  final bishop = white ? kBishop : -kBishop;
  var file = -1;
  for (var s = 0; s < 64; s++) {
    final q = sq[s];
    if (q == pawn) {
      final f = s & 7;
      if (f != 0 && f != 7) return false;
      if (file >= 0 && f != file) return false;
      file = f;
    }
  }
  if (file < 0) return false;
  final promo = white ? 56 + file : file;
  final promoDark = ((promo & 7) + (promo >> 3)) % 2 == 0;
  for (var s = 0; s < 64; s++) {
    if (sq[s] != bishop) continue;
    final dark = ((s & 7) + (s >> 3)) % 2 == 0;
    if (dark == promoDark) return false;
  }
  return _chebyshev(weakK, promo) <= 1;
}

/// For king and pawn against king: 0 if drawn, else a bonus (from White's
/// view) that sets wins clearly apart from draws. Null without both kings.
int? _kpk(EngineBoard b, int pawn, bool white) {
  final us = white ? 0 : 1;
  final strongK = b.kingSq[us], weakK = b.kingSq[us ^ 1];
  if (strongK < 0 || weakK < 0) return null;
  final win = kpkIsWin(
    strongKing: strongK,
    pawn: pawn,
    weakKing: weakK,
    pawnIsWhite: white,
    strongToMove: b.side == us,
  );
  if (!win) return 0;
  return white ? 400 : -400;
}

bool _canMate(int mat, int heavy, int bishops, int knights, int pawns) {
  if (heavy > 0 || pawns > 0) return true;
  if (bishops >= 2) return true;
  if (bishops >= 1 && knights >= 1) return true;
  return false;
}

/// Bonus for the strong side: push the weak king to the edge, bring the
/// strong king close, and take squares away from the weak king.
int _mopUp(EngineBoard b, int strongK, int weakK, int weakSide) {
  var bonus = 10 * _centerDistance(weakK);
  bonus += 4 * (14 - _manhattan(strongK, weakK));
  var freedom = 0;
  for (final t in kingTargets[weakK]) {
    final q = b.sq[t];
    if (q != 0 && (q > 0) == (weakSide == 0)) continue;
    if (!b.attacked(t, weakSide ^ 1)) freedom++;
  }
  bonus += 6 * (8 - freedom);
  return bonus + 200;
}

bool _isPassed(Int8List sq, int s, bool white) {
  final f = s & 7, r = s >> 3;
  final enemy = white ? -kPawn : kPawn;
  final dir = white ? 1 : -1;
  for (var rr = r + dir; rr >= 0 && rr < 8; rr += dir) {
    for (var ff = f - 1; ff <= f + 1; ff++) {
      if (ff < 0 || ff > 7) continue;
      if (sq[rr * 8 + ff] == enemy) return false;
    }
  }
  return true;
}

/// Endgame king support for a passed pawn plus the "rule of the square"
/// when the defender has no pieces left.
int _passedKingTerm(
  EngineBoard b,
  int s,
  bool white,
  int rel,
  int defenderMaterial,
) {
  final us = white ? 0 : 1;
  final ownK = b.kingSq[us], oppK = b.kingSq[us ^ 1];
  if (ownK < 0 || oppK < 0) return 0;
  final promo = white ? 56 + (s & 7) : (s & 7);
  var bonus = (_chebyshev(oppK, promo) - _chebyshev(ownK, promo)) * 5 * rel;
  if (defenderMaterial == 0) {
    var dist = 7 - rel;
    if (rel == 1) dist = 5;
    final oppToMove = b.side != us;
    final kingDist = _chebyshev(oppK, promo) - (oppToMove ? 1 : 0);
    // Own king in front of the pawn can block it; skip that case.
    if (kingDist > dist && !_ownPieceAhead(b.sq, s, white)) bonus += 500;
  }
  return bonus;
}

bool _ownPieceAhead(Int8List sq, int s, bool white) {
  final dir = white ? 8 : -8;
  for (var t = s + dir; t >= 0 && t < 64; t += dir) {
    final q = sq[t];
    if (q != 0 && (q > 0) == white) return true;
  }
  return false;
}

int _kingShelter(Int8List sq, int k, bool white) {
  if (k < 0) return 0;
  final r = k >> 3;
  final rel = white ? r : 7 - r;
  if (rel > 1) return -20; // king wandered forward in the middle game
  final f = k & 7;
  if (f >= 3 && f <= 4) return 0; // still in the centre: PST handles it
  final pawn = white ? kPawn : -kPawn;
  final dir = white ? 8 : -8;
  var score = 0;
  for (var ff = f - 1; ff <= f + 1; ff++) {
    if (ff < 0 || ff > 7) continue;
    final one = k - f + ff + dir;
    final two = one + dir;
    if (one >= 0 && one < 64 && sq[one] == pawn) {
      score += 12;
    } else if (two >= 0 && two < 64 && sq[two] == pawn) {
      score += 6;
    } else {
      score -= 12;
    }
  }
  return score;
}

int _knightMobility(Int8List sq, int s, bool white) {
  var n = 0;
  for (final t in knightTargets[s]) {
    final q = sq[t];
    if (q == 0 || (q > 0) != white) n++;
  }
  return n;
}

int _slideMobility(Int8List sq, int s, int d0, int d1, bool white) {
  var n = 0;
  final rs = rays[s];
  for (var d = d0; d < d1; d++) {
    final ray = rs[d];
    for (var i = 0; i < ray.length; i++) {
      final q = sq[ray[i]];
      if (q == 0) {
        n++;
      } else {
        if ((q > 0) != white) n++;
        break;
      }
    }
  }
  return n;
}
