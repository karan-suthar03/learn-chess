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
      default:
        stderr.writeln('Unknown argument ${args[i]}');
        stderr.writeln(
          'Usage: dart run tool/gen_puzzles.dart [--count N] [--seed S] '
          '[--out DIR] [--workers W] [--raw DIR] [--pack-size N] '
          '[--minutes M] [--merge-only] [--fresh]',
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
    stdout.writeln('Generating $count puzzles with $workers workers '
        '(seed $seed)...');
    final sw = Stopwatch()..start();
    final jobs = <Future<int>>[];
    for (var w = 0; w < workers; w++) {
      final wSeed = seed * 1000 + w;
      final path = '${rawDir.path}/raw_${seed}_$w.jsonl';
      jobs.add(Isolate.run(() => _worker(w, wSeed, per, path, deadline)));
    }
    final found = await Future.wait(jobs);
    stdout.writeln('Found ${found.fold<int>(0, (a, b) => a + b)} puzzles in '
        '${sw.elapsed.inMinutes} min.');
  }
  _merge(rawDir, Directory(out), packSize);
}

// ---------------------------------------------------------------------------
// Workers and games.

Future<int> _worker(
  int id,
  int seed,
  int target,
  String path,
  int deadlineMs,
) async {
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
    await _playGame(rng, evalSearcher, (puzzle) {
      file.writeStringSync('${jsonEncode(puzzle)}\n');
      file.flushSync();
      found++;
      if (found % 25 == 0 || found == target) {
        stdout.writeln('worker $id: $found/$target puzzles, $games games, '
            '${sw.elapsed.inMinutes} min');
      }
    });
  }
  file.closeSync();
  return found;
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
      final r = searcher.search(p, maxDepth: depth, nodeLimit: 150000);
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

_Player _randomPlayer(math.Random rng) {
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
  return s.search(p, maxDepth: 3, nodeLimit: 100000).score;
}

Future<void> _playGame(
  math.Random rng,
  Searcher evalSearcher,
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
    if (p.legalMoves().isEmpty ||
        p.hasInsufficientMaterial ||
        p.halfmoveClock >= 100) {
      break;
    }
    final player = p.turn == Side.white ? white : black;
    final m = await player.choose(p);
    final before = p;
    p = p.play(m);
    final ev = _quickEval(evalSearcher, p);
    if (ply >= skipUntil && found < 4 && _isCandidate(ev, -prevEval)) {
      final puzzle = _tryPuzzle(before, m, p);
      if (puzzle != null) {
        emit(puzzle);
        found++;
        skipUntil = ply + (puzzle['moves'] as List).length + 1;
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
  if (isMateScore(now) && now > 0 && mateInMoves(now)! <= 3) {
    return !(isMateScore(before) && before > 0);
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
  final r = search(p, maxDepth: 5, exactRootScores: true, nodeLimit: 2500000);
  if (r.depth < 5 || r.rootMoves.isEmpty) return null;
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
  final mateLine = first.mateIn != null && first.mateIn! <= 3;
  final maxSolver = mateLine ? first.mateIn! : 4;
  final moves = <Move>[];
  var p = start;
  var step = first;
  for (var k = 0;; k++) {
    if (k > 0) {
      final s = _onlyMove(p, mateLine: mateLine);
      if (s == null) return null;
      if (mateLine && (s.mateIn == null || s.mateIn! > first.mateIn! - k)) {
        return null;
      }
      step = s;
    }
    if (!mateLine && matesInOne(p).isNotEmpty) return null;
    moves.add(step.move);
    final after = p.play(step.move);
    if (after.isCheckmate) return mateLine ? moves : null;
    if (!mateLine && _gain(prev, after, solver) >= 2) return moves;
    if (k + 1 >= maxSolver) return null;
    if (after.legalMoves().isEmpty) return null;
    final reply = search(after, maxDepth: 5, nodeLimit: 1500000).bestMove;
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

/// Final puzzle fields (themes, patterns, rating) for a raw record.
Map<String, Object?> _finish(Map<String, Object?> raw) {
  final start = Position.fromFen(raw['fen'] as String);
  final moves = [
    for (final u in (raw['moves'] as List).cast<String>()) Move.parseUci(u),
  ];
  final positions = linePositions(start, moves);
  final isMate = positions.last.isCheckmate;
  final themes = detectThemes(start, moves);
  final solverMoves = (moves.length + 1) ~/ 2;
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
  );
  return {
    'fen': raw['fen'],
    'moves': raw['moves'],
    'rating': estimateRating(features),
    'themes': themes,
    'patterns': patternsForThemes(themes),
  };
}

// ---------------------------------------------------------------------------
// Merge.

void _merge(Directory rawDir, Directory outDir, int packSize) {
  final seen = <String>{};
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
      final key = fen.split(' ').take(4).join(' ');
      if (!seen.add(key)) continue;
      if (!_valid(j)) {
        bad++;
        continue;
      }
      puzzles.add(_finish(j));
    }
  }
  puzzles.sort((a, b) {
    final c = (a['rating'] as int).compareTo(b['rating'] as int);
    return c != 0 ? c : (a['fen'] as String).compareTo(b['fen'] as String);
  });

  outDir.createSync(recursive: true);
  for (final f in outDir.listSync().whereType<File>()) {
    final name = f.uri.pathSegments.last;
    if (RegExp(r'^gen_\d+\.json$').hasMatch(name)) f.deleteSync();
  }
  final packs = <Map<String, Object?>>[];
  for (var start = 0, n = 1; start < puzzles.length; start += packSize, n++) {
    final chunk = puzzles.sublist(
      start,
      math.min(puzzles.length, start + packSize),
    );
    final list = <Map<String, Object?>>[];
    for (var i = 0; i < chunk.length; i++) {
      final p = chunk[i];
      list.add({
        'id': 'g${(start + i + 1).toString().padLeft(6, '0')}',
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
  stdout.writeln('Wrote ${puzzles.length} puzzles in ${packs.length} packs '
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
