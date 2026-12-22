import 'dart:collection';

import '../chess/position.dart';
import 'model.dart';

/// Exercise rules shared by the lesson screen and the content tests.

Side learnerSide(Position p) => p.turn;

/// Squares attacked by any piece of [by].
Set<int> attackedSquares(Position p, Side by) {
  final result = <int>{};
  for (var sq = 0; sq < 64; sq++) {
    if (p.isAttacked(sq, by)) result.add(sq);
  }
  return result;
}

/// Square of the piece the learner moves in a collect exercise.
int collectPieceSquare(Exercise e, Position p) {
  if (e.movable != null) return parseSquare(e.movable!);
  for (var sq = 0; sq < 64; sq++) {
    final pc = p.pieceAt(sq);
    if (pc != null && pc.side == p.turn) return sq;
  }
  throw StateError('collect exercise ${e.id} has no piece to move');
}

/// Moves allowed for the collecting piece: normal piece movement, never onto
/// a friendly piece; pawns don't promote. King safety is ignored.
List<Move> collectMoves(Position p, int from) {
  final pc = p.pieceAt(from);
  if (pc == null) return const [];
  final moves = <Move>[];
  final seen = <int>{};
  for (final m in p.movesForPieceOnSquare(from)) {
    if (pc.type == PieceType.king &&
        (fileOf(m.to) - fileOf(m.from)).abs() == 2) {
      continue; // no castling in movement drills
    }
    if (seen.add(m.to)) moves.add(Move(m.from, m.to));
  }
  return moves;
}

/// Applies a collect/capture move without changing whose turn it is.
Position applyDrillMove(Position p, Move m) {
  final pc = p.pieceAt(m.from)!;
  return p.withPiece(m.from, null).withPiece(m.to, pc);
}

/// Whether landing on [sq] is unsafe because an enemy piece attacks it.
bool isUnsafeLanding(Position p, int sq, Side learner, Set<int> avoid) {
  if (avoid.contains(sq)) return true;
  return p.isAttacked(sq, learner.opposite);
}

/// Fewest moves to collect every star, or null if impossible (searches up to
/// [limit] moves).
int? collectMinMoves(Exercise e, {int limit = 16}) {
  final start = Position.fromFen(e.fen!);
  final from = collectPieceSquare(e, start);
  final learner = start.pieceAt(from)!.side;
  final stars = e.stars.map(parseSquare).toList();
  final avoid = e.avoid.map(parseSquare).toSet();
  final allMask = (1 << stars.length) - 1;
  // State: piece square + collected mask. The board around the piece doesn't
  // change unless it captures, which collect exercises shouldn't need; we
  // model the board as fixed apart from the moving piece.
  final base = start.withPiece(from, null);
  final piece = start.pieceAt(from)!;
  final dist = <int, int>{};
  final q = Queue<(int, int)>();
  final startMask = _maskFor(stars, from);
  dist[from * 1024 + startMask] = 0;
  q.add((from, startMask));
  while (q.isNotEmpty) {
    final (sq, mask) = q.removeFirst();
    final d = dist[sq * 1024 + mask]!;
    if (mask == allMask) return d;
    if (d >= limit) continue;
    final here = base.withPiece(sq, piece);
    for (final m in collectMoves(here, sq)) {
      final after = applyDrillMove(here, m);
      if (isUnsafeLanding(after, m.to, learner, avoid)) continue;
      final nm = mask | _maskFor(stars, m.to);
      final key = m.to * 1024 + nm;
      if (!dist.containsKey(key)) {
        dist[key] = d + 1;
        q.add((m.to, nm));
      }
    }
  }
  return null;
}

int _maskFor(List<int> stars, int sq) {
  final i = stars.indexOf(sq);
  return i < 0 ? 0 : 1 << i;
}

bool hasEnemyPieces(Position p, Side learner) {
  for (final pc in p.board) {
    if (pc != null && pc.side != learner && pc.type != PieceType.king) {
      return true;
    }
  }
  return false;
}

/// Moves available to the learner in a capture drill.
List<Move> captureMoves(Position p, Side learner) {
  final moves = <Move>[];
  for (var sq = 0; sq < 64; sq++) {
    final pc = p.pieceAt(sq);
    if (pc != null && pc.side == learner) moves.addAll(collectMoves(p, sq));
  }
  return moves;
}

/// Fewest moves to capture every enemy piece, or null if impossible.
int? captureMinMoves(Exercise e, {int limit = 12}) {
  final start = Position.fromFen(e.fen!);
  final learner = start.turn;
  final seen = <String, int>{start.fen.split(' ').first: 0};
  final q = Queue<(Position, int)>()..add((start, 0));
  while (q.isNotEmpty) {
    final (p, d) = q.removeFirst();
    if (!hasEnemyPieces(p, learner)) return d;
    if (d >= limit) continue;
    for (final m in captureMoves(p, learner)) {
      final next = applyDrillMove(p, m);
      if (isUnsafeLanding(next, m.to, learner, const {})) continue;
      final key = next.fen.split(' ').first;
      if (seen.containsKey(key)) continue;
      seen[key] = d + 1;
      q.add((next, d + 1));
    }
  }
  return null;
}

/// Whether [m] in [p] satisfies a findMove goal.
bool meetsGoal(Position p, Move m, String goal) {
  final next = p.play(m);
  switch (goal) {
    case 'mate':
      return next.isCheckmate;
    case 'check':
      return next.inCheck();
    case 'capture':
      return p.isCapture(m);
    case 'castle':
      return p.isCastling(m);
    case 'promote':
      return m.promotion != null;
    case 'escape':
      return p.inCheck() && !next.inCheck(p.turn);
    default:
      return false;
  }
}

/// Whether the learner's move is accepted in a findMove exercise at line
/// step [step] (0 = first learner move).
bool isAcceptedMove(Exercise e, Position p, Move m, {int step = 0}) {
  if (!p.isLegal(m)) return false;
  if (e.line.isNotEmpty) {
    final idx = step * 2;
    if (idx >= e.line.length) return false;
    final expected = Move.parseUci(e.line[idx]);
    if (expected == m) return true;
    // On the last learner move, any mate is fine when the goal is mate.
    if (e.goal == 'mate' && p.play(m).isCheckmate) return true;
    return false;
  }
  if (e.solutions.contains(m.uci)) return true;
  final g = e.goal;
  return g != null && meetsGoal(p, m, g);
}

/// Stars earned for a drill: 3 at par, 2 within par + 2, else 1.
int starsFor(int moves, int par) {
  if (moves <= par) return 3;
  if (moves <= par + 2) return 2;
  return 1;
}

/// Whether [m], played in [before], promotes a pawn that the opponent can't
/// simply take back (the new piece is safe, or defended).
bool isSafePromotion(Position before, Move m) {
  if (m.promotion == null) return false;
  final after = before.play(m);
  final takers = after.legalMoves().where((x) => x.to == m.to).toList();
  if (takers.isEmpty) return true;
  // Defended: taking it would cost the taker (only a lone king is likely
  // to try, and it can't take a defended piece).
  return after.isAttacked(m.to, before.turn) &&
      takers.every((x) => after.pieceAt(x.from)!.type == PieceType.king);
}

/// Whether a playout goal ("mate", "promote", "win") is reached after the
/// learner's move [m] from [before]. "promote" and "win" also count
/// checkmate (it ends the game, and it beats either goal).
bool playoutGoalMet(String goal, Position before, Move m, Side learner) {
  final after = before.play(m);
  switch (goal) {
    case 'mate':
      return after.isCheckmate;
    case 'promote':
      return isSafePromotion(before, m) || after.isCheckmate;
    case 'win':
      return !hasEnemyPieces(after, learner) || after.isCheckmate;
    default:
      return false;
  }
}

/// Where a playout with goal "draw" stands.
enum HoldResult { ongoing, held, lost }

/// Material lead of [side]'s opponent, in pawn units.
int _opponentLead(Position p, Side side) =>
    p.material(side.opposite) - p.material(side);

/// Judges a playout with goal `"draw"`: the learner defends and the
/// computer plays to win. Call it after every move (the learner's and the
/// computer's). [start] is the exercise position, [learnerMoves] the
/// learner moves played so far, and [seen] the repetition keys of every
/// position reached (including [now]).
///
/// Held: stalemate, too little material to mate, a position repeated three
/// times, checkmating the computer, or reaching [maxMoves] learner moves
/// without losing. Lost: the learner is checkmated, or after a learner
/// move the computer is further ahead in material than at the start (it
/// promoted a pawn or won something that wasn't won back).
HoldResult drawGoalResult({
  required Position start,
  required Position now,
  required Side learner,
  required int learnerMoves,
  required int maxMoves,
  List<String> seen = const [],
}) {
  if (now.isCheckmate) {
    return now.turn == learner ? HoldResult.lost : HoldResult.held;
  }
  if (now.isStalemate || now.hasInsufficientMaterial) return HoldResult.held;
  final key = now.repetitionKey;
  if (seen.where((k) => k == key).length >= 3) return HoldResult.held;
  if (now.turn != learner) {
    if (_opponentLead(now, learner) > _opponentLead(start, learner)) {
      return HoldResult.lost;
    }
    if (learnerMoves >= maxMoves) return HoldResult.held;
  }
  return HoldResult.ongoing;
}
