// Opponents.
//
// GentleBot plays like a beginner of a given rating (about 100 to 800): it
// picks among sensible moves with some randomness, sometimes overlooks a
// threat or a capture, but at higher settings never just drops a piece on
// an empty square for nothing.
//
// DefenderBot is used in teaching playouts (learner has K+Q vs K and the
// like): it resists as well as it can.

import 'dart:async';
import 'dart:math' as math;

import '../chess/position.dart';
import 'kpk.dart';
import 'motifs.dart';
import 'search.dart';

abstract class Bot {
  Future<Move> chooseMove(Position p);
}

// ---------------------------------------------------------------------------
// Opening book: a handful of common, natural lines.

const List<String> _bookLines = [
  'e4 e5 Nf3 Nc6 Bc4 Bc5 c3 Nf6',
  'e4 e5 Nf3 Nc6 Bc4 Nf6 d3 Be7',
  'e4 e5 Nf3 Nc6 Bb5 a6 Ba4 Nf6',
  'e4 e5 Nf3 Nc6 d4 exd4 Nxd4 Nf6',
  'e4 e5 Nf3 d6 d4 exd4 Nxd4 Nf6',
  'e4 e5 Nc3 Nf6 Nf3 Nc6',
  'e4 c5 Nf3 d6 d4 cxd4 Nxd4 Nf6',
  'e4 c5 Nf3 Nc6 d4 cxd4 Nxd4 Nf6',
  'e4 e6 d4 d5 Nc3 Nf6',
  'e4 c6 d4 d5 Nc3 dxe4 Nxe4 Bf5',
  'e4 d5 exd5 Qxd5 Nc3 Qa5',
  'd4 d5 c4 e6 Nc3 Nf6',
  'd4 d5 c4 c6 Nf3 Nf6',
  'd4 Nf6 c4 e6 Nc3 Bb4',
  'd4 Nf6 c4 g6 Nc3 Bg7',
  'd4 d5 Nf3 Nf6 Bf4 e6',
  'd4 d5 Bf4 Nf6 e3 e6',
  'Nf3 d5 d4 Nf6 c4 e6',
  'Nf3 Nf6 c4 e6 Nc3 d5',
  'c4 e5 Nc3 Nf6 Nf3 Nc6',
  'c4 Nf6 Nc3 e5 Nf3 Nc6',
];

Map<String, Map<String, int>>? _book;

Map<String, Map<String, int>> _openingBook() {
  final cached = _book;
  if (cached != null) return cached;
  final book = <String, Map<String, int>>{};
  for (final line in _bookLines) {
    var p = Position.initial();
    for (final san in line.split(' ')) {
      final m = p.parseSan(san);
      if (m == null) break;
      final entry = book.putIfAbsent(p.repetitionKey, () => {});
      entry[m.uci] = (entry[m.uci] ?? 0) + 1;
      p = p.play(m);
    }
  }
  return _book = book;
}

/// Book moves for [p] with weights (empty when out of book).
Map<Move, int> bookMoves(Position p) {
  final entry = _openingBook()[p.repetitionKey];
  if (entry == null) return const {};
  return {for (final e in entry.entries) Move.parseUci(e.key): e.value};
}

// ---------------------------------------------------------------------------

class GentleBot implements Bot {
  GentleBot({required this.rating, int? seed})
    : _rng = math.Random(seed ?? DateTime.now().microsecondsSinceEpoch);

  /// Roughly the playing strength, from about 100 to 800.
  final int rating;
  final math.Random _rng;
  final Searcher _searcher = Searcher();

  /// 0 at rating 100, 1 at rating 800.
  double get _t => ((rating - 100) / 700).clamp(0.0, 1.0);
  int get _depth => rating < 350 ? 1 : (rating < 650 ? 2 : 3);

  /// Softmax temperature in centipawns: high = more random.
  double get _temperature => 160 - 130 * _t;

  /// Chance per move of judging moves without looking at the opponent's
  /// replies ("hope chess").
  double get _pOverlook => 0.55 - 0.45 * _t;

  /// Chance per move of not noticing that an enemy piece can be taken.
  double get _pMissCapture => 0.5 - 0.35 * _t;

  int get _bookPlies => rating < 300 ? 4 : 8;

  @override
  Future<Move> chooseMove(Position p) async {
    final legal = p.legalMoves();
    if (legal.isEmpty) throw StateError('No legal moves');
    if (legal.length == 1) return legal.first;
    final us = p.turn;

    // Opening book.
    final plyNumber = (p.fullmoveNumber - 1) * 2 + (us == Side.black ? 1 : 0);
    if (plyNumber < _bookPlies) {
      final book = bookMoves(p);
      if (book.isNotEmpty) return _weightedPick(book);
    }

    // Mate in one.
    final mates = matesInOne(p);
    if (mates.isNotEmpty && (rating >= 400 || _rng.nextDouble() < 0.4 + _t)) {
      return mates[_rng.nextInt(mates.length)];
    }

    final full = await _searcher.searchAsync(
      p,
      maxDepth: _depth,
      exactRootScores: true,
      nodeLimit: 60000,
      timeLimit: const Duration(milliseconds: 1500),
    );
    await Future<void>.delayed(Duration.zero);
    final fullScores = full.scores;

    var scores = Map<Move, int>.of(fullScores);
    final overlook = !p.inCheck() && _rng.nextDouble() < _pOverlook;
    if (overlook) {
      scores = {};
      for (final m in legal) {
        final after = p.play(m);
        if (after.inCheck() || after.legalMoves().isEmpty) {
          scores[m] = fullScores[m] ?? 0;
        } else {
          // Pretend the opponent does nothing: what can I do next?
          scores[m] = _searcher.quiesce(after.withTurn(us));
        }
      }
    }

    var candidates = List<Move>.of(legal);

    // Not noticing captures (but always grabbing back when behind).
    final behind = p.material(us) < p.material(us.opposite);
    if (!behind && _rng.nextDouble() < _pMissCapture) {
      final missQueen = _rng.nextDouble() < 0.4;
      final kept = candidates.where((m) {
        final victim = p.capturedBy(m);
        if (victim == null) return true;
        if (victim.type == PieceType.queen && !missQueen) return true;
        return staticExchange(p, m) < 150;
      }).toList();
      if (kept.isNotEmpty) candidates = kept;
    }

    // Never put the moved piece where it is simply lost (always from 500).
    if (rating >= 500 || _rng.nextDouble() < 0.3 + _t) {
      final kept = candidates.where((m) => _dropLoss(p, m) < 150).toList();
      if (kept.isNotEmpty) candidates = kept;
    }

    // Avoid walking into mate in one (always from 600).
    if (rating >= 600 || _rng.nextDouble() < _t) {
      final kept = candidates
          .where((m) => (fullScores[m] ?? 0) > -mateValue + 1000)
          .toList();
      if (kept.isNotEmpty) candidates = kept;
    }

    return _softmaxPick(candidates, scores);
  }

  /// Material lost on the destination square of a non-trading move.
  int _dropLoss(Position p, Move m) {
    final after = p.play(m);
    final captured = p.capturedBy(m);
    final gained = captured == null ? 0 : pieceValue(captured.type);
    for (final h in hangingPieces(
      after,
      p.turn,
      minLoss: 1,
      includePawns: true,
    )) {
      if (h.square == m.to) return h.loss - gained;
    }
    return 0;
  }

  Move _softmaxPick(List<Move> moves, Map<Move, int> scores) {
    final t = _temperature;
    final vals = [
      for (final m in moves) (scores[m] ?? -3000).clamp(-3000, 3000).toDouble(),
    ];
    final best = vals.reduce(math.max);
    final weights = <double>[];
    for (final v in vals) {
      weights.add(v < best - 4 * t ? 0 : math.exp((v - best) / t));
    }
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

// ---------------------------------------------------------------------------

class DefenderBot implements Bot {
  DefenderBot({
    this.maxDepth = 6,
    this.timeLimit = const Duration(milliseconds: 400),
    this.endgameDepth = 24,
    this.endgameTimeLimit = const Duration(milliseconds: 800),
    this.nodeLimit = 400000,
  });

  final int maxDepth;
  final Duration timeLimit;

  /// With few pieces left the search goes much deeper, so endings such as
  /// king and pawn against king or queen against pawn are played properly.
  final int endgameDepth;
  final Duration endgameTimeLimit;
  final int nodeLimit;
  final Searcher _searcher = Searcher();

  static bool _isEnding(Position p) =>
      p.board.where((x) => x != null).length <= 6;

  /// [history]: earlier positions of the game, so the search sees
  /// repetitions (a repeated position counts as a draw).
  @override
  Future<Move> chooseMove(Position p, {List<Position>? history}) async {
    final legal = p.legalMoves();
    if (legal.isEmpty) throw StateError('No legal moves');
    if (legal.length == 1) return legal.first;
    final ending = _isEnding(p);
    final r = await _searcher.searchAsync(
      p,
      maxDepth: ending ? endgameDepth : maxDepth,
      timeLimit: ending ? endgameTimeLimit : timeLimit,
      nodeLimit: ending ? nodeLimit * 4 : nodeLimit,
      exactRootScores: legal.length <= 12,
      history: history,
    );
    var roots = r.rootMoves;
    final ahead = p.material(p.turn) > p.material(p.turn.opposite);
    if (ahead &&
        ending &&
        legal.length > 12 &&
        roots.first.score.abs() < 50 &&
        _hangs(p, roots.first.move)) {
      // A drawish ending where the first choice gives material away: get
      // exact scores for every move, so an equally good safe move can be
      // found below.
      final exact = await _searcher.searchAsync(
        p,
        maxDepth: endgameDepth,
        timeLimit: endgameTimeLimit,
        nodeLimit: nodeLimit,
        exactRootScores: true,
        history: history,
      );
      roots = exact.rootMoves;
    }
    if (isKpk(p)) {
      // King and pawn against king is known exactly: only keep the moves
      // with the best true result, then let the search pick among them.
      int value(Move m) {
        final after = p.play(m);
        if (after.isStalemate || after.hasInsufficientMaterial) return 0;
        if (!isKpk(after)) {
          // A promotion: it wins unless the new piece is taken at once.
          final lost = after.legalMoves().any((x) => x.to == m.to);
          return m.promotion != null && !lost ? 1 : 0;
        }
        final w = kpkWinner(after);
        return w == null ? 0 : (w == p.turn ? 1 : -1);
      }

      final values = {for (final x in roots) x.move: value(x.move)};
      final top = values.values.reduce(math.max);
      roots = roots.where((x) => values[x.move] == top).toList();
      if (roots.length == 1) return roots.first.move;
    }
    final best = roots.first.score;
    final ties = roots
        .where((x) => x.exact && x.score == best)
        .map((x) => x.move)
        .toList();
    if (ties.length <= 1) return roots.first.move;
    // Ahead in material but no clear way through (a drawn ending, say):
    // keep asking questions, choosing the move that leaves the opponent the
    // most ways to go wrong.
    if (ahead) {
      // Even when the search sees no difference (the ending is a draw
      // either way), don't hand over material for nothing.
      final safe = ties.where((m) => !_hangs(p, m)).toList();
      if (safe.isNotEmpty && safe.length < ties.length) {
        if (safe.length == 1) return safe.first;
        ties
          ..clear()
          ..addAll(safe);
      }
      final trap = _mostTrappy(p, ties, best);
      if (trap != null) return trap;
    }
    // Tie-break: keep the king as free and central as possible.
    Move? choice;
    var bestKey = -1 << 30;
    for (final m in ties) {
      final after = p.play(m);
      final k = after.kingSquare(p.turn);
      var key = 0;
      if (k != null) {
        final mine = after.withTurn(p.turn);
        key = mine.legalMoves().where((x) => x.from == k).length * 10;
        final f = fileOf(k), rk = rankOf(k);
        final centre = (f < 4 ? 3 - f : f - 4) + (rk < 4 ? 3 - rk : rk - 4);
        key -= centre * 3;
      }
      if (key > bestKey) {
        bestKey = key;
        choice = m;
      }
    }
    return choice ?? roots.first.move;
  }

  /// Whether [m] leaves a piece or pawn of the mover that the opponent can
  /// simply win.
  static bool _hangs(Position p, Move m) => hangingPieces(
    p.play(m),
    p.turn,
    minLoss: 100,
    includePawns: true,
  ).isNotEmpty;

  /// Among equally good [moves], the one after which the most opponent
  /// replies are clear mistakes (judged by a capture-only search). Null if
  /// no move sets any trap.
  Move? _mostTrappy(Position p, List<Move> moves, int best) {
    Move? choice;
    var most = 0;
    for (final m in moves) {
      final after = p.play(m);
      var mistakes = 0;
      for (final reply in after.legalMoves()) {
        final s = _searcher.quiesce(after.play(reply));
        if (s >= best + 200) mistakes++;
      }
      if (mistakes > most) {
        most = mistakes;
        choice = m;
      }
    }
    return choice;
  }
}
