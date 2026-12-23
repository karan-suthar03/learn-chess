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

  /// Switches to a tab (0 Learn, 1 Play, 2 Progress) from inside the home screen.
  static void goToTab(BuildContext context, int tab) =>
      context.findAncestorStateOfType<_HomeScreenState>()?._go(tab);

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _tab = 0;

  void _go(int tab) => setState(() => _tab = tab);

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final wide = MediaQuery.sizeOf(context).width > 900;
    final pages = [
      const LearnTab(),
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
  const LearnTab({super.key});

  @override
  State<LearnTab> createState() => _LearnTabState();
}

class _LearnTabState extends State<LearnTab> {
  /// Folded stages (finished or skipped) the learner chose to open again.
  final Set<String> _opened = {};

  /// Every lesson in it is done or was skipped (the learner started later).
  bool _settled(Iterable<Lesson> lessons, Progress progress, Course course) =>
      lessons.every((l) => progress.isDone(l.id) || progress.isSkipped(course, l));

  bool _allSkipped(Iterable<Lesson> lessons, Progress progress, Course course) =>
      lessons.every((l) => progress.isSkipped(course, l));

  void _toggle(String id) =>
      setState(() => _opened.contains(id) ? _opened.remove(id) : _opened.add(id));

  /// The stages and units of the path, as slivers.
  List<Widget> _path(BuildContext context, double maxWidth) {
    final app = context.app;
    final course = app.course;
    final progress = app.progress;
    Widget box(Widget child) => SliverToBoxAdapter(child: Readable(maxWidth: maxWidth, child: child));
    final out = <Widget>[];
    for (final stage in course.stages) {
      final lessons = stage.units.expand((u) => u.lessons);
      final settled = _settled(lessons, progress, course);
      final skipped = _allSkipped(lessons, progress, course);
      final open = !settled || _opened.contains(stage.id);
      out.add(box(_StageHeader(
        stage: stage,
        folded: settled && !_opened.contains(stage.id),
        skipped: skipped,
        onToggle: settled ? () => _toggle(stage.id) : null,
      )));
      if (!open) continue;
      // Units the learner skipped at the start sit behind one row, so the
      // lesson to do next isn't pushed down the screen.
      final skippedUnits = [
        for (final u in stage.units)
          if (_allSkipped(u.lessons, progress, course)) u
      ];
      final showSkipped = _opened.contains('${stage.id}/skipped') || skipped;
      if (skippedUnits.isNotEmpty && !skipped) {
        out.add(box(_SkippedRow(
          lessons: skippedUnits.fold(0, (n, u) => n + u.lessons.length),
          open: showSkipped,
          onToggle: () => _toggle('${stage.id}/skipped'),
        )));
      }
      for (final unit in stage.units) {
        if (skippedUnits.contains(unit) && !showSkipped) continue;
        out.add(box(_UnitPath(unit: unit)));
      }
    }
    out.add(box(_ComingNext()));
    out.add(const SliverToBoxAdapter(child: SizedBox(height: Gap.huge)));
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final progress = app.progress;
    final next = progress.nextLesson(app.course);
    final screenWide = MediaQuery.sizeOf(context).width > 900;
    return SafeArea(
      child: LayoutBuilder(builder: (context, c) {
        // Wide windows: the path in the middle, today's plan beside it.
        if (c.maxWidth >= 1000) {
          final side = c.maxWidth >= 1500 ? 440.0 : 380.0;
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: CustomScrollView(
                  slivers: [
                    const SliverToBoxAdapter(child: SizedBox(height: Gap.l)),
                    ..._path(context, 720),
                  ],
                ),
              ),
              Container(
                width: side,
                decoration: BoxDecoration(
                  border: Border(left: BorderSide(color: context.palette.line)),
                ),
                child: ListView(
                  padding: const EdgeInsets.all(Gap.xl),
                  children: [
                    const _TopBar(showSettings: false),
                    const SizedBox(height: Gap.l),
                    _TodayCard(next: next),
                    const SizedBox(height: Gap.l),
                    const _GoalCard(),
                    const SizedBox(height: Gap.l),
                    const _PracticeCard(),
                  ],
                ),
              ),
            ],
          );
        }
        return CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: Readable(
                maxWidth: 640,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.l, Gap.l, 0),
                  child: _TopBar(showSettings: !screenWide),
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: Readable(
                maxWidth: 640,
                child: Padding(
                  padding: const EdgeInsets.all(Gap.l),
                  child: _TodayCard(next: next),
                ),
              ),
            ),
            ..._path(context, 640),
          ],
        );
      }),
    );
  }
}

/// Stands for the units the learner skipped by starting further on.
class _SkippedRow extends StatelessWidget {
  const _SkippedRow({required this.lessons, required this.open, required this.onToggle});
  final int lessons;
  final bool open;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Gap.l, Gap.s, Gap.l, 0),
      child: Panel(
        key: const Key('home-skipped'),
        color: p.paper,
        onTap: onToggle,
        child: Row(
          children: [
            Icon(Icons.fast_forward_rounded, color: p.inkFaint),
            const SizedBox(width: Gap.m),
            Expanded(
              child: Text(
                'You started further on, so $lessons earlier lessons are skipped. They stay open if you want them.',
                style: context.text.bodyMedium!.copyWith(color: p.inkSoft),
              ),
            ),
            const SizedBox(width: Gap.s),
            Text(open ? 'Hide' : 'Show', style: context.text.labelMedium!.copyWith(color: p.moss)),
          ],
        ),
      ),
    );
  }
}

/// Today's goal, the streak and the reviews waiting (wide screens).
class _GoalCard extends StatelessWidget {
  const _GoalCard();

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final progress = context.app.progress;
    final goal = progress.settings.dailyMinutes;
    final today = progress.minutesToday;
    final due = progress.dueCount;
    final streak = progress.streak;
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Today', style: context.text.labelMedium),
          const SizedBox(height: Gap.s),
          Row(
            children: [
              Expanded(child: SoftProgress(value: (today / goal).clamp(0, 1).toDouble(), height: 10)),
              const SizedBox(width: Gap.m),
              Text('${today.round()} of $goal min', style: context.text.titleSmall),
            ],
          ),
          const SizedBox(height: Gap.m),
          Row(
            children: [
              Icon(Icons.local_fire_department_rounded, size: 20, color: streak > 0 ? p.amber : p.inkFaint),
              const SizedBox(width: Gap.s),
              Expanded(
                child: Text(
                  streak == 0 ? 'Practise today to start a streak' : '$streak day streak',
                  style: context.text.bodyMedium,
                ),
              ),
            ],
          ),
          if (due > 0) ...[
            const SizedBox(height: Gap.m),
            Row(
              children: [
                Icon(Icons.replay_rounded, size: 20, color: p.sky),
                const SizedBox(width: Gap.s),
                Expanded(
                  child: Text('$due idea${due == 1 ? '' : 's'} ready to review',
                      style: context.text.bodyMedium),
                ),
                TextButton(
                  onPressed: () => Flows.startReview(context),
                  child: Text('Review', style: TextStyle(color: p.sky)),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// Ways to practise beside the path (wide screens).
class _PracticeCard extends StatelessWidget {
  const _PracticeCard();

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    Widget row(IconData icon, String title, String sub, int tab) => ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(icon, color: p.moss),
          title: Text(title, style: context.text.titleMedium),
          subtitle: Text(sub, style: context.text.bodySmall),
          trailing: Icon(Icons.chevron_right_rounded, color: p.inkFaint),
          onTap: () => HomeScreen.goToTab(context, tab),
        );
    return Panel(
      padding: const EdgeInsets.symmetric(horizontal: Gap.l, vertical: Gap.s),
      child: Material(
        type: MaterialType.transparency,
        child: Column(
        children: [
          row(Icons.sports_esports_outlined, 'Play a game', 'Against a coach who matches your level', 1),
          row(Icons.extension_outlined, 'Puzzles', 'Today\'s puzzle and practice sets', 1),
          row(Icons.insights_outlined, 'Your progress', 'Ratings, reviews and your training log', 2),
        ],
        ),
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
        Pill(streak == 0 ? 'Start a streak' : '$streak',
            color: streak > 0 ? p.amber : p.inkFaint,
            icon: Icons.local_fire_department_rounded),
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
  const _TodayCard({required this.next});
  final Lesson? next;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final app = context.app;
    final due = app.progress.dueCount;
    final course = app.course;
    final unit = next == null ? null : course.unitOf(next!);
    final fresh = app.progress.freshStart;
    return Panel(
      borderColor: fresh ? p.moss : null,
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
                            : '${fresh ? 'Start here' : 'Up next'} · ${unit!.title}',
                        style: context.text.labelMedium!.copyWith(color: fresh ? p.moss : null)),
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
            key: const Key('home-start'),
            label: next == null
                ? (due > 0 ? 'Review $due ideas' : 'Play a game')
                : fresh
                    ? 'Start lesson'
                    : 'Continue',
            onPressed: () => Flows.continuePath(context),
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
  const _StageHeader({required this.stage, this.folded = false, this.skipped = false, this.onToggle});
  final Stage stage;
  final bool folded;
  final bool skipped;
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
                label: Text(folded
                    ? (skipped ? 'Skipped, you know this. Show the lessons' : 'Finished. Show the lessons again')
                    : 'Hide these lessons'),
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
            const node = 64.0;
            final amplitude = (c.maxWidth - node) / 2 * 0.45;
            return SizedBox(
              width: c.maxWidth,
              child: Column(
              children: [
                for (var i = 0; i < unit.lessons.length; i++)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: Gap.s),
                    child: Transform.translate(
                      offset: Offset(
                          amplitude *
                              [0.0, 0.6, 1.0, 0.6, 0.0, -0.6, -1.0, -0.6][i % 8],
                          0),
                      child: _LessonNode(lesson: unit.lessons[i], size: node),
                    ),
                  ),
              ],
              ),
            );
          }),
        ],
      ),
    );
  }
}

class _LessonNode extends StatelessWidget {
  const _LessonNode({required this.lesson, required this.size});
  final Lesson lesson;
  final double size;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final app = context.app;
    final progress = app.progress;
    final done = progress.isDone(lesson.id);
    final next = progress.nextLesson(app.course)?.id == lesson.id;
    final unlocked = progress.isUnlocked(app.course, lesson);
    final skipped = progress.isSkipped(app.course, lesson);
    final result = progress.lessons[lesson.id];
    final color = done
        ? p.moss
        : next
            ? p.amber
            : p.line;
    final icon = lesson.isCheckpoint
        ? Icons.flag_rounded
        : done
            ? Icons.check_rounded
            : next
                ? Icons.play_arrow_rounded
                : skipped
                    ? Icons.fast_forward_rounded
                    : Icons.lock_outline_rounded;
    return Semantics(
      button: true,
      label:
          '${lesson.title}. ${done ? 'Done' : next ? 'Next lesson' : skipped ? 'Skipped, open' : unlocked ? 'Open' : 'Locked'}',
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
              child: Container(
              width: size,
              height: size,
              decoration: BoxDecoration(
                color: done || next ? color : p.surface,
                shape: BoxShape.circle,
                border: Border.all(
                    color: done || next ? Colors.transparent : p.line,
                    width: 2),
                boxShadow: [
                  BoxShadow(
                    color: done || next
                        ? Color.lerp(color, Colors.black, 0.25)!
                        : p.line,
                    offset: const Offset(0, 5),
                  ),
                ],
              ),
              child: Icon(icon,
                  size: size * 0.45,
                  color: done || next ? p.paper : p.inkFaint),
            ),
            ),
            const SizedBox(height: Gap.s),
            SizedBox(
              width: 180,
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
      builder: (ctx) => SafeArea(
        child: Padding(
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

