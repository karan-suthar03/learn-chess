import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:learn_chess/progress/progress.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  DateTime t = DateTime(2026, 12, 22, 9);
  Progress make() => Progress(clock: () => t);

  setUp(() => t = DateTime(2026, 12, 22, 9));

  test('a clean solve raises the puzzle rating, help lowers it', () {
    final p = make();
    final before = p.puzzleRating.rating;
    final up = p.recordPuzzleResult(
      id: 'a',
      rating: 600,
      outcome: PuzzleOutcome.clean,
    );
    expect(up, greaterThan(0));
    expect(p.puzzleRating.rating, greaterThan(before));

    final mid = p.puzzleRating.rating;
    final down = p.recordPuzzleResult(
      id: 'b',
      rating: 600,
      outcome: PuzzleOutcome.helped,
    );
    expect(down, lessThan(0));
    expect(p.puzzleRating.rating, lessThan(mid));
    expect(p.puzzlesTried, 2);
    expect(p.puzzlesSolved, 2);
  });

  test('unrated or already seen puzzles leave the rating alone', () {
    final p = make();
    p.recordPuzzleResult(id: 'a', rating: 600, outcome: PuzzleOutcome.clean);
    final r = p.puzzleRating;
    expect(
      p.recordPuzzleResult(id: 'a', rating: 600, outcome: PuzzleOutcome.missed),
      0,
    );
    expect(p.recordPuzzleResult(id: 'x', outcome: PuzzleOutcome.missed), 0);
    expect(p.puzzleRating.rating, r.rating);
    expect(p.hasSeenPuzzle('a'), isTrue);
    expect(p.hasSeenPuzzle('x'), isTrue);
    expect(p.puzzlesSolved, 1);
  });

  test('reviews only patterns already met, with good, hard or again', () {
    final p = make();
    p.recordPattern('knight-fork', Recall.good);
    final reviews = p.cards['knight-fork']!.reviews;

    p.recordPuzzleResult(
      id: 'a',
      rating: 500,
      patterns: ['knight-fork', 'skewer'],
      outcome: PuzzleOutcome.missed,
    );
    expect(p.cards['knight-fork']!.reviews, reviews + 1);
    expect(p.cards['knight-fork']!.lapses, 1);
    expect(p.cards.containsKey('skewer'), isFalse);
    expect(PuzzleOutcome.clean.recall, Recall.good);
    expect(PuzzleOutcome.helped.recall, Recall.hard);
    expect(PuzzleOutcome.missed.recall, Recall.again);
  });

  test('seen puzzles are capped, oldest dropped first', () {
    final p = make();
    for (var i = 0; i < Progress.maxSeenPuzzles + 5; i++) {
      p.recordPuzzleResult(id: 'p$i', outcome: PuzzleOutcome.clean);
    }
    expect(p.seenPuzzles.length, Progress.maxSeenPuzzles);
    expect(p.hasSeenPuzzle('p0'), isFalse);
    expect(p.hasSeenPuzzle('p${Progress.maxSeenPuzzles + 4}'), isTrue);
  });

  test('the daily puzzle is chosen once per day from the date', () {
    final p = make();
    final seeds = <int>[];
    String choose(int seed) {
      seeds.add(seed);
      return 'puzzle-$seed';
    }

    final first = p.dailyPuzzleId(choose);
    expect(p.dailyPuzzleId(choose), first);
    expect(seeds, hasLength(1));
    expect(p.dailyDoneToday, isFalse);
    p.markDailyDone();
    expect(p.dailyDoneToday, isTrue);

    t = t.add(const Duration(days: 1));
    expect(p.dailyDoneToday, isFalse);
    final second = p.dailyPuzzleId(choose);
    expect(second, isNot(first));
    expect(seeds[1], seeds[0] + 1);

    // Same date, same choice, on any device.
    final other = make();
    other.dailyPuzzleId(choose);
    expect(seeds.last, seeds[1]);
  });

  test('puzzle progress survives save and load, and reset clears it', () async {
    SharedPreferences.setMockInitialValues({});
    final p = make();
    await p.load();
    p.recordPuzzleResult(id: 'a', rating: 700, outcome: PuzzleOutcome.clean);
    p.dailyPuzzleId((_) => 'd1');
    p.markDailyDone();
    await p.save();

    final q = make();
    await q.load();
    expect(q.hasSeenPuzzle('a'), isTrue);
    expect(q.puzzlesTried, 1);
    expect(q.puzzlesSolved, 1);
    expect(q.dailyId, 'd1');
    expect(q.dailyDoneToday, isTrue);
    expect(q.puzzleRating.rating, closeTo(p.puzzleRating.rating, 1e-9));

    // Older saves without the new keys still load.
    final old = jsonDecode(p.export()) as Map<String, dynamic>
      ..remove('ps')
      ..remove('pst')
      ..remove('pd');
    final r = make();
    expect(await r.import(jsonEncode(old)), isTrue);
    expect(r.seenPuzzles, isEmpty);
    expect(r.dailyId, isNull);

    await q.reset();
    expect(q.seenPuzzles, isEmpty);
    expect(q.puzzlesTried, 0);
    expect(q.dailyId, isNull);
  });
}
