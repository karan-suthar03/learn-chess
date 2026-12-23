import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:learn_chess/lessons/model.dart';
import 'package:learn_chess/progress/progress.dart';
import 'package:learn_chess/sync/merge.dart';

Lesson lesson(String id) =>
    Lesson(id: id, title: 'Lesson $id', goal: 'A goal.', exercises: const []);

GameRecord game(DateTime at, String bot, {double result = 1}) => GameRecord(
      at: at,
      botName: bot,
      botRating: 300,
      learnerSide: 'w',
      result: result,
      moves: const ['e2e4', 'e7e5'],
      startFen: 'rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1',
      piecesDropped: 1,
    );

/// A round trip through JSON text, like the server does (3.0 becomes 3).
Map<String, dynamic> viaServer(Map<String, dynamic> j) =>
    jsonDecode(jsonEncode(j).replaceAllMapped(RegExp(r'(\d)\.0([,}\]])'), (m) => '${m[1]}${m[2]}'))
        as Map<String, dynamic>;

void main() {
  var t = DateTime.utc(2026, 12, 23, 10);
  Progress device() => Progress(clock: () => t);

  setUp(() => t = DateTime.utc(2026, 12, 23, 10));

  /// Phone: onboarded, two lessons, a game, review cards, puzzles, a note.
  Progress phone() {
    final p = device()
      ..onboarded = true
      ..startLessonId = 'u08-l1';
    p.completeLesson(lesson('u01-l1'), stars: 2, accuracy: 0.7);
    p.completeLesson(lesson('u01-l2'), stars: 3, accuracy: 1);
    p.recordPattern('fork', Recall.good);
    p.recordPattern('pin', Recall.again);
    p.recordGame(game(t, 'Pebble'));
    p.recordActivity(const Duration(minutes: 6), area: ActivityArea.lessons, detail: 'Lesson u01-l1');
    p.recordPuzzleResult(id: 'p1', rating: 500, outcome: PuzzleOutcome.clean);
    p.setDayNote('2026-12-23', 'Forks are fun');
    p.recordVisionScore('names', 12);
    p.updatedAt = t;
    return p;
  }

  /// Web: same account, later in the day, a different lesson and game, the
  /// fork card reviewed more, more puzzles.
  Progress web() {
    t = DateTime.utc(2026, 12, 23, 18);
    final p = device()..onboarded = true;
    p.completeLesson(lesson('u01-l1'), stars: 3, accuracy: 0.6);
    p.completeLesson(lesson('u02-l1'), stars: 1, accuracy: 0.5);
    p.recordPattern('fork', Recall.good);
    p.recordPattern('fork', Recall.good);
    p.recordGame(game(t, 'Twig', result: 0));
    p.recordActivity(const Duration(minutes: 9), area: ActivityArea.puzzles, detail: 'Rated puzzles');
    for (final id in ['p2', 'p3']) {
      p.recordPuzzleResult(id: id, rating: 520, outcome: PuzzleOutcome.helped);
    }
    p.recordVisionScore('names', 9);
    p.settings.theme = ThemePref.dark;
    p.updatedAt = t;
    return p;
  }

  test('keeps everything either device learned', () {
    final a = phone().toJson();
    final b = web().toJson();
    final m = mergeProgress(a, b);
    final p = device()..applyJsonForTest(m);

    expect(p.onboarded, isTrue);
    expect(p.startLessonId, 'u08-l1');
    expect(p.lessons.keys, containsAll(['u01-l1', 'u01-l2', 'u02-l1']));
    // Best of both: stars from the web, accuracy from the phone.
    expect(p.lessons['u01-l1']!.stars, 3);
    expect(p.lessons['u01-l1']!.accuracy, 0.7);
    expect(p.cards.keys, containsAll(['fork', 'pin']));
    expect(p.cards['fork']!.reviews, 2, reason: 'the copy with more reviews');
    expect(p.games.map((g) => g.botName), ['Twig', 'Pebble'], reason: 'newest first');
    expect(p.activityLog, hasLength(2));
    expect(p.dayNote('2026-12-23'), 'Forks are fun');
    expect(p.visionBests['names'], 12);
    expect(p.puzzlesTried, 2, reason: 'counts come from the copy that tried more');
    expect(p.seenPuzzles, containsAll(['p1', 'p2', 'p3']));
    expect(p.settings.theme, ThemePref.dark, reason: 'settings from the later save');
    expect(p.updatedAt, DateTime.utc(2026, 12, 23, 18));
  });

  test('gives the same answer in either order', () {
    final a = phone().toJson();
    final b = web().toJson();
    expect(canonical(mergeProgress(a, b)), canonical(mergeProgress(b, a)));
  });

  test('merging again changes nothing', () {
    final a = phone().toJson();
    final b = web().toJson();
    final m = mergeProgress(a, b);
    expect(sameProgress(mergeProgress(m, a), m), isTrue);
    expect(sameProgress(mergeProgress(m, b), m), isTrue);
    expect(sameProgress(mergeProgress(m, m), m), isTrue);
  });

  test('survives the server turning 3.0 into 3', () {
    final a = phone().toJson();
    final b = viaServer(web().toJson());
    final m = mergeProgress(a, b);
    expect(sameProgress(m, viaServer(m)), isTrue);
    final p = device()..applyJsonForTest(viaServer(m));
    expect(p.lessons['u01-l2']!.accuracy, 1.0);
    expect(p.cards['fork']!.card.stability, isNotNull);
  });

  test('a copy that started over replaces the other', () async {
    final a = phone();
    await a.reset();
    final m = mergeProgress(a.toJson(), web().toJson());
    expect(m['ep'], 1);
    expect(m['lessons'], isEmpty);
    expect(m['onboarded'], isFalse);
  });

  test('keeps the caps', () {
    final a = phone();
    final b = web();
    for (var i = 0; i < 150; i++) {
      a.games.add(game(DateTime.utc(2026, 1, 1).add(Duration(hours: i)), 'A$i'));
      b.games.add(game(DateTime.utc(2026, 3, 1).add(Duration(hours: i)), 'B$i'));
    }
    final m = mergeProgress(a.toJson(), b.toJson());
    expect((m['games'] as List), hasLength(maxGames));
    expect((m['games'] as List).first['bn'], 'Twig');
  });

  test('keeps fields it does not know about', () {
    final a = {...phone().toJson(), 'future': 1};
    final m = mergeProgress(a, web().toJson());
    expect(m['future'], 1);
  });
}

extension on Progress {
  void applyJsonForTest(Map<String, dynamic> j) {
    // applySynced also writes to storage; without load() there is none.
    applySynced(j);
  }
}
