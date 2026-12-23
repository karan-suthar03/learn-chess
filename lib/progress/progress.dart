import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:fsrs/fsrs.dart' as fsrs;
import 'package:shared_preferences/shared_preferences.dart';

import '../lessons/model.dart';
import 'glicko2.dart';
import 'training_log.dart';

export 'training_log.dart';

/// How well the learner did on one review or practice item.
enum Recall { again, hard, good, easy }

/// How a puzzle went.
enum PuzzleOutcome {
  /// Solved with no hints and no wrong moves.
  clean,

  /// Solved, but after a wrong move or with a hint.
  helped,

  /// The answer was shown.
  missed;

  Recall get recall => switch (this) {
        PuzzleOutcome.clean => Recall.good,
        PuzzleOutcome.helped => Recall.hard,
        PuzzleOutcome.missed => Recall.again,
      };
}

class LessonResult {
  LessonResult({required this.stars, required this.accuracy, required this.at});
  final int stars; // 1-3
  final double accuracy; // 0-1, first-try correct share
  final DateTime at;

  Map<String, dynamic> toJson() =>
      {'s': stars, 'a': accuracy, 't': at.toIso8601String()};
  factory LessonResult.fromJson(Map<String, dynamic> j) => LessonResult(
        stars: j['s'] as int,
        accuracy: (j['a'] as num).toDouble(),
        at: DateTime.parse(j['t'] as String),
      );
}

/// A spaced-repetition card for one pattern (an idea, not one position).
class PatternCard {
  PatternCard({
    required this.pattern,
    required this.card,
    this.lastExercise,
    this.reviews = 0,
    this.lapses = 0,
  });

  final String pattern;
  fsrs.Card card;
  String? lastExercise;
  int reviews;
  int lapses;

  Map<String, dynamic> toJson() => {
        'p': pattern,
        'c': card.toMap(),
        'l': lastExercise,
        'r': reviews,
        'x': lapses,
      };

  factory PatternCard.fromJson(Map<String, dynamic> j) {
    final c = Map<String, dynamic>.from(j['c'] as Map);
    // JSON on the web may turn doubles into ints.
    for (final k in ['stability', 'difficulty']) {
      if (c[k] is num) c[k] = (c[k] as num).toDouble();
    }
    return PatternCard(
      pattern: j['p'] as String,
      card: fsrs.Card.fromMap(c),
      lastExercise: j['l'] as String?,
      reviews: (j['r'] as int?) ?? 0,
      lapses: (j['x'] as int?) ?? 0,
    );
  }
}

/// A position from the learner's own game to practise again.
class PersonalPuzzle {
  PersonalPuzzle({
    required this.id,
    required this.fen,
    required this.accepted,
    required this.message,
    required this.motif,
    required this.createdAt,
  });

  final String id;
  final String fen;
  final List<String> accepted; // UCI
  final String message;
  final String motif;
  final DateTime createdAt;

  Map<String, dynamic> toJson() => {
        'id': id,
        'fen': fen,
        'a': accepted,
        'm': message,
        'mo': motif,
        't': createdAt.toIso8601String(),
      };

  factory PersonalPuzzle.fromJson(Map<String, dynamic> j) => PersonalPuzzle(
        id: j['id'] as String,
        fen: j['fen'] as String,
        accepted: (j['a'] as List).cast<String>(),
        message: j['m'] as String,
        motif: j['mo'] as String,
        createdAt: DateTime.parse(j['t'] as String),
      );

  /// Shown as a findMove exercise.
  Exercise toExercise() => Exercise(
        id: 'mine-$id',
        type: ExerciseType.findMove,
        fen: fen,
        prompt: 'From one of your games: find a better move.',
        solutions: accepted,
        explain: message,
        pattern: 'mine-$id',
      );
}

class GameRecord {
  GameRecord({
    required this.at,
    required this.botName,
    required this.botRating,
    required this.learnerSide,
    required this.result,
    required this.moves,
    required this.startFen,
    required this.piecesDropped,
  });

  final DateTime at;
  final String botName;
  final int botRating;
  final String learnerSide; // w | b
  final double result; // learner's score
  final List<String> moves; // UCI
  final String startFen;
  final int piecesDropped;

  Map<String, dynamic> toJson() => {
        't': at.toIso8601String(),
        'bn': botName,
        'br': botRating,
        's': learnerSide,
        'r': result,
        'm': moves,
        'f': startFen,
        'd': piecesDropped,
      };

  factory GameRecord.fromJson(Map<String, dynamic> j) => GameRecord(
        at: DateTime.parse(j['t'] as String),
        botName: j['bn'] as String,
        botRating: j['br'] as int,
        learnerSide: j['s'] as String,
        result: (j['r'] as num).toDouble(),
        moves: (j['m'] as List).cast<String>(),
        startFen: j['f'] as String,
        piecesDropped: (j['d'] as int?) ?? 0,
      );
}

enum ThemePref { system, light, dark }

class Settings {
  bool sound = true;
  bool haptics = true;
  bool coach = true;
  bool coordinates = true;
  bool legalMoves = true;
  bool showRating = false;
  ThemePref theme = ThemePref.system;
  int dailyMinutes = 10;

  Map<String, dynamic> toJson() => {
        'sound': sound,
        'haptics': haptics,
        'coach': coach,
        'coords': coordinates,
        'legal': legalMoves,
        'rating': showRating,
        'theme': theme.name,
        'daily': dailyMinutes,
      };

  void load(Map<String, dynamic> j) {
    sound = (j['sound'] as bool?) ?? sound;
    haptics = (j['haptics'] as bool?) ?? haptics;
    coach = (j['coach'] as bool?) ?? coach;
    coordinates = (j['coords'] as bool?) ?? coordinates;
    legalMoves = (j['legal'] as bool?) ?? legalMoves;
    showRating = (j['rating'] as bool?) ?? showRating;
    theme = ThemePref.values.asNameMap()[j['theme']] ?? theme;
    dailyMinutes = (j['daily'] as int?) ?? dailyMinutes;
  }
}

/// Everything the learner has done, saved on the device.
class Progress extends ChangeNotifier {
  Progress({DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  static const _key = 'progress_v1';
  final DateTime Function() _clock;
  final _scheduler = fsrs.Scheduler(
    desiredRetention: 0.9,
    learningSteps: const [Duration(minutes: 10)],
    relearningSteps: const [Duration(minutes: 10)],
    enableFuzzing: true,
  );

  SharedPreferences? _prefs;

  /// Called after each [save], so an account can upload the change.
  VoidCallback? onSaved;

  /// Raised by [reset] and [import]: when two copies are merged, the one with
  /// the higher epoch replaces the other instead of being merged into it.
  int epoch = 0;

  /// When this copy was last saved.
  DateTime? updatedAt;

  bool onboarded = false;
  String? startLessonId;
  final Settings settings = Settings();
  final Map<String, LessonResult> lessons = {};
  final Map<String, PatternCard> cards = {};
  final Map<String, PersonalPuzzle> personal = {};
  final List<GameRecord> games = [];

  /// Days with practice, as yyyy-mm-dd.
  final Set<String> activeDays = {};

  /// Minutes practised per day.
  final Map<String, double> minutesByDay = {};
  Glicko gameRating = const Glicko(rating: 400, rd: 350);
  Glicko puzzleRating = const Glicko(rating: 400, rd: 350);
  DateTime? lastRatedAt;

  /// Puzzle ids already tried, oldest first (capped at [maxSeenPuzzles]).
  final Set<String> seenPuzzles = {};
  static const maxSeenPuzzles = 4000;
  int puzzlesTried = 0;
  int puzzlesSolved = 0;

  /// The daily puzzle: the day it was chosen for, its id and whether it was
  /// finished (solved or shown).
  String? dailyDay;
  String? dailyId;
  bool dailyDone = false;

  // Training log ---------------------------------------------------------------
  // (see training_log.dart; all additive, older saves load with defaults)

  /// Sittings, oldest first (capped at [maxLogEntries]).
  final List<ActivityEntry> activityLog = [];
  static const maxLogEntries = 600;

  /// A short personal note per day (yyyy-mm-dd).
  final Map<String, String> dayNotes = {};
  static const maxNoteLength = 280;

  /// Post-game reviews, newest first (capped at [maxReviews]).
  final List<ReviewNote> reviews = [];
  static const maxReviews = 150;

  /// Best score per vision drill id.
  final Map<String, int> visionBests = {};

  DateTime get now => _clock();

  static String dayKey(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  Future<void> load() async {
    _prefs = await SharedPreferences.getInstance();
    final raw = _prefs!.getString(_key);
    if (raw != null) {
      try {
        _fromJson(jsonDecode(raw) as Map<String, dynamic>);
      } catch (e) {
        debugPrint('Could not read saved progress: $e');
      }
    }
    notifyListeners();
  }

  void _fromJson(Map<String, dynamic> j) {
    epoch = (j['ep'] as num?)?.toInt() ?? 0;
    updatedAt = j['ua'] == null ? null : DateTime.tryParse(j['ua'] as String);
    onboarded = (j['onboarded'] as bool?) ?? false;
    startLessonId = j['start'] as String?;
    settings.load(Map<String, dynamic>.from((j['settings'] as Map?) ?? {}));
    lessons
      ..clear()
      ..addAll(((j['lessons'] as Map?) ?? {}).map((k, v) => MapEntry(
          k as String, LessonResult.fromJson(Map<String, dynamic>.from(v)))));
    cards
      ..clear()
      ..addAll(((j['cards'] as Map?) ?? {}).map((k, v) => MapEntry(
          k as String, PatternCard.fromJson(Map<String, dynamic>.from(v)))));
    personal
      ..clear()
      ..addAll(((j['personal'] as Map?) ?? {}).map((k, v) => MapEntry(
          k as String,
          PersonalPuzzle.fromJson(Map<String, dynamic>.from(v)))));
    games
      ..clear()
      ..addAll(((j['games'] as List?) ?? const []).map(
          (g) => GameRecord.fromJson(Map<String, dynamic>.from(g as Map))));
    activeDays
      ..clear()
      ..addAll(((j['days'] as List?) ?? const []).cast<String>());
    minutesByDay
      ..clear()
      ..addAll(((j['minutes'] as Map?) ?? {})
          .map((k, v) => MapEntry(k as String, (v as num).toDouble())));
    if (j['gr'] != null) {
      gameRating = Glicko.fromJson(Map<String, dynamic>.from(j['gr'] as Map));
    }
    if (j['pr'] != null) {
      puzzleRating =
          Glicko.fromJson(Map<String, dynamic>.from(j['pr'] as Map));
    }
    lastRatedAt =
        j['lra'] == null ? null : DateTime.parse(j['lra'] as String);
    seenPuzzles
      ..clear()
      ..addAll(((j['ps'] as List?) ?? const []).cast<String>());
    final stats = Map<String, dynamic>.from((j['pst'] as Map?) ?? {});
    puzzlesTried = (stats['t'] as int?) ?? 0;
    puzzlesSolved = (stats['s'] as int?) ?? 0;
    final daily = Map<String, dynamic>.from((j['pd'] as Map?) ?? {});
    dailyDay = daily['d'] as String?;
    dailyId = daily['id'] as String?;
    dailyDone = (daily['s'] as bool?) ?? false;
    activityLog
      ..clear()
      ..addAll(((j['alog'] as List?) ?? const []).map(
          (e) => ActivityEntry.fromJson(Map<String, dynamic>.from(e as Map))));
    dayNotes
      ..clear()
      ..addAll(((j['notes'] as Map?) ?? {})
          .map((k, v) => MapEntry(k as String, v as String)));
    reviews
      ..clear()
      ..addAll(((j['rev'] as List?) ?? const []).map(
          (e) => ReviewNote.fromJson(Map<String, dynamic>.from(e as Map))));
    visionBests
      ..clear()
      ..addAll(((j['vb'] as Map?) ?? {})
          .map((k, v) => MapEntry(k as String, (v as num).toInt())));
  }

  Map<String, dynamic> toJson() => {
        'ep': epoch,
        'ua': updatedAt?.toUtc().toIso8601String(),
        'onboarded': onboarded,
        'start': startLessonId,
        'settings': settings.toJson(),
        'lessons': lessons.map((k, v) => MapEntry(k, v.toJson())),
        'cards': cards.map((k, v) => MapEntry(k, v.toJson())),
        'personal': personal.map((k, v) => MapEntry(k, v.toJson())),
        'games': games.map((g) => g.toJson()).toList(),
        'days': activeDays.toList(),
        'minutes': minutesByDay,
        'gr': gameRating.toJson(),
        'pr': puzzleRating.toJson(),
        'lra': lastRatedAt?.toIso8601String(),
        'ps': seenPuzzles.toList(),
        'pst': {'t': puzzlesTried, 's': puzzlesSolved},
        'pd': {'d': dailyDay, 'id': dailyId, 's': dailyDone},
        'alog': activityLog.map((e) => e.toJson()).toList(),
        'notes': dayNotes,
        'rev': reviews.map((r) => r.toJson()).toList(),
        'vb': visionBests,
      };

  Future<void> save() async {
    updatedAt = now;
    notifyListeners();
    await _prefs?.setString(_key, jsonEncode(toJson()));
    onSaved?.call();
  }

  /// A copy read from [j] for showing what it holds (not saved anywhere).
  static Progress preview(Map<String, dynamic> j) => Progress().._fromJson(j);

  /// Replaces this copy with [j] (merged with the account's copy) without
  /// counting it as a new change.
  Future<void> applySynced(Map<String, dynamic> j) async {
    _fromJson(j);
    notifyListeners();
    await _prefs?.setString(_key, jsonEncode(toJson()));
  }

  /// Clears this device after logging out. The account keeps its copy.
  Future<void> clearLocal() async {
    _clear();
    epoch = 0;
    updatedAt = null;
    notifyListeners();
    await _prefs?.setString(_key, jsonEncode(toJson()));
  }

  /// Exports progress as JSON text (for backups).
  String export() => const JsonEncoder.withIndent(' ').convert(toJson());

  Future<bool> import(String text) async {
    try {
      final before = epoch;
      _fromJson(jsonDecode(text) as Map<String, dynamic>);
      // A restored backup replaces what the account holds.
      epoch = math.max(before, epoch) + 1;
      await save();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> reset() async {
    _clear();
    // Starting over replaces what the account holds too.
    epoch++;
    await save();
  }

  void _clear() {
    onboarded = false;
    startLessonId = null;
    lessons.clear();
    cards.clear();
    personal.clear();
    games.clear();
    activeDays.clear();
    minutesByDay.clear();
    gameRating = const Glicko(rating: 400, rd: 350);
    puzzleRating = const Glicko(rating: 400, rd: 350);
    seenPuzzles.clear();
    puzzlesTried = 0;
    puzzlesSolved = 0;
    dailyDay = null;
    dailyId = null;
    dailyDone = false;
    activityLog.clear();
    dayNotes.clear();
    reviews.clear();
    visionBests.clear();
  }

  // Activity and streak ------------------------------------------------------

  /// Records practice time. [area], [detail] and the counts feed the
  /// training log; [lessonId] marks a finished lesson.
  void recordActivity(
    Duration spent, {
    ActivityArea area = ActivityArea.other,
    String? detail,
    String? lessonId,
    int items = 1,
    int good = 0,
  }) {
    final k = dayKey(now);
    activeDays.add(k);
    final minutes = spent.inSeconds / 60;
    minutesByDay[k] = (minutesByDay[k] ?? 0) + minutes;
    _logActivity(spent, area, detail, lessonId, items, good);
  }

  /// Back-to-back sittings of the same kind within this many minutes of each
  /// other are merged into one log entry.
  static const _mergeGap = Duration(minutes: 20);

  void _logActivity(Duration spent, ActivityArea area, String? detail,
      String? lessonId, int items, int good) {
    final end = now;
    final minutes = spent.inSeconds / 60;
    final last = activityLog.isEmpty ? null : activityLog.last;
    if (last != null &&
        last.area == area &&
        last.detail == detail &&
        dayKey(last.end) == dayKey(end) &&
        !end.isBefore(last.end) &&
        end.difference(last.end) <= _mergeGap) {
      last
        ..end = end
        ..minutes += minutes
        ..items += items
        ..good += good;
      if (lessonId != null && !last.refs.contains(lessonId)) {
        last.refs = [...last.refs, lessonId];
      }
      return;
    }
    activityLog.add(ActivityEntry(
      start: end.subtract(spent),
      end: end,
      area: area,
      minutes: minutes,
      items: items,
      good: good,
      detail: detail,
      refs: lessonId == null ? const [] : [lessonId],
    ));
    while (activityLog.length > maxLogEntries) {
      activityLog.removeAt(0);
    }
  }

  /// The note for a day (yyyy-mm-dd), if any.
  String? dayNote(String day) => dayNotes[day];

  /// Sets or clears (empty text) the note for a day.
  void setDayNote(String day, String text) {
    var t = text.trim();
    if (t.length > maxNoteLength) t = t.substring(0, maxNoteLength);
    if (t.isEmpty) {
      dayNotes.remove(day);
    } else {
      dayNotes[day] = t;
    }
  }

  /// Records what a post-game review found.
  void recordReview({
    required String opponent,
    required double result,
    required List<String> motifs,
  }) {
    reviews.insert(
        0,
        ReviewNote(
            at: now, opponent: opponent, result: result, motifs: motifs));
    while (reviews.length > maxReviews) {
      reviews.removeLast();
    }
  }

  /// Records a vision drill score; true when it is a new personal best.
  bool recordVisionScore(String drill, int score) {
    final best = visionBests[drill];
    if (best != null && score <= best) return false;
    if (score <= 0 && best == null) {
      visionBests[drill] = 0;
      return false;
    }
    visionBests[drill] = score;
    return true;
  }

  double get minutesToday => minutesByDay[dayKey(now)] ?? 0;

  /// Consecutive days of practice ending today or yesterday. Missed days are
  /// covered by freezes: one freeze is earned per 7 practice days (up to 2
  /// banked), and used automatically.
  int get streak {
    var d = DateTime(now.year, now.month, now.day);
    if (!activeDays.contains(dayKey(d))) {
      d = d.subtract(const Duration(days: 1));
    }
    var count = 0;
    var freezes = 0;
    var gapUsed = 0;
    // Walk backwards; build freezes from the oldest end would be exact, but a
    // simple forgiving rule works well: allow one missed day per 7 practised.
    while (true) {
      if (activeDays.contains(dayKey(d))) {
        count++;
        if (count % 7 == 0) freezes = math.min(2, freezes + 1);
      } else {
        if (count == 0) break;
        if (freezes > gapUsed) {
          gapUsed++;
        } else if (count >= 3 && gapUsed == 0 && freezes == 0) {
          // Grace: one free missed day once a streak is under way.
          gapUsed++;
          freezes++;
        } else {
          break;
        }
      }
      d = d.subtract(const Duration(days: 1));
      if (count > 3650) break;
    }
    return count;
  }

  bool get practisedToday => activeDays.contains(dayKey(now));

  // Lessons --------------------------------------------------------------------

  bool isDone(String lessonId) => lessons.containsKey(lessonId);

  void completeLesson(Lesson lesson,
      {required int stars, required double accuracy}) {
    final prev = lessons[lesson.id];
    lessons[lesson.id] = LessonResult(
      stars: math.max(stars, prev?.stars ?? 0),
      accuracy: math.max(accuracy, prev?.accuracy ?? 0),
      at: now,
    );
  }

  /// The next lesson on the path.
  Lesson? nextLesson(Course course) {
    var started = startLessonId == null;
    for (final l in course.lessons) {
      if (!started && l.id == startLessonId) started = true;
      if (started && !isDone(l.id)) return l;
    }
    for (final l in course.lessons) {
      if (!isDone(l.id)) return l;
    }
    return null;
  }

  /// Lessons are unlocked in order; everything before the start point counts
  /// as unlocked too.
  bool isUnlocked(Course course, Lesson lesson) {
    final next = nextLesson(course);
    if (isDone(lesson.id)) return true;
    return next == null || lesson.id == next.id || isSkipped(course, lesson);
  }

  /// Not done, and before the point the learner chose to start from (they
  /// said they already know it). Open at any time, never in the way.
  bool isSkipped(Course course, Lesson lesson) {
    final start = startLessonId;
    if (start == null || isDone(lesson.id)) return false;
    for (final l in course.lessons) {
      if (l.id == start) return false;
      if (l.id == lesson.id) return true;
    }
    return false;
  }

  /// No lesson finished yet: the very start.
  bool get freshStart => lessons.isEmpty;

  // Spaced review --------------------------------------------------------------

  fsrs.Rating _rating(Recall r) => switch (r) {
        Recall.again => fsrs.Rating.again,
        Recall.hard => fsrs.Rating.hard,
        Recall.good => fsrs.Rating.good,
        Recall.easy => fsrs.Rating.easy,
      };

  /// Records practice of a pattern (from a lesson, a review or a game).
  void recordPattern(String pattern, Recall recall, {String? exerciseId}) {
    var pc = cards[pattern];
    final when = now.toUtc();
    if (pc == null) {
      pc = PatternCard(
        pattern: pattern,
        card: fsrs.Card(cardId: pattern.hashCode, due: when),
      );
      cards[pattern] = pc;
    }
    final result = _scheduler.reviewCard(pc.card, _rating(recall),
        reviewDateTime: when);
    pc.card = result.card;
    pc.reviews++;
    if (recall == Recall.again) pc.lapses++;
    if (exerciseId != null) pc.lastExercise = exerciseId;
  }

  List<PatternCard> dueCards({int limit = 5}) {
    final t = now.toUtc();
    final due = cards.values.where((c) => !c.card.due.isAfter(t)).toList()
      ..sort((a, b) => a.card.due.compareTo(b.card.due));
    return due.take(limit).toList();
  }

  int get dueCount {
    final t = now.toUtc();
    return cards.values.where((c) => !c.card.due.isAfter(t)).length;
  }

  /// Chance the learner still remembers a pattern right now (0-1).
  double retrievability(PatternCard c) =>
      _scheduler.getCardRetrievability(c.card, currentDateTime: now.toUtc());

  /// Patterns the learner knows well (remembered with high probability and
  /// reviewed with a stable memory).
  int get strongPatterns => cards.values
      .where((c) => (c.card.stability ?? 0) >= 7 && retrievability(c) >= 0.85)
      .length;

  /// Picks an exercise to review a pattern: a different one from last time,
  /// preferring exercises from lessons already done.
  Exercise? reviewExercise(Course course, PatternCard pc) {
    if (pc.pattern.startsWith('mine-')) {
      return personal[pc.pattern.substring(5)]?.toExercise();
    }
    final pool = course.patterns[pc.pattern];
    if (pool == null || pool.isEmpty) return null;
    final done = <Exercise>[];
    for (final e in pool) {
      final lesson = course.lessons
          .where((l) => l.loaded && l.exercises.contains(e))
          .firstOrNull;
      if (lesson != null && isDone(lesson.id) && !e.isLong) done.add(e);
    }
    final candidates = done.isNotEmpty
        ? done
        : pool.where((e) => !e.isLong).toList();
    if (candidates.isEmpty) return null;
    final fresh =
        candidates.where((e) => e.id != pc.lastExercise).toList();
    final list = fresh.isNotEmpty ? fresh : candidates;
    final i = (pc.reviews * 7 + now.day) % list.length;
    return list[i];
  }

  // Personal puzzles -----------------------------------------------------------

  void addPersonalPuzzle(PersonalPuzzle p) {
    personal[p.id] = p;
    recordPattern('mine-${p.id}', Recall.again);
  }

  // Games and ratings --------------------------------------------------------

  void recordGame(GameRecord g) {
    games.insert(0, g);
    if (games.length > 200) games.removeLast();
    final away = lastRatedAt == null
        ? 0.0
        : now.difference(lastRatedAt!).inHours / (24 * 7);
    gameRating = gameRating.decay(away).update([
      (Glicko(rating: g.botRating.toDouble(), rd: 60), g.result),
    ]);
    lastRatedAt = now;
  }

  void recordPuzzle({required double puzzleRating, required bool solved}) {
    this.puzzleRating = this.puzzleRating.update([
      (Glicko(rating: puzzleRating, rd: 80), solved ? 1.0 : 0.0),
    ]);
  }

  // Puzzle trainer -----------------------------------------------------------

  bool hasSeenPuzzle(String id) => seenPuzzles.contains(id);

  /// Records one finished puzzle and returns the change in puzzle rating.
  ///
  /// * The puzzle rating moves only for a rated puzzle ([rating] given) seen
  ///   for the first time: a clean solve counts as a win, anything else
  ///   (a wrong move, a hint, the answer shown) as a loss.
  /// * Each pattern the learner already has a review card for (met in a
  ///   lesson, or one of their own positions) is reviewed: good, hard or
  ///   again. Patterns not met yet are left alone, so puzzles never fill the
  ///   review queue with ideas the course hasn't taught.
  /// * The puzzle is marked as seen.
  double recordPuzzleResult({
    required String id,
    int? rating,
    List<String> patterns = const [],
    required PuzzleOutcome outcome,
  }) {
    final before = puzzleRating.rating;
    if (rating != null && !seenPuzzles.contains(id)) {
      recordPuzzle(
          puzzleRating: rating.toDouble(),
          solved: outcome == PuzzleOutcome.clean);
    }
    for (final pattern in patterns.toSet()) {
      if (cards.containsKey(pattern)) recordPattern(pattern, outcome.recall);
    }
    seenPuzzles
      ..remove(id)
      ..add(id);
    while (seenPuzzles.length > maxSeenPuzzles) {
      seenPuzzles.remove(seenPuzzles.first);
    }
    puzzlesTried++;
    if (outcome != PuzzleOutcome.missed) puzzlesSolved++;
    return puzzleRating.rating - before;
  }

  /// The id of today's puzzle. Chosen once per day by [choose], which gets a
  /// seed made from the date, and then kept for the rest of the day.
  String? dailyPuzzleId(String? Function(int seed) choose) {
    final today = dayKey(now);
    if (dailyDay == today && dailyId != null) return dailyId;
    final d = DateTime.utc(now.year, now.month, now.day);
    final seed = d.millisecondsSinceEpoch ~/ Duration.millisecondsPerDay;
    final id = choose(seed);
    if (id == null) return null;
    dailyDay = today;
    dailyId = id;
    dailyDone = false;
    return id;
  }

  bool get dailyDoneToday => dailyDay == dayKey(now) && dailyDone;

  void markDailyDone() {
    if (dailyDay == dayKey(now)) dailyDone = true;
  }

  /// Average pieces left hanging per game over the last [n] games.
  double? droppedPerGame({int n = 10}) {
    if (games.isEmpty) return null;
    final recent = games.take(n).toList();
    return recent.map((g) => g.piecesDropped).reduce((a, b) => a + b) /
        recent.length;
  }
}
