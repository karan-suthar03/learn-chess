// Rule-based tactical detectors shared by the coach and the game review:
// hanging pieces (via static exchange evaluation), forks, pins, skewers,
// back-rank weakness and mate-in-one threats. Plus small wording helpers so
// the plain-language sentences vary without repeating back to back.

import 'dart:typed_data';

import '../chess/position.dart';
import 'board.dart';

/// Motif tags used by the review. [tag] gives the kebab-case name.
enum Motif {
  hangingPiece('hanging-piece'),
  fork('fork'),
  pin('pin'),
  skewer('skewer'),
  backRank('back-rank'),
  missedMate('missed-mate'),
  mate('mate'),
  wonMaterial('won-material'),
  other('other');

  const Motif(this.tag);
  final String tag;
}

/// Centipawn value of a piece type (king counts as very large).
int pieceValue(PieceType t) => seeValue[pieceTypeCode(t)];

/// Static exchange evaluation of [m] in [p], in centipawns for the side to
/// move. Positive means the capture sequence wins material. Non-captures
/// return 0 unless the moved piece can then be won.
int staticExchange(Position p, Move m) {
  final b = EngineBoard.fromPosition(p);
  final x = b.findMove(m);
  if (x < 0) return 0;
  if (p.isCapture(m) || m.promotion != null) return b.see(x);
  // Quiet move: how much does the opponent win by taking the piece?
  if (!b.make(x)) return 0;
  final loss = _bestCaptureOn(b, moveTo(x));
  return -loss;
}

/// The best SEE gain for the side to move capturing on [target], or 0.
int _bestCaptureOn(EngineBoard b, int target) {
  var best = 0;
  if (b.sq[target] == 0) return 0;
  for (final a in b.attackers(target, b.side)) {
    var promo = 0;
    final t = b.sq[a].abs();
    // make() rejects a king capture onto a defended square.
    if (t == kPawn && ((target >> 3) == 7 || (target >> 3) == 0)) {
      promo = kQueen;
    }
    final m = encodeMove(a, target, promo);
    if (!b.make(m)) continue;
    b.unmake();
    final g = b.see(m);
    if (g > best) best = g;
  }
  return best;
}

/// An arrow to draw on the board.
class BoardArrow {
  const BoardArrow(this.from, this.to);
  final int from;
  final int to;

  @override
  bool operator ==(Object other) =>
      other is BoardArrow && other.from == from && other.to == to;

  @override
  int get hashCode => Object.hash(from, to);

  @override
  String toString() => '${squareName(from)}->${squareName(to)}';
}

class HangingPiece {
  const HangingPiece({
    required this.square,
    required this.piece,
    required this.attacker,
    required this.attackerPiece,
    required this.loss,
    required this.defended,
  });

  final int square;
  final Piece piece;

  /// Square of the cheapest enemy piece that wins it.
  final int attacker;
  final Piece attackerPiece;

  /// Expected material lost (centipawns) if the enemy captures now.
  final int loss;

  /// True if the piece has at least one defender.
  final bool defended;

  @override
  String toString() =>
      'Hanging(${piece.fenChar}@${squareName(square)} by '
      '${attackerPiece.fenChar}@${squareName(attacker)} loss $loss)';
}

/// Pieces of [owner] that the other side could win by capturing now, as if
/// it were the other side's turn. Sorted by loss, biggest first. Only
/// losses of at least [minLoss] centipawns count, so an even trade (bishop
/// for knight) is not "hanging".
List<HangingPiece> hangingPieces(
  Position p,
  Side owner, {
  int minLoss = 150,
  bool includePawns = false,
}) {
  final enemy = owner.opposite;
  final pos = p.turn == enemy ? p : p.withTurn(enemy);
  final b = EngineBoard.fromPosition(pos);
  final ownerIdx = owner == Side.white ? 0 : 1;
  final out = <HangingPiece>[];
  for (var s = 0; s < 64; s++) {
    final c = b.sq[s];
    if (c == 0) continue;
    if ((c > 0) != (owner == Side.white)) continue;
    final t = c.abs();
    if (t == kKing) continue;
    if (t == kPawn && !includePawns) continue;
    var bestLoss = 0, bestAtt = -1, bestAttType = 99;
    for (final a in b.attackers(s, b.side)) {
      final at = b.sq[a].abs();
      var promo = 0;
      if (at == kPawn && ((s >> 3) == 7 || (s >> 3) == 0)) promo = kQueen;
      final m = encodeMove(a, s, promo);
      if (!b.make(m)) continue;
      b.unmake();
      final g = b.see(m);
      if (g > bestLoss || (g == bestLoss && g > 0 && at < bestAttType)) {
        bestLoss = g;
        bestAtt = a;
        bestAttType = at;
      }
    }
    if (bestAtt >= 0 && bestLoss >= minLoss) {
      final defended = b.attackers(s, ownerIdx).isNotEmpty;
      out.add(
        HangingPiece(
          square: s,
          piece: pos.board[s]!,
          attacker: bestAtt,
          attackerPiece: pos.board[bestAtt]!,
          loss: bestLoss,
          defended: defended,
        ),
      );
    }
  }
  out.sort((a, b) => b.loss.compareTo(a.loss));
  return out;
}

/// All checkmating moves for the side to move.
List<Move> matesInOne(Position p) {
  final b = EngineBoard.fromPosition(p);
  final out = <Move>[];
  final buf = Int32List(256);
  final n = b.generate(buf);
  for (var i = 0; i < n; i++) {
    final m = buf[i];
    if (!b.make(m)) continue;
    if (b.inCheck() && !_hasLegalMove(b)) out.add(toPublicMove(m));
    b.unmake();
  }
  return out;
}

bool _hasLegalMove(EngineBoard b) {
  final buf = Int32List(256);
  final n = b.generate(buf);
  for (var i = 0; i < n; i++) {
    if (b.make(buf[i])) {
      b.unmake();
      return true;
    }
  }
  return false;
}

/// True if [mate] (a checkmating move in [before]) is a back-rank mate: a
/// rook or queen mates the king on its own back rank, hemmed in by its own
/// pieces.
bool isBackRankMate(Position before, Move mate) {
  final mover = before.board[mate.from];
  if (mover == null) return false;
  final t = mate.promotion ?? mover.type;
  if (t != PieceType.rook && t != PieceType.queen) return false;
  final victim = mover.side.opposite;
  final k = before.kingSquare(victim);
  if (k == null) return false;
  final backRank = victim == Side.white ? 0 : 7;
  if (rankOf(k) != backRank || rankOf(mate.to) != backRank) return false;
  // At least one square in front of the king is blocked by its own piece.
  final dir = victim == Side.white ? 1 : -1;
  final r = backRank + dir;
  for (var f = fileOf(k) - 1; f <= fileOf(k) + 1; f++) {
    if (f < 0 || f > 7) continue;
    final q = before.board[squareAt(f, r)];
    if (q != null && q.side == victim) return true;
  }
  return false;
}

/// A rough "back rank is weak" test: [side]'s king sits on its back rank,
/// cannot step forward (own pieces or enemy control), and the enemy has a
/// rook or queen.
bool backRankWeak(Position p, Side side) {
  final k = p.kingSquare(side);
  if (k == null) return false;
  final backRank = side == Side.white ? 0 : 7;
  if (rankOf(k) != backRank) return false;
  final enemy = side.opposite;
  var heavy = false;
  for (final pc in p.board) {
    if (pc != null &&
        pc.side == enemy &&
        (pc.type == PieceType.rook || pc.type == PieceType.queen)) {
      heavy = true;
    }
  }
  if (!heavy) return false;
  final r = backRank + (side == Side.white ? 1 : -1);
  for (var f = fileOf(k) - 1; f <= fileOf(k) + 1; f++) {
    if (f < 0 || f > 7) continue;
    final s = squareAt(f, r);
    final q = p.board[s];
    if (q != null && q.side == side) continue;
    if (p.isAttacked(s, enemy)) continue;
    return false; // an escape square exists
  }
  return true;
}

class ForkInfo {
  const ForkInfo(this.square, this.piece, this.targets);

  /// Square of the forking piece.
  final int square;
  final Piece piece;

  /// Squares of the attacked targets, most valuable first.
  final List<int> targets;
}

/// If the piece on [square] attacks two or more worthwhile targets (the
/// king, pieces worth more than itself, or undefended pieces) and cannot
/// simply be taken for free, returns the fork.
ForkInfo? forkFrom(Position p, int square) {
  final pc = p.board[square];
  if (pc == null) return null;
  final b = EngineBoard.fromPosition(p);
  final mine = pc.side == Side.white ? 0 : 1;
  final enemy = mine ^ 1;
  final myValue = pieceValue(pc.type);
  final targets = <int>[];
  final probe = p.withTurn(pc.side);
  for (final m in probe.movesForPieceOnSquare(square)) {
    final q = p.board[m.to];
    if (q == null || q.side == pc.side) continue;
    if (pc.type == PieceType.pawn && fileOf(m.to) == fileOf(square)) continue;
    final v = pieceValue(q.type);
    if (q.type == PieceType.king) {
      targets.add(m.to);
    } else if (q.type != PieceType.pawn &&
        (v > myValue + 50 || b.attackers(m.to, enemy).isEmpty)) {
      targets.add(m.to);
    }
  }
  if (targets.length < 2) return null;
  // The forker must not be simply lost.
  final enemyView = p.turn == pc.side.opposite
      ? p
      : p.withTurn(pc.side.opposite);
  final eb = EngineBoard.fromPosition(enemyView);
  if (_bestCaptureOn(eb, square) >= 150) return null;
  targets.sort(
    (a, c) =>
        pieceValue(p.board[c]!.type).compareTo(pieceValue(p.board[a]!.type)),
  );
  return ForkInfo(square, pc, targets);
}

class LineTactic {
  const LineTactic({
    required this.motif,
    required this.attacker,
    required this.front,
    required this.back,
  });

  /// [Motif.pin] or [Motif.skewer].
  final Motif motif;
  final int attacker;

  /// The piece directly in the line of fire.
  final int front;

  /// The piece behind it.
  final int back;

  bool absoluteOn(Position p) => p.board[back]?.type == PieceType.king;

  @override
  String toString() =>
      '${motif.tag}(${squareName(attacker)} ${squareName(front)} ${squareName(back)})';
}

/// Pins and skewers made by the slider on [square].
List<LineTactic> lineTacticsFrom(Position p, int square) {
  final pc = p.board[square];
  if (pc == null) return const [];
  final t = pc.type;
  if (t != PieceType.bishop && t != PieceType.rook && t != PieceType.queen) {
    return const [];
  }
  final b = EngineBoard.fromPosition(p);
  final enemyIdx = pc.side == Side.white ? 1 : 0;
  final d0 = t == PieceType.bishop ? 4 : 0;
  final d1 = t == PieceType.rook ? 4 : 8;
  final out = <LineTactic>[];
  final attackerValue = pieceValue(t);
  for (var d = d0; d < d1; d++) {
    final ray = rays[square][d];
    int? front, back;
    for (var i = 0; i < ray.length; i++) {
      final q = p.board[ray[i]];
      if (q == null) continue;
      if (q.side == pc.side) break;
      if (front == null) {
        front = ray[i];
      } else {
        back = ray[i];
        break;
      }
    }
    if (front == null || back == null) continue;
    final fp = p.board[front]!, bp = p.board[back]!;
    final fv = pieceValue(fp.type), bv = pieceValue(bp.type);
    final backUndefended = b.attackers(back, enemyIdx).isEmpty;
    if (bp.type == PieceType.king && fp.type != PieceType.pawn) {
      out.add(
        LineTactic(
          motif: Motif.pin,
          attacker: square,
          front: front,
          back: back,
        ),
      );
    } else if (fp.type != PieceType.pawn &&
        bv > fv + 50 &&
        (bv > attackerValue + 50 || backUndefended)) {
      out.add(
        LineTactic(
          motif: Motif.pin,
          attacker: square,
          front: front,
          back: back,
        ),
      );
    } else if (bp.type != PieceType.pawn &&
        (fp.type == PieceType.king || fv > bv + 50) &&
        (backUndefended || bv > attackerValue + 50)) {
      out.add(
        LineTactic(
          motif: Motif.skewer,
          attacker: square,
          front: front,
          back: back,
        ),
      );
    }
  }
  return out;
}

/// Pins and skewers made by all sliders of [by].
List<LineTactic> lineTactics(Position p, Side by) {
  final out = <LineTactic>[];
  for (var s = 0; s < 64; s++) {
    final pc = p.board[s];
    if (pc != null && pc.side == by) out.addAll(lineTacticsFrom(p, s));
  }
  return out;
}

/// The checkmating moves the opponent would have if it were their turn.
List<Move> mateThreats(Position p, Side against) {
  final enemy = against.opposite;
  final pos = p.turn == enemy ? p : p.withTurn(enemy);
  // A side already in check cannot "pass".
  if (pos.inCheck(against) && pos.turn == enemy) {
    return const [];
  }
  return matesInOne(pos);
}

// ---------------------------------------------------------------------------
// Wording helpers.

/// "queen", "knight", ...
String pieceWord(PieceType t) => t.label;

/// "your queen on d5" / "the knight on e5" (no leading capital).
String describe(Position p, int square, {required Side learner}) {
  final pc = p.board[square];
  if (pc == null) return 'the square ${squareName(square)}';
  final owner = pc.side == learner ? 'your' : 'the';
  return '$owner ${pc.type.label} on ${squareName(square)}';
}

/// Picks one of [variants] by [seed]. Consecutive seeds give different
/// wordings, so neighbouring moments do not repeat word for word.
String pickVariant(List<String> variants, int seed) =>
    variants[seed.abs() % variants.length];

/// Upper-cases the first letter.
String capitalize(String s) =>
    s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

/// Joins names: "the king and the rook", "the king, the queen and the rook".
String joinAnd(List<String> items) {
  if (items.isEmpty) return '';
  if (items.length == 1) return items[0];
  return '${items.sublist(0, items.length - 1).join(', ')} and ${items.last}';
}
