import 'dart:collection';

import '../chess/position.dart';
import '../engine/search.dart';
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
    if ((e.lineAccept[step] ?? const []).contains(m.uci)) return true;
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

// Guess the move -------------------------------------------------------------

/// How close (in centipawns) a learner's move must be to the game move, by
/// the engine's judgement, to earn partial credit.
const guessCloseMargin = 50;

/// Credit for one guessed move.
enum GuessCredit {
  /// The game move (or an accepted alternative).
  full,

  /// Not the game move, but the engine rates it nearly as good.
  partial,

  /// Neither.
  none,
}

/// Whether ply [ply] of a guessMove game is played by the learner.
bool isLearnerPly(Exercise e, int ply) {
  final start = Position.fromFen(e.fen!).turn;
  final mover = ply.isEven ? start : start.opposite;
  return mover == e.guessSide;
}

/// Number of plies the learner guesses.
int learnerPlyCount(Exercise e) {
  var n = 0;
  for (var i = 0; i < e.game.length; i++) {
    if (isLearnerPly(e, i)) n++;
  }
  return n;
}

/// Whether [m] counts as the game move at [ply] (the game move itself or one
/// listed in `accept`).
bool isGuessMatch(Exercise e, int ply, Move m) {
  if (ply >= e.game.length) return false;
  if (e.game[ply] == m.uci) return true;
  return (e.accept[ply] ?? const []).contains(m.uci);
}

/// Centipawns the learner's [played] move gives up compared with the game
/// move [game] in [p], by a quick engine search (depth 4, small node limit,
/// yielding to the event loop so the web UI stays smooth). Null if either
/// move has no score.
Future<int?> guessGap(Position p, Move played, Move game,
    {int maxDepth = 4, int nodeLimit = 60000}) async {
  final r = await searchAsync(p,
      maxDepth: maxDepth, nodeLimit: nodeLimit, exactRootScores: true);
  final a = r.scoreOf(game);
  final b = r.scoreOf(played);
  if (a == null || b == null) return null;
  return a - b;
}

/// Judges a learner move that isn't the game move: partial credit when the
/// engine rates it within [guessCloseMargin] of the game move.
Future<GuessCredit> judgeGuess(Position p, Move played, Move game) async {
  final gap = await guessGap(p, played, game);
  return gap != null && gap <= guessCloseMargin
      ? GuessCredit.partial
      : GuessCredit.none;
}

/// Points for a guessMove run: 1 per full match, 0.5 per partial.
double guessPoints(Iterable<GuessCredit> credits) => credits.fold(
    0.0,
    (s, c) => s +
        switch (c) {
          GuessCredit.full => 1.0,
          GuessCredit.partial => 0.5,
          GuessCredit.none => 0.0,
        });

/// Stars for a guessMove run: 3 at 80% of the points or more, 2 at 50%,
/// else 1.
int guessStars(Iterable<GuessCredit> credits) {
  final list = credits.toList();
  if (list.isEmpty) return 3;
  final ratio = guessPoints(list) / list.length;
  if (ratio >= 0.8) return 3;
  if (ratio >= 0.5) return 2;
  return 1;
}

/// Moves as numbered SAN tokens, e.g. ["1. e4", "e5", "2. Nf3"]; a game
/// that starts with Black gives ["12... Nf6", "13. Bg5"].
List<String> movesAsTokens(Position start, List<String> uci) {
  final out = <String>[];
  var p = start;
  for (var i = 0; i < uci.length; i++) {
    final m = Move.parseUci(uci[i]);
    final san = p.san(m);
    if (p.turn == Side.white) {
      out.add('${p.fullmoveNumber}. $san');
    } else if (i == 0) {
      out.add('${p.fullmoveNumber}... $san');
    } else {
      out.add(san);
    }
    p = p.play(m);
  }
  return out;
}

/// Moves as numbered text in SAN, e.g. "1. e4 e5 2. Nf3".
String movesAsText(Position start, List<String> uci) =>
    movesAsTokens(start, uci).join(' ');

/// One move as numbered SAN ("14. Nf3" or "14... Nf6") in [p].
String numberedSan(Position p, Move m) =>
    '${p.fullmoveNumber}${p.turn == Side.white ? '.' : '...'} ${p.san(m)}';

// Content checks for the lesson tools ------------------------------------------

/// Problems with a guessMove exercise (empty when it is fine).
List<String> guessMoveProblems(Exercise e) {
  final out = <String>[];
  if (e.fen == null) return ['guessMove needs a fen'];
  if (e.side != 'white' && e.side != 'black') {
    out.add('side must be "white" or "black"');
  }
  if (e.game.isEmpty) return [...out, 'game has no moves'];
  var p = Position.fromFen(e.fen!);
  var learnerPlies = 0;
  for (var i = 0; i < e.game.length; i++) {
    final Move m;
    try {
      m = Move.parseUci(e.game[i]);
    } on Object {
      out.add('game move $i (${e.game[i]}) is not UCI');
      return out;
    }
    if (!p.isLegal(m)) {
      out.add('game move $i (${e.game[i]}) is not legal');
      return out;
    }
    if (isLearnerPly(e, i)) learnerPlies++;
    for (final a in e.accept[i] ?? const <String>[]) {
      if (!isLearnerPly(e, i)) {
        out.add('accept $i is not a ${e.side} move');
      } else if (!p.isLegal(Move.parseUci(a))) {
        out.add('accept $i: $a is not legal');
      }
    }
    p = p.play(m);
  }
  if (learnerPlies == 0) out.add('the game has no ${e.side} moves to guess');
  for (final n in e.notes.entries) {
    if (n.key < 0 || n.key >= e.game.length) {
      out.add('note index ${n.key} is outside the game');
    }
    if (n.value.length > 160) out.add('note ${n.key} is longer than 160 characters');
  }
  for (final k in e.accept.keys) {
    if (k < 0 || k >= e.game.length) out.add('accept index $k is outside the game');
  }
  if (e.hints.isNotEmpty) out.add('guessMove uses notes, not hints');
  return out;
}

/// Problems with `think` and `blind` settings and `lineAccept`.
List<String> toolProblems(Exercise e) {
  final out = <String>[];
  final t = e.think;
  if (t != null) {
    if (!{ExerciseType.findMove, ExerciseType.guessMove, ExerciseType.quiz}
        .contains(e.type)) {
      out.add('think works on findMove, guessMove and quiz only');
    }
    if (t < 1 || t > 120) out.add('think must be 1-120 seconds');
  }
  final b = e.blind;
  if (b != null) {
    if (!{ExerciseType.findMove, ExerciseType.quiz, ExerciseType.tapSquare}
        .contains(e.type)) {
      out.add('blind works on findMove, quiz and tapSquare only');
    }
    if (e.fen == null) out.add('blind needs a fen');
    if (b.showFor < 0 || b.showFor > 60) out.add('showFor must be 0-60');
    if (b.showFor == 0 && b.moves.isEmpty) {
      out.add('showFor 0 needs moves (otherwise the pieces are never seen)');
    }
    if (e.fen != null) {
      var p = Position.fromFen(e.fen!);
      for (final u in b.moves) {
        final m = Move.parseUci(u);
        if (!p.isLegal(m)) {
          out.add('blind move $u is not legal');
          break;
        }
        p = p.play(m);
      }
    }
  }
  if (e.lineAccept.isNotEmpty) {
    if (e.type != ExerciseType.findMove || e.line.isEmpty) {
      out.add('lineAccept needs a findMove line');
    } else {
      out.addAll(_lineAcceptProblems(e));
    }
  }
  return out;
}

List<String> _lineAcceptProblems(Exercise e) {
  final out = <String>[];
  final steps = (e.line.length + 1) ~/ 2;
  var p = Position.fromFen(e.questionFen!);
  final before = <Position>[];
  for (final u in e.line) {
    before.add(p);
    p = p.play(Move.parseUci(u));
  }
  for (final entry in e.lineAccept.entries) {
    final step = entry.key;
    if (step < 0 || step >= steps) {
      out.add('lineAccept step $step is outside the line');
      continue;
    }
    for (final alt in entry.value) {
      // The alternative must be legal, and the rest of the line must still
      // be playable after it ("the line continues the same way").
      var q = before[step * 2];
      final m = Move.parseUci(alt);
      if (!q.isLegal(m)) {
        out.add('lineAccept $step: $alt is not legal');
        continue;
      }
      q = q.play(m);
      for (var i = step * 2 + 1; i < e.line.length; i++) {
        final next = Move.parseUci(e.line[i]);
        if (!q.isLegal(next)) {
          out.add('lineAccept $step: after $alt the line move ${e.line[i]} '
              'is not legal');
          break;
        }
        q = q.play(next);
      }
      if (e.goal == 'mate' && step == steps - 1 && !q.isCheckmate) {
        out.add('lineAccept $step: $alt is not mate');
      }
    }
  }
  return out;
}
