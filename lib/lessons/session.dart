import '../progress/progress.dart';
import 'model.dart';

/// One item in a learning session: a lesson exercise or a spaced review.
class SessionItem {
  SessionItem(this.exercise, {this.review = false, this.retry = false});
  final Exercise exercise;

  /// Came from spaced review (warm-up) rather than the lesson itself.
  final bool review;

  /// A second chance at something the learner needed the answer for.
  final bool retry;
}

/// What happened on one item.
class ItemOutcome {
  ItemOutcome({
    required this.item,
    required this.firstTry,
    required this.answerShown,
    required this.hintsUsed,
    this.stars,
  });
  final SessionItem item;
  final bool firstTry;
  final bool answerShown;
  final int hintsUsed;
  final int? stars;

  Recall get recall {
    if (answerShown) return Recall.again;
    if (!firstTry) return Recall.hard;
    if (hintsUsed > 0) return Recall.hard;
    return Recall.good;
  }
}

class SessionResult {
  SessionResult(this.outcomes, this.duration);
  final List<ItemOutcome> outcomes;
  final Duration duration;

  Iterable<ItemOutcome> get tasks =>
      outcomes.where((o) => o.item.exercise.isTask && !o.item.retry);

  double get accuracy {
    final t = tasks.toList();
    if (t.isEmpty) return 1;
    return t.where((o) => o.firstTry && !o.answerShown).length / t.length;
  }

  int get stars {
    final a = accuracy;
    final anyShown = tasks.any((o) => o.answerShown);
    if (a >= 0.9 && !anyShown) return 3;
    if (a >= 0.7) return 2;
    return 1;
  }

  /// One recall grade per pattern: the weakest result in the session.
  Map<String, Recall> get patternRecall {
    final map = <String, Recall>{};
    for (final o in outcomes) {
      final p = o.item.exercise.pattern;
      if (p == null || !o.item.exercise.isTask) continue;
      final r = o.recall;
      final prev = map[p];
      if (prev == null || r.index < prev.index) map[p] = r;
    }
    return map;
  }
}
