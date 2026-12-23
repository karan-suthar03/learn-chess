import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:learn_chess/lessons/model.dart';
import 'package:learn_chess/progress/progress.dart';
import 'package:shared_preferences/shared_preferences.dart';

GameRecord game(DateTime at, {double result = 0}) => GameRecord(
  at: at,
  botName: 'Pebble',
  botRating: 150,
  learnerSide: 'w',
  result: result,
  moves: const ['e2e4'],
  startFen: 'rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1',
  piecesDropped: 0,
);

PersonalPuzzle mine(String id, String motif, DateTime at) => PersonalPuzzle(
  id: id,
  fen: '6k1/5ppp/8/8/8/8/8/R5K1 w - - 0 1',
  accepted: const ['a1a8'],
  message: 'The rook could mate.',
  motif: motif,
  createdAt: at,
);

Lesson lesson(String id) =>
    Lesson(id: id, title: 'Lesson $id', goal: 'A goal.', exercises: const []);

void main() {
  // Wednesday 23 December 2026.
  var t = DateTime(2026, 12, 23, 10);
  Progress make() => Progress(clock: () => t);

  setUp(() {
    t = DateTime(2026, 12, 23, 10);
    SharedPreferences.setMockInitialValues({});
  });

  group('activity log', () {
    test('back-to-back puzzles merge into one entry', () {
      final p = make();
      for (var i = 0; i < 3; i++) {
        p.recordActivity(
          const Duration(minutes: 1),
          area: ActivityArea.puzzles,
          detail: 'Rated puzzles',
          good: i == 1 ? 0 : 1,
        );
        t = t.add(const Duration(minutes: 2));
      }
      expect(p.activityLog, hasLength(1));
      final e = p.activityLog.single;
      expect(e.items, 3);
      expect(e.good, 2);
      expect(e.minutes, closeTo(3, 0.01));
      expect(p.minutesByDay[Progress.dayKey(t)], closeTo(3, 0.01));
    });

    test('a new area, a new title or a long gap starts a new entry', () {
      final p = make();
      p.recordActivity(
        const Duration(minutes: 5),
        area: ActivityArea.puzzles,
        detail: 'Rated puzzles',
      );
      p.recordActivity(
        const Duration(minutes: 5),
        area: ActivityArea.games,
        detail: 'Pebble',
      );
      p.recordActivity(
        const Duration(minutes: 5),
        area: ActivityArea.games,
        detail: 'Sprout',
      );
      t = t.add(const Duration(hours: 2));
      p.recordActivity(
        const Duration(minutes: 5),
        area: ActivityArea.games,
        detail: 'Sprout',
      );
      expect(p.activityLog.map((e) => e.detail).toList(), [
        'Rated puzzles',
        'Pebble',
        'Sprout',
        'Sprout',
      ]);
    });

    test('older callers still work and land in "other"', () {
      final p = make();
      p.recordActivity(const Duration(minutes: 4));
      expect(p.activityLog.single.area, ActivityArea.other);
      expect(p.practisedToday, isTrue);
    });

    test('the log is capped', () {
      final p = make();
      for (var i = 0; i < Progress.maxLogEntries + 20; i++) {
        p.recordActivity(
          const Duration(minutes: 1),
          area: ActivityArea.games,
          detail: 'Bot $i',
        );
      }
      expect(p.activityLog, hasLength(Progress.maxLogEntries));
      expect(p.activityLog.last.detail, 'Bot ${Progress.maxLogEntries + 19}');
    });
  });

  group('week summaries', () {
    test('this week against last week', () {
      final p = make();
      // Last week: Tuesday 15 December.
      t = DateTime(2026, 12, 15, 18);
      p.recordActivity(
        const Duration(minutes: 10),
        area: ActivityArea.lessons,
        detail: 'Lesson a',
        lessonId: 'a',
      );
      p.recordActivity(
        const Duration(minutes: 6),
        area: ActivityArea.puzzles,
        detail: 'Rated puzzles',
        good: 1,
      );
      p.games.insert(0, game(t));
      // This week: Monday 21 and Wednesday 23.
      t = DateTime(2026, 12, 21, 8);
      p.recordActivity(
        const Duration(minutes: 12),
        area: ActivityArea.lessons,
        detail: 'Lesson b',
        lessonId: 'b',
      );
      t = DateTime(2026, 12, 23, 9);
      p.recordActivity(
        const Duration(minutes: 8),
        area: ActivityArea.reviews,
        detail: 'Review',
        items: 5,
        good: 4,
      );
      p.recordActivity(
        const Duration(minutes: 3),
        area: ActivityArea.puzzles,
        detail: 'Rated puzzles',
        good: 1,
      );
      p.recordActivity(
        const Duration(minutes: 3),
        area: ActivityArea.puzzles,
        detail: 'Rated puzzles',
        good: 1,
      );
      p.games.insert(0, game(t, result: 1));
      p.games.insert(0, game(t));
      t = DateTime(2026, 12, 23, 10);

      final week = p.weekSummary();
      expect(week.start, DateTime(2026, 12, 21));
      expect(week.minutes, closeTo(26, 0.01));
      expect(week.lessons, 1);
      expect(week.puzzlesSolved, 2);
      expect(week.puzzlesTried, 2);
      expect(week.games, 2);
      expect(week.byArea[ActivityArea.lessons], closeTo(12, 0.01));
      expect(week.byArea[ActivityArea.reviews], closeTo(8, 0.01));
      expect(week.byArea[ActivityArea.puzzles], closeTo(6, 0.01));

      final last = p.weekSummary(weeksAgo: 1);
      expect(last.start, DateTime(2026, 12, 14));
      expect(last.minutes, closeTo(16, 0.01));
      expect(last.lessons, 1);
      expect(last.puzzlesSolved, 1);
      expect(last.games, 1);
    });

    test('lessons finished before the log existed still count', () {
      final p = make();
      p.completeLesson(lesson('x'), stars: 3, accuracy: 1);
      t = DateTime(2026, 12, 16, 10);
      p.completeLesson(lesson('y'), stars: 2, accuracy: 0.8);
      t = DateTime(2026, 12, 23, 10);
      expect(p.weekSummary().lessons, 1);
      expect(p.weekSummary(weeksAgo: 1).lessons, 1);
    });

    test('minutes from an old save count, the split stays empty', () {
      final p = make();
      p.minutesByDay[Progress.dayKey(DateTime(2026, 12, 22))] = 14;
      p.activeDays.add(Progress.dayKey(DateTime(2026, 12, 22)));
      final w = p.weekSummary();
      expect(w.minutes, 14);
      expect(w.loggedMinutes, 0);
      expect(w.isEmpty, isFalse);
    });
  });

  group('recent days and notes', () {
    test(
      'days come newest first with their entries, notes and old minutes',
      () {
        final p = make();
        // An old-style day with minutes only.
        final old = DateTime(2026, 12, 18);
        p.minutesByDay[Progress.dayKey(old)] = 9;
        p.activeDays.add(Progress.dayKey(old));
        // A note on a day without practice.
        p.setDayNote(Progress.dayKey(DateTime(2026, 12, 20)), 'Rest day.');
        t = DateTime(2026, 12, 22, 19);
        p.recordActivity(
          const Duration(minutes: 7),
          area: ActivityArea.games,
          detail: 'Pebble',
          good: 1,
        );
        t = DateTime(2026, 12, 23, 8);
        p.recordActivity(
          const Duration(minutes: 4),
          area: ActivityArea.drills,
          detail: 'Square colour',
          good: 21,
        );
        t = DateTime(2026, 12, 23, 9);
        p.recordActivity(
          const Duration(minutes: 9),
          area: ActivityArea.lessons,
          detail: 'Lesson a',
          lessonId: 'a',
        );

        final days = p.recentDays();
        expect(days.map((d) => d.key).toList(), [
          '2026-12-23',
          '2026-12-22',
          '2026-12-20',
          '2026-12-18',
        ]);
        expect(days[0].entries.map((e) => e.area).toList(), [
          ActivityArea.lessons,
          ActivityArea.drills,
        ]);
        expect(days[0].minutes, closeTo(13, 0.01));
        expect(days[2].note, 'Rest day.');
        expect(days[2].entries, isEmpty);
        expect(days[3].minutes, 9);
        expect(days[3].entries, isEmpty);
      },
    );

    test('notes are trimmed, capped and cleared by empty text', () {
      final p = make();
      const day = '2026-12-23';
      p.setDayNote(day, '   Forks are clicking.  ');
      expect(p.dayNote(day), 'Forks are clicking.');
      p.setDayNote(day, 'x' * 1000);
      expect(p.dayNote(day)!.length, Progress.maxNoteLength);
      p.setDayNote(day, '   ');
      expect(p.dayNote(day), isNull);
    });
  });

  group('weekly focus', () {
    test('needs at least three reviewed games this week', () {
      final p = make();
      p.recordReview(opponent: 'Pebble', result: 0, motifs: ['fork']);
      p.recordReview(opponent: 'Pebble', result: 0, motifs: ['fork']);
      expect(p.weeklyFocus(), isNull);
      p.recordReview(opponent: 'Sprout', result: 1, motifs: const []);
      expect(p.weeklyFocus(), isNotNull);
    });

    test('picks the motif seen in the most games and skips "other"', () {
      final p = make();
      p.recordReview(
        opponent: 'Pebble',
        result: 0,
        motifs: ['other', 'other', 'pin'],
      );
      p.recordReview(
        opponent: 'Pebble',
        result: 0,
        motifs: ['hanging-piece', 'pin'],
      );
      p.recordReview(
        opponent: 'Sprout',
        result: 0,
        motifs: ['hanging-piece', 'hanging-piece', 'hanging-piece'],
      );
      p.recordReview(opponent: 'Sprout', result: 0.5, motifs: ['pin']);
      final f = p.weeklyFocus()!;
      expect(f.motif, 'pin');
      expect(f.reason, 'pins');
      expect(f.gamesWithIt, 3);
      expect(f.reviewedGames, 4);
      expect(f.themes, contains('pin'));
    });

    test('nothing clear means no card', () {
      final p = make();
      for (var i = 0; i < 4; i++) {
        p.recordReview(opponent: 'Pebble', result: 1, motifs: ['other']);
      }
      expect(p.weeklyFocus(), isNull);
    });

    test('older reviews do not count', () {
      final p = make();
      t = DateTime(2026, 12, 10, 10);
      for (var i = 0; i < 3; i++) {
        p.recordReview(opponent: 'Pebble', result: 0, motifs: ['fork']);
      }
      t = DateTime(2026, 12, 23, 10);
      expect(p.weeklyFocus(), isNull);
    });

    test(
      'reviews from before the review log are rebuilt from saved positions',
      () {
        final p = make();
        final d = DateTime(2026, 12, 22, 12);
        p.addPersonalPuzzle(mine('100-11', 'fork', d));
        p.addPersonalPuzzle(mine('100-15', 'hanging-piece', d));
        p.addPersonalPuzzle(mine('200-9', 'fork', d));
        p.addPersonalPuzzle(mine('300-21', 'fork', d));
        expect(p.reviewedGames(), hasLength(3));
        final f = p.weeklyFocus()!;
        expect(f.motif, 'fork');
        expect(f.gamesWithIt, 3);
        // Once the log exists, positions saved after it aren't counted twice.
        t = DateTime(2026, 12, 23, 9);
        p.recordReview(opponent: 'Pebble', result: 0, motifs: ['fork']);
        p.addPersonalPuzzle(mine('400-3', 'fork', t));
        expect(p.reviewedGames(), hasLength(4));
      },
    );
  });

  group('vision bests', () {
    test('only a higher score is a new best', () {
      final p = make();
      expect(p.recordVisionScore('colour', 12), isTrue);
      expect(p.recordVisionScore('colour', 9), isFalse);
      expect(p.recordVisionScore('colour', 12), isFalse);
      expect(p.recordVisionScore('colour', 15), isTrue);
      expect(p.visionBests['colour'], 15);
      expect(p.recordVisionScore('knight', 0), isFalse);
      expect(p.visionBests['knight'], 0);
    });
  });

  group('saving', () {
    test('an old save without the new fields loads with defaults', () async {
      final p = make();
      final old = {
        'onboarded': true,
        'lessons': {},
        'minutes': {'2026-12-20': 5},
        'days': ['2026-12-20'],
      };
      expect(await p.import(jsonEncode(old)), isTrue);
      expect(p.activityLog, isEmpty);
      expect(p.dayNotes, isEmpty);
      expect(p.reviews, isEmpty);
      expect(p.visionBests, isEmpty);
      expect(p.recentDays().single.minutes, 5);
    });

    test('everything round-trips through export and import', () async {
      final p = make();
      p.recordActivity(
        const Duration(minutes: 3),
        area: ActivityArea.lessons,
        detail: 'Lesson a',
        lessonId: 'a',
      );
      p.setDayNote('2026-12-23', 'Good session.');
      p.recordReview(opponent: 'Pebble', result: 0, motifs: ['fork']);
      p.recordVisionScore('name', 17);

      final q = make();
      expect(await q.import(p.export()), isTrue);
      final e = q.activityLog.single;
      expect(e.area, ActivityArea.lessons);
      expect(e.detail, 'Lesson a');
      expect(e.refs, ['a']);
      expect(e.minutes, closeTo(3, 0.01));
      expect(q.dayNote('2026-12-23'), 'Good session.');
      expect(q.reviews.single.motifs, ['fork']);
      expect(q.reviews.single.opponent, 'Pebble');
      expect(q.visionBests['name'], 17);
    });

    test('reset clears the training log', () async {
      final p = make();
      await p.load();
      p.recordActivity(const Duration(minutes: 3), area: ActivityArea.games);
      p.setDayNote('2026-12-23', 'Note');
      p.recordReview(opponent: 'Pebble', result: 0, motifs: ['fork']);
      p.recordVisionScore('name', 17);
      await p.reset();
      expect(p.activityLog, isEmpty);
      expect(p.dayNotes, isEmpty);
      expect(p.reviews, isEmpty);
      expect(p.visionBests, isEmpty);
    });
  });
}
