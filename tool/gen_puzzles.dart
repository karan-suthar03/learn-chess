// Offline tactics puzzle generator.
//
//   dart run tool/gen_puzzles.dart --count 4000 --seed 1 --out assets/puzzles
//
// Works like the open-source lichess-puzzler, but on games played by the
// app's own engine bots instead of real games:
//
//  1. Play many games between bots of mixed strength (GentleBot at various
//     ratings and noisy fixed-depth search players) from varied openings.
//  2. After each move, a quick depth-3 search looks for a swing: the side to move
//     now has a winning tactic (+250 or a short mate) that it did not have
//     before the opponent's move.
//  3. The candidate is verified with deeper searches. Every solver move must
//     be clearly the only good move (a full-width depth-5 search with exact
//     scores for every root move), the opponent answers with the engine's
//     best defence, and the line stops as soon as material is really won
//     (or at mate).
//  4. Themes and a rating are attached (lib/puzzles/puzzle_themes.dart).
//
// Several isolates play games in parallel (--workers, default: the number
// of processors). Each worker appends raw puzzles to a JSON-lines file in
// --raw (default .dart_tool/puzzlegen), so earlier runs are kept and merged
// too. At the end all raw files are merged, deduplicated by position and
// written as packs to --out. Use --merge-only to just rebuild the packs.
// --fresh clears the raw directory first.
//
// See docs/PUZZLES.md.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:learn_chess/chess/position.dart';
import 'package:learn_chess/engine/bot.dart';
import 'package:learn_chess/engine/club_bot.dart';
import 'package:learn_chess/engine/motifs.dart';
import 'package:learn_chess/engine/search.dart';
import 'package:learn_chess/puzzles/puzzle_themes.dart';

Future<void> main(List<String> args) async {
  var count = 3000;
  var seed = 1;
  var out = 'assets/puzzles';
  var raw = '.dart_tool/puzzlegen';
  var workers = Platform.numberOfProcessors;
  var packSize = 2000;
  var mergeOnly = false;
  var fresh = false;
  var minutes = 0;
  var hard = false;
  int? appendAfter;
  var minRating = 0;
  for (var i = 0; i < args.length; i++) {
    String next() => args[++i];
    switch (args[i]) {
      case '--count':
        count = int.parse(next());
      case '--seed':
        seed = int.parse(next());
      case '--out':
        out = next();
      case '--raw':
        raw = next();
      case '--workers':
        workers = int.parse(next());
      case '--pack-size':
        packSize = int.parse(next());
      case '--minutes':
        minutes = int.parse(next());
      case '--merge-only':
        mergeOnly = true;
      case '--fresh':
        fresh = true;
      case '--hard':
        hard = true;
      case '--append-after':
        appendAfter = int.parse(next());
      case '--min-rating':
        minRating = int.parse(next());
      default:
        stderr.writeln('Unknown argument ${args[i]}');
        stderr.writeln(
          'Usage: dart run tool/gen_puzzles.dart [--count N] [--seed S] '
          '[--out DIR] [--workers W] [--raw DIR] [--pack-size N] '
          '[--minutes M] [--merge-only] [--fresh] [--hard] '
          '[--append-after K] [--min-rating R]',
        );
        exit(64);
    }
  }

  final rawDir = Directory(raw);
  if (fresh && rawDir.existsSync()) rawDir.deleteSync(recursive: true);
  rawDir.createSync(recursive: true);

  if (!mergeOnly && count > 0) {
    final per = (count / workers).ceil();
    final deadline = minutes > 0
        ? DateTime.now().add(Duration(minutes: minutes)).millisecondsSinceEpoch
        : 0;
    stdout.writeln('Generating $count ${hard ? 'hard ' : ''}puzzles with '
        '$workers workers (seed $seed)...');
    final sw = Stopwatch()..start();
    final jobs = <Future<int>>[];
    for (var w = 0; w < workers; w++) {
      final wSeed = seed * 1000 + w;
      final path =
          '${rawDir.path}/raw_${hard ? 'hard_' : ''}${seed}_$w.jsonl';
      jobs.add(
        Isolate.run(() => _worker(w, wSeed, per, path, deadline, hard)),
      );
    }
    final found = await Future.wait(jobs);
    stdout.writeln('Found ${found.fold<int>(0, (a, b) => a + b)} puzzles in '
        '${sw.elapsed.inMinutes} min.');
  }
  _merge(
    rawDir,
    Directory(out),
    packSize,
    appendAfter: appendAfter,
    minRating: minRating,
  );
}

// ---------------------------------------------------------------------------
// Workers and games.

Future<int> _worker(
  int id,
  int seed,
  int target,
  String path,
  int deadlineMs,
  bool hard,
) async {
  _cfg = hard ? _Config.hardMode : _Config.standard;
  final rng = math.Random(seed);
  final file = File(path).openSync(mode: FileMode.append);
  final evalSearcher = Searcher(ttBits: 18);
  var found = 0, games = 0;
  final sw = Stopwatch()..start();
  while (found < target) {
    if (deadlineMs > 0 && DateTime.now().millisecondsSinceEpoch > deadlineMs) {
      break;
    }
    games++;
    if (_cfg.hard && games % 5 == 0) {
      stdout.writeln('worker $id: $found puzzles, $games games, '
          '${sw.elapsed.inMinutes} min (play ${_swPlay.elapsed.inSeconds} s, '
          'eval ${_swEval.elapsed.inSeconds} s, verify '
          '${_swVerify.elapsed.inSeconds} s, $_candidates candidates) $_rejects');
    }
    await _playGame(rng, evalSearcher, deadlineMs, (puzzle) {
      file.writeStringSync('${jsonEncode(puzzle)}\n');
      file.flushSync();
      found++;
      if (found % (_cfg.hard ? 5 : 25) == 0 || found == target) {
        stdout.writeln('worker $id: $found/$target puzzles, $games games, '
            '${sw.elapsed.inMinutes} min (play ${_swPlay.elapsed.inSeconds} s, '
            'eval ${_swEval.elapsed.inSeconds} s, verify '
            '${_swVerify.elapsed.inSeconds} s, $_candidates candidates)');
      }
    });
  }
  file.closeSync();
  return found;
}

/// Settings for one generation mode. The standard mode is the original
/// generator; --hard looks for longer, quieter and defensive puzzles among
/// stronger players and verifies them more deeply (docs/PUZZLES.md).
class _Config {
  const _Config({
    required this.hard,
    required this.evalDepth,
    required this.evalNodes,
    required this.verifyDepth,
    required this.verifyNodes,
    required this.maxSolverMoves,
    required this.maxMate,
  });

  final bool hard;

  /// Depth and node budget of the per-move swing search.
  final int evalDepth;
  final int evalNodes;

  /// Depth (exact root scores) at which every solver move must be the only
  /// good move.
  final int verifyDepth;
  final int verifyNodes;

  /// Longest non-mate line (solver moves) and longest mate.
  final int maxSolverMoves;
  final int maxMate;

  static const standard = _Config(
    hard: false,
    evalDepth: 3,
    evalNodes: 100000,
    verifyDepth: 5,
    verifyNodes: 2500000,
    maxSolverMoves: 4,
    maxMate: 3,
  );

  static const hardMode = _Config(
    hard: true,
    evalDepth: 4,
    evalNodes: 150000,
    verifyDepth: 6,
    verifyNodes: 5000000,
    maxSolverMoves: 5,
    maxMate: 5,
  );
}

var _cfg = _Config.standard;

// Per-isolate timing (milliseconds) for the progress lines.
final _swPlay = Stopwatch(), _swEval = Stopwatch(), _swVerify = Stopwatch();
var _candidates = 0;
final _rejects = <String, int>{};
Null _reject(String why) {
  _rejects[why] = (_rejects[why] ?? 0) + 1;
  return null;
}

abstract class _Player {
  Future<Move> choose(Position p);
}

class _Gentle implements _Player {
  _Gentle(int rating, int seed) : bot = GentleBot(rating: rating, seed: seed);
  final GentleBot bot;
  @override
  Future<Move> choose(Position p) => bot.chooseMove(p);
}

/// Fixed-depth search with softmax noise: sound at short range, blind to
/// deeper tactics, which is what produces good puzzles. Depth 1 and 2 pick
/// by softmax over exact root scores; depth 3 plays the search's best move
/// but now and then a depth-2 softmax pick instead.
class _SearchPlayer implements _Player {
  _SearchPlayer(this.depth, this.temperature, this.rng);
  final int depth;
  final double temperature;
  final math.Random rng;
  final Searcher searcher = Searcher();

  @override
  Future<Move> choose(Position p) async {
    final legal = p.legalMoves();
    if (legal.length == 1) return legal.first;
    if (depth >= 3 && rng.nextDouble() > 0.15) {
      final r = searcher.search(
        p,
        maxDepth: depth,
        nodeLimit: depth >= 4 ? 120000 : 150000,
      );
      return r.bestMove!;
    }
    final r = searcher.search(
      p,
      maxDepth: math.min(depth, 2),
      exactRootScores: true,
      nodeLimit: 100000,
    );
    final scores = [
      for (final m in r.rootMoves) m.score.clamp(-3000, 3000).toDouble(),
    ];
    final best = scores.reduce(math.max);
    final w = [
      for (final s in scores)
        s < best - 4 * temperature ? 0.0 : math.exp((s - best) / temperature),
    ];
    var x = rng.nextDouble() * w.fold<double>(0, (a, b) => a + b);
    for (var i = 0; i < w.length; i++) {
      x -= w[i];
      if (x <= 0 && w[i] > 0) return r.rootMoves[i].move;
    }
    return r.rootMoves.first.move;
  }
}

class _Club implements _Player {
  _Club(int rating, int seed)
    : bot = ClubBot(rating: rating, seed: seed, maxThinkTime: null);
  final ClubBot bot;
  @override
  Future<Move> choose(Position p) => bot.chooseMove(p);
}

/// Hard mode: ClubBot from 1200 to 1800, a depth-2 softmax searcher, or a
/// depth 3-4 searcher that now and then plays a depth-2 softmax pick.
/// Players that see two plies or more leave subtler mistakes than the
/// gentle bots, so the tactics they allow are deeper.
_Player _hardPlayer(math.Random rng) {
  final x = rng.nextDouble();
  if (x < 0.3) {
    return _Club(1200 + rng.nextInt(601), rng.nextInt(1 << 30));
  }
  // Depth-2 players make the mistakes that need depth 3 to 6 to punish.
  final depth = x < 0.75 ? 2 : 3 + rng.nextInt(2);
  return _SearchPlayer(
    depth,
    15 + rng.nextDouble() * 35,
    math.Random(rng.nextInt(1 << 30)),
  );
}

_Player _randomPlayer(math.Random rng) {
  if (_cfg.hard) return _hardPlayer(rng);
  if (rng.nextDouble() < 0.45) {
    return _Gentle(150 + rng.nextInt(651), rng.nextInt(1 << 30));
  }
  const depths = [1, 2, 2, 3];
  return _SearchPlayer(
    depths[rng.nextInt(depths.length)],
    15 + rng.nextDouble() * 55,
    math.Random(rng.nextInt(1 << 30)),
  );
}

Move _weighted(math.Random rng, Map<Move, int> w) {
  final total = w.values.fold<int>(0, (a, b) => a + b);
  var r = rng.nextInt(total);
  for (final e in w.entries) {
    r -= e.value;
    if (r < 0) return e.key;
  }
  return w.keys.first;
}

int _quickEval(Searcher s, Position p) {
  if (p.legalMoves().isEmpty) return p.inCheck() ? -mateValue : 0;
  return s
      .search(p, maxDepth: _cfg.evalDepth, nodeLimit: _cfg.evalNodes)
      .score;
}

Future<void> _playGame(
  math.Random rng,
  Searcher evalSearcher,
  int deadlineMs,
  void Function(Map<String, Object?>) emit,
) async {
  final white = _randomPlayer(rng), black = _randomPlayer(rng);
  var p = Position.initial();
  // Opening variety: some book moves, then a few random natural moves.
  final bookPlies = rng.nextInt(9);
  for (var i = 0; i < bookPlies; i++) {
    final b = bookMoves(p);
    if (b.isEmpty) break;
    p = p.play(_weighted(rng, b));
  }
  final randomPlies = rng.nextInt(4);
  for (var i = 0; i < randomPlies; i++) {
    final r = search(p, maxDepth: 1, exactRootScores: true, nodeLimit: 50000);
    final ok = [
      for (final x in r.rootMoves)
        if (x.score >= r.score - 60) x.move,
    ];
    p = p.play(ok[rng.nextInt(ok.length)]);
  }

  var prevEval = _quickEval(evalSearcher, p);
  var skipUntil = 0, found = 0, decided = 0;
  for (var ply = 0; ply < 130; ply++) {
    if (deadlineMs > 0 &&
        DateTime.now().millisecondsSinceEpoch > deadlineMs) {
      break;
    }
    if (p.legalMoves().isEmpty ||
        p.hasInsufficientMaterial ||
        p.halfmoveClock >= 100) {
      break;
    }
    final player = p.turn == Side.white ? white : black;
    _swPlay.start();
    final m = await player.choose(p);
    _swPlay.stop();
    final before = p;
    p = p.play(m);
    _swEval.start();
    final ev = _quickEval(evalSearcher, p);
    _swEval.stop();
    if (ply >= skipUntil && found < 4 && _isCandidate(ev, -prevEval)) {
      _candidates++;
      _swVerify.start();
      final puzzle = _tryPuzzle(before, m, p);
      _swVerify.stop();
      if (puzzle != null) {
        emit(puzzle);
        found++;
        skipUntil = ply + (puzzle['moves'] as List).length + 1;
      }
    } else if (_cfg.hard &&
        ply >= skipUntil &&
        found < 4 &&
        _isDefensiveCandidate(evalSearcher, p, ev, -prevEval)) {
      _candidates++;
      _swVerify.start();
      final puzzle = _tryDefensive(before, m, p);
      _swVerify.stop();
      if (puzzle != null) {
        emit(puzzle);
        found++;
        skipUntil = ply + 2;
      }
    }
    prevEval = ev;
    if (ev.abs() > 2500 && !isMateScore(ev)) {
      if (++decided > 12) break;
    } else {
      decided = 0;
    }
  }
}

/// [now] is the solver's score after the opponent's move, [before] the
/// solver's score before it (both from the solver's point of view).
bool _isCandidate(int now, int before) {
  if (isMateScore(now) && now > 0 && mateInMoves(now)! <= _cfg.maxMate) {
    return !(isMateScore(before) && before > 0);
  }
  if (_cfg.hard) {
    // Also a blunder that turns a small edge into a big one.
    return now >= 250 && before <= 400 && now - before >= 250;
  }
  return now >= 250 && before <= 150;
}

// ---------------------------------------------------------------------------
// Verification.

double _winChance(int cp) {
  if (isMateScore(cp)) return cp > 0 ? 1 : -1;
  return 2 / (1 + math.exp(-0.00368208 * cp)) - 1;
}

class _Step {
  const _Step(this.move, this.score, this.mateIn);
  final Move move;
  final int score;
  final int? mateIn;
}

/// The only good move for the side to move, or null if there is none.
/// Mate in one accepts any mating move; longer mates must be the only
/// mating move; otherwise the move must win (>= +200) and every other move
/// must be at least 200 centipawns and 0.3 win chance worse.
_Step? _onlyMove(Position p, {required bool mateLine}) {
  final r = search(
    p,
    maxDepth: _cfg.verifyDepth,
    exactRootScores: true,
    nodeLimit: _cfg.verifyNodes,
  );
  _lastBest = r.rootMoves.isEmpty ? null : r.rootMoves.first.score;
  if (r.depth < _cfg.verifyDepth || r.rootMoves.isEmpty) return null;
  final best = r.rootMoves.first;
  final second = r.rootMoves.length > 1 ? r.rootMoves[1].score : null;
  if (isMateScore(best.score) && best.score > 0) {
    final n = mateInMoves(best.score)!;
    if (n == 1) return _Step(best.move, best.score, 1);
    if (second != null && isMateScore(second) && second > 0) return null;
    return _Step(best.move, best.score, n);
  }
  if (mateLine || best.score < 200) return null;
  if (second != null) {
    if (best.score - second < 200) return null;
    if (_winChance(best.score) - _winChance(second) < 0.3) return null;
  }
  return _Step(best.move, best.score, null);
}

/// Best score of the last [_onlyMove] search (solver's point of view).
int? _lastBest;

int _diff(Position p, Side s) => p.material(s) - p.material(s.opposite);

/// Material won by [solver] from [prev] (before the opponent's last move) to
/// [end], minus whatever the opponent can win back at once.
int _gain(Position prev, Position end, Side solver) {
  var g = _diff(end, solver) - _diff(prev, solver);
  final hang = hangingPieces(end, solver, minLoss: 100, includePawns: true);
  if (hang.isNotEmpty) g -= (hang.first.loss / 100).round();
  return g;
}

/// Builds the solution line from [start] (solver to move).
List<Move>? _buildLine(Position prev, Position start) {
  final solver = start.turn;
  final first = _onlyMove(start, mateLine: false);
  if (first == null) return null;
  final mateLine = first.mateIn != null && first.mateIn! <= _cfg.maxMate;
  final maxSolver = mateLine ? first.mateIn! : _cfg.maxSolverMoves;
  final moves = <Move>[];
  var p = start;
  var step = first;
  for (var k = 0;; k++) {
    if (k > 0) {
      final s = _onlyMove(p, mateLine: mateLine);
      if (s == null) {
        // Hard mode: when several moves now win clearly (+500 or more, or
        // +300 with a pawn already won), the puzzle ends with the solver's
        // previous move, as lichess-puzzler ends a line that stops being
        // forced.
        final b = _lastBest;
        if (_cfg.hard &&
            !mateLine &&
            b != null &&
            !(isMateScore(b) && b < 0) &&
            (b >= 500 || (b >= 300 && _gain(prev, p, solver) >= 1))) {
          return moves.sublist(0, moves.length - 1);
        }
        return null;
      }
      if (mateLine && (s.mateIn == null || s.mateIn! > first.mateIn! - k)) {
        return null;
      }
      step = s;
    }
    final after = p.play(step.move);
    // Hard mode lets a winning line end in mate (the mate is then the
    // only good move, checked above); standard mode drops such lines.
    final mates = after.isCheckmate;
    if (!mateLine && !(_cfg.hard && mates) && matesInOne(p).isNotEmpty) {
      return null;
    }
    moves.add(step.move);
    if (mates) return mateLine || _cfg.hard ? moves : null;
    if (!mateLine && _gain(prev, after, solver) >= 2) return moves;
    if (k + 1 >= maxSolver) return null;
    if (after.legalMoves().isEmpty) return null;
    final reply = search(
      after,
      maxDepth: _cfg.hard ? 6 : 5,
      nodeLimit: _cfg.hard ? 3000000 : 1500000,
    ).bestMove;
    if (reply == null) return null;
    moves.add(reply);
    p = after.play(reply);
  }
}

/// The check that test/puzzles/puzzle_pack_test.dart repeats: a depth-4
/// search with exact root scores. Returns its best move if that move mates
/// at once, or wins (>= +200, or a mate that no other move has) by at
/// least 150 centipawns over every other move; otherwise null.
Move? _depth4Best(Position start) {
  final r = search(start, maxDepth: 4, exactRootScores: true, nodeLimit: 1000000);
  final rm = r.rootMoves;
  if (rm.isEmpty || r.depth < 4) return null;
  final best = rm.first;
  if (start.play(best.move).isCheckmate) return best.move;
  if (rm.length == 1) return best.move;
  final second = rm[1].score;
  if (isMateScore(best.score) && best.score > 0) {
    return isMateScore(second) && second > 0 ? null : best.move;
  }
  return best.score >= 200 && second <= best.score - 150 ? best.move : null;
}

Map<String, Object?>? _tryPuzzle(Position prev, Move lastMove, Position start) {
  if (_cfg.hard) return _tryHardPuzzle(prev, lastMove, start);
  if (start.legalMoves().length < 2) return null;
  // Cheap check first: the depth-4 search must already see a clear best.
  final d4 = _depth4Best(start);
  if (d4 == null) return null;

  final moves = _buildLine(prev, start);
  if (moves == null) return null;
  final first = moves.first;
  final positions = linePositions(start, moves);
  final isMate = positions.last.isCheckmate;
  final mateInOne = isMate && moves.length == 1;

  // A plain recapture of the piece just taken is not a puzzle.
  if (!isMate &&
      moves.length == 1 &&
      prev.isCapture(lastMove) &&
      first.to == lastMove.to) {
    return null;
  }

  if (mateInOne ? !start.play(d4).isCheckmate : d4 != first) return null;

  // A deeper look must agree.
  final r6 = search(start, maxDepth: 6, nodeLimit: 1200000);
  final r6Best = r6.bestMove;
  if (r6Best == null) return null;
  if (mateInOne) {
    if (!start.play(r6Best).isCheckmate) return null;
  } else {
    if (r6Best != first) return null;
    if (r6.score < 200) return null;
  }

  // Depth at which the engine first plays the solution with a winning score.
  var findDepth = 6;
  for (var d = 1; d <= 5; d++) {
    final r = search(start, maxDepth: d, nodeLimit: 400000);
    final b = r.bestMove;
    if (b == null) break;
    final ok = mateInOne ? start.play(b).isCheckmate : b == first;
    if (ok && r.score >= 200) {
      findDepth = d;
      break;
    }
  }

  var forcing = 0;
  for (final m in start.legalMoves()) {
    if (m == first) continue;
    if (start.isCapture(m) || start.play(m).inCheck()) forcing++;
  }
  // Raw record: themes, patterns and the rating are (re)computed from it
  // when merging, so detectors and the formula can be tuned without
  // playing the games again.
  return {
    'fen': start.fen,
    'moves': [for (final m in moves) m.uci],
    'findDepth': findDepth,
    'sacrifice': staticExchange(start, first) <= -200,
    'forcing': forcing,
  };
}

// ---------------------------------------------------------------------------
// Hard mode.

/// Shallowest depth (1..[maxDepth]) at which a plain search plays a move
/// that [ok] accepts (with [scoreOk] on its score); [maxDepth] + 1 if none.
int _findDepth(
  Position start,
  bool Function(Move) ok,
  bool Function(int) scoreOk,
  int maxDepth,
) {
  for (var d = 1; d <= maxDepth; d++) {
    final r = search(start, maxDepth: d, nodeLimit: d >= 6 ? 2500000 : 600000);
    final b = r.bestMove;
    if (b == null) break;
    if (r.depth < d) break;
    if (ok(b) && scoreOk(r.score)) return d;
  }
  return maxDepth + 1;
}

int _forcingAlternatives(Position start, Move first) {
  var forcing = 0;
  for (final m in start.legalMoves()) {
    if (m == first) continue;
    if (start.isCapture(m) || start.play(m).inCheck()) forcing++;
  }
  return forcing;
}

/// Hard mode: every solver move is the only good move at depth 6 (exact
/// root scores), lines run up to 5 solver moves (mates up to 5), and a
/// depth-7 search must agree on the first move. Mate in one and lines that
/// would rate below 900 are skipped.
Map<String, Object?>? _tryHardPuzzle(
  Position prev,
  Move lastMove,
  Position start,
) {
  if (start.legalMoves().length < 2) return null;
  // Cheap filters: depth-4 and depth-5 exact searches must see a win with
  // some margin.
  final r4 = search(start, maxDepth: 4, exactRootScores: true, nodeLimit: 400000);
  if (r4.rootMoves.isEmpty) return null;
  if (start.play(r4.rootMoves.first.move).isCheckmate) return null;
  if (r4.rootMoves.first.score < 150) return _reject('t4');
  final r5 = search(start, maxDepth: 5, exactRootScores: true, nodeLimit: 1500000);
  if (r5.rootMoves.isEmpty || r5.depth < 5) return _reject('t5');
  final b5 = r5.rootMoves.first;
  if (start.play(b5.move).isCheckmate) return _reject('m1');
  final s5 = r5.rootMoves.length > 1 ? r5.rootMoves[1].score : -mateValue;
  if (isMateScore(b5.score) && b5.score > 0) {
    if (isMateScore(s5) && s5 > 0 && mateInMoves(s5)! <= mateInMoves(b5.score)!) {
      return _reject('t5');
    }
  } else if (b5.score < 200 || b5.score - s5 < 100) {
    return _reject('t5');
  }

  final moves = _buildLine(prev, start);
  if (moves == null) return _reject('line');
  final first = moves.first;
  final positions = linePositions(start, moves);
  final isMate = positions.last.isCheckmate;
  if (isMate && moves.length == 1) return null;
  if (!isMate &&
      moves.length == 1 &&
      prev.isCapture(lastMove) &&
      first.to == lastMove.to) {
    return null;
  }

  final findDepth = _findDepth(start, (b) => b == first, (s) => s >= 200, 6);
  final sacrifice = staticExchange(start, first) <= -200;
  // Too easy for the hard packs: skip the expensive last check.
  final provisional = estimateRating(
    RatingFeatures(
      solverMoves: (moves.length + 1) ~/ 2,
      mateIn: isMate ? (moves.length + 1) ~/ 2 : null,
      findDepth: findDepth,
      firstIsCapture: start.isCapture(first),
      firstIsCheck: positions[1].inCheck(),
      firstIsSacrifice: sacrifice,
      forcingAlternatives: 0,
      pieceCount: 10,
      freeCapture: false,
    ),
    maxRating: extendedMaxRating,
  );
  if (provisional < 900) return _reject('easy');

  // A deeper look must agree (when it gets to depth 7 within its budget).
  final r7 = search(start, maxDepth: 7, nodeLimit: 2500000);
  if (r7.bestMove == null) return null;
  if (r7.bestMove != first) return _reject('d7');
  if (r7.score < 200) return _reject('d7');

  return {
    'fen': start.fen,
    'moves': [for (final m in moves) m.uci],
    'findDepth': findDepth,
    'sacrifice': sacrifice,
    'forcing': _forcingAlternatives(start, first),
    'prev': prev.fen,
    'last': lastMove.uci,
    'mode': 'hard',
  };
}

/// A defensive candidate: the game is roughly level (or the solver a bit
/// worse) and the opponent's move created a big threat: if the solver
/// passed, the opponent would gain at least 400 centipawns.
bool _isDefensiveCandidate(Searcher s, Position p, int now, int before) {
  if (isMateScore(now) || isMateScore(before)) return false;
  if (now < -150 || now > 150 || before < -200) return false;
  if (p.inCheck()) {
    // A check counts as a threat; enough choice is checked later.
  } else {
    final passed = p.withTurn(p.turn.opposite);
    if (passed.legalMoves().isEmpty) return false;
    final threat = s.search(passed, maxDepth: 2, nodeLimit: 40000).score;
    if (threat < -now + 400) return false;
  }
  return true;
}

/// "Only move" puzzle: one move holds the balance, every other move loses
/// at least 250 centipawns (and 0.3 win chance) at depth 6, exact scores.
Map<String, Object?>? _tryDefensive(Position prev, Move lastMove, Position start) {
  final legal = start.legalMoves();
  if (legal.length < 4) return null;
  // Cheap filter at depth 4 first.
  final r4 = search(start, maxDepth: 4, exactRootScores: true, nodeLimit: 400000);
  if (r4.rootMoves.length < 2) return null;
  final b4 = r4.rootMoves.first.score;
  if (isMateScore(b4) || b4 < -200 || b4 >= 250) return null;
  if (b4 - r4.rootMoves[1].score < 180) return _reject('D4');
  final r = search(
    start,
    maxDepth: _cfg.verifyDepth,
    exactRootScores: true,
    nodeLimit: _cfg.verifyNodes,
  );
  if (r.depth < _cfg.verifyDepth || r.rootMoves.length < 2) return null;
  final best = r.rootMoves.first, second = r.rootMoves[1].score;
  if (isMateScore(best.score)) return null;
  if (best.score < -150 || best.score >= 200) return null;
  if (best.score - second < 250) return _reject('D6');
  if (_winChance(best.score) - _winChance(second) < 0.3) return null;
  final m = best.move;
  // Not just taking back what was taken, or a capture that wins material.
  if (prev.isCapture(lastMove) && m.to == lastMove.to) return null;
  if (start.isCapture(m) && staticExchange(start, m) >= 100) return null;
  // A move that a depth-1 search already finds is too easy.
  final findDepth = _findDepth(start, (b) => b == m, (_) => true, 6);
  if (findDepth <= 1) return _reject('Deasy');
  // A deeper look must agree.
  final r7 = search(start, maxDepth: 7, nodeLimit: 2500000);
  if (r7.bestMove != m) return null;
  if (r7.score < -200 || isMateScore(r7.score)) return null;
  return {
    'fen': start.fen,
    'moves': [m.uci],
    'findDepth': findDepth,
    'sacrifice': false,
    'forcing': _forcingAlternatives(start, m),
    'prev': prev.fen,
    'last': lastMove.uci,
    'mode': 'hard',
    'defensive': true,
    'gap': best.score - second,
  };
}

/// Final puzzle fields (themes, patterns, rating) for a raw record.
Map<String, Object?> _finish(Map<String, Object?> raw) {
  final start = Position.fromFen(raw['fen'] as String);
  final moves = [
    for (final u in (raw['moves'] as List).cast<String>()) Move.parseUci(u),
  ];
  final positions = linePositions(start, moves);
  final isMate = positions.last.isCheckmate;
  final hard = raw['mode'] == 'hard';
  final defensive = raw['defensive'] == true;
  final themes = hard
      ? detectThemes(
          start,
          moves,
          previous: raw['prev'] == null
              ? null
              : Position.fromFen(raw['prev'] as String),
          lastMove: raw['last'] == null
              ? null
              : Move.parseUci(raw['last'] as String),
          defensive: defensive,
          firstIsSacrifice: raw['sacrifice'] as bool,
        )
      : detectThemes(start, moves);
  final solverMoves = (moves.length + 1) ~/ 2;
  var laterQuiet = 0;
  for (var i = 2; i < moves.length; i += 2) {
    if (!positions[i].isCapture(moves[i]) && !positions[i + 1].inCheck()) {
      laterQuiet++;
    }
  }
  var pieces = 0;
  for (final pc in start.board) {
    if (pc != null) pieces++;
  }
  final features = RatingFeatures(
    solverMoves: solverMoves,
    mateIn: isMate ? solverMoves : null,
    findDepth: raw['findDepth'] as int,
    firstIsCapture: start.isCapture(moves.first),
    firstIsCheck: positions[1].inCheck(),
    firstIsSacrifice: raw['sacrifice'] as bool,
    forcingAlternatives: raw['forcing'] as int,
    pieceCount: pieces,
    freeCapture: themes.contains('hangingPiece'),
    laterQuietMoves: hard ? laterQuiet : 0,
    defensive: defensive,
  );
  return {
    'fen': raw['fen'],
    'moves': raw['moves'],
    'rating': estimateRating(
      features,
      maxRating: hard ? extendedMaxRating : 2000,
    ),
    'themes': themes,
    'patterns': patternsForThemes(themes),
  };
}

// ---------------------------------------------------------------------------
// Merge.

/// Patterns that the first packs have few of. In append mode with
/// --min-rating, puzzles that carry one are kept down to 300 below it.
const _thinPatterns = {
  'pin',
  'skewer',
  'double-attack',
  'remove-defender',
  'double-check',
  'deflection',
  'decoy',
  'clearance',
  'interference',
  'zwischenzug',
};

String _positionKey(String fen) => fen.split(' ').take(4).join(' ');

void _merge(
  Directory rawDir,
  Directory outDir,
  int packSize, {
  int? appendAfter,
  int minRating = 0,
}) {
  final seen = <String>{};
  // Append mode: packs 1..appendAfter stay exactly as they are; their
  // positions are skipped and the new ids continue after them.
  final keptPacks = <Map<String, Object?>>[];
  var idOffset = 0;
  if (appendAfter != null) {
    final index = jsonDecode(
      File('${outDir.path}/index.json').readAsStringSync(),
    ) as Map;
    final packs = (index['packs'] as List).cast<Map>();
    for (final pk in packs.take(appendAfter)) {
      keptPacks.add(pk.cast<String, Object?>());
      final j = jsonDecode(
        File('${outDir.path}/${pk['file']}').readAsStringSync(),
      ) as Map;
      for (final pz in (j['puzzles'] as List).cast<Map>()) {
        seen.add(_positionKey(pz['fen'] as String));
        idOffset++;
      }
    }
    if (keptPacks.length != appendAfter) {
      stderr.writeln('index.json has only ${keptPacks.length} packs');
      exit(1);
    }
  }
  final puzzles = <Map<String, Object?>>[];
  final files = rawDir
      .listSync()
      .whereType<File>()
      .where((f) => f.path.endsWith('.jsonl'))
      .toList()
    ..sort((a, b) => a.path.compareTo(b.path));
  var bad = 0;
  for (final f in files) {
    for (final line in f.readAsLinesSync()) {
      if (line.trim().isEmpty) continue;
      final Map<String, Object?> j;
      try {
        j = (jsonDecode(line) as Map).cast<String, Object?>();
      } on FormatException {
        bad++;
        continue;
      }
      final fen = j['fen'] as String;
      final key = _positionKey(fen);
      if (!seen.add(key)) continue;
      if (!_valid(j)) {
        bad++;
        continue;
      }
      final done = _finish(j);
      final rating = done['rating'] as int;
      if (rating < minRating) {
        final thin = (done['patterns'] as List).any(_thinPatterns.contains);
        if (!thin || rating < minRating - 300) continue;
      }
      puzzles.add(done);
    }
  }
  puzzles.sort((a, b) {
    final c = (a['rating'] as int).compareTo(b['rating'] as int);
    return c != 0 ? c : (a['fen'] as String).compareTo(b['fen'] as String);
  });

  outDir.createSync(recursive: true);
  final firstPack = keptPacks.length + 1;
  for (final f in outDir.listSync().whereType<File>()) {
    final name = f.uri.pathSegments.last;
    final m = RegExp(r'^gen_(\d+)\.json$').firstMatch(name);
    if (m != null && int.parse(m.group(1)!) >= firstPack) f.deleteSync();
  }
  final packs = <Map<String, Object?>>[...keptPacks];
  for (var start = 0, n = firstPack;
      start < puzzles.length;
      start += packSize, n++) {
    final chunk = puzzles.sublist(
      start,
      math.min(puzzles.length, start + packSize),
    );
    final list = <Map<String, Object?>>[];
    for (var i = 0; i < chunk.length; i++) {
      final p = chunk[i];
      list.add({
        'id': 'g${(idOffset + start + i + 1).toString().padLeft(6, '0')}',
        'fen': p['fen'],
        'moves': p['moves'],
        'rating': p['rating'],
        'themes': p['themes'],
        'patterns': p['patterns'],
      });
    }
    final file = 'gen_$n.json';
    File('${outDir.path}/$file')
        .writeAsStringSync(jsonEncode({'puzzles': list}));
    packs.add({'id': 'gen-$n', 'file': file, 'count': list.length});
  }
  File('${outDir.path}/index.json')
      .writeAsStringSync(jsonEncode({'packs': packs}));

  // Summary.
  final byBand = <int, int>{};
  final byPattern = <String, int>{};
  final byTheme = <String, int>{};
  for (final p in puzzles) {
    final band = (p['rating'] as int) ~/ 200 * 200;
    byBand[band] = (byBand[band] ?? 0) + 1;
    for (final t in (p['patterns'] as List).cast<String>()) {
      byPattern[t] = (byPattern[t] ?? 0) + 1;
    }
    for (final t in (p['themes'] as List).cast<String>()) {
      byTheme[t] = (byTheme[t] ?? 0) + 1;
    }
  }
  stdout.writeln('Wrote ${puzzles.length} puzzles in '
      '${packs.length - keptPacks.length} packs '
      'to ${outDir.path} ($bad rejected while merging).');
  final bands = byBand.keys.toList()..sort();
  stdout.writeln('Ratings: ${[for (final b in bands) '$b+: ${byBand[b]}'].join(', ')}');
  final pats = byPattern.entries.toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  stdout.writeln('Patterns: ${[for (final e in pats) '${e.key} ${e.value}'].join(', ')}');
  final ths = byTheme.entries.toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  stdout.writeln('Themes: ${[for (final e in ths) '${e.key} ${e.value}'].join(', ')}');
}

bool _valid(Map<String, Object?> j) {
  try {
    var p = Position.fromFen(j['fen'] as String);
    final moves = (j['moves'] as List).cast<String>();
    if (moves.isEmpty || moves.length.isEven) return false;
    for (final u in moves) {
      final m = Move.parseUci(u);
      if (!p.isLegal(m)) return false;
      p = p.play(m);
    }
    return true;
  } catch (_) {
    return false;
  }
}
