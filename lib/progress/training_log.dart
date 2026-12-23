// The training log: what the learner practised and when, a short note per
// day, a summary of reviewed games and the vision drill bests.
//
// The data lives in [Progress] (so it is saved, exported and reset with
// everything else); this file holds the record types and the read-only
// summaries built from them.

import 'dart:math' as math;

import 'progress.dart';

/// Where practice time went.
enum ActivityArea {
  lessons('Lessons'),
  reviews('Reviews'),
  puzzles('Puzzles'),
  games('Games'),
  drills('Vision drills'),
  other('Other practice');

  const ActivityArea(this.label);
  final String label;

  static ActivityArea fromName(String? name) =>
      ActivityArea.values.asNameMap()[name] ?? ActivityArea.other;
}

/// One sitting in one area. Back-to-back activity of the same kind (several
/// puzzles in a row, two games against the same opponent) is merged into one
/// entry so the log stays short and readable.
class ActivityEntry {
  ActivityEntry({
    required this.start,
    required this.end,
    required this.area,
    required this.minutes,
    this.items = 1,
    this.good = 0,
    this.detail,
    this.refs = const [],
  });

  DateTime start;
  DateTime end;
  final ActivityArea area;
  double minutes;

  /// Things done: puzzles tried, games played, exercises, drill answers.
  int items;

  /// The good ones: puzzles solved, games won, drill answers right.
  int good;

  /// A title: the lesson, the puzzle set, the opponent or the drill.
  final String? detail;

  /// Lesson ids completed in this entry.
  List<String> refs;

  Map<String, dynamic> toJson() => {
        's': start.toIso8601String(),
        'e': end.toIso8601String(),
        'a': area.name,
        'm': double.parse(minutes.toStringAsFixed(2)),
        'n': items,
        'g': good,
        if (detail != null) 'd': detail,
        if (refs.isNotEmpty) 'r': refs,
      };

  factory ActivityEntry.fromJson(Map<String, dynamic> j) {
    final end = DateTime.parse(j['e'] as String);
    return ActivityEntry(
      start: j['s'] == null ? end : DateTime.parse(j['s'] as String),
      end: end,
      area: ActivityArea.fromName(j['a'] as String?),
      minutes: ((j['m'] as num?) ?? 0).toDouble(),
      items: (j['n'] as int?) ?? 1,
      good: (j['g'] as int?) ?? 0,
      detail: j['d'] as String?,
      refs: ((j['r'] as List?) ?? const []).cast<String>().toList(),
    );
  }
}

/// What a post-game review found: the motif of each mistake or missed chance.
class ReviewNote {
  ReviewNote({
    required this.at,
    required this.opponent,
    required this.result,
    required this.motifs,
  });

  final DateTime at;
  final String opponent;
  final double result;

  /// Motif tags (see `Motif.tag`) of the mistakes and missed chances.
  final List<String> motifs;

  Map<String, dynamic> toJson() => {
        't': at.toIso8601String(),
        'o': opponent,
        'r': result,
        'm': motifs,
      };

  factory ReviewNote.fromJson(Map<String, dynamic> j) => ReviewNote(
        at: DateTime.parse(j['t'] as String),
        opponent: (j['o'] as String?) ?? '',
        result: ((j['r'] as num?) ?? 0).toDouble(),
        motifs: ((j['m'] as List?) ?? const []).cast<String>().toList(),
      );
}

/// Totals for one calendar week (Monday to Sunday).
class WeekSummary {
  const WeekSummary({
    required this.start,
    required this.minutes,
    required this.lessons,
    required this.puzzlesSolved,
    required this.puzzlesTried,
    required this.games,
    required this.byArea,
  });

  final DateTime start;
  final double minutes;
  final int lessons;
  final int puzzlesSolved;
  final int puzzlesTried;
  final int games;

  /// Minutes per area, from the activity log (older saves have none).
  final Map<ActivityArea, double> byArea;

  double get loggedMinutes => byArea.values.fold(0.0, (a, b) => a + b);
  bool get isEmpty =>
      minutes < 0.5 && lessons == 0 && puzzlesTried == 0 && games == 0;
}

/// One day in the recent-sessions list.
class DayLog {
  const DayLog({
    required this.day,
    required this.entries,
    required this.minutes,
    this.note,
  });

  final DateTime day;

  /// Newest first.
  final List<ActivityEntry> entries;

  /// Minutes practised that day (also counts practice from before the log
  /// existed).
  final double minutes;
  final String? note;

  String get key => Progress.dayKey(day);
}

/// A gentle weekly focus: the motif that cost the most games lately, with
/// the puzzle themes that practise it (best first).
class WeeklyFocus {
  const WeeklyFocus({
    required this.motif,
    required this.reason,
    required this.gamesWithIt,
    required this.reviewedGames,
    required this.themes,
  });

  final String motif;

  /// Plain words, lower case: "loose pieces".
  final String reason;
  final int gamesWithIt;
  final int reviewedGames;
  final List<String> themes;
}

/// Plain words and practice themes for each review motif.
const focusReasons = <String, (String, List<String>)>{
  'hanging-piece': ('loose pieces', ['hanging-piece']),
  'fork': ('forks', ['knight-fork', 'double-attack', 'fork']),
  'pin': ('pins', ['pin']),
  'skewer': ('skewers', ['skewer']),
  'back-rank': ('back-rank checkmates', ['back-rank-mate', 'mate-in-one']),
  'missed-mate': ('missed checkmates', ['mate-in-one', 'mate-in-two']),
  'mate': ('checkmate threats', ['mate-in-one', 'mate-in-two']),
  'won-material': (
    'missed chances to win material',
    ['hanging-piece', 'double-attack']
  ),
};

/// Monday 00:00 of the week holding [d].
DateTime weekStartOf(DateTime d) {
  final day = DateTime(d.year, d.month, d.day);
  return day.subtract(Duration(days: day.weekday - 1));
}

DateTime _dayOf(DateTime d) => DateTime(d.year, d.month, d.day);

extension TrainingLog on Progress {
  /// Totals for this week ([weeksAgo] = 0) or an earlier one.
  WeekSummary weekSummary({int weeksAgo = 0}) {
    final ws = weekStartOf(now);
    final start = DateTime(ws.year, ws.month, ws.day - 7 * weeksAgo);
    final end = DateTime(start.year, start.month, start.day + 7);
    bool inWeek(DateTime t) {
      final l = t.toLocal();
      return !l.isBefore(start) && l.isBefore(end);
    }

    var minutes = 0.0;
    for (var i = 0; i < 7; i++) {
      final d = DateTime(start.year, start.month, start.day + i);
      minutes += minutesByDay[Progress.dayKey(d)] ?? 0;
    }
    final lessonIds = <String>{};
    var solved = 0, tried = 0;
    final byArea = <ActivityArea, double>{};
    for (final e in activityLog) {
      if (!inWeek(e.end)) continue;
      byArea[e.area] = (byArea[e.area] ?? 0) + e.minutes;
      if (e.area == ActivityArea.lessons) lessonIds.addAll(e.refs);
      if (e.area == ActivityArea.puzzles) {
        solved += e.good;
        tried += e.items;
      }
    }
    // Lessons finished before the log existed still count by their date.
    for (final entry in lessons.entries) {
      if (inWeek(entry.value.at)) lessonIds.add(entry.key);
    }
    final games = this.games.where((g) => inWeek(g.at)).length;
    return WeekSummary(
      start: start,
      minutes: math.max(minutes, byArea.values.fold(0.0, (a, b) => a + b)),
      lessons: lessonIds.length,
      puzzlesSolved: solved,
      puzzlesTried: tried,
      games: games,
      byArea: byArea,
    );
  }

  /// Days with practice or a note, newest first, over the last [days] days.
  List<DayLog> recentDays({int days = 14}) {
    final today = _dayOf(now);
    final first = DateTime(today.year, today.month, today.day - days + 1);
    final byDay = <String, List<ActivityEntry>>{};
    for (final e in activityLog) {
      final d = _dayOf(e.end.toLocal());
      if (d.isBefore(first) || d.isAfter(today)) continue;
      (byDay[Progress.dayKey(d)] ??= []).add(e);
    }
    final out = <DayLog>[];
    for (var i = 0; i < days; i++) {
      final d = DateTime(today.year, today.month, today.day - i);
      final k = Progress.dayKey(d);
      final entries = (byDay[k] ?? [])
        ..sort((a, b) => b.end.compareTo(a.end));
      final logged = entries.fold(0.0, (a, e) => a + e.minutes);
      final minutes = math.max(minutesByDay[k] ?? 0, logged);
      final note = dayNotes[k];
      final practised = activeDays.contains(k) || entries.isNotEmpty;
      if (!practised && note == null) continue;
      out.add(DayLog(day: d, entries: entries, minutes: minutes, note: note));
    }
    return out;
  }

  /// Every reviewed game, newest first. Reviews saved before the review log
  /// existed are rebuilt from the positions they added to the learner's
  /// mistakes (one review saved them all with the same id prefix).
  List<ReviewNote> reviewedGames() {
    final list = [...reviews];
    final oldest = reviews.isEmpty
        ? null
        : reviews.map((r) => r.at).reduce((a, b) => a.isBefore(b) ? a : b);
    final groups = <String, List<PersonalPuzzle>>{};
    for (final p in personal.values) {
      if (oldest != null && !p.createdAt.isBefore(oldest)) continue;
      final dash = p.id.indexOf('-');
      final key = dash > 0 ? p.id.substring(0, dash) : p.id;
      (groups[key] ??= []).add(p);
    }
    for (final g in groups.values) {
      list.add(ReviewNote(
        at: g.first.createdAt,
        opponent: '',
        result: 0,
        motifs: [for (final p in g) p.motif],
      ));
    }
    list.sort((a, b) => b.at.compareTo(a.at));
    return list;
  }

  /// The motif behind most of this week's reviewed games, or null when fewer
  /// than [minGames] games were reviewed in the last seven days or nothing
  /// clear stands out.
  WeeklyFocus? weeklyFocus({int minGames = 3}) {
    final since = now.subtract(const Duration(days: 7));
    final recent =
        reviewedGames().where((r) => r.at.isAfter(since)).toList();
    if (recent.length < minGames) return null;
    final games = <String, int>{};
    final total = <String, int>{};
    final latest = <String, DateTime>{};
    for (final r in recent) {
      for (final m in r.motifs.toSet()) {
        if (!focusReasons.containsKey(m)) continue;
        games[m] = (games[m] ?? 0) + 1;
        final l = latest[m];
        if (l == null || r.at.isAfter(l)) latest[m] = r.at;
      }
      for (final m in r.motifs) {
        if (focusReasons.containsKey(m)) total[m] = (total[m] ?? 0) + 1;
      }
    }
    if (games.isEmpty) return null;
    final ranked = games.keys.toList()
      ..sort((a, b) {
        final g = games[b]!.compareTo(games[a]!);
        if (g != 0) return g;
        final t = total[b]!.compareTo(total[a]!);
        if (t != 0) return t;
        return latest[b]!.compareTo(latest[a]!);
      });
    final top = ranked.first;
    final (reason, themes) = focusReasons[top]!;
    return WeeklyFocus(
      motif: top,
      reason: reason,
      gamesWithIt: games[top]!,
      reviewedGames: recent.length,
      themes: themes,
    );
  }
}
