import 'package:material_ui/material_ui.dart';

import '../app/theme.dart';
import '../chess/position.dart';
import '../lessons/model.dart';

/// The kinds of task the app sets. Each has its own colour, icon and two-word
/// label, the same on every screen, so the learner can tell what to do
/// without reading the prompt.
enum TaskKind {
  learn('Take a look', Icons.menu_book_rounded),
  collect('Collect stars', Icons.star_rounded),
  capture('Capture all', Icons.gps_fixed_rounded),
  move('Best move', Icons.open_with_rounded),
  mate('Checkmate', Icons.emoji_events_rounded),
  tap('Tap a square', Icons.touch_app_rounded),
  tapAll('Tap them all', Icons.touch_app_rounded),
  quiz('Pick an answer', Icons.help_rounded),
  playout('Play it out', Icons.sports_esports_rounded),
  promote('Make a queen', Icons.keyboard_double_arrow_up_rounded),
  hold('Hold the draw', Icons.shield_rounded),
  guess('Guess the move', Icons.psychology_rounded);

  const TaskKind(this.label, this.icon);
  final String label;
  final IconData icon;

  Color color(Palette p) => switch (this) {
        learn => p.inkSoft,
        collect => p.amber,
        capture => p.clay,
        move || mate => p.moss,
        tap || tapAll => p.sky,
        quiz => p.plum,
        playout || promote || hold => p.teal,
        guess => p.rose,
      };

  /// The kind of task a lesson exercise sets. It never says more than the
  /// prompt does: a hidden mate stays "Best move".
  static TaskKind of(Exercise e) => switch (e.type) {
        ExerciseType.show => learn,
        ExerciseType.collect => collect,
        ExerciseType.capture => capture,
        ExerciseType.findMove =>
          // "Stop the mate" also says mate, so the goal has to be mate too.
          e.goal == 'mate' &&
                  RegExp(r'\b(check)?mates?\b', caseSensitive: false)
                      .hasMatch(e.prompt)
              ? mate
              : move,
        ExerciseType.quiz => quiz,
        ExerciseType.tapSquare => e.goal == 'all' ? tapAll : tap,
        ExerciseType.playout => switch (e.goal) {
            'promote' => promote,
            'draw' => hold,
            'mate' => mate,
            _ => playout,
          },
        ExerciseType.guessMove => guess,
      };
}

/// A coloured strip naming the task: icon, label and, on the right, live
/// progress ([trailing], such as [TaskCount] or [SideToMove]).
class TaskBanner extends StatelessWidget {
  const TaskBanner(this.kind, {super.key, this.label, this.trailing});
  final TaskKind kind;

  /// Replaces the kind's own label.
  final String? label;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final c = kind.color(p);
    return AnimatedContainer(
      duration: Motion.medium,
      padding: const EdgeInsets.all(Gap.s),
      decoration: BoxDecoration(
        color: Color.alphaBlend(c.withValues(alpha: 0.14), p.paper),
        borderRadius: BorderRadius.circular(Radii.m),
      ),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: c,
              borderRadius: BorderRadius.circular(Radii.s),
            ),
            child: Icon(kind.icon, color: p.surface, size: 22),
          ),
          const SizedBox(width: Gap.m),
          Expanded(
            child: Text(label ?? kind.label,
                style: context.text.titleLarge!
                    .copyWith(color: Color.lerp(c, p.ink, 0.35))),
          ),
          if (trailing != null) ...[
            const SizedBox(width: Gap.s),
            trailing!,
            const SizedBox(width: Gap.xs),
          ],
        ],
      ),
    );
  }
}

/// Progress through things to collect, capture or tap: one icon each,
/// filled as they are done (a plain count when there are many).
class TaskCount extends StatelessWidget {
  const TaskCount(this.kind,
      {super.key, required this.done, required this.total});
  final TaskKind kind;
  final int done;
  final int total;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final c = kind.color(p);
    final icon = kind == TaskKind.collect
        ? Icons.star_rounded
        : Icons.check_circle_rounded;
    final empty = kind == TaskKind.collect
        ? Icons.star_outline_rounded
        : Icons.circle_outlined;
    return Semantics(
      label: '$done of $total',
      excludeSemantics: true,
      child: total > 5
          ? Text('$done/$total',
              style: context.text.titleMedium!.copyWith(color: c))
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < total; i++)
                  Icon(i < done ? icon : empty, size: 22, color: c),
              ],
            ),
    );
  }
}

/// Which side the learner moves, as a disc in that side's colour.
class SideToMove extends StatelessWidget {
  const SideToMove(this.side, {super.key});
  final Side side;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final white = side == Side.white;
    return Semantics(
      label: 'You play ${white ? 'White' : 'Black'}',
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 18,
            height: 18,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: white ? Colors.white : const Color(0xFF2A2823),
              border: Border.all(color: p.inkFaint, width: 1.5),
            ),
          ),
          const SizedBox(width: Gap.xs + 2),
          Text(white ? 'White' : 'Black', style: context.text.labelMedium),
        ],
      ),
    );
  }
}

/// A border in the task's colour around the board. It takes [width] on each
/// side, inside the space the board is given.
class TaskFrame extends StatelessWidget {
  const TaskFrame(this.kind, {super.key, required this.child});
  final TaskKind kind;
  final Widget child;
  static const double width = 5;

  @override
  Widget build(BuildContext context) => AnimatedContainer(
        duration: Motion.medium,
        padding: const EdgeInsets.all(width),
        decoration: BoxDecoration(
          color: kind.color(context.palette),
          borderRadius: BorderRadius.circular(Radii.s + width),
        ),
        child: child,
      );
}
