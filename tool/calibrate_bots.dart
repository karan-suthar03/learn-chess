// Plays bot-vs-bot matches and fits Elo differences between bot levels.
//
//   dart tool/calibrate_bots.dart [--games 40] [--jobs N]
//       [--levels g150,g300,...,c2000] [--anchor g800] [--span 2]
//
// A level is "g<rating>" (GentleBot) or "c<rating>" (ClubBot). Each level
// plays every level up to --span places above it, --games games per pair
// with colours alternating. Games run in --jobs worker processes (default:
// the number of processors). The result is a maximum-likelihood Elo fit
// (draws count half) anchored so that --anchor keeps its nominal rating,
// with bootstrap error bars.
//
// Games are adjudicated so they finish in reasonable time: a side that is
// up by more than 8 pawns (static evaluation) for 8 plies in a row wins,
// and at 240 plies a lead of 3 pawns wins, anything less is a draw.

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:learn_chess/chess/position.dart';
import 'package:learn_chess/engine/bot.dart';
import 'package:learn_chess/engine/club_bot.dart';
import 'package:learn_chess/engine/search.dart';

const defaultLevels =
    'g150,g300,g450,g600,g800,c1000,c1200,c1400,c1600,c1800,c2000';

Future<void> main(List<String> args) async {
  if (args.isNotEmpty && args.first == '--worker') {
    await _worker(args[1]);
    return;
  }
  final opts = _parseArgs(args);
  final levels = (opts['levels'] ?? defaultLevels).split(',');
  final games = int.parse(opts['games'] ?? '40');
  final span = int.parse(opts['span'] ?? '2');
  final jobs = int.parse(opts['jobs'] ?? '${Platform.numberOfProcessors}');
  final anchor = opts['anchor'] ?? 'g800';

  // Schedule.
  final schedule = <Map<String, Object>>[];
  var id = 0;
  for (var i = 0; i < levels.length; i++) {
    for (var d = 1; d <= span && i + d < levels.length; d++) {
      for (var g = 0; g < games; g++) {
        final swap = g.isOdd;
        schedule.add({
          'id': id,
          'white': swap ? levels[i + d] : levels[i],
          'black': swap ? levels[i] : levels[i + d],
          'seed': 1000 + id * 7919,
        });
        id++;
      }
    }
  }
  // Spread expensive games (strong bots) evenly over the workers.
  schedule.shuffle(math.Random(1));
  final chunks = List.generate(jobs, (_) => <Map<String, Object>>[]);
  for (var i = 0; i < schedule.length; i++) {
    chunks[i % jobs].add(schedule[i]);
  }
  stderr.writeln(
    'Playing ${schedule.length} games in $jobs processes '
    '(${levels.length} levels, $games games per pair, span $span)...',
  );

  final sw = Stopwatch()..start();
  final results = <Map<String, dynamic>>[];
  final procs = <Future<void>>[];
  final script = Platform.script.toFilePath();
  for (final chunk in chunks) {
    if (chunk.isEmpty) continue;
    final file = File(
      '${Directory.systemTemp.path}/calib_${pid}_${chunk.first['id']}.json',
    )..writeAsStringSync(jsonEncode(chunk));
    procs.add(() async {
      final p = await Process.start(Platform.resolvedExecutable, [
        ...Platform.executableArguments,
        script,
        '--worker',
        file.path,
      ]);
      p.stderr.transform(utf8.decoder).listen(stderr.write);
      await for (final line
          in p.stdout.transform(utf8.decoder).transform(const LineSplitter())) {
        if (!line.startsWith('R ')) continue;
        final r = jsonDecode(line.substring(2)) as Map<String, dynamic>;
        results.add(r);
        if (results.length % 20 == 0) {
          stderr.writeln(
            '  ${results.length}/${schedule.length} games '
            '(${sw.elapsed.inSeconds} s)',
          );
        }
      }
      await p.exitCode;
      file.deleteSync();
    }());
  }
  await Future.wait(procs);
  stderr.writeln('Done in ${sw.elapsed.inSeconds} s.');

  _report(levels, results, anchor);
}

Map<String, String> _parseArgs(List<String> args) {
  final out = <String, String>{};
  for (var i = 0; i + 1 < args.length; i += 2) {
    out[args[i].replaceFirst('--', '')] = args[i + 1];
  }
  return out;
}

int _nominal(String level) => int.parse(level.substring(1));

Bot _makeBot(String level, int seed) {
  final r = _nominal(level);
  return level.startsWith('g')
      ? GentleBot(rating: r, seed: seed)
      : ClubBot(rating: r, seed: seed, maxThinkTime: null);
}

// ---------------------------------------------------------------------------
// Worker: plays its games and prints one "R {json}" line per game.

Future<void> _worker(String path) async {
  final games = (jsonDecode(File(path).readAsStringSync()) as List)
      .cast<Map<String, dynamic>>();
  for (final g in games) {
    final r = await playGame(
      g['white'] as String,
      g['black'] as String,
      g['seed'] as int,
    );
    stdout.writeln('R ${jsonEncode({...g, ...r})}');
  }
}

/// Plays one game; returns the score for White (1, 0.5, 0) and stats.
Future<Map<String, Object>> playGame(String white, String black, int seed) async {
  final wb = _makeBot(white, seed);
  final bb = _makeBot(black, seed + 1);
  final history = <Position>[];
  var p = Position.initial();
  var streak = 0; // plies in a row with a decisive lead (sign = side)
  final thinkMs = {white: <int>[], black: <int>[]};
  double? score;
  var reason = '';
  for (var ply = 0; ply < 240; ply++) {
    if (p.isCheckmate) {
      score = p.turn == Side.white ? 0 : 1;
      reason = 'mate';
      break;
    }
    if (p.isStalemate || p.hasInsufficientMaterial || p.halfmoveClock >= 100) {
      score = 0.5;
      reason = 'draw';
      break;
    }
    final key = p.repetitionKey;
    if (history.where((h) => h.repetitionKey == key).length >= 2) {
      score = 0.5;
      reason = 'repetition';
      break;
    }
    final white2move = p.turn == Side.white;
    final bot = white2move ? wb : bb;
    if (bot is ClubBot) bot.history = history;
    final sw = Stopwatch()..start();
    final m = await bot.chooseMove(p);
    thinkMs[white2move ? white : black]!.add(sw.elapsedMilliseconds);
    history.add(p);
    p = p.play(m);

    // Adjudication by static evaluation (White's point of view).
    final e = evaluatePosition(p) * (p.turn == Side.white ? 1 : -1);
    if (e.abs() > 800) {
      final s = e.sign;
      streak = (streak.sign == s) ? streak + s : s;
      if (streak.abs() >= 8) {
        score = s > 0 ? 1 : 0;
        reason = 'adjudicated';
        break;
      }
    } else {
      streak = 0;
    }
  }
  if (score == null) {
    final e = evaluatePosition(p) * (p.turn == Side.white ? 1 : -1);
    score = e > 300 ? 1 : (e < -300 ? 0 : 0.5);
    reason = 'move limit';
  }
  int avg(List<int> xs) =>
      xs.isEmpty ? 0 : xs.reduce((a, b) => a + b) ~/ xs.length;
  int mx(List<int> xs) => xs.isEmpty ? 0 : xs.reduce(math.max);
  return {
    'score': score,
    'reason': reason,
    'plies': history.length,
    'wAvgMs': avg(thinkMs[white]!),
    'wMaxMs': mx(thinkMs[white]!),
    'bAvgMs': avg(thinkMs[black]!),
    'bMaxMs': mx(thinkMs[black]!),
  };
}

// ---------------------------------------------------------------------------
// Fitting and report.

/// Maximum-likelihood Elo ratings (logistic, 400-point scale) from games
/// given as (white, black, scoreForWhite). [anchor] keeps [anchorRating].
Map<String, double> fitElo(
  List<String> levels,
  List<(String, String, double)> games,
  String anchor,
  double anchorRating,
) {
  final r = {for (final l in levels) l: 0.0};
  // A weak prior (one draw against a virtual opponent at the current mean)
  // keeps ratings finite when a level wins or loses every game.
  for (var iter = 0; iter < 2000; iter++) {
    final grad = {for (final l in levels) l: 0.0};
    final hess = {for (final l in levels) l: 1e-9};
    const k = math.ln10 / 400;
    for (final (w, b, s) in games) {
      final e = 1 / (1 + math.exp(-k * (r[w]! - r[b]!)));
      grad[w] = grad[w]! + k * (s - e);
      grad[b] = grad[b]! - k * (s - e);
      final h = k * k * e * (1 - e);
      hess[w] = hess[w]! + h;
      hess[b] = hess[b]! + h;
    }
    final mean = r.values.reduce((a, b) => a + b) / r.length;
    var maxStep = 0.0;
    for (final l in levels) {
      final e = 1 / (1 + math.exp(-k * (r[l]! - mean)));
      final g = grad[l]! + k * (0.5 - e) * 0.5;
      final h = hess[l]! + k * k * e * (1 - e) * 0.5;
      final step = (g / h).clamp(-100.0, 100.0);
      r[l] = r[l]! + step;
      maxStep = math.max(maxStep, step.abs());
    }
    if (maxStep < 0.01) break;
  }
  final shift = anchorRating - r[anchor]!;
  return {for (final l in levels) l: r[l]! + shift};
}

void _report(
  List<String> levels,
  List<Map<String, dynamic>> results,
  String anchor,
) {
  final games = [
    for (final r in results)
      (
        r['white'] as String,
        r['black'] as String,
        (r['score'] as num).toDouble(),
      ),
  ];
  final fit = fitElo(levels, games, anchor, _nominal(anchor).toDouble());

  // Bootstrap error bars.
  final rng = math.Random(7);
  final samples = {for (final l in levels) l: <double>[]};
  for (var b = 0; b < 100; b++) {
    final resample = [
      for (var i = 0; i < games.length; i++) games[rng.nextInt(games.length)],
    ];
    final f = fitElo(levels, resample, anchor, _nominal(anchor).toDouble());
    for (final l in levels) {
      samples[l]!.add(f[l]!);
    }
  }
  double sd(List<double> xs) {
    final m = xs.reduce((a, b) => a + b) / xs.length;
    return math.sqrt(
      xs.map((x) => (x - m) * (x - m)).reduce((a, b) => a + b) / xs.length,
    );
  }

  // Think time per level.
  final ms = {for (final l in levels) l: <int>[]};
  final maxMs = {for (final l in levels) l: 0};
  for (final r in results) {
    ms[r['white']]!.add(r['wAvgMs'] as int);
    ms[r['black']]!.add(r['bAvgMs'] as int);
    maxMs[r['white']] = math.max(maxMs[r['white']]!, r['wMaxMs'] as int);
    maxMs[r['black']] = math.max(maxMs[r['black']]!, r['bMaxMs'] as int);
  }

  final reasons = <String, int>{};
  for (final r in results) {
    reasons[r['reason'] as String] = (reasons[r['reason'] as String] ?? 0) + 1;
  }

  final out = StringBuffer()
    ..writeln('${results.length} games. Endings: $reasons')
    ..writeln()
    ..writeln('| Level | Bot | Nominal | Fitted Elo | ± (1 sd) | Gap to previous | Avg ms/move | Max ms/move |')
    ..writeln('| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |');
  double? prev;
  for (final l in levels) {
    final f = fit[l]!;
    final avg = ms[l]!.isEmpty
        ? 0
        : ms[l]!.reduce((a, b) => a + b) ~/ ms[l]!.length;
    out.writeln(
      '| $l | ${l.startsWith('g') ? 'GentleBot' : 'ClubBot'} | '
      '${_nominal(l)} | ${f.round()} | ${sd(samples[l]!).round()} | '
      '${prev == null ? '' : (f - prev).round()} | $avg | ${maxMs[l]} |',
    );
    prev = f;
  }
  out
    ..writeln()
    ..writeln('Pair scores (first level\'s points / games):');
  final pairs = <String, List<double>>{};
  for (final (w, b, s) in games) {
    final iw = levels.indexOf(w), ib = levels.indexOf(b);
    final lo = iw < ib ? w : b, hi = iw < ib ? b : w;
    final sLo = lo == w ? s : 1 - s;
    pairs.putIfAbsent('$lo-$hi', () => []).add(sLo);
  }
  for (final e in pairs.entries) {
    final pts = e.value.reduce((a, b) => a + b);
    out.writeln('  ${e.key}: $pts / ${e.value.length}');
  }
  stdout.write(out);
}
