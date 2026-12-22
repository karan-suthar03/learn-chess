// ClubBot: a human-like opponent from about 800 to 2000.
//
// GentleBot covers the first steps (100 to 800). From there on, ClubBot
// plays the way club players do: it usually finds a good move, but how
// deeply it looks, how sure it is between close moves, and how often it
// misses something all scale smoothly with the rating.
//
// Each move it:
//  1. plays from the opening book for the first few moves;
//  2. scores every legal move with a short exact search, then looks deeper
//     with a normal search (node and time limits grow with the rating);
//  3. picks among the best moves with a softmax whose temperature falls as
//     the rating rises, nudged toward moves people like to play (captures,
//     checks, castling, developing pieces);
//  4. now and then has a "slip": it only looks one or two plies ahead and
//     goes for the move that looks most natural. Those mistakes are the
//     kind people make (missing a quiet reply, a fork or a mating idea),
//     not random moves.
//
// Ratings are estimates on the same scale as GentleBot; see docs/BOTS.md.

import 'dart:math' as math;

import '../chess/position.dart';
import 'bot.dart';
import 'search.dart';

/// The opponent for a given rating: GentleBot up to 800, ClubBot above.
Bot botForRating(int rating, {int? seed}) => rating <= 800
    ? GentleBot(rating: rating, seed: seed)
    : ClubBot(rating: rating, seed: seed);

/// Lowest and highest ratings ClubBot is tuned for.
const int clubBotMinRating = 800;
const int clubBotMaxRating = 2000;

class ClubBot implements Bot {
  ClubBot({
    required this.rating,
    int? seed,
    this.maxThinkTime = const Duration(milliseconds: 1500),
  }) : _rng = math.Random(seed ?? DateTime.now().microsecondsSinceEpoch);

  /// Roughly the playing strength, from about 800 to 2000.
  final int rating;

  /// Upper bound on thinking time for one move (wall clock). Null means
  /// "only the node limits", which makes play fully reproducible with a
  /// seed (used by tests and the calibration tool).
  final Duration? maxThinkTime;

  final math.Random _rng;
  final Searcher _searcher = Searcher(ttBits: 17);

  /// Earlier positions of the game (oldest first, not including the current
  /// one). Set by the game screen so the bot sees repetitions as draws.
  List<Position> history = const [];

  /// Internal strength: about -0.16 at 800, 0 near 980, 0.94 at 2000.
  /// The offset and slope come from the calibration in docs/BOTS.md: they
  /// map the nominal rating onto the knob settings that played at that
  /// level relative to GentleBot 800.
  double get _t => ((rating - 978) / 1087).clamp(-0.2, 1.0);

  // --- Strength knobs (see docs/BOTS.md for how they were calibrated). ----

  /// Depth of the exact root search that scores every move.
  int get exactDepth => _t < 0.3 ? 2 : 3;

  /// Node budget of the deeper search.
  int get deepNodes =>
      (4000 * math.pow(42, _t.sign * math.pow(_t.abs(), 1.07))).round();

  /// Depth cap of the deeper search.
  int get deepDepth => 3 + (_t * 7).round().clamp(0, 7);

  /// Softmax temperature in centipawns.
  double get temperature => 4 + 30 * math.pow(1 - _t, 1.75).toDouble();

  /// Chance per move of a slip (a shallow, "natural-looking" choice).
  double get slipChance => 0.0075 + 0.1425 * math.pow(1 - _t, 1.75);

  /// How many of the best-looking moves it seriously considers.
  int get candidateCount => (6 - 3 * _t).round().clamp(3, 6);

  /// Weight of the "moves people like" bonus.
  double get _styleWeight => (1.0 - 0.7 * _t).clamp(0.3, 1.0);

  int get _bookPlies => 8 + (_t * 6).round().clamp(0, 6);

  @override
  Future<Move> chooseMove(Position p) async {
    final legal = p.legalMoves();
    if (legal.isEmpty) throw StateError('No legal moves');
    if (legal.length == 1) return legal.first;
    final clock = Stopwatch()..start();
    final cap = maxThinkTime?.inMilliseconds;
    final us = p.turn;

    // Opening book.
    final ply = (p.fullmoveNumber - 1) * 2 + (us == Side.black ? 1 : 0);
    if (ply < _bookPlies) {
      final book = bookMoves(p);
      if (book.isNotEmpty) return _weightedPick(book);
    }

    // 1. Exact scores for every move.
    final exact = await _searcher.searchAsync(
      p,
      maxDepth: exactDepth,
      exactRootScores: true,
      nodeLimit: 60000,
      timeLimit: cap == null ? null : Duration(milliseconds: cap * 35 ~/ 100),
      history: history,
    );
    final scores = exact.scores;

    // A slip: judge moves by a quick look and by what seems natural.
    final slip = !p.inCheck() && _rng.nextDouble() < slipChance;
    if (slip) {
      final quick = await _searcher.searchAsync(
        p,
        maxDepth: _t < 0.4 ? 1 : 2,
        exactRootScores: true,
        nodeLimit: 20000,
        history: history,
      );
      final quickScores = quick.scores;
      // Even in a hurry, a club player sees a mate in one against them.
      final safe = [
        for (final m in legal)
          if (!_isMatedSoon(scores[m])) m,
      ];
      final pool = safe.isEmpty ? legal : safe;
      return _softmaxPick(
        p,
        pool,
        {for (final m in pool) m: quickScores[m] ?? scores[m] ?? 0},
        temperature * 1.3 + 15,
      );
    }

    // 2. Look deeper. Moves the deep search refutes are capped at its bound.
    final remaining = cap == null ? null : cap - clock.elapsedMilliseconds;
    if (remaining == null || remaining > 50) {
      final deep = await _searcher.searchAsync(
        p,
        maxDepth: math.max(deepDepth, exactDepth),
        nodeLimit: deepNodes,
        timeLimit: remaining == null
            ? null
            : Duration(milliseconds: remaining - 20),
        history: history,
      );
      if (deep.depth > exact.depth && deep.bestMove != null) {
        final best = deep.score;
        for (final r in deep.rootMoves) {
          final shallow = scores[r.move] ?? r.score;
          if (r.move == deep.bestMove) {
            scores[r.move] = best;
          } else if (r.exact) {
            scores[r.move] = r.score;
          } else {
            scores[r.move] = math.min(shallow, math.min(r.score, best - 10));
          }
        }
      }
    }

    // 3. Softmax among the good moves.
    return _softmaxPick(p, legal, scores, temperature);
  }

  bool _isMatedSoon(int? s) => s != null && s < -mateValue + 1000;

  /// Maps search scores to a smooth scale: mates stay ordered by distance
  /// but no longer dwarf everything else.
  static double _scale(int s) {
    if (isMateScore(s)) {
      final plies = mateValue - s.abs();
      final v = 3000.0 + 1000 - 10 * plies.clamp(0, 99);
      return s > 0 ? v : -v;
    }
    return s.clamp(-2500, 2500).toDouble();
  }

  Move _softmaxPick(
    Position p,
    List<Move> legal,
    Map<Move, int> scores,
    double t,
  ) {
    final w = _styleWeight;
    final all = [
      for (final m in legal)
        (m, _scale(scores[m] ?? -2500) + w * humanStyleBonus(p, m)),
    ]..sort((a, b) => b.$2.compareTo(a.$2));
    // Only the few best-looking moves are seriously considered.
    final top = all.take(candidateCount).toList();
    final moves = [for (final x in top) x.$1];
    final vals = [for (final x in top) x.$2];
    final best = vals.reduce(math.max);
    final weights = [
      for (final v in vals) v < best - 4 * t ? 0.0 : math.exp((v - best) / t),
    ];
    final total = weights.fold<double>(0, (a, b) => a + b);
    var r = _rng.nextDouble() * total;
    for (var i = 0; i < moves.length; i++) {
      r -= weights[i];
      if (r <= 0 && weights[i] > 0) return moves[i];
    }
    return moves[vals.indexOf(best)];
  }

  Move _weightedPick(Map<Move, int> weighted) {
    final total = weighted.values.fold<int>(0, (a, b) => a + b);
    var r = _rng.nextInt(total);
    for (final e in weighted.entries) {
      r -= e.value;
      if (r < 0) return e.key;
    }
    return weighted.keys.first;
  }
}

/// A small bonus (in centipawns) for moves people naturally like to play:
/// captures, checks, castling and developing pieces early; a small penalty
/// for early queen and king walks and edge pawn pushes. Used to break near
/// ties the way a person would, never to override a clear difference.
int humanStyleBonus(Position p, Move m) {
  final piece = p.pieceAt(m.from);
  if (piece == null) return 0;
  var b = 0;
  if (p.isCapture(m)) b += 15;
  if (p.isCastling(m)) b += 30;
  if (m.promotion == PieceType.queen) b += 20;
  final after = p.play(m);
  if (after.inCheck()) b += 10;
  final opening = p.fullmoveNumber <= 12;
  if (opening) {
    final homeRank = piece.side == Side.white ? 0 : 7;
    switch (piece.type) {
      case PieceType.knight:
      case PieceType.bishop:
        if (rankOf(m.from) == homeRank) b += 20;
      case PieceType.queen:
        if (!p.isCapture(m)) b -= 15;
      case PieceType.king:
        if (!p.isCastling(m)) b -= 30;
      case PieceType.rook:
        if (!p.isCapture(m)) b -= 8;
      case PieceType.pawn:
        final f = fileOf(m.from);
        if (f == 3 || f == 4) b += 10;
        if ((f == 0 || f == 7) && !p.isCapture(m)) b -= 10;
    }
  }
  return b;
}
