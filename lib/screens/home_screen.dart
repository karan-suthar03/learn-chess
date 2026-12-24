import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../app/app_scope.dart';
import '../app/flows.dart';
import '../app/theme.dart';
import '../board/chess_board.dart';
import '../chess/position.dart';
import '../lessons/model.dart';
import '../progress/progress.dart';
import '../ui/deferred.dart';
import '../ui/widgets.dart';
// The Play and Progress tabs (with the bots, puzzles and drills behind them)
// are downloaded the first time they're opened.
import 'play_screen.dart' deferred as play;
import 'progress_screen.dart' deferred as stats;
import 'settings_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final wide = MediaQuery.sizeOf(context).width > 900;
    final pages = [
      LearnTab(onPlay: () => setState(() => _tab = 1)),
      DeferredWidget(name: 'play', load: play.loadLibrary, builder: () => play.PlayTab()),
      DeferredWidget(name: 'stats', load: stats.loadLibrary, builder: () => stats.ProgressTab()),
    ];
    final destinations = const [
      (Icons.auto_stories_rounded, Icons.auto_stories_outlined, 'Learn'),
      (Icons.sports_esports_rounded, Icons.sports_esports_outlined, 'Play'),
      (Icons.insights_rounded, Icons.insights_outlined, 'Progress'),
    ];
    final body = AnimatedSwitcher(
      duration: Motion.medium,
      child: KeyedSubtree(key: ValueKey(_tab), child: pages[_tab]),
    );
    if (wide) {
      return Scaffold(
        body: Row(
          children: [
            NavigationRail(
              backgroundColor: p.surface,
              selectedIndex: _tab,
              onDestinationSelected: (i) => setState(() => _tab = i),
              labelType: NavigationRailLabelType.all,
              indicatorColor: p.mossSoft,
              leading: const Padding(
                padding: EdgeInsets.symmetric(vertical: Gap.xl),
                child: CoachAvatar(size: 48),
              ),
              trailing: Expanded(
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: Gap.xl),
                    child: IconButton(
                      tooltip: 'Settings',
                      icon: Icon(Icons.settings_outlined, color: p.inkSoft),
                      onPressed: () => openSettings(context),
                    ),
                  ),
                ),
              ),
              destinations: [
                for (final d in destinations)
                  NavigationRailDestination(
                    icon: Icon(d.$2, color: p.inkSoft),
                    selectedIcon: Icon(d.$1, color: p.moss),
                    label: Text(d.$3),
                  ),
              ],
            ),
            VerticalDivider(width: 1, color: p.line),
            Expanded(child: body),
          ],
        ),
      );
    }
    return Scaffold(
      body: body,
      bottomNavigationBar: NavigationBar(
        backgroundColor: p.surface,
        indicatorColor: p.mossSoft,
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: [
          for (final d in destinations)
            NavigationDestination(
              icon: Icon(d.$2, color: p.inkSoft),
              selectedIcon: Icon(d.$1, color: p.moss),
              label: d.$3,
            ),
        ],
      ),
    );
  }
}

/// Fetches the code of every screen that is otherwise downloaded on first
/// use (tests, which can't wait for it inside a fake clock).
Future<void> preloadScreens() => Future.wait([
      loadDeferred('play', play.loadLibrary),
      loadDeferred('stats', stats.loadLibrary),
      Flows.preload(),
    ]);

void openSettings(BuildContext context) => Navigator.of(context)
    .push(MaterialPageRoute(builder: (_) => const SettingsScreen()));

/// The learning path.
class LearnTab extends StatefulWidget {
  const LearnTab({super.key, this.onPlay});

  /// Opens the Play tab, once every lesson and review is done.
  final VoidCallback? onPlay;

  @override
  State<LearnTab> createState() => _LearnTabState();
}

class _LearnTabState extends State<LearnTab> {
  /// Finished stages the learner chose to open again.
  final Set<String> _opened = {};

  /// A stage is folded away once every lesson in it is done.
  bool _folded(Stage stage, Progress progress) =>
      stage.units.expand((u) => u.lessons).every((l) => progress.isDone(l.id));

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final course = app.course;
    final progress = app.progress;
    final next = progress.nextLesson(course);
    final wide = MediaQuery.sizeOf(context).width > 900;
    return SafeArea(
      child: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: Readable(
              maxWidth: 640,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.l, Gap.l, 0),
                child: _TopBar(showSettings: !wide),
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: Readable(
              maxWidth: 640,
              child: Padding(
                padding: const EdgeInsets.all(Gap.l),
                child: _TodayCard(next: next, onPlay: widget.onPlay),
              ),
            ),
          ),
          for (final stage in course.stages) ...[
            SliverToBoxAdapter(
              child: Readable(
                maxWidth: 640,
                child: _StageHeader(
                  stage: stage,
                  folded: _folded(stage, progress) && !_opened.contains(stage.id),
                  onToggle: _folded(stage, progress)
                      ? () => setState(() => _opened.contains(stage.id)
                          ? _opened.remove(stage.id)
                          : _opened.add(stage.id))
                      : null,
                ),
              ),
            ),
            if (!_folded(stage, progress) || _opened.contains(stage.id))
              for (final unit in stage.units)
                SliverToBoxAdapter(
                  child: Readable(maxWidth: 640, child: _UnitPath(unit: unit)),
                ),
          ],
          SliverToBoxAdapter(
            child: Readable(maxWidth: 640, child: _ComingNext()),
          ),
          const SliverToBoxAdapter(child: SizedBox(height: Gap.huge)),
        ],
      ),
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({required this.showSettings});
  final bool showSettings;

  String _greeting(DateTime now) {
    final h = now.hour;
    if (h < 5) return 'Up late';
    if (h < 12) return 'Good morning';
    if (h < 17) return 'Good afternoon';
    return 'Good evening';
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final progress = context.app.progress;
    final streak = progress.streak;
    final goal = progress.settings.dailyMinutes;
    final today = progress.minutesToday;
    return Row(
      children: [
        Expanded(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(_greeting(progress.now),
                maxLines: 1, style: context.text.displaySmall),
          ),
        ),
        const SizedBox(width: Gap.s),
        Semantics(
          label: 'Daily goal: ${today.round()} of $goal minutes',
          child: SizedBox(
            width: 40,
            height: 40,
            child: Stack(
              alignment: Alignment.center,
              children: [
                CircularProgressIndicator(
                  value: (today / goal).clamp(0, 1),
                  strokeWidth: 4,
                  color: p.moss,
                  backgroundColor: p.line,
                  strokeCap: StrokeCap.round,
                ),
                Icon(
                    today >= goal
                        ? Icons.check_rounded
                        : Icons.schedule_rounded,
                    size: 18,
                    color: today >= goal ? p.moss : p.inkFaint),
              ],
            ),
          ),
        ),
        const SizedBox(width: Gap.m),
        Semantics(
          label: streak == 0
              ? 'No streak yet'
              : 'Streak: $streak day${streak == 1 ? '' : 's'}',
          excludeSemantics: true,
          child: Pill('$streak',
              color: streak > 0 ? p.amber : p.inkFaint,
              icon: Icons.local_fire_department_rounded),
        ),
        if (showSettings)
          IconButton(
            tooltip: 'Settings',
            icon: Icon(Icons.settings_outlined, color: p.inkSoft),
            onPressed: () => openSettings(context),
          ),
      ],
    );
  }
}

class _TodayCard extends StatelessWidget {
  const _TodayCard({required this.next, this.onPlay});
  final Lesson? next;
  final VoidCallback? onPlay;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final app = context.app;
    final due = app.progress.dueCount;
    final course = app.course;
    final unit = next == null ? null : course.unitOf(next!);
    return Panel(
      padding: const EdgeInsets.all(Gap.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (unit != null) ...[
                _UnitBadge(icon: unit.icon, done: false, size: 48),
                const SizedBox(width: Gap.m),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                        next == null
                            ? 'Stage complete'
                            : 'Up next · ${unit!.title}',
                        style: context.text.labelMedium),
                    const SizedBox(height: 2),
                    Text(next?.title ?? 'Keep your skills fresh',
                        style: context.text.headlineSmall),
                  ],
                ),
              ),
            ],
          ),
          if (next != null) ...[
            const SizedBox(height: Gap.m),
            Text(next!.goal,
                style: context.text.bodyMedium!.copyWith(color: p.inkSoft)),
          ],
          const SizedBox(height: Gap.l),
          if (due > 0 && next != null) ...[
            Row(
              children: [
                Icon(Icons.replay_rounded, size: 18, color: p.sky),
                const SizedBox(width: Gap.s),
                Expanded(
                  child: Text(
                    'Starts with ${due > 3 ? 3 : due} quick review${due == 1 ? '' : 's'} to keep earlier ideas fresh',
                    style: context.text.bodySmall,
                  ),
                ),
              ],
            ),
            const SizedBox(height: Gap.m),
          ],
          BigButton(
            label: next == null
                ? (due > 0 ? 'Review $due idea${due == 1 ? '' : 's'}' : 'Play a game')
                : 'Continue',
            onPressed: next == null && due == 0
                ? onPlay
                : () => Flows.continuePath(context),
          ),
          if (due > 3) ...[
            const SizedBox(height: Gap.s),
            Center(
              child: TextButton(
                onPressed: () => Flows.startReview(context),
                child: Text('Just review ($due waiting)',
                    style: TextStyle(color: p.sky)),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _StageHeader extends StatelessWidget {
  const _StageHeader({required this.stage, this.folded = false, this.onToggle});
  final Stage stage;
  final bool folded;
  final VoidCallback? onToggle;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final progress = context.app.progress;
    final lessons = stage.units.expand((u) => u.lessons).toList();
    final done = lessons.where((l) => progress.isDone(l.id)).length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.xl, Gap.xl, Gap.s),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('STAGE ${stage.number}',
              style: context.text.labelMedium!.copyWith(color: p.moss)),
          const SizedBox(height: 2),
          Text(stage.title, style: context.text.displaySmall),
          const SizedBox(height: Gap.xs),
          Text(stage.description,
              style: context.text.bodyMedium!.copyWith(color: p.inkSoft)),
          const SizedBox(height: Gap.m),
          Row(
            children: [
              Expanded(child: SoftProgress(value: done / lessons.length, height: 8)),
              const SizedBox(width: Gap.m),
              Text('$done / ${lessons.length}', style: context.text.labelMedium),
            ],
          ),
          if (onToggle != null)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: onToggle,
                icon: Icon(folded ? Icons.expand_more_rounded : Icons.expand_less_rounded),
                label: Text(folded ? 'Finished. Show the lessons again' : 'Hide these lessons'),
              ),
            ),
        ],
      ),
    );
  }
}

class _UnitBadge extends StatelessWidget {
  const _UnitBadge({required this.icon, required this.done, this.size = 44});
  final String icon;
  final bool done;
  final double size;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: done ? p.mossSoft : p.amberSoft,
        borderRadius: BorderRadius.circular(size * 0.3),
      ),
      padding: EdgeInsets.all(size * 0.12),
      child: PieceIcon(Piece(Side.white, PieceType.fromLetter(icon)),
          size: size * 0.76),
    );
  }
}

class _UnitPath extends StatelessWidget {
  const _UnitPath({required this.unit});
  final Unit unit;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final app = context.app;
    final progress = app.progress;
    final done = unit.lessons.where((l) => progress.isDone(l.id)).length;
    final complete = done == unit.lessons.length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Gap.l, Gap.l, Gap.l, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _UnitBadge(icon: unit.icon, done: complete),
              const SizedBox(width: Gap.m),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(unit.title, style: context.text.titleLarge),
                    Text(unit.subtitle, style: context.text.bodySmall),
                  ],
                ),
              ),
              if (complete)
                Icon(Icons.check_circle_rounded, color: p.moss)
              else
                Text('$done/${unit.lessons.length}',
                    style: context.text.labelMedium),
            ],
          ),
          const SizedBox(height: Gap.m),
          // Lesson nodes on a gentle wave.
          LayoutBuilder(builder: (context, c) {
            // How far a node can move before its label meets the edge, and
            // how far the wave goes: 45% of the way for the circle itself.
            final room = math.max(0.0, (c.maxWidth - _LessonNode.width) / 2);
            final amplitude = math.min(
                room, math.max(0.0, (c.maxWidth - _LessonNode.size) / 2) * 0.45);
            return Column(
              children: [
                for (var i = 0; i < unit.lessons.length; i++)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: Gap.s),
                    child: Align(
                      // Align (not Transform) so taps land where the node is drawn.
                      alignment: Alignment(
                          (room == 0 ? 0 : amplitude / room) *
                              [0.0, 0.6, 1.0, 0.6, 0.0, -0.6, -1.0, -0.6][i % 8],
                          0),
                      child: _LessonNode(lesson: unit.lessons[i]),
                    ),
                  ),
              ],
            );
          }),
        ],
      ),
    );
  }
}

class _LessonNode extends StatelessWidget {
  const _LessonNode({required this.lesson});
  final Lesson lesson;

  /// The circle, and the whole node with its label.
  static const double size = 64;
  static const double width = 180;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final app = context.app;
    final progress = app.progress;
    final done = progress.isDone(lesson.id);
    final next = progress.nextLesson(app.course)?.id == lesson.id;
    final unlocked = progress.isUnlocked(app.course, lesson);
    final result = progress.lessons[lesson.id];
    final color = done
        ? p.moss
        : next
            ? p.amber
            : p.line;
    // The icon says where the learner stands; a checkpoint is square with a
    // flag on its corner.
    final icon = done
        ? Icons.check_rounded
        : unlocked
            ? Icons.play_arrow_rounded
            : Icons.lock_rounded;
    final filled = done || next;
    final shape = BorderRadius.circular(lesson.isCheckpoint ? 18 : size / 2);
    return Semantics(
      button: true,
      label:
          '${lesson.title}. ${lesson.isCheckpoint ? 'Checkpoint. ' : ''}${done ? 'Done' : next ? 'Next lesson' : unlocked ? 'Open' : 'Locked'}',
      child: Tappable(
        onTap: () => _openLesson(context, lesson, unlocked),
        builder: (context, hover) => Column(
          children: [
            if (next)
              _Bounce(
                child: Container(
                  margin: const EdgeInsets.only(bottom: Gap.xs),
                  padding: const EdgeInsets.symmetric(
                      horizontal: Gap.m, vertical: 4),
                  decoration: BoxDecoration(
                    color: p.surfaceRaised,
                    borderRadius: BorderRadius.circular(Radii.s),
                    border: Border.all(color: p.line),
                  ),
                  child: Text('START', style: context.text.labelMedium!.copyWith(color: p.amber)),
                ),
              ),
            AnimatedScale(
              scale: hover ? 1.06 : 1,
              duration: Motion.fast,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Container(
                    key: ValueKey('lesson-node-${lesson.id}'),
                    width: size,
                    height: size,
                    decoration: BoxDecoration(
                      color: filled ? color : p.surface,
                      borderRadius: shape,
                      border: filled ? null : Border.all(color: p.line, width: 2),
                      boxShadow: [
                        BoxShadow(
                          color: filled
                              ? Color.lerp(color, Colors.black, 0.25)!
                              : p.line,
                          offset: const Offset(0, 5),
                        ),
                      ],
                    ),
                    child: Icon(icon,
                        size: size * (unlocked ? 0.55 : 0.38),
                        color: filled ? p.paper : p.inkFaint),
                  ),
                  if (lesson.isCheckpoint)
                    Positioned(
                      top: -8,
                      right: -8,
                      child: Container(
                        padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(
                          color: p.surfaceRaised,
                          shape: BoxShape.circle,
                          border: Border.all(
                              color: filled ? color : p.line, width: 2),
                        ),
                        child: Icon(Icons.flag_rounded,
                            size: 16, color: filled ? color : p.inkFaint),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: Gap.s),
            SizedBox(
              width: width,
              child: Text(lesson.title,
                  textAlign: TextAlign.center,
                  style: context.text.labelMedium!.copyWith(
                      color: unlocked ? p.ink : p.inkFaint)),
            ),
            if (result != null) Stars(result.stars, size: 14),
          ],
        ),
      ),
    );
  }

  void _openLesson(BuildContext context, Lesson lesson, bool unlocked) {
    final p = context.palette;
    final progress = context.app.progress;
    final done = progress.isDone(lesson.id);
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: p.surface,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.xl),
          child: Readable(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(lesson.title, style: ctx.text.headlineMedium),
                const SizedBox(height: Gap.s),
                Text(lesson.goal, style: ctx.text.bodyLarge),
                if (lesson.intro != null) ...[
                  const SizedBox(height: Gap.s),
                  Text(lesson.intro!,
                      style: ctx.text.bodyMedium!.copyWith(color: p.inkSoft)),
                ],
                const SizedBox(height: Gap.s),
                Text(
                    '${lesson.stepCount} steps · about ${(lesson.stepCount * 0.5).ceil()} min',
                    style: ctx.text.bodySmall),
                const SizedBox(height: Gap.xl),
                if (unlocked)
                  BigButton(
                    label: done ? 'Practise again' : 'Start',
                    onPressed: () {
                      Navigator.pop(ctx);
                      Flows.startLesson(context, lesson, withWarmup: !done);
                    },
                  )
                else ...[
                  Text(
                    'Finish the lessons before this one to open it. Already know this? You can jump ahead.',
                    style: ctx.text.bodyMedium!.copyWith(color: p.inkSoft),
                  ),
                  const SizedBox(height: Gap.m),
                  BigButton(
                    label: 'Jump ahead',
                    outlined: true,
                    onPressed: () {
                      Navigator.pop(ctx);
                      Flows.startLesson(context, lesson, withWarmup: false);
                    },
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Bounce extends StatefulWidget {
  const _Bounce({required this.child});
  final Widget child;

  @override
  State<_Bounce> createState() => _BounceState();
}

class _BounceState extends State<_Bounce> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 1400))
    ..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.of(context).disableAnimations;
    if (reduce) return widget.child;
    return AnimatedBuilder(
      animation: _c,
      builder: (_, child) => Transform.translate(
        offset: Offset(0, -3 * Curves.easeInOut.transform(_c.value)),
        child: child,
      ),
      child: widget.child,
    );
  }
}

class _ComingNext extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.all(Gap.l),
      child: Panel(
        color: p.paper,
        child: Row(
          children: [
            Icon(Icons.landscape_rounded, color: p.inkFaint, size: 32),
            const SizedBox(width: Gap.m),
            Expanded(
              child: Text(
                'Each stage opens as you finish the one before it. The climb is long, and every step of it counts.',
                style: context.text.bodyMedium!.copyWith(color: p.inkSoft),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

