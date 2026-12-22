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
List<String> detectThemes(Position start, List<Move> moves) {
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
  });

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
int estimateRating(RatingFeatures f) {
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
  return r.clamp(400, 2000);
}
