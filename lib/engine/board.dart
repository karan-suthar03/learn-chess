// Fast internal board used by the search, SEE and the tactical detectors.
//
// The public rules engine (lib/chess/position.dart) is immutable and easy to
// read, but too slow for a search. This board uses make/unmake on a small
// typed array instead. It only uses 32-bit integer operations so it behaves
// the same when compiled to JavaScript.
//
// Square numbering matches Position: a1 = 0 ... h8 = 63.
// Pieces are signed codes: pawn 1, knight 2, bishop 3, rook 4, queen 5,
// king 6; positive for White, negative for Black, 0 for an empty square.

import 'dart:math' as math;
import 'dart:typed_data';

import '../chess/position.dart';

const int kPawn = 1;
const int kKnight = 2;
const int kBishop = 3;
const int kRook = 4;
const int kQueen = 5;
const int kKing = 6;

/// Piece values in centipawns used for exchanges and move ordering.
const List<int> seeValue = [0, 100, 320, 330, 500, 900, 20000];

const int flagNone = 0;
const int flagEnPassant = 1;
const int flagCastle = 2;
const int flagDouble = 3;

int moveFrom(int m) => m & 63;
int moveTo(int m) => (m >> 6) & 63;
int movePromo(int m) => (m >> 12) & 7;
int moveFlag(int m) => (m >> 16) & 3;
int encodeMove(int from, int to, [int promo = 0, int flag = flagNone]) =>
    from | (to << 6) | (promo << 12) | (flag << 16);

int pieceTypeCode(PieceType t) => t.index + 1;
PieceType pieceTypeOf(int code) => PieceType.values[code.abs() - 1];

/// Converts an internal move to the public [Move] type.
Move toPublicMove(int m) {
  final promo = movePromo(m);
  return Move(
    moveFrom(m),
    moveTo(m),
    promotion: promo == 0 ? null : pieceTypeOf(promo),
  );
}

// ---------------------------------------------------------------------------
// Precomputed tables.

final List<Int8List> knightTargets = _stepTable(const [
  [1, 2],
  [2, 1],
  [2, -1],
  [1, -2],
  [-1, -2],
  [-2, -1],
  [-2, 1],
  [-1, 2],
]);
final List<Int8List> kingTargets = _stepTable(const [
  [1, 0],
  [1, 1],
  [0, 1],
  [-1, 1],
  [-1, 0],
  [-1, -1],
  [0, -1],
  [1, -1],
]);

/// Directions 0..3 are rook directions, 4..7 bishop directions.
const List<List<int>> rayDirs = [
  [1, 0],
  [-1, 0],
  [0, 1],
  [0, -1],
  [1, 1],
  [1, -1],
  [-1, 1],
  [-1, -1],
];

/// rays[sq][dir] lists squares from sq outward in that direction.
final List<List<Int8List>> rays = List.generate(64, (s) {
  return List.generate(8, (d) {
    final out = <int>[];
    var f = (s & 7) + rayDirs[d][0], r = (s >> 3) + rayDirs[d][1];
    while (f >= 0 && f < 8 && r >= 0 && r < 8) {
      out.add(r * 8 + f);
      f += rayDirs[d][0];
      r += rayDirs[d][1];
    }
    return Int8List.fromList(out);
  });
});

List<Int8List> _stepTable(List<List<int>> steps) {
  return List.generate(64, (s) {
    final out = <int>[];
    for (final st in steps) {
      final f = (s & 7) + st[0], r = (s >> 3) + st[1];
      if (f >= 0 && f < 8 && r >= 0 && r < 8) out.add(r * 8 + f);
    }
    return Int8List.fromList(out);
  });
}

/// Castling right masks applied for the from and to squares of every move.
final Int8List _castleMask = () {
  final m = Int8List(64)..fillRange(0, 64, 15);
  m[0] = 15 & ~2; // a1: white queenside
  m[7] = 15 & ~1; // h1: white kingside
  m[4] = 15 & ~3; // e1
  m[56] = 15 & ~8; // a8
  m[63] = 15 & ~4; // h8
  m[60] = 15 & ~12; // e8
  return m;
}();

// Zobrist keys: two independent 32-bit keys per feature.
final _rng = math.Random(20261222);
Uint32List _keys(int n) =>
    Uint32List.fromList(List.generate(n, (_) => _rng.nextInt(0xFFFFFFFF)));
final Uint32List _zPiece1 = _keys(13 * 64);
final Uint32List _zPiece2 = _keys(13 * 64);
final Uint32List _zCastle1 = _keys(16);
final Uint32List _zCastle2 = _keys(16);
final Uint32List _zEp1 = _keys(8);
final Uint32List _zEp2 = _keys(8);
final int _zSide1 = _rng.nextInt(0xFFFFFFFF);
final int _zSide2 = _rng.nextInt(0xFFFFFFFF);

int _pieceKeyIndex(int code, int sq) => (code + 6) * 64 + sq;

const int maxGamePlies = 1024;

class EngineBoard {
  EngineBoard._();

  final Int8List sq = Int8List(64);

  /// 0 = White to move, 1 = Black to move.
  int side = 0;

  /// Castling bits: 1 = K, 2 = Q, 4 = k, 8 = q.
  int castle = 0;
  int ep = -1;
  int halfmove = 0;
  final Int32List kingSq = Int32List(2);
  int hash1 = 0;
  int hash2 = 0;

  // Undo stack.
  final Int32List _uMove = Int32List(maxGamePlies);
  final Int8List _uCap = Int8List(maxGamePlies);
  final Int8List _uCastle = Int8List(maxGamePlies);
  final Int8List _uEp = Int8List(maxGamePlies);
  final Int32List _uHalf = Int32List(maxGamePlies);
  final Uint32List _uH1 = Uint32List(maxGamePlies);
  final Uint32List _uH2 = Uint32List(maxGamePlies);
  int _uTop = 0;

  // Hash history for repetition detection (positions before the current one).
  final Uint32List _hist = Uint32List(maxGamePlies + 256);
  int _histLen = 0;

  factory EngineBoard.fromPosition(Position p) {
    final b = EngineBoard._();
    b.kingSq[0] = -1;
    b.kingSq[1] = -1;
    for (var s = 0; s < 64; s++) {
      final pc = p.board[s];
      if (pc == null) continue;
      final code = pieceTypeCode(pc.type) * (pc.side == Side.white ? 1 : -1);
      b.sq[s] = code;
      if (pc.type == PieceType.king) {
        b.kingSq[pc.side == Side.white ? 0 : 1] = s;
      }
    }
    b.side = p.turn == Side.white ? 0 : 1;
    var c = 0;
    if (p.castling.contains('K')) c |= 1;
    if (p.castling.contains('Q')) c |= 2;
    if (p.castling.contains('k')) c |= 4;
    if (p.castling.contains('q')) c |= 8;
    b.castle = c;
    b.ep = p.epSquare ?? -1;
    b.halfmove = p.halfmoveClock;
    b._computeHash();
    return b;
  }

  void _computeHash() {
    var h1 = 0, h2 = 0;
    for (var s = 0; s < 64; s++) {
      final c = sq[s];
      if (c != 0) {
        h1 ^= _zPiece1[_pieceKeyIndex(c, s)];
        h2 ^= _zPiece2[_pieceKeyIndex(c, s)];
      }
    }
    h1 ^= _zCastle1[castle];
    h2 ^= _zCastle2[castle];
    if (ep >= 0) {
      h1 ^= _zEp1[ep & 7];
      h2 ^= _zEp2[ep & 7];
    }
    if (side == 1) {
      h1 ^= _zSide1;
      h2 ^= _zSide2;
    }
    hash1 = h1;
    hash2 = h2;
  }

  /// The primary hash of [p] without building a board (for game history).
  static int hashOf(Position p) {
    var h1 = 0;
    for (var s = 0; s < 64; s++) {
      final pc = p.board[s];
      if (pc == null) continue;
      final code = pieceTypeCode(pc.type) * (pc.side == Side.white ? 1 : -1);
      h1 ^= _zPiece1[_pieceKeyIndex(code, s)];
    }
    var c = 0;
    if (p.castling.contains('K')) c |= 1;
    if (p.castling.contains('Q')) c |= 2;
    if (p.castling.contains('k')) c |= 4;
    if (p.castling.contains('q')) c |= 8;
    h1 ^= _zCastle1[c];
    if (p.epSquare != null) h1 ^= _zEp1[p.epSquare! & 7];
    if (p.turn == Side.black) h1 ^= _zSide1;
    return h1;
  }

  /// Records earlier positions of the game so repetitions are seen as draws.
  void addHistoryHash(int h) {
    if (_histLen < _hist.length) _hist[_histLen++] = h;
  }

  int get sign => side == 0 ? 1 : -1;

  bool isOwn(int code) => side == 0 ? code > 0 : code < 0;

  // -------------------------------------------------------------------------
  // Attacks.

  /// True if [s] is attacked by side [by] (0 white, 1 black).
  bool attacked(int s, int by) => _attackedOn(sq, s, by);

  static bool _attackedOn(Int8List board, int s, int by) {
    final sign = by == 0 ? 1 : -1;
    final f = s & 7;
    if (by == 0) {
      if (s >= 8) {
        if (f > 0 && board[s - 9] == 1) return true;
        if (f < 7 && board[s - 7] == 1) return true;
      }
    } else {
      if (s < 56) {
        if (f > 0 && board[s + 7] == -1) return true;
        if (f < 7 && board[s + 9] == -1) return true;
      }
    }
    final n = kKnight * sign;
    for (final t in knightTargets[s]) {
      if (board[t] == n) return true;
    }
    final k = kKing * sign;
    for (final t in kingTargets[s]) {
      if (board[t] == k) return true;
    }
    final r = kRook * sign, q = kQueen * sign, bi = kBishop * sign;
    final rs = rays[s];
    for (var d = 0; d < 8; d++) {
      final ray = rs[d];
      final a = d < 4 ? r : bi;
      for (var i = 0; i < ray.length; i++) {
        final p = board[ray[i]];
        if (p != 0) {
          if (p == a || p == q) return true;
          break;
        }
      }
    }
    return false;
  }

  /// All squares holding pieces of side [by] that attack [s].
  List<int> attackers(int s, int by) => attackersOn(sq, s, by);

  static List<int> attackersOn(Int8List board, int s, int by) {
    final out = <int>[];
    final sign = by == 0 ? 1 : -1;
    final f = s & 7;
    if (by == 0) {
      if (s >= 8) {
        if (f > 0 && board[s - 9] == 1) out.add(s - 9);
        if (f < 7 && board[s - 7] == 1) out.add(s - 7);
      }
    } else {
      if (s < 56) {
        if (f > 0 && board[s + 7] == -1) out.add(s + 7);
        if (f < 7 && board[s + 9] == -1) out.add(s + 9);
      }
    }
    for (final t in knightTargets[s]) {
      if (board[t] == kKnight * sign) out.add(t);
    }
    for (final t in kingTargets[s]) {
      if (board[t] == kKing * sign) out.add(t);
    }
    final rs = rays[s];
    for (var d = 0; d < 8; d++) {
      final ray = rs[d];
      final a = (d < 4 ? kRook : kBishop) * sign;
      for (var i = 0; i < ray.length; i++) {
        final p = board[ray[i]];
        if (p != 0) {
          if (p == a || p == kQueen * sign) out.add(ray[i]);
          break;
        }
      }
    }
    return out;
  }

  bool inCheck() {
    final k = kingSq[side];
    return k >= 0 && attacked(k, side ^ 1);
  }

  bool sideInCheck(int s) {
    final k = kingSq[s];
    return k >= 0 && attacked(k, s ^ 1);
  }

  // -------------------------------------------------------------------------
  // Move generation (pseudo-legal; legality is checked by make()).

  /// Writes moves into [out] starting at index 0 and returns the count.
  /// With [noisyOnly], only captures and queen promotions are generated.
  int generate(Int32List out, {bool noisyOnly = false}) {
    var n = 0;
    final us = side;
    final sign = us == 0 ? 1 : -1;
    for (var s = 0; s < 64; s++) {
      final p = sq[s];
      if (p == 0) continue;
      if (us == 0 ? p < 0 : p > 0) continue;
      final t = p * sign;
      switch (t) {
        case kPawn:
          n = _pawnMoves(s, us, out, n, noisyOnly);
        case kKnight:
          for (final to in knightTargets[s]) {
            final q = sq[to];
            if (q == 0) {
              if (!noisyOnly) out[n++] = encodeMove(s, to);
            } else if (q * sign < 0) {
              out[n++] = encodeMove(s, to);
            }
          }
        case kKing:
          for (final to in kingTargets[s]) {
            final q = sq[to];
            if (q == 0) {
              if (!noisyOnly) out[n++] = encodeMove(s, to);
            } else if (q * sign < 0) {
              out[n++] = encodeMove(s, to);
            }
          }
          if (!noisyOnly) n = _castleMoves(s, us, out, n);
        default:
          final d0 = t == kBishop ? 4 : 0;
          final d1 = t == kRook ? 4 : 8;
          final rs = rays[s];
          for (var d = d0; d < d1; d++) {
            final ray = rs[d];
            for (var i = 0; i < ray.length; i++) {
              final to = ray[i];
              final q = sq[to];
              if (q == 0) {
                if (!noisyOnly) out[n++] = encodeMove(s, to);
              } else {
                if (q * sign < 0) out[n++] = encodeMove(s, to);
                break;
              }
            }
          }
      }
    }
    return n;
  }

  int _pawnMoves(int s, int us, Int32List out, int n, bool noisyOnly) {
    final fwd = us == 0 ? 8 : -8;
    final startRank = us == 0 ? 1 : 6;
    final promoRank = us == 0 ? 7 : 0;
    final r = s >> 3, f = s & 7;
    final one = s + fwd;
    if (one < 0 || one > 63) return n;
    final promo = (one >> 3) == promoRank;
    if (sq[one] == 0) {
      if (promo) {
        out[n++] = encodeMove(s, one, kQueen);
        if (!noisyOnly) {
          out[n++] = encodeMove(s, one, kRook);
          out[n++] = encodeMove(s, one, kBishop);
          out[n++] = encodeMove(s, one, kKnight);
        }
      } else if (!noisyOnly) {
        out[n++] = encodeMove(s, one);
        if (r == startRank && sq[one + fwd] == 0) {
          out[n++] = encodeMove(s, one + fwd, 0, flagDouble);
        }
      }
    }
    for (var df = -1; df <= 1; df += 2) {
      final ff = f + df;
      if (ff < 0 || ff > 7) continue;
      final to = one + df;
      final q = sq[to];
      if (q != 0 && (us == 0 ? q < 0 : q > 0)) {
        if (promo) {
          out[n++] = encodeMove(s, to, kQueen);
          if (!noisyOnly) {
            out[n++] = encodeMove(s, to, kRook);
            out[n++] = encodeMove(s, to, kBishop);
            out[n++] = encodeMove(s, to, kKnight);
          }
        } else {
          out[n++] = encodeMove(s, to);
        }
      } else if (q == 0 && to == ep) {
        out[n++] = encodeMove(s, to, 0, flagEnPassant);
      }
    }
    return n;
  }

  int _castleMoves(int s, int us, Int32List out, int n) {
    final home = us == 0 ? 4 : 60;
    if (s != home) return n;
    final them = us ^ 1;
    final rook = us == 0 ? kRook : -kRook;
    final kBit = us == 0 ? 1 : 4;
    final qBit = us == 0 ? 2 : 8;
    if (castle & (kBit | qBit) == 0) return n;
    if (attacked(home, them)) return n;
    if (castle & kBit != 0 &&
        sq[home + 3] == rook &&
        sq[home + 1] == 0 &&
        sq[home + 2] == 0 &&
        !attacked(home + 1, them) &&
        !attacked(home + 2, them)) {
      out[n++] = encodeMove(home, home + 2, 0, flagCastle);
    }
    if (castle & qBit != 0 &&
        sq[home - 4] == rook &&
        sq[home - 1] == 0 &&
        sq[home - 2] == 0 &&
        sq[home - 3] == 0 &&
        !attacked(home - 1, them) &&
        !attacked(home - 2, them)) {
      out[n++] = encodeMove(home, home - 2, 0, flagCastle);
    }
    return n;
  }

  /// Legal moves as a fresh list (slow path; for roots and tools).
  List<int> legalMoves() {
    final buf = Int32List(256);
    final n = generate(buf);
    final out = <int>[];
    for (var i = 0; i < n; i++) {
      if (make(buf[i])) {
        unmake();
        out.add(buf[i]);
      }
    }
    return out;
  }

  /// Finds the internal encoding of a public move, or -1 if it is not legal.
  int findMove(Move m) {
    final promo = m.promotion == null ? 0 : pieceTypeCode(m.promotion!);
    for (final x in legalMoves()) {
      if (moveFrom(x) == m.from && moveTo(x) == m.to && movePromo(x) == promo) {
        return x;
      }
    }
    return -1;
  }

  // -------------------------------------------------------------------------
  // Make / unmake.

  /// Plays [m]. Returns false (and undoes it) if it leaves the mover's king
  /// in check.
  bool make(int m) {
    final from = moveFrom(m), to = moveTo(m);
    final promo = movePromo(m), flag = moveFlag(m);
    final us = side;
    final sign = us == 0 ? 1 : -1;
    final p = sq[from];
    var cap = sq[to];

    final u = _uTop++;
    _uMove[u] = m;
    _uCastle[u] = castle;
    _uEp[u] = ep;
    _uHalf[u] = halfmove;
    _uH1[u] = hash1;
    _uH2[u] = hash2;
    if (_histLen < _hist.length) _hist[_histLen++] = hash1;

    var h1 = hash1, h2 = hash2;
    h1 ^= _zPiece1[_pieceKeyIndex(p, from)];
    h2 ^= _zPiece2[_pieceKeyIndex(p, from)];
    if (cap != 0) {
      h1 ^= _zPiece1[_pieceKeyIndex(cap, to)];
      h2 ^= _zPiece2[_pieceKeyIndex(cap, to)];
    }
    if (flag == flagEnPassant) {
      final capSq = to - 8 * sign;
      cap = sq[capSq];
      sq[capSq] = 0;
      h1 ^= _zPiece1[_pieceKeyIndex(cap, capSq)];
      h2 ^= _zPiece2[_pieceKeyIndex(cap, capSq)];
    } else if (flag == flagCastle) {
      final kingside = to > from;
      final rf = kingside ? from + 3 : from - 4;
      final rt = kingside ? from + 1 : from - 1;
      final rook = sq[rf];
      sq[rt] = rook;
      sq[rf] = 0;
      h1 ^=
          _zPiece1[_pieceKeyIndex(rook, rf)] ^
          _zPiece1[_pieceKeyIndex(rook, rt)];
      h2 ^=
          _zPiece2[_pieceKeyIndex(rook, rf)] ^
          _zPiece2[_pieceKeyIndex(rook, rt)];
    }
    _uCap[u] = cap;
    final placed = promo != 0 ? promo * sign : p;
    sq[to] = placed;
    sq[from] = 0;
    h1 ^= _zPiece1[_pieceKeyIndex(placed, to)];
    h2 ^= _zPiece2[_pieceKeyIndex(placed, to)];
    if (p == kKing * sign) kingSq[us] = to;

    if (ep >= 0) {
      h1 ^= _zEp1[ep & 7];
      h2 ^= _zEp2[ep & 7];
    }
    ep = flag == flagDouble ? (from + to) >> 1 : -1;
    if (ep >= 0) {
      h1 ^= _zEp1[ep & 7];
      h2 ^= _zEp2[ep & 7];
    }
    final nc = castle & _castleMask[from] & _castleMask[to];
    if (nc != castle) {
      h1 ^= _zCastle1[castle] ^ _zCastle1[nc];
      h2 ^= _zCastle2[castle] ^ _zCastle2[nc];
      castle = nc;
    }
    halfmove = (p * sign == kPawn || cap != 0) ? 0 : halfmove + 1;
    side = us ^ 1;
    h1 ^= _zSide1;
    h2 ^= _zSide2;
    hash1 = h1;
    hash2 = h2;

    final k = kingSq[us];
    if (k >= 0 && attacked(k, us ^ 1)) {
      unmake();
      return false;
    }
    return true;
  }

  void unmake() {
    final u = --_uTop;
    _histLen--;
    final m = _uMove[u];
    side ^= 1;
    final us = side;
    final sign = us == 0 ? 1 : -1;
    castle = _uCastle[u];
    ep = _uEp[u];
    halfmove = _uHalf[u];
    hash1 = _uH1[u];
    hash2 = _uH2[u];
    final from = moveFrom(m), to = moveTo(m);
    final promo = movePromo(m), flag = moveFlag(m);
    final cap = _uCap[u];
    var p = sq[to];
    if (promo != 0) p = kPawn * sign;
    sq[from] = p;
    if (flag == flagEnPassant) {
      sq[to] = 0;
      sq[to - 8 * sign] = cap;
    } else {
      sq[to] = cap;
    }
    if (flag == flagCastle) {
      final kingside = to > from;
      final rf = kingside ? from + 3 : from - 4;
      final rt = kingside ? from + 1 : from - 1;
      sq[rf] = sq[rt];
      sq[rt] = 0;
    }
    if (p == kKing * sign) kingSq[us] = from;
  }

  /// Passes the turn (used by null-move pruning and threat detection).
  void makeNull() {
    final u = _uTop++;
    _uMove[u] = -1;
    _uCastle[u] = castle;
    _uEp[u] = ep;
    _uHalf[u] = halfmove;
    _uH1[u] = hash1;
    _uH2[u] = hash2;
    if (_histLen < _hist.length) _hist[_histLen++] = hash1;
    if (ep >= 0) {
      hash1 ^= _zEp1[ep & 7];
      hash2 ^= _zEp2[ep & 7];
    }
    ep = -1;
    side ^= 1;
    hash1 ^= _zSide1;
    hash2 ^= _zSide2;
    halfmove++;
  }

  void unmakeNull() {
    final u = --_uTop;
    _histLen--;
    side ^= 1;
    castle = _uCastle[u];
    ep = _uEp[u];
    halfmove = _uHalf[u];
    hash1 = _uH1[u];
    hash2 = _uH2[u];
  }

  /// True if the current position appeared before (within the reversible
  /// part of the game).
  bool isRepetition() {
    final limit = math.max(0, _histLen - halfmove);
    for (var i = _histLen - 2; i >= limit; i -= 2) {
      if (_hist[i] == hash1) return true;
    }
    return false;
  }

  /// Non-pawn, non-king material count for [s] (used for null-move safety).
  bool hasPieces(int s) {
    final sign = s == 0 ? 1 : -1;
    for (var i = 0; i < 64; i++) {
      final t = sq[i] * sign;
      if (t >= kKnight && t <= kQueen) return true;
    }
    return false;
  }

  // -------------------------------------------------------------------------
  // Static exchange evaluation.

  final Int8List _scratch = Int8List(64);
  final Int32List _gain = Int32List(40);

  /// Expected material gain (centipawns) for the side to move if it plays
  /// the capture [m] and both sides then keep recapturing on that square
  /// with their cheapest piece while it pays. Pins are ignored.
  int see(int m) {
    final from = moveFrom(m), to = moveTo(m);
    final b = _scratch;
    b.setAll(0, sq);
    final flag = moveFlag(m);
    var captured = b[to].abs();
    if (flag == flagEnPassant) {
      captured = kPawn;
      b[to - 8 * sign] = 0;
    }
    final promo = movePromo(m);
    var onSquare = promo != 0 ? promo : b[from].abs();
    _gain[0] =
        seeValue[captured] +
        (promo != 0 ? seeValue[promo] - seeValue[kPawn] : 0);
    b[to] = b[from];
    b[from] = 0;
    var who = side ^ 1;
    var d = 0;
    while (d < 38) {
      final a = _leastValuableAttacker(b, to, who);
      if (a < 0) break;
      final aType = b[a].abs();
      if (aType == kKing) {
        // Capturing with the king into a defended square is illegal; check
        // whether the other side still defends after removing this king.
        final saved = b[a];
        b[a] = 0;
        final stillDefended = _attackedOn(b, to, who ^ 1);
        b[a] = saved;
        if (stillDefended) break;
      }
      d++;
      _gain[d] = seeValue[onSquare] - _gain[d - 1];
      if (math.max(-_gain[d - 1], _gain[d]) < 0) break;
      onSquare = aType;
      b[to] = b[a];
      b[a] = 0;
      who ^= 1;
    }
    while (d > 0) {
      _gain[d - 1] = -math.max(-_gain[d - 1], _gain[d]);
      d--;
    }
    return _gain[0];
  }

  static int _leastValuableAttacker(Int8List b, int s, int by) {
    var best = -1, bestType = 99;
    for (final a in attackersOn(b, s, by)) {
      final t = b[a].abs();
      if (t < bestType) {
        bestType = t;
        best = a;
      }
    }
    return best;
  }

  /// FEN-like key for debugging.
  @override
  String toString() {
    final sb = StringBuffer();
    for (var r = 7; r >= 0; r--) {
      for (var f = 0; f < 8; f++) {
        final c = sq[r * 8 + f];
        sb.write(c == 0 ? '.' : (c > 0 ? 'PNBRQK'[c - 1] : 'pnbrqk'[-c - 1]));
      }
      sb.write('\n');
    }
    return sb.toString();
  }

  int perft(int depth) {
    if (depth == 0) return 1;
    final buf = Int32List(256);
    final n = generate(buf);
    var count = 0;
    for (var i = 0; i < n; i++) {
      if (make(buf[i])) {
        count += depth == 1 ? 1 : perft(depth - 1);
        unmake();
      }
    }
    return count;
  }
}
