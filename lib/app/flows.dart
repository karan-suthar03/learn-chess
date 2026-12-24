import 'package:material_ui/material_ui.dart';

import '../lessons/model.dart';
import '../lessons/session.dart';
import '../progress/progress.dart';
import '../screens/lesson_complete_screen.dart';
// The lesson screen is downloaded with the first lesson.
import '../screens/lesson_screen.dart' deferred as lessons;
import '../ui/deferred.dart';
import 'app_scope.dart';

/// Builds sessions and records their results.
abstract final class Flows {
  /// Fetches the lesson screen's code ahead of time (tests).
  static Future<void> preload() => loadDeferred('lessons', lessons.loadLibrary);

  /// Warm-up reviews (if any are due) followed by [lesson].
  static Future<void> startLesson(BuildContext context, Lesson lesson,
      {bool withWarmup = true}) async {
    final app = AppScope.read(context);
    final items = <SessionItem>[];
    final warmup = withWarmup && !app.progress.isDone(lesson.id);
    // Lessons are fetched when first opened (on the web, one small file).
    if (!await _fetch(context, [
      loadDeferred('lessons', lessons.loadLibrary),
      app.course.loadLesson(lesson),
      if (warmup) _loadDuePatterns(app, limit: 3),
    ])) {
      return;
    }
    if (!context.mounted) return;
    if (warmup) items.addAll(_reviewItems(app, limit: 3));
    items.addAll(lesson.exercises.map(SessionItem.new));
    await _run(context, title: lesson.title, items: items, lesson: lesson);
  }

  /// A review-only session.
  static Future<void> startReview(BuildContext context, {int limit = 8}) async {
    final app = AppScope.read(context);
    if (!await _fetch(context, [loadDeferred('lessons', lessons.loadLibrary), _loadDuePatterns(app, limit: limit)])) {
      return;
    }
    if (!context.mounted) return;
    final items = _reviewItems(app, limit: limit);
    if (items.isEmpty) return;
    await _run(context, title: 'Review', items: items);
  }

  /// Fetches the lessons that hold the patterns due for review.
  static Future<void> _loadDuePatterns(AppScope app, {required int limit}) =>
      app.course.loadPatterns(
          app.progress.dueCards(limit: limit * 2).map((c) => c.pattern));

  /// Waits for [loads]; says so and returns false when they fail (offline).
  /// Also false while another session is still loading, so a double tap
  /// doesn't open it twice.
  static Future<bool> _fetch(BuildContext context, List<Future<void>> loads) async {
    if (_fetching) {
      Future.wait(loads).ignore();
      return false;
    }
    _fetching = true;
    try {
      await Future.wait(loads);
      return true;
    } catch (e) {
      debugPrint('Could not load lesson content: $e');
      if (context.mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(
            content: Text('Couldn\'t load this lesson. Check your connection and try again.')));
      }
      return false;
    } finally {
      _fetching = false;
    }
  }

  static bool _fetching = false;

  /// "Continue": the next lesson on the path, with a warm-up.
  static Future<void> continuePath(BuildContext context) async {
    final app = AppScope.read(context);
    final next = app.progress.nextLesson(app.course);
    if (next == null) {
      await startReview(context);
      return;
    }
    await startLesson(context, next);
  }

  static List<SessionItem> _reviewItems(AppScope app, {required int limit}) {
    final items = <SessionItem>[];
    for (final card in app.progress.dueCards(limit: limit * 2)) {
      final e = app.progress.reviewExercise(app.course, card);
      if (e != null) items.add(SessionItem(e, review: true));
      if (items.length >= limit) break;
    }
    return items;
  }

  static Future<void> _run(
    BuildContext context, {
    required String title,
    required List<SessionItem> items,
    Lesson? lesson,
  }) async {
    final app = AppScope.read(context);
    // Don't use [context] after the session: the button that started it may be
    // gone by then (the home screen is laid out anew when the window is
    // resized or the phone turned, and a finished stage folds away).
    final navigator = Navigator.of(context);
    final result = await navigator.push<SessionResult>(
      MaterialPageRoute(
        builder: (_) => lessons.LessonScreen(
          title: title,
          items: items,
          lesson: lesson,
          alternatives: app.course.patterns,
        ),
      ),
    );
    if (result == null) return;
    final progress = app.progress;
    final wasDone = lesson != null && progress.isDone(lesson.id);
    final streakBefore = progress.streak;
    for (final entry in result.patternRecall.entries) {
      final ex = result.outcomes
          .lastWhere((o) => o.item.exercise.pattern == entry.key)
          .item
          .exercise;
      // A pattern practised again on the same day as it was learned should
      // not push the next review far out; FSRS handles short gaps itself.
      progress.recordPattern(entry.key, entry.value, exerciseId: ex.id);
    }
    if (lesson != null) {
      progress.completeLesson(lesson,
          stars: result.stars, accuracy: result.accuracy);
    }
    progress.recordActivity(
      result.duration,
      area: lesson == null ? ActivityArea.reviews : ActivityArea.lessons,
      detail: lesson?.title ?? title,
      lessonId: lesson?.id,
      items: result.outcomes.length,
      good: result.outcomes.where((o) => o.recall != Recall.again).length,
    );
    try {
      await progress.save();
    } catch (e) {
      // Kept in memory, and written with the next save.
      debugPrint('Could not save progress: $e');
    }
    app.sounds.lessonComplete();
    if (!navigator.mounted) return;
    await navigator.push(MaterialPageRoute(
      builder: (_) => LessonCompleteScreen(
        title: lesson?.title ?? title,
        result: result,
        firstTime: lesson != null && !wasDone,
        streakBefore: streakBefore,
        isCheckpoint: lesson?.isCheckpoint ?? false,
      ),
    ));
  }

  /// Convenience for the grade of a checkpoint.
  static String checkpointGrade(double accuracy) {
    if (accuracy >= 0.9) return 'Excellent';
    if (accuracy >= 0.75) return 'Good';
    if (accuracy >= 0.6) return 'Pass';
    return 'Keep practising';
  }

  static Recall recallFor(ItemOutcome o) => o.recall;
}
