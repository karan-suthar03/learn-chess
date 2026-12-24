import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../app/app_scope.dart';
import '../app/flows.dart';
import '../app/theme.dart';
import '../progress/progress.dart';
import '../ui/widgets.dart';
import 'training_log_screen.dart';

/// Progress shown as skills and habits; the rating stays hidden until it has
/// settled and the learner asks for it.
class ProgressTab extends StatelessWidget {
  const ProgressTab({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final app = context.app;
    final progress = app.progress;
    final lessonsDone = progress.lessons.length;
    final totalLessons = app.course.lessons.length;
    final ideas = progress.cards.keys.where((k) => !k.startsWith('mine-')).length;
    final strong = progress.strongPatterns;
    final dropped = progress.droppedPerGame();
    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(Gap.l),
        children: [
          Readable(
            maxWidth: 640,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(Gap.s, Gap.s, Gap.s, Gap.l),
                  child: Text('Your progress', style: context.text.displaySmall),
                ),
                Row(
                  children: [
                    Expanded(
                      child: _BigStat(
                        value: '${progress.streak}',
                        label: 'day streak',
                        icon: Icons.local_fire_department_rounded,
                        color: p.amber,
                      ),
                    ),
                    const SizedBox(width: Gap.m),
                    Expanded(
                      child: _BigStat(
                        value: '$lessonsDone/$totalLessons',
                        label: 'lessons',
                        icon: Icons.auto_stories_rounded,
                        color: p.moss,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: Gap.m),
                _Calendar(progress: progress),
                const SizedBox(height: Gap.xl),
                const TrainingSection(),
                const SizedBox(height: Gap.xl),
                Text('What you know', style: context.text.titleMedium),
                const SizedBox(height: Gap.m),
                Panel(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text('$ideas ideas learned',
                                style: context.text.headlineSmall),
                          ),
                          Pill('$strong solid', color: p.moss),
                        ],
                      ),
                      const SizedBox(height: Gap.s),
                      SoftProgress(value: ideas == 0 ? 0 : strong / ideas, height: 10),
                      const SizedBox(height: Gap.m),
                      Text(
                        'An idea becomes solid once you\'ve remembered it across days. Reviews bring each one back just before it fades.',
                        style: context.text.bodySmall,
                      ),
                      if (progress.dueCount > 0) ...[
                        const SizedBox(height: Gap.l),
                        BigButton(
                          label: 'Review ${progress.dueCount} now',
                          color: p.sky,
                          onPressed: () => Flows.startReview(context),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: Gap.xl),
                Text('Your games', style: context.text.titleMedium),
                const SizedBox(height: Gap.m),
                Panel(
                  child: progress.games.isEmpty
                      ? Text(
                          'Play a game in the Play tab. Your coach will track how safely you play.',
                          style: context.text.bodyMedium!.copyWith(color: p.inkSoft))
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              dropped == null
                                  ? ''
                                  : dropped < 0.5
                                      ? 'You keep your pieces safe.'
                                      : 'About ${dropped.toStringAsFixed(1)} risky moves per game',
                              style: context.text.headlineSmall,
                            ),
                            const SizedBox(height: Gap.xs),
                            Text(
                              'Moves the coach flagged as leaving a piece loose, over your last ${math.min(10, progress.games.length)} games. Watch it go down.',
                              style: context.text.bodySmall,
                            ),
                            const SizedBox(height: Gap.l),
                            _DroppedChart(games: progress.games.take(12).toList().reversed.toList()),
                            const SizedBox(height: Gap.m),
                            Text(
                              '${progress.games.length} games · ${progress.games.where((g) => g.result == 1).length} wins',
                              style: context.text.labelMedium,
                            ),
                          ],
                        ),
                ),
                const SizedBox(height: Gap.xl),
                _RatingCard(progress: progress),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _BigStat extends StatelessWidget {
  const _BigStat(
      {required this.value,
      required this.label,
      required this.icon,
      required this.color});
  final String value;
  final String label;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) => Panel(
        child: Row(
          children: [
            Icon(icon, color: color, size: 32),
            const SizedBox(width: Gap.m),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(value, style: context.text.headlineMedium),
                  ),
                  Text(label, style: context.text.bodySmall),
                ],
              ),
            ),
          ],
        ),
      );
}

class _Calendar extends StatelessWidget {
  const _Calendar({required this.progress});
  final Progress progress;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final today = DateTime(progress.now.year, progress.now.month, progress.now.day);
    const weeks = 5;
    // Calendar days, not 24-hour steps, which slip when the clocks change.
    final start = DateTime(today.year, today.month,
        today.day - (today.weekday - 1 + 7 * (weeks - 1)));
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Last five weeks', style: context.text.labelMedium),
          const SizedBox(height: Gap.m),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              for (final d in const ['M', 'T', 'W', 'T', 'F', 'S', 'S'])
                SizedBox(
                    width: 32,
                    child: Text(d,
                        textAlign: TextAlign.center,
                        style: context.text.labelSmall)),
            ],
          ),
          const SizedBox(height: Gap.s),
          for (var w = 0; w < weeks; w++)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  for (var d = 0; d < 7; d++)
                    Builder(builder: (_) {
                      final day = DateTime(start.year, start.month, start.day + w * 7 + d);
                      final active = progress.activeDays.contains(Progress.dayKey(day));
                      final future = day.isAfter(today);
                      final isToday = day == today;
                      return Container(
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(
                          color: active
                              ? p.moss
                              : future
                                  ? Colors.transparent
                                  : p.line.withValues(alpha: 0.6),
                          borderRadius: BorderRadius.circular(10),
                          border: isToday ? Border.all(color: p.amber, width: 2) : null,
                        ),
                        child: active
                            ? Icon(Icons.check_rounded, size: 16, color: p.paper)
                            : null,
                      );
                    }),
                ],
              ),
            ),
          const SizedBox(height: Gap.xs),
          Text('Missing a day now and then is fine. Your streak forgives the odd gap.',
              style: context.text.bodySmall),
        ],
      ),
    );
  }
}

class _DroppedChart extends StatelessWidget {
  const _DroppedChart({required this.games});
  final List<GameRecord> games;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final maxV = math.max(3, games.map((g) => g.piecesDropped).fold(0, math.max));
    return SizedBox(
      height: 80,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (final g in games)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3),
                child: Tooltip(
                  message: '${g.piecesDropped} vs ${g.botName}',
                  child: Container(
                    height: 8 + 72 * g.piecesDropped / maxV,
                    decoration: BoxDecoration(
                      color: g.piecesDropped == 0 ? p.moss : p.amber.withValues(alpha: 0.75),
                      borderRadius: BorderRadius.circular(6),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _RatingCard extends StatelessWidget {
  const _RatingCard({required this.progress});
  final Progress progress;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final r = progress.gameRating;
    final show = progress.settings.showRating;
    String text;
    if (!show) {
      text = 'Your rating is hidden, so you can focus on the game. You can turn it on in Settings.';
    } else if (!r.isSettled) {
      final gamesNeeded = math.max(1, ((r.rd - 110) / 18).ceil());
      text = 'Play about $gamesNeeded more game${gamesNeeded == 1 ? '' : 's'} and your rating will settle enough to show.';
    } else {
      final (lo, hi) = r.range;
      text = 'Against the computer players, you\'re playing at about $lo to $hi.';
    }
    return Panel(
      color: p.paper,
      child: Row(
        children: [
          Icon(show ? Icons.speed_rounded : Icons.visibility_off_outlined, color: p.inkFaint),
          const SizedBox(width: Gap.m),
          Expanded(child: Text(text, style: context.text.bodyMedium!.copyWith(color: p.inkSoft))),
        ],
      ),
    );
  }
}
