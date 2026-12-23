// Theme tags, app pattern ids and a difficulty estimate for tactics puzzles.
//
// Pure Dart (no Flutter imports), so the offline generator in
// tool/gen_puzzles.dart can use it with `dart run`.
//
// A puzzle line is a start position (solver to move) and a list of moves
// that alternate solver, opponent, solver, ... ending with a solver move.

import 'dart:math' as math;

import '../chess/position.dart';
import '../engine/motifs.dart';

/// Theme tag (Lichess-style camelCase) to the app's kebab-case pattern id.
/// Themes that are not listed have no pattern of their own.
const Map<String, String> themePatterns = {
  'hangingPiece': 'hanging-piece',
  'fork': 'double-attack',
  'knightFork': 'knight-fork',
  'pin': 'pin',
  'skewer': 'skewer',
  'capturingDefender': 'remove-defender',
  'backRankMate': 'back-rank-mate',
  'mateIn1': 'mate-in-one',
  'mateIn2': 'mate-in-two',
  'discoveredAttack': 'discovered-attack',
  'doubleCheck': 'double-check',
  'promotion': 'promotion',
  // Themes the hard packs (gen_6 and later) add.
  'deflection': 'deflection',
  'attraction': 'decoy',
  'clearance': 'clearance',
  'interference': 'interference',
  'intermezzo': 'zwischenzug',
  'defensiveMove': 'defend-threat',
  'quietMove': 'quiet-move',
};

/// Every pattern id a puzzle may carry.
final Set<String> knownPuzzlePatterns = themePatterns.values.toSet();

/// Pattern ids for a set of theme tags. A knight fork is filed under
/// knight-fork only (not also under the general double-attack).
List<String> patternsForThemes(Iterable<String> themes) {
  final t = themes.toSet();
  final out = <String>[];
  for (final e in themePatterns.entries) {
    if (!t.contains(e.key)) continue;
    if (e.key == 'fork' && t.contains('knightFork')) continue;
    if (!out.contains(e.value)) out.add(e.value);
  }
  return out;
}

/// Positions along a line: element 0 is the start, element i + 1 is the
/// position after moves[i].
List<Position> linePositions(Position start, List<Move> moves) {
  final out = <Position>[start];
  var p = start;
  for (final m in moves) {
    p = p.play(m);
    out.add(p);
  }
  return out;
}

/// Theme tags for a puzzle line.
///
/// The optional arguments turn on the extra themes of the hard packs
/// (see [detectExtraThemes]): [previous] is the position before the
/// opponent's move [lastMove] that led to [start]; [defensive] marks an
/// "only move to hold" puzzle; [firstIsSacrifice] comes from the generator.
/// Without them the result is exactly what the first packs were made with.
List<String> detectThemes(
  Position start,
  List<Move> moves, {
  Position? previous,
  Move? lastMove,
  bool? defensive,
  bool firstIsSacrifice = false,
}) {
  final themes = _detectBaseThemes(start, moves);
  if (defensive == null) return themes;
  final extra = detectExtraThemes(
    start,
    moves,
    previous: previous,
    lastMove: lastMove,
    defensive: defensive,
    firstIsSacrifice: firstIsSacrifice,
  );
  // Keep the game phase last.
  final phase = themes.removeLast();
  for (final t in extra) {
    if (!themes.contains(t)) themes.add(t);
  }
  if (defensive) {
    themes.remove('advantage');
    themes.remove('oneMove');
  }
  themes.add(phase);
  return themes;
}

List<String> _detectBaseThemes(Position start, List<Move> moves) {
  final pos = linePositions(start, moves);
  final solver = start.turn;
  final opp = solver.opposite;
  final themes = <String>[];
  final solverIdx = [for (var i = 0; i < moves.length; i += 2) i];
  final last = moves.length - 1;
  final end = pos.last;

  // Mates.
  final isMate = end.isCheckmate;
  if (isMate) {
    themes.add('mate');
    final n = solverIdx.length;
    if (n <= 5) themes.add('mateIn$n');
    if (isBackRankMate(pos[last], moves[last])) themes.add('backRankMate');
  } else {
    themes.add('advantage');
  }
  if (solverIdx.length == 1) themes.add('oneMove');

  bool captureAt(int i) => pos[i].isCapture(moves[i]);

  // Double check.
  for (final i in solverIdx) {
    final after = pos[i + 1];
    final k = after.kingSquare(opp);
    if (k != null && after.attackersOf(k, solver).length >= 2) {
      themes.add('doubleCheck');
      break;
    }
  }

  // Promotion.
  if (solverIdx.any((i) => moves[i].promotion != null)) {
    themes.add('promotion');
  }

  // Fork: a solver move attacks two worthwhile targets, and the same piece
  // takes one of them on the next solver move.
  for (final i in solverIdx) {
    if (i + 2 > last) break;
    final after = pos[i + 1];
    final f = forkFrom(after, moves[i].to);
    if (f == null) continue;
    final j = i + 2;
    if (moves[j].from == moves[i].to &&
        captureAt(j) &&
        f.targets.contains(moves[j].to)) {
      themes.add('fork');
      if (f.piece.type == PieceType.knight) themes.add('knightFork');
      break;
    }
  }

  // Pin: (a) the solver takes a piece that stayed pinned while the
  // opponent moved, (b) the solver takes a piece whose only defenders
  // are pinned to their king, or (c) a solver move pins a piece and the
  // solver takes that piece next move (where it stands, or where it went).
  var pin = false;
  for (final i in solverIdx) {
    final j = i + 2;
    if (j > last || !captureAt(j)) continue;
    for (final t in lineTacticsFrom(pos[i + 1], moves[i].to)) {
      if (t.motif != Motif.pin) continue;
      if (moves[j].to == t.front ||
          (moves[i + 1].from == t.front && moves[j].to == moves[i + 1].to)) {
        pin = true;
      }
    }
    if (pin) break;
  }
  for (final j in solverIdx) {
    if (pin) break;
    if (!captureAt(j)) continue;
    final target = moves[j].to;
    if (j >= 2) {
      final pinnedBefore = lineTactics(pos[j - 1], solver)
          .where((t) => t.motif == Motif.pin)
          .map((t) => t.front)
          .toSet();
      final pinnedNow = lineTactics(pos[j], solver)
          .where((t) => t.motif == Motif.pin)
          .map((t) => t.front)
          .toSet();
      if (pinnedBefore.contains(target) && pinnedNow.contains(target)) {
        pin = true;
      }
    }
    final defenders = pos[j].attackersOf(target, opp);
    if (defenders.isNotEmpty && pos[j].board[target] != null) {
      final absPinned = lineTactics(pos[j], solver)
          .where((t) => t.motif == Motif.pin && t.absoluteOn(pos[j]))
          .map((t) => t.front)
          .toSet();
      if (defenders.every(absPinned.contains)) pin = true;
    }
    if (pin) break;
  }
  if (pin) themes.add('pin');

  // Skewer: a solver slider lines up a valuable piece in front of another,
  // and the same slider takes the one behind on the next solver move.
  for (final i in solverIdx) {
    if (i + 2 > last) break;
    final after = pos[i + 1];
    final j = i + 2;
    for (final t in lineTacticsFrom(after, moves[i].to)) {
      if (t.motif != Motif.skewer) continue;
      if (moves[j].from == moves[i].to && moves[j].to == t.back) {
        themes.add('skewer');
        break;
      }
    }
    if (themes.contains('skewer')) break;
  }

  // Hanging piece: one capture of a piece that could simply be taken.
  if (!isMate && solverIdx.length == 1 && captureAt(0)) {
    final victim = start.board[moves[0].to];
    if (victim != null && victim.type != PieceType.pawn) {
      for (final h in hangingPieces(start, opp, minLoss: 200)) {
        if (h.square == moves[0].to &&
            (!h.defended || h.loss >= pieceValue(victim.type) - 50)) {
          themes.add('hangingPiece');
          break;
        }
      }
    }
  }

  // Discovered attack: a solver piece moves off a line and uncovers an
  // attack by a slider behind it on the king (discovered check) or on a
  // piece that the slider then takes.
  outer:
  for (final i in solverIdx) {
    final before = pos[i];
    final after = pos[i + 1];
    final m = moves[i];
    if (before.isCastling(m)) continue;
    for (final d in _dirs) {
      final s = _firstPiece(before, m.from, -d[0], -d[1]);
      if (s == null) continue;
      final sp = before.board[s]!;
      if (sp.side != solver || !_slidesAlong(sp.type, d)) continue;
      final t = _firstPiece(after, m.from, d[0], d[1]);
      if (t == null || t == m.to) continue;
      final tp = after.board[t]!;
      if (tp.side != opp) continue;
      // The uncovered line must not be blocked by the moved piece.
      if (_onSegment(m.to, s, t)) continue;
      if (tp.type == PieceType.king) {
        themes.add('discoveredAttack');
        break outer;
      }
      if (tp.type == PieceType.pawn) continue;
      final j = i + 2;
      if (j <= last && moves[j].from == s && moves[j].to == t) {
        themes.add('discoveredAttack');
        break outer;
      }
    }
  }

  // Capturing a defender: the solver takes a piece that guarded another
  // one, and next move takes that other piece, which is now unguarded (a
  // pawn counts only when taking it mates).
  for (final i in solverIdx) {
    final j = i + 2;
    if (j > last || !captureAt(i) || !captureAt(j)) continue;
    final ds = moves[i].to;
    final ts = moves[j].to;
    if (ts == ds) continue;
    final target = pos[j].board[ts];
    final atStart = pos[i].board[ts];
    if (target == null || atStart == null || target != atStart) continue;
    if (target.type == PieceType.pawn && !pos[j + 1].isCheckmate) continue;
    if (pos[j].attackersOf(ts, opp).isNotEmpty) continue;
    if (pos[i].attackersOf(ts, opp).contains(ds)) {
      themes.add('capturingDefender');
      break;
    }
  }

  // Game phase.
  themes.add(gamePhase(start));
  return themes;
}

/// Extra themes for the hard packs: `defensiveMove`, `quietMove`,
/// `sacrifice`, `long` (3 solver moves), `veryLong` (4 or more),
/// `deflection`, `attraction` (decoy), `clearance`, `interference` and
/// `intermezzo` (zwischenzug).
List<String> detectExtraThemes(
  Position start,
  List<Move> moves, {
  Position? previous,
  Move? lastMove,
  bool defensive = false,
  bool firstIsSacrifice = false,
}) {
  final pos = linePositions(start, moves);
  final solver = start.turn;
  final out = <String>[];
  final solverIdx = [for (var i = 0; i < moves.length; i += 2) i];

  if (defensive) out.add('defensiveMove');
  if (!defensive &&
      !pos[0].isCapture(moves[0]) &&
      !pos[1].inCheck() &&
      moves[0].promotion == null) {
    out.add('quietMove');
  }
  if (firstIsSacrifice) out.add('sacrifice');
  if (solverIdx.length == 3) out.add('long');
  if (solverIdx.length >= 4) out.add('veryLong');

  // Wider versions of the first packs' fork, pin, skewer and
  // capturing-defender rules: in a longer line the payoff may come a move
  // or two later.
  final fork = _laterFork(pos, moves);
  if (fork != null) {
    out.add('fork');
    if (fork == PieceType.knight) out.add('knightFork');
  }
  if (_laterLineWin(pos, moves, Motif.pin)) out.add('pin');
  if (_laterLineWin(pos, moves, Motif.skewer)) out.add('skewer');
  if (_laterDefenderWin(pos, moves, solver)) out.add('capturingDefender');

  if (_isDeflection(pos, moves, solver)) out.add('deflection');
  if (_isAttraction(pos, moves, solver)) out.add('attraction');
  if (_isClearance(pos, moves, solver)) out.add('clearance');
  if (_isInterference(pos, moves, solver)) out.add('interference');
  if (_isIntermezzo(pos, moves, previous, lastMove)) out.add('intermezzo');
  return out;
}

/// A solver move forks two targets ([forkFrom]) and a later solver move
/// takes one of them, still on its square. Returns the forking piece's
/// type, or null.
PieceType? _laterFork(List<Position> pos, List<Move> moves) {
  for (var i = 0; i + 2 < moves.length; i += 2) {
    final f = forkFrom(pos[i + 1], moves[i].to);
    if (f == null) continue;
    for (var k = i + 2; k < moves.length; k += 2) {
      final t = moves[k].to;
      if (!f.targets.contains(t) || !pos[k].isCapture(moves[k])) continue;
      final victim = pos[k].board[t];
      if (victim == null || victim != pos[i + 1].board[t]) continue;
      if (victim.type == PieceType.pawn) continue;
      return f.piece.type;
    }
  }
  return null;
}

/// A solver move makes a pin (or skewer) and a later solver move takes the
/// pinned piece on its square (or the piece behind the skewered one).
bool _laterLineWin(List<Position> pos, List<Move> moves, Motif motif) {
  for (var i = 0; i + 2 < moves.length; i += 2) {
    for (final t in lineTacticsFrom(pos[i + 1], moves[i].to)) {
      if (t.motif != motif) continue;
      final target = motif == Motif.pin ? t.front : t.back;
      final piece = pos[i + 1].board[target];
      if (piece == null || piece.type == PieceType.king) continue;
      for (var k = i + 2; k < moves.length; k += 2) {
        if (moves[k].to == target &&
            pos[k].isCapture(moves[k]) &&
            pos[k].board[target] == piece) {
          return true;
        }
      }
    }
  }
  return false;
}

/// The solver takes a piece that guarded another (not a pawn), and a later
/// solver move takes that other piece, now unguarded.
bool _laterDefenderWin(List<Position> pos, List<Move> moves, Side solver) {
  final opp = solver.opposite;
  for (var i = 0; i + 2 < moves.length; i += 2) {
    if (!pos[i].isCapture(moves[i])) continue;
    final ds = moves[i].to;
    for (var k = i + 2; k < moves.length; k += 2) {
      final ts = moves[k].to;
      if (ts == ds || !pos[k].isCapture(moves[k])) continue;
      final target = pos[k].board[ts];
      if (target == null || target != pos[i].board[ts]) continue;
      if (target.type == PieceType.pawn) continue;
      if (pos[k].attackersOf(ts, opp).isNotEmpty) continue;
      if (pos[i].attackersOf(ts, opp).contains(ds)) return true;
    }
  }
  return false;
}

/// The solver's follow-up at [k] cashes in: it captures a piece (not a
/// pawn), gives mate, or promotes.
bool _cashesIn(List<Position> pos, List<Move> moves, int k) {
  final victim = pos[k].board[moves[k].to];
  if (pos[k + 1].isCheckmate) return true;
  if (moves[k].promotion != null) return true;
  return victim != null && victim.type != PieceType.pawn;
}

/// Deflection: a forcing solver move (capture or check) makes an opponent
/// piece leave its post; the next solver move then lands on a square that
/// piece guarded before and no longer guards, and cashes in.
bool _isDeflection(List<Position> pos, List<Move> moves, Side solver) {
  final opp = solver.opposite;
  for (var i = 0; i + 2 < moves.length; i += 2) {
    final j = i + 1, k = i + 2;
    final forcing = pos[i].isCapture(moves[i]) || pos[i + 1].inCheck();
    if (!forcing) continue;
    final reply = moves[j];
    final piece = pos[j].board[reply.from];
    if (piece == null || piece.type == PieceType.king) continue;
    final t = moves[k].to;
    if (t == reply.to || t == reply.from) continue;
    if (!_cashesIn(pos, moves, k)) continue;
    // The piece guarded t before it moved, and does not now.
    if (!pos[j].attackersOf(t, opp).contains(reply.from)) continue;
    if (pos[k].attackersOf(t, opp).contains(reply.to)) continue;
    // It was a real guard: without it, t is weaker than before.
    final before = pos[j].attackersOf(t, opp).length;
    final after = pos[k].attackersOf(t, opp).length;
    if (after >= before) continue;
    // Not the same as simply taking the guard (capturingDefender).
    if (moves[i].to == reply.from && pos[i].isCapture(moves[i])) continue;
    return true;
  }
  return false;
}

/// Attraction (decoy): the solver offers a piece on a square, the
/// opponent's king, queen or rook takes it there, and the next solver
/// move exploits that piece on that square: mate, a check to the king, or
/// winning the queen or rook.
bool _isAttraction(List<Position> pos, List<Move> moves, Side solver) {
  for (var i = 0; i + 2 < moves.length; i += 2) {
    final j = i + 1, k = i + 2;
    final s = moves[i].to;
    if (moves[j].to != s) continue;
    final lured = pos[j].board[moves[j].from];
    if (lured == null) continue;
    final t = lured.type;
    if (t != PieceType.king && t != PieceType.queen && t != PieceType.rook) {
      continue;
    }
    // The offered piece was worth more than what it took (a real offer).
    final offered = pos[i].board[moves[i].from];
    final took = pos[i].board[s];
    if (offered == null) continue;
    final gave = pieceValue(offered.type) - (took == null ? 0 : pieceValue(took.type));
    if (gave < 150 && staticExchange(pos[i], moves[i]) > -150) continue;
    final after = pos[k + 1];
    if (after.isCheckmate) return true;
    if (t == PieceType.king) {
      if (after.inCheck() && _cashesInLater(pos, moves, k)) return true;
    } else {
      // The lured piece is attacked and then won.
      if (k + 2 < moves.length && moves[k + 2].to == s ||
          moves[k].to == s) {
        return true;
      }
      final next = k + 2;
      if (next < moves.length &&
          pos[next].isCapture(moves[next]) &&
          moves[k + 1].from == s &&
          moves[next].to == moves[k + 1].to) {
        return true;
      }
    }
  }
  return false;
}

/// After a check at [k], the line goes on to mate or to win a piece.
bool _cashesInLater(List<Position> pos, List<Move> moves, int k) {
  if (pos.last.isCheckmate) return true;
  for (var m = k; m < moves.length; m += 2) {
    if (_cashesIn(pos, moves, m)) return true;
  }
  return false;
}

/// Clearance: a solver piece leaves a square (often with a capture or a
/// check), and the next solver move, by another piece, lands on or passes
/// through that square, a move it could not make before, and cashes in.
bool _isClearance(List<Position> pos, List<Move> moves, Side solver) {
  for (var i = 0; i + 2 < moves.length; i += 2) {
    final k = i + 2;
    final a = moves[i].from;
    final follow = moves[k];
    if (follow.from == moves[i].to) continue; // same piece
    if (pos[i].isCastling(moves[i])) continue;
    final usesSquare = follow.to == a ||
        (_aligned(follow.from, follow.to) && _onSegment(a, follow.from, follow.to));
    if (!usesSquare) continue;
    if (!_cashesIn(pos, moves, k) && !pos[k + 1].inCheck()) continue;
    // Before the clearing move the follow-up was impossible.
    final mover = pos[k].board[follow.from];
    if (mover == null || pos[i].board[follow.from] != mover) continue;
    final probe = pos[i].withTurn(solver);
    if (probe.legalMoves().contains(follow)) continue;
    return true;
  }
  return false;
}

/// Interference: a solver move puts a piece between an opponent slider
/// and a square it guarded; the next solver move lands on that square,
/// which the slider (still in place) no longer guards, and cashes in.
bool _isInterference(List<Position> pos, List<Move> moves, Side solver) {
  final opp = solver.opposite;
  for (var i = 0; i + 2 < moves.length; i += 2) {
    final k = i + 2;
    final s = moves[i].to;
    final t = moves[k].to;
    if (t == s) continue;
    if (!_cashesIn(pos, moves, k)) continue;
    for (final g in pos[i].attackersOf(t, opp)) {
      final gp = pos[i].board[g];
      if (gp == null) continue;
      if (gp.type != PieceType.bishop &&
          gp.type != PieceType.rook &&
          gp.type != PieceType.queen) {
        continue;
      }
      if (!_aligned(g, t) || !_onSegment(s, g, t)) continue;
      // The slider is still there and the square is still blocked.
      if (pos[k].board[g] != gp) continue;
      if (pos[k].board[s] == null) continue;
      if (pos[k].attackersOf(t, opp).contains(g)) continue;
      return true;
    }
  }
  return false;
}

/// Intermezzo (zwischenzug): the opponent has just taken something, and
/// instead of taking back at once the solver first plays a check or a
/// capture elsewhere, and takes back on that square later in the line.
bool _isIntermezzo(
  List<Position> pos,
  List<Move> moves,
  Position? previous,
  Move? lastMove,
) {
  // Captures the opponent made: (index of the solver move that answers it,
  // square). -1 stands for the move before the puzzle.
  final caps = <(int, int)>[];
  if (previous != null &&
      lastMove != null &&
      previous.isCapture(lastMove)) {
    caps.add((0, lastMove.to));
  }
  for (var j = 1; j < moves.length; j += 2) {
    if (pos[j].isCapture(moves[j])) caps.add((j + 1, moves[j].to));
  }
  for (final (i, sq) in caps) {
    if (i >= moves.length) continue;
    // Taking back at once must have been possible.
    final canTake = pos[i]
        .legalMoves()
        .any((m) => m.to == sq && pos[i].isCapture(m));
    if (!canTake) continue;
    if (moves[i].to == sq) continue;
    final forcing = pos[i].isCapture(moves[i]) || pos[i + 1].inCheck();
    if (!forcing) continue;
    for (var k = i + 2; k < moves.length; k += 2) {
      if (moves[k].to == sq && pos[k].isCapture(moves[k])) return true;
    }
  }
  return false;
}

bool _aligned(int a, int b) {
  final df = fileOf(b) - fileOf(a), dr = rankOf(b) - rankOf(a);
  if (a == b) return false;
  return df == 0 || dr == 0 || df.abs() == dr.abs();
}

/// "opening", "middlegame" or "endgame".
String gamePhase(Position p) {
  var pieces = 0;
  for (final pc in p.board) {
    if (pc != null && pc.type != PieceType.pawn && pc.type != PieceType.king) {
      pieces++;
    }
  }
  if (pieces <= 6) return 'endgame';
  if (p.fullmoveNumber <= 12) return 'opening';
  return 'middlegame';
}

const _dirs = [
  [1, 0], [-1, 0], [0, 1], [0, -1], [1, 1], [1, -1], [-1, 1], [-1, -1],
];

bool _slidesAlong(PieceType t, List<int> d) {
  final diag = d[0] != 0 && d[1] != 0;
  if (t == PieceType.queen) return true;
  return diag ? t == PieceType.bishop : t == PieceType.rook;
}

/// First occupied square from [from] stepping by (df, dr), not counting
/// [from] itself.
int? _firstPiece(Position p, int from, int df, int dr) {
  var f = fileOf(from) + df, r = rankOf(from) + dr;
  while (f >= 0 && f < 8 && r >= 0 && r < 8) {
    final s = squareAt(f, r);
    if (p.board[s] != null) return s;
    f += df;
    r += dr;
  }
  return null;
}

/// True if [x] lies strictly between [a] and [b] on a straight line.
bool _onSegment(int x, int a, int b) {
  final df = (fileOf(b) - fileOf(a)).sign, dr = (rankOf(b) - rankOf(a)).sign;
  var f = fileOf(a) + df, r = rankOf(a) + dr;
  while (squareAt(f, r) != b) {
    if (squareAt(f, r) == x) return true;
    f += df;
    r += dr;
  }
  return false;
}

// ---------------------------------------------------------------------------
// Difficulty.

/// Features used by [estimateRating].
class RatingFeatures {
  const RatingFeatures({
    required this.solverMoves,
    required this.mateIn,
    required this.findDepth,
    required this.firstIsCapture,
    required this.firstIsCheck,
    required this.firstIsSacrifice,
    required this.forcingAlternatives,
    required this.pieceCount,
    required this.freeCapture,
    this.laterQuietMoves = 0,
    this.defensive = false,
  });

  /// Solver moves after the first that neither capture nor check (hard
  /// packs only).
  final int laterQuietMoves;

  /// An "only move to hold" puzzle (hard packs only).
  final bool defensive;

  /// Number of moves the solver plays.
  final int solverMoves;

  /// Moves to mate for a mate puzzle, null otherwise.
  final int? mateIn;

  /// Shallowest search depth (1..6) at which the engine already picks the
  /// solution with a winning score.
  final int findDepth;
  final bool firstIsCapture;
  final bool firstIsCheck;

  /// The first move puts a piece where it can be taken at a loss.
  final bool firstIsSacrifice;

  /// Other legal checks and captures the solver could be tempted by.
  final int forcingAlternatives;

  /// Pieces on the board (both sides, kings and pawns included).
  final int pieceCount;

  /// A one-move puzzle that just takes a piece left for free.
  final bool freeCapture;
}

/// Puzzle rating estimate, 400..2000. See docs/PUZZLES.md.
///
///   500
///   + mate puzzle:  300 per extra move to mate (mate in 1 adds nothing)
///     other:        50 + 260 per extra solver move
///   + 70 per search depth beyond 1 needed to find the first move
///   + first move quiet (no capture, no check) 250; check without capture 60
///   + sacrifice on the first move 200
///   + 10 per tempting check or capture elsewhere (at most 100)
///   + 4 per piece beyond 10 on the board (at most 80)
///   - 120 for a one-move capture of a piece left for free
///
/// The hard packs (gen_6 and later) use the same formula with
/// `maxRating: extendedMaxRating` and two more terms that are zero for the
/// first packs:
///
///   + 60 per later solver move that is quiet
///   + 150 for a defensive ("only move to hold") puzzle
int estimateRating(RatingFeatures f, {int maxRating = 2000}) {
  var r = 500;
  if (f.mateIn != null) {
    r += 300 * (f.mateIn! - 1);
  } else {
    r += 50 + 260 * (f.solverMoves - 1);
  }
  r += 70 * (f.findDepth - 1);
  if (!f.firstIsCapture && !f.firstIsCheck) {
    r += 250;
  } else if (f.firstIsCheck && !f.firstIsCapture) {
    r += 60;
  }
  if (f.firstIsSacrifice) r += 200;
  r += math.min(100, 10 * f.forcingAlternatives);
  r += math.min(80, math.max(0, 4 * (f.pieceCount - 10)));
  if (f.freeCapture) r -= 120;
  r += 60 * f.laterQuietMoves;
  if (f.defensive) r += 150;
  return r.clamp(400, maxRating);
}

/// Highest rating the hard packs use.
const int extendedMaxRating = 2400;
