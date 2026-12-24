import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../app/app_scope.dart';
import '../app/theme.dart';
import '../progress/progress.dart';
import '../puzzles/puzzle.dart';
import '../ui/widgets.dart';
import 'puzzle_screen.dart';
import 'puzzles_screen.dart';

// Small helpers ----------------------------------------------------------------

const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

/// "12 min", "1 h 5 min", "under a minute".
String formatMinutes(double m) {
  if (m < 0.5) return m <= 0 ? '0 min' : '<1 min';
  final total = m.round();
  if (total < 60) return '$total min';
  final h = total ~/ 60, r = total % 60;
  return r == 0 ? '$h h' : '$h h $r min';
}

/// "Today", "Yesterday" or "Mon 21 Dec".
String dayLabel(DateTime day, DateTime now) {
  // UTC, so a 23-hour day (clocks going forward) still counts as one.
  final today = DateTime.utc(now.year, now.month, now.day);
  final d = DateTime.utc(day.year, day.month, day.day);
  final diff = today.difference(d).inDays;
  if (diff == 0) return 'Today';
  if (diff == 1) return 'Yesterday';
  return '${_weekdays[d.weekday - 1]} ${d.day} ${_months[d.month - 1]}';
}

Color areaColor(Palette p, ActivityArea a) => switch (a) {
  ActivityArea.lessons => p.moss,
  ActivityArea.reviews => p.sky,
  ActivityArea.puzzles => p.amber,
  ActivityArea.games => p.clay,
  ActivityArea.drills => p.inkSoft,
  ActivityArea.other => p.inkFaint,
};

IconData areaIcon(ActivityArea a) => switch (a) {
  ActivityArea.lessons => Icons.auto_stories_rounded,
  ActivityArea.reviews => Icons.autorenew_rounded,
  ActivityArea.puzzles => Icons.extension_rounded,
  ActivityArea.games => Icons.sports_esports_rounded,
  ActivityArea.drills => Icons.visibility_rounded,
  ActivityArea.other => Icons.timer_outlined,
};

String _plural(int n, String one, [String? many]) =>
    '$n ${n == 1 ? one : (many ?? '${one}s')}';

/// One line saying what a week held: "3 lessons · 12 puzzles solved".
String weekLine(WeekSummary w) {
  final parts = <String>[
    if (w.lessons > 0) _plural(w.lessons, 'lesson'),
    if (w.puzzlesSolved > 0) '${_plural(w.puzzlesSolved, 'puzzle')} solved',
    if (w.games > 0) _plural(w.games, 'game'),
  ];
  return parts.join(' · ');
}

Future<void> openTrainingLog(BuildContext context) =>
    Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => const TrainingLogScreen()));

// Progress tab section -----------------------------------------------------------

/// "Your training" on the Progress tab: this week at a glance, opening the
/// full log, plus the weekly focus when there is one.
class TrainingSection extends StatelessWidget {
  const TrainingSection({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final progress = context.app.progress;
    final week = progress.weekSummary();
    final last = progress.weekSummary(weeksAgo: 1);
    final focus = progress.weeklyFocus();
    final compare = _compareLine(week.minutes, last.minutes);
    final line = weekLine(week);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Your training', style: context.text.titleMedium),
        const SizedBox(height: Gap.m),
        Semantics(
          button: true,
          label:
              'Your training log. This week ${formatMinutes(week.minutes)}. '
              '$compare. ${line.isEmpty ? '' : '$line.'}',
          excludeSemantics: true,
          child: Panel(
            onTap: () => openTrainingLog(context),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'THIS WEEK',
                            style: context.text.labelSmall!.copyWith(
                              color: p.moss,
                              letterSpacing: 0.8,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            formatMinutes(week.minutes),
                            style: context.text.headlineMedium,
                          ),
                          Text(compare, style: context.text.bodySmall),
                        ],
                      ),
                    ),
                    Icon(Icons.chevron_right_rounded, color: p.inkFaint),
                  ],
                ),
                if (week.loggedMinutes > 0) ...[
                  const SizedBox(height: Gap.l),
                  AreaSplitBar(byArea: week.byArea, showLegend: false),
                ],
                const SizedBox(height: Gap.m),
                Text(
                  line.isEmpty
                      ? 'Each lesson, puzzle and game is noted here, day by day.'
                      : line,
                  style: line.isEmpty
                      ? context.text.bodySmall
                      : context.text.labelMedium,
                ),
              ],
            ),
          ),
        ),
        if (focus != null) ...[
          const SizedBox(height: Gap.m),
          WeeklyFocusCard(focus: focus),
        ],
      ],
    );
  }
}

String _compareLine(double now, double before) {
  if (before < 0.5) {
    return now < 0.5 ? 'A fresh week' : 'Nothing logged last week';
  }
  if (now > before + 0.5) return 'Up from ${formatMinutes(before)} last week';
  if ((now - before).abs() <= 0.5) return 'Same as last week';
  return '${formatMinutes(before)} last week';
}

// Weekly focus -----------------------------------------------------------------

/// "This week, your games were mostly lost to: loose pieces", with one
/// puzzle theme to practise it.
class WeeklyFocusCard extends StatelessWidget {
  const WeeklyFocusCard({super.key, required this.focus});
  final WeeklyFocus focus;

  /// The first suggested theme the puzzle bank has puzzles for.
  static String? themeFor(WeeklyFocus focus, PuzzleBank? bank) {
    if (bank == null) return null;
    for (final t in focus.themes) {
      if (bank.byPattern(t).isNotEmpty) return t;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final app = context.app;
    final theme = themeFor(focus, app.puzzlesOnDemand);
    final reason = focus.reason[0].toUpperCase() + focus.reason.substring(1);
    final seen =
        'It came up in ${focus.gamesWithIt} of the '
        '${_plural(focus.reviewedGames, 'game')} you reviewed this week.';
    return Panel(
      borderColor: p.amber.withValues(alpha: 0.45),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            container: true,
            label:
                'Weekly focus. This week, your games were mostly lost to: '
                '${focus.reason}. $seen',
            excludeSemantics: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 32,
                      height: 32,
                      decoration: BoxDecoration(
                        color: p.amberSoft,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        Icons.track_changes_rounded,
                        size: 18,
                        color: p.amber,
                      ),
                    ),
                    const SizedBox(width: Gap.m),
                    Text(
                      'WEEKLY FOCUS',
                      style: context.text.labelSmall!.copyWith(
                        color: p.amber,
                        letterSpacing: 0.8,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: Gap.m),
                Text(
                  'This week, your games were mostly lost to:',
                  style: context.text.bodyMedium!.copyWith(color: p.inkSoft),
                ),
                const SizedBox(height: 2),
                Text(reason, style: context.text.headlineSmall),
                const SizedBox(height: Gap.xs),
                Text(seen, style: context.text.bodySmall),
              ],
            ),
          ),
          if (theme != null) ...[
            const SizedBox(height: Gap.l),
            BigButton(
              label: 'Practise ${patternName(theme).toLowerCase()}',
              icon: Icons.extension_rounded,
              outlined: true,
              onPressed: () => _practise(context, theme),
            ),
          ],
        ],
      ),
    );
  }

  void _practise(BuildContext context, String theme) {
    final app = AppScope.read(context);
    final bank = app.puzzlesOnDemand;
    if (bank == null) return;
    final set = themeSet(app.progress, bank, theme);
    if (set.isEmpty) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PuzzleScreen(
          set: PuzzleListSet(patternName(theme), [
            for (final x in set) PuzzleTask.fromPuzzle(x),
          ]),
        ),
      ),
    );
  }
}

// Time split bar ---------------------------------------------------------------

/// A single rounded bar split by area, with an optional legend.
class AreaSplitBar extends StatelessWidget {
  const AreaSplitBar({super.key, required this.byArea, this.showLegend = true});
  final Map<ActivityArea, double> byArea;
  final bool showLegend;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final parts = [
      for (final a in ActivityArea.values)
        if ((byArea[a] ?? 0) > 0) (a, byArea[a]!),
    ];
    final total = parts.fold(0.0, (s, e) => s + e.$2);
    final label = parts
        .map((e) => '${e.$1.label} ${formatMinutes(e.$2)}')
        .join(', ');
    return Semantics(
      label: 'Time by area: $label',
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LayoutBuilder(
            builder: (context, c) {
              const gap = 3.0;
              final usable = c.maxWidth - gap * (parts.length - 1).clamp(0, 9);
              return ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  height: 14,
                  color: p.line,
                  child: Row(
                    children: [
                      for (var i = 0; i < parts.length; i++) ...[
                        if (i > 0) const SizedBox(width: gap),
                        TweenAnimationBuilder<double>(
                          tween: Tween(begin: 0, end: 1),
                          duration: Motion.slow,
                          curve: Motion.curve,
                          builder: (_, t, _) => AnimatedContainer(
                            duration: Motion.slow,
                            curve: Motion.curve,
                            width: total == 0
                                ? 0
                                : (usable * parts[i].$2 / total * t).clamp(
                                    0,
                                    usable,
                                  ),
                            color: areaColor(p, parts[i].$1),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              );
            },
          ),
          if (showLegend) ...[
            const SizedBox(height: Gap.m),
            Wrap(
              spacing: Gap.l,
              runSpacing: Gap.s,
              children: [
                for (final (a, m) in parts)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(
                          color: areaColor(p, a),
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(a.label, style: context.text.labelMedium),
                      const SizedBox(width: 4),
                      Text(
                        formatMinutes(m),
                        style: context.text.labelMedium!.copyWith(
                          color: p.inkFaint,
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

// The full log -------------------------------------------------------------------

class TrainingLogScreen extends StatefulWidget {
  const TrainingLogScreen({super.key});

  @override
  State<TrainingLogScreen> createState() => _TrainingLogScreenState();
}

class _TrainingLogScreenState extends State<TrainingLogScreen> {
  final _note = TextEditingController();
  Timer? _debounce;
  String? _today;
  late Progress _progress;
  bool _saved = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _progress = AppScope.read(context).progress;
    if (_today == null) {
      _today = Progress.dayKey(_progress.now);
      _note.text = _progress.dayNote(_today!) ?? '';
    }
  }

  @override
  void dispose() {
    if (_debounce?.isActive ?? false) {
      _debounce!.cancel();
      final progress = _progress;
      progress.setDayNote(_today!, _note.text);
      // Saving notifies listeners, so wait until the tree is unlocked.
      Future.microtask(progress.save);
    }
    _debounce?.cancel();
    _note.dispose();
    super.dispose();
  }

  void _onNoteChanged(String text) {
    _debounce?.cancel();
    if (_saved) setState(() => _saved = false);
    _debounce = Timer(const Duration(milliseconds: 700), _saveNote);
  }

  Future<void> _saveNote() async {
    final progress = _progress;
    progress.setDayNote(_today!, _note.text);
    await progress.save();
    if (mounted) setState(() => _saved = true);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final progress = context.app.progress;
    final week = progress.weekSummary();
    final last = progress.weekSummary(weeksAgo: 1);
    final focus = progress.weeklyFocus();
    final days = progress.recentDays();
    final pastDays = days.where((d) => d.key != _today).toList();
    final todayLog = days.where((d) => d.key == _today).firstOrNull;
    return Scaffold(
      backgroundColor: p.paper,
      appBar: AppBar(
        title: Text('Your training', style: context.text.headlineSmall),
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(Gap.l, Gap.s, Gap.l, Gap.xxl),
          children: [
            Readable(
              maxWidth: 680,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(Gap.s, 0, Gap.s, Gap.l),
                    child: Text(
                      'A quiet record of your practice. Small, steady sessions add up.',
                      style: context.text.bodyMedium!.copyWith(
                        color: p.inkSoft,
                      ),
                    ),
                  ),
                  _WeekCompare(week: week, last: last),
                  const SizedBox(height: Gap.m),
                  Panel(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Where your time went',
                          style: context.text.titleMedium,
                        ),
                        const SizedBox(height: Gap.xs),
                        Text(
                          'This week, by kind of practice.',
                          style: context.text.bodySmall,
                        ),
                        const SizedBox(height: Gap.l),
                        if (week.loggedMinutes > 0)
                          AreaSplitBar(byArea: week.byArea)
                        else
                          Text(
                            'The split fills in as you practise this week.',
                            style: context.text.bodyMedium!.copyWith(
                              color: p.inkSoft,
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (focus != null) ...[
                    const SizedBox(height: Gap.m),
                    WeeklyFocusCard(focus: focus),
                  ],
                  const SizedBox(height: Gap.xl),
                  Text('Today', style: context.text.titleMedium),
                  const SizedBox(height: Gap.m),
                  _TodayPanel(
                    log: todayLog,
                    controller: _note,
                    onChanged: _onNoteChanged,
                    saved: _saved,
                  ),
                  const SizedBox(height: Gap.xl),
                  Text('Recent days', style: context.text.titleMedium),
                  const SizedBox(height: Gap.m),
                  if (pastDays.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: Gap.s),
                      child: Text(
                        'Earlier days will gather here.',
                        style: context.text.bodyMedium!.copyWith(
                          color: p.inkSoft,
                        ),
                      ),
                    )
                  else ...[
                    for (final d in pastDays)
                      Padding(
                        padding: const EdgeInsets.only(bottom: Gap.m),
                        child: _DayCard(log: d),
                      ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: Gap.s),
                      child: Text(
                        'Showing the last two weeks.',
                        style: context.text.labelSmall,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _WeekCompare extends StatelessWidget {
  const _WeekCompare({required this.week, required this.last});
  final WeekSummary week;
  final WeekSummary last;

  @override
  Widget build(BuildContext context) {
    final stats = [
      _Stat(
        'Minutes',
        week.minutes.round(),
        last.minutes.round(),
        Icons.schedule_rounded,
        context.palette.moss,
      ),
      _Stat(
        'Lessons',
        week.lessons,
        last.lessons,
        Icons.auto_stories_rounded,
        context.palette.moss,
      ),
      _Stat(
        'Puzzles solved',
        week.puzzlesSolved,
        last.puzzlesSolved,
        Icons.extension_rounded,
        context.palette.amber,
      ),
      _Stat(
        'Games played',
        week.games,
        last.games,
        Icons.sports_esports_rounded,
        context.palette.clay,
      ),
    ];
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text('This week', style: context.text.titleMedium),
              ),
              Text('vs last week', style: context.text.labelMedium),
            ],
          ),
          const SizedBox(height: Gap.l),
          LayoutBuilder(
            builder: (context, c) {
              final perRow = c.maxWidth >= 520 ? 4 : 2;
              final w = (c.maxWidth - Gap.m * (perRow - 1)) / perRow;
              return Wrap(
                spacing: Gap.m,
                runSpacing: Gap.m,
                children: [
                  for (final s in stats)
                    SizedBox(width: w, child: _StatTile(s)),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _Stat {
  const _Stat(this.label, this.now, this.before, this.icon, this.color);
  final String label;
  final int now;
  final int before;
  final IconData icon;
  final Color color;
}

class _StatTile extends StatelessWidget {
  const _StatTile(this.s);
  final _Stat s;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final up = s.now > s.before;
    final compare = s.before == 0 && s.now == 0
        ? 'Nothing yet'
        : up
        ? 'Up from ${s.before}'
        : s.now == s.before
        ? 'Same as last week'
        : 'Last week ${s.before}';
    return Semantics(
      label: '${s.label}: ${s.now} this week, ${s.before} last week',
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.all(Gap.m),
        decoration: BoxDecoration(
          color: p.paper,
          borderRadius: BorderRadius.circular(Radii.m),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(s.icon, size: 18, color: s.color),
            const SizedBox(height: Gap.s),
            TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: s.now.toDouble()),
              duration: Motion.slow,
              curve: Motion.curve,
              builder: (_, v, _) =>
                  Text('${v.round()}', style: context.text.headlineMedium),
            ),
            Text(
              s.label,
              style: context.text.bodySmall,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 2),
            Text(
              compare,
              style: context.text.labelSmall!.copyWith(
                color: up ? p.moss : p.inkFaint,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }
}

class _TodayPanel extends StatelessWidget {
  const _TodayPanel({
    required this.log,
    required this.controller,
    required this.onChanged,
    required this.saved,
  });
  final DayLog? log;
  final TextEditingController controller;
  final ValueChanged<String> onChanged;
  final bool saved;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final entries = log?.entries ?? const <ActivityEntry>[];
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (entries.isEmpty && (log?.minutes ?? 0) < 0.5)
            Text(
              'Nothing yet today. Even five minutes counts.',
              style: context.text.bodyMedium!.copyWith(color: p.inkSoft),
            )
          else ...[
            for (final e in entries) _EntryRow(entry: e),
            if (entries.isEmpty) _LegacyRow(minutes: log!.minutes),
          ],
          const SizedBox(height: Gap.m),
          const Divider(),
          const SizedBox(height: Gap.m),
          Row(
            children: [
              Icon(Icons.edit_note_rounded, color: p.inkSoft, size: 22),
              const SizedBox(width: Gap.s),
              Expanded(
                child: Text('A note for today', style: context.text.titleSmall),
              ),
              AnimatedOpacity(
                opacity: saved ? 1 : 0,
                duration: Motion.medium,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.check_rounded, size: 16, color: p.moss),
                    const SizedBox(width: 2),
                    Text(
                      'Saved',
                      style: context.text.labelMedium!.copyWith(color: p.moss),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: Gap.s),
          _NoteField(controller: controller, onChanged: onChanged),
        ],
      ),
    );
  }
}

class _NoteField extends StatelessWidget {
  const _NoteField({
    required this.controller,
    this.onChanged,
    this.autofocus = false,
  });
  final TextEditingController controller;
  final ValueChanged<String>? onChanged;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    OutlineInputBorder border(Color c) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(Radii.m),
      borderSide: BorderSide(color: c, width: 1.5),
    );
    return TextField(
      controller: controller,
      onChanged: onChanged,
      autofocus: autofocus,
      minLines: 2,
      maxLines: 5,
      maxLength: Progress.maxNoteLength,
      textCapitalization: TextCapitalization.sentences,
      style: context.text.bodyMedium,
      decoration: InputDecoration(
        hintText: 'Optional. How practice felt, or one thing to remember.',
        hintStyle: context.text.bodyMedium!.copyWith(color: p.inkFaint),
        filled: true,
        fillColor: p.paper,
        counterStyle: context.text.labelSmall,
        contentPadding: const EdgeInsets.all(Gap.m),
        border: border(p.line),
        enabledBorder: border(p.line),
        focusedBorder: border(p.moss),
      ),
    );
  }
}

class _DayCard extends StatelessWidget {
  const _DayCard({required this.log});
  final DayLog log;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final progress = context.app.progress;
    final label = dayLabel(log.day, progress.now);
    return Panel(
      padding: const EdgeInsets.fromLTRB(Gap.l, Gap.s, Gap.s, Gap.m),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(label, style: context.text.titleMedium),
                ),
              ),
              if (log.minutes >= 0.5)
                Text(
                  formatMinutes(log.minutes),
                  style: context.text.labelMedium,
                ),
              IconButton(
                tooltip: log.note == null
                    ? 'Add a note for $label'
                    : 'Edit the note for $label',
                icon: Icon(Icons.edit_note_rounded, color: p.inkFaint),
                onPressed: () => editDayNote(context, log.key, label),
              ),
            ],
          ),
          for (final e in log.entries) _EntryRow(entry: e),
          if (log.entries.isEmpty && log.minutes >= 0.5)
            _LegacyRow(minutes: log.minutes),
          if (log.note != null) ...[
            const SizedBox(height: Gap.s),
            _NoteQuote(
              text: log.note!,
              onTap: () => editDayNote(context, log.key, label),
            ),
          ],
          if (log.note == null && log.entries.isEmpty && log.minutes < 0.5)
            Padding(
              padding: const EdgeInsets.only(right: Gap.s, bottom: Gap.xs),
              child: Text('No practice logged.', style: context.text.bodySmall),
            ),
        ],
      ),
    );
  }
}

class _NoteQuote extends StatelessWidget {
  const _NoteQuote({required this.text, required this.onTap});
  final String text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.only(right: Gap.s),
      child: Semantics(
        button: true,
        label: 'Your note: $text. Tap to edit.',
        excludeSemantics: true,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(Radii.s),
            onTap: onTap,
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(Gap.m, Gap.s, Gap.m, Gap.s),
              decoration: BoxDecoration(
                color: p.amberSoft.withValues(alpha: 0.5),
                borderRadius: BorderRadius.circular(Radii.s),
                border: Border(left: BorderSide(color: p.amber, width: 3)),
              ),
              child: Text(
                text,
                style: context.text.bodyMedium!.copyWith(
                  fontStyle: FontStyle.italic,
                  color: p.inkSoft,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Edits the note for one day in a bottom sheet.
Future<void> editDayNote(BuildContext context, String day, String label) async {
  final progress = AppScope.read(context).progress;
  final result = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    backgroundColor: context.palette.surface,
    builder: (ctx) => _NoteSheet(
      initial: progress.dayNote(day),
      title:
          'A note for '
          '${label == 'Today' || label == 'Yesterday' ? label.toLowerCase() : label}',
    ),
  );
  if (result == null) return;
  progress.setDayNote(day, result);
  await progress.save();
}

class _NoteSheet extends StatefulWidget {
  const _NoteSheet({required this.initial, required this.title});
  final String? initial;
  final String title;

  @override
  State<_NoteSheet> createState() => _NoteSheetState();
}

class _NoteSheetState extends State<_NoteSheet> {
  late final _controller = TextEditingController(text: widget.initial ?? '');

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
    child: SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.xl),
        child: Readable(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(widget.title, style: context.text.headlineSmall),
              const SizedBox(height: Gap.m),
              _NoteField(controller: _controller, autofocus: true),
              const SizedBox(height: Gap.l),
              BigButton(
                label: 'Save note',
                onPressed: () => Navigator.pop(context, _controller.text),
              ),
              if (widget.initial != null) ...[
                const SizedBox(height: Gap.s),
                Center(
                  child: TextButton(
                    onPressed: () => Navigator.pop(context, ''),
                    child: const Text('Remove note'),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    ),
  );
}

class _EntryRow extends StatelessWidget {
  const _EntryRow({required this.entry});
  final ActivityEntry entry;

  static (String, String) describe(ActivityEntry e) {
    final n = e.items, g = e.good;
    switch (e.area) {
      case ActivityArea.lessons:
        final count = e.refs.length;
        return (e.detail ?? 'Lesson', count > 1 ? '$count lessons' : 'Lesson');
      case ActivityArea.reviews:
        return ('Review', '$g of ${_plural(n, 'idea')} remembered');
      case ActivityArea.puzzles:
        return (
          e.detail ?? 'Puzzles',
          n == 1 ? (g == 1 ? 'Solved' : 'Answer shown') : '$g of $n solved',
        );
      case ActivityArea.games:
        final who = e.detail == null ? 'Game' : 'Game vs ${e.detail}';
        return (
          who,
          n == 1 ? (g == 1 ? 'Won' : 'Played') : '$n games · $g won',
        );
      case ActivityArea.drills:
        return (
          e.detail ?? 'Vision drill',
          '$g right${n > 1 ? ' · ${_plural(n, 'round')}' : ''}',
        );
      case ActivityArea.other:
        return (e.detail ?? 'Practice', '');
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final c = areaColor(p, entry.area);
    final (title, subtitle) = describe(entry);
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: Gap.s),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: c.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(areaIcon(entry.area), color: c, size: 20),
            ),
            const SizedBox(width: Gap.m),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: context.text.titleMedium,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (subtitle.isNotEmpty)
                    Text(subtitle, style: context.text.bodySmall),
                ],
              ),
            ),
            const SizedBox(width: Gap.s),
            Padding(
              padding: const EdgeInsets.only(right: Gap.s),
              child: Text(
                formatMinutes(entry.minutes),
                style: context.text.labelMedium!.copyWith(color: p.inkFaint),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A day from before the log existed: only the minutes are known.
class _LegacyRow extends StatelessWidget {
  const _LegacyRow({required this.minutes});
  final double minutes;

  @override
  Widget build(BuildContext context) => _EntryRow(
    entry: ActivityEntry(
      start: DateTime(2000),
      end: DateTime(2000),
      area: ActivityArea.other,
      minutes: minutes,
    ),
  );
}
