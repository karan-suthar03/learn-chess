import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../app/app_scope.dart';
import '../app/theme.dart';
import '../board/chess_board.dart';
import '../progress/glicko2.dart';
import '../progress/progress.dart';
import '../puzzles/puzzle.dart';
import '../ui/widgets.dart';
import 'puzzle_screen.dart';

/// Every puzzle in the bank (the bank has no "all" call, so ask for a range
/// wide enough to hold any rating).
List<Puzzle> _allPuzzles(PuzzleBank bank) => bank.inRange(-100000, 100000);

String _puzzles(int n) => n == 1 ? '1 puzzle' : '$n puzzles';

bool _hasPuzzles(PuzzleBank? bank) =>
    bank != null && _allPuzzles(bank).isNotEmpty;

/// Patterns the learner has met in lessons that the bank has puzzles for,
/// weakest memory first.
List<String> practiceThemes(Progress progress, PuzzleBank? bank) {
  if (bank == null) return const [];
  final themes =
      progress.cards.values
          .where((c) => !c.pattern.startsWith('mine-'))
          .where((c) => bank.byPattern(c.pattern).isNotEmpty)
          .toList()
        ..sort(
          (a, b) =>
              progress.retrievability(a).compareTo(progress.retrievability(b)),
        );
  return [for (final c in themes) c.pattern];
}

/// Up to [count] puzzles of one pattern: unseen first, nearest the learner's
/// puzzle rating first.
List<Puzzle> themeSet(
  Progress progress,
  PuzzleBank bank,
  String pattern, {
  int count = 10,
}) {
  final me = progress.puzzleRating.rating;
  int byDistance(Puzzle a, Puzzle b) =>
      (a.rating - me).abs().compareTo((b.rating - me).abs());
  final pool = bank.byPattern(pattern);
  final fresh = pool.where((p) => !progress.hasSeenPuzzle(p.id)).toList()
    ..sort(byDistance);
  final seen = pool.where((p) => progress.hasSeenPuzzle(p.id)).toList()
    ..sort(byDistance);
  return [...fresh, ...seen].take(count).toList();
}

/// The learner's own positions: due ones first, then the newest.
List<PersonalPuzzle> mistakeSet(Progress progress, {int count = 10}) {
  final now = progress.now.toUtc();
  bool due(PersonalPuzzle p) {
    final c = progress.cards['mine-${p.id}'];
    return c == null || !c.card.due.isAfter(now);
  }

  final list = progress.personal.values.toList()
    ..sort((a, b) {
      final d = (due(a) ? 0 : 1) - (due(b) ? 0 : 1);
      return d != 0 ? d : b.createdAt.compareTo(a.createdAt);
    });
  return list.take(count).toList();
}

int dueMistakes(Progress progress) {
  final now = progress.now.toUtc();
  return progress.personal.keys.where((id) {
    final c = progress.cards['mine-$id'];
    return c == null || !c.card.due.isAfter(now);
  }).length;
}

/// Today's puzzle: fixed for the day, chosen from the date among puzzles near
/// the learner's level (unseen ones preferred).
Puzzle? dailyPuzzle(Progress progress, PuzzleBank? bank) {
  if (bank == null) return null;
  final all = _allPuzzles(bank);
  if (all.isEmpty) return null;
  final id = progress.dailyPuzzleId((seed) {
    final r = progress.puzzleRating.rating.round();
    var pool = bank.inRange(r - 200, r + 200);
    if (pool.isEmpty) {
      final p = bank.pick(rating: r, random: math.Random(seed));
      return p?.id;
    }
    final fresh = pool.where((p) => !progress.hasSeenPuzzle(p.id)).toList();
    if (fresh.isNotEmpty) pool = fresh;
    pool.sort((a, b) => a.id.compareTo(b.id));
    return pool[seed % pool.length].id;
  });
  if (id == null) return null;
  for (final p in all) {
    if (p.id == id) return p;
  }
  return null;
}

/// How the learner's puzzle strength is shown: a calm bar by default, the
/// number only when they turned ratings on.
class PuzzleStrength extends StatelessWidget {
  const PuzzleStrength({super.key, required this.progress});
  final Progress progress;

  /// Share of the way from a first puzzle toward master-level puzzles.
  static double fill(Glicko r) =>
      ((r.rating - 200) / 2300).clamp(0.04, 1.0).toDouble();

  @override
  Widget build(BuildContext context) {
    final r = progress.puzzleRating;
    final show = progress.settings.showRating;
    final String label;
    final String detail;
    if (!show) {
      label = 'Getting stronger';
      detail = 'Each puzzle solved without help fills this a little.';
    } else if (!r.isSettled) {
      label = 'Puzzle rating about ${r.rating.round()}';
      detail = 'Still settling. A few more puzzles will steady it.';
    } else {
      label = 'Puzzle rating ${r.rating.round()}';
      final (lo, hi) = r.range;
      detail = 'You solve puzzles at about $lo to $hi.';
    }
    return Semantics(
      label: '$label. $detail',
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: context.text.titleSmall),
          const SizedBox(height: Gap.s),
          SoftProgress(value: fill(r), height: 10),
          const SizedBox(height: Gap.xs),
          Text(detail, style: context.text.bodySmall),
        ],
      ),
    );
  }
}

/// The calm entry card on the Play tab.
class PuzzlesCard extends StatelessWidget {
  const PuzzlesCard({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final app = context.app;
    final dailyReady = _hasPuzzles(app.puzzlesOnDemand) && !app.progress.dailyDoneToday;
    return Semantics(
      button: true,
      label: 'Puzzles. Short positions to sharpen your eye.',
      excludeSemantics: true,
      onTap: () => openPuzzles(context),
      child: Panel(
        onTap: () => openPuzzles(context),
        child: Row(
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: p.amberSoft,
                borderRadius: BorderRadius.circular(18),
              ),
              child: Icon(Icons.extension_rounded, color: p.amber, size: 30),
            ),
            const SizedBox(width: Gap.l),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: Gap.s,
                    runSpacing: Gap.xs,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text('Puzzles', style: context.text.titleLarge),
                      if (dailyReady) Pill('Today\'s puzzle', color: p.amber),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Short positions to sharpen your eye. One idea at a time.',
                    style: context.text.bodySmall,
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded, color: p.inkFaint),
          ],
        ),
      ),
    );
  }
}

Future<void> openPuzzles(BuildContext context) =>
    Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => const PuzzlesScreen()));

Future<void> _solve(BuildContext context, PuzzleSet set) =>
    Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => PuzzleScreen(set: set)));

/// The puzzle hub: rated puzzles, the daily puzzle, themes and the learner's
/// own mistakes.
class PuzzlesScreen extends StatelessWidget {
  const PuzzlesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final app = context.app;
    final progress = app.progress;
    final bank = app.puzzlesOnDemand;
    final hasBank = _hasPuzzles(bank);
    final themes = practiceThemes(progress, bank);
    final daily = hasBank ? dailyPuzzle(progress, bank) : null;
    return Scaffold(
      backgroundColor: p.paper,
      appBar: AppBar(title: Text('Puzzles', style: context.text.headlineSmall)),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(Gap.l, Gap.s, Gap.l, Gap.xxl),
          children: [
            Readable(
              maxWidth: 640,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(Gap.s, 0, Gap.s, Gap.l),
                    child: Text(
                      'Each puzzle is a position with one strong idea. Find it, and it becomes yours.',
                      style: context.text.bodyMedium!.copyWith(
                        color: p.inkSoft,
                      ),
                    ),
                  ),
                  if (hasBank) ...[
                    _RatedCard(progress: progress),
                    const SizedBox(height: Gap.m),
                    if (daily != null) _DailyCard(puzzle: daily),
                  ] else
                    const _OnTheWay(),
                  const SizedBox(height: Gap.xl),
                  _Section(
                    title: 'Practice a theme',
                    child: themes.isEmpty
                        ? _Quiet(
                            hasBank
                                ? 'Themes appear here as you meet them in lessons.'
                                : 'Themes will appear here once puzzles arrive.',
                          )
                        : Column(
                            children: [
                              for (final t in themes)
                                _ThemeTile(pattern: t, bank: bank!),
                            ],
                          ),
                  ),
                  const SizedBox(height: Gap.xl),
                  _Section(
                    title: 'Your mistakes',
                    child: progress.personal.isEmpty
                        ? const _Quiet(
                            'After you review a game, positions to practise from it appear here.',
                          )
                        : _MistakesCard(progress: progress),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.child});
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsets.only(left: Gap.s, bottom: Gap.m),
        child: Semantics(
          header: true,
          child: Text(title, style: context.text.titleMedium),
        ),
      ),
      child,
    ],
  );
}

class _Quiet extends StatelessWidget {
  const _Quiet(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Panel(
    color: context.palette.paper,
    child: SizedBox(
      width: double.infinity,
      child: Text(
        text,
        style: context.text.bodyMedium!.copyWith(
          color: context.palette.inkSoft,
        ),
      ),
    ),
  );
}

class _OnTheWay extends StatelessWidget {
  const _OnTheWay();

  @override
  Widget build(BuildContext context) => Panel(
    child: Row(
      children: [
        const CoachAvatar(),
        const SizedBox(width: Gap.m),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Puzzles are on their way', style: context.text.titleMedium),
              const SizedBox(height: 2),
              Text(
                'Rated and daily puzzles will appear here soon. Your own positions still work below.',
                style: context.text.bodySmall,
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

class _RatedCard extends StatelessWidget {
  const _RatedCard({required this.progress});
  final Progress progress;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Panel(
      borderColor: p.moss.withValues(alpha: 0.5),
      padding: const EdgeInsets.all(Gap.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Rated puzzles', style: context.text.headlineSmall),
          const SizedBox(height: Gap.xs),
          Text(
            'Puzzles chosen for your level, one after another.',
            style: context.text.bodyMedium!.copyWith(color: p.inkSoft),
          ),
          const SizedBox(height: Gap.l),
          PuzzleStrength(progress: progress),
          const SizedBox(height: Gap.l),
          BigButton(
            label: 'Start solving',
            onPressed: () => _solve(context, RatedPuzzleSet()),
          ),
        ],
      ),
    );
  }
}

class _DailyCard extends StatelessWidget {
  const _DailyCard({required this.puzzle});
  final Puzzle puzzle;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final done = context.app.progress.dailyDoneToday;
    final position = puzzle.position;
    void open() => _solve(
      context,
      PuzzleListSet('Daily puzzle', [
        PuzzleTask.fromPuzzle(puzzle),
      ], isDaily: true),
    );
    return Semantics(
      button: true,
      label: done
          ? 'Daily puzzle. Done for today.'
          : 'Daily puzzle. ${position.turn.name} to move.',
      excludeSemantics: true,
      onTap: open,
      child: Panel(
        onTap: open,
        child: Row(
          children: [
            SizedBox(
              width: 72,
              height: 72,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(Radii.s),
                child: IgnorePointer(
                  child: ChessBoard(
                    position: position,
                    orientation: position.turn,
                    interactive: false,
                    showCoordinates: false,
                    animateLastMove: false,
                  ),
                ),
              ),
            ),
            const SizedBox(width: Gap.l),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Daily puzzle', style: context.text.titleLarge),
                  const SizedBox(height: 2),
                  Text(
                    done
                        ? 'Done for today. A new one comes tomorrow.'
                        : '${position.turn.name} to move. A new one every day.',
                    style: context.text.bodySmall,
                  ),
                ],
              ),
            ),
            AnimatedSwitcher(
              duration: Motion.medium,
              child: done
                  ? Icon(
                      Icons.check_circle_rounded,
                      key: const ValueKey('done'),
                      color: p.moss,
                    )
                  : Icon(
                      Icons.chevron_right_rounded,
                      key: const ValueKey('go'),
                      color: p.inkFaint,
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ThemeTile extends StatelessWidget {
  const _ThemeTile({required this.pattern, required this.bank});
  final String pattern;
  final PuzzleBank bank;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final progress = context.app.progress;
    final card = progress.cards[pattern];
    final fading = card != null && progress.retrievability(card) < 0.8;
    final count = math.min(10, bank.byPattern(pattern).length);
    final name = patternName(pattern);
    final kind = puzzleKind(name);
    void open() {
      final set = themeSet(progress, bank, pattern);
      if (set.isEmpty) return;
      _solve(
        context,
        PuzzleListSet(name, [for (final x in set) PuzzleTask.fromPuzzle(x)]),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: Gap.s),
      child: Semantics(
        button: true,
        label:
            '$name. ${_puzzles(count)}.${fading ? ' Ready for a refresh.' : ''}',
        excludeSemantics: true,
        onTap: open,
        child: Panel(
          padding: const EdgeInsets.symmetric(
            horizontal: Gap.l,
            vertical: Gap.m + 2,
          ),
          onTap: open,
          child: Row(
            children: [
              Icon(kind.icon, color: kind.color(p), size: 24),
              const SizedBox(width: Gap.m),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name, style: context.text.titleMedium),
                    Text(_puzzles(count), style: context.text.bodySmall),
                  ],
                ),
              ),
              if (fading) ...[
                Pill('Refresh', color: p.sky),
                const SizedBox(width: Gap.s),
              ],
              Icon(Icons.chevron_right_rounded, color: p.inkFaint),
            ],
          ),
        ),
      ),
    );
  }
}

class _MistakesCard extends StatelessWidget {
  const _MistakesCard({required this.progress});
  final Progress progress;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final total = progress.personal.length;
    final due = dueMistakes(progress);
    final text = due > 0
        ? '$due of $total ready to practise again.'
        : total == 1
        ? 'Practised for now. It comes back when it\'s time.'
        : 'All $total practised for now. They come back when it\'s time.';
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.history_edu_rounded, color: p.clay),
              const SizedBox(width: Gap.m),
              Expanded(
                child: Text(
                  'Positions from your games',
                  style: context.text.titleMedium,
                ),
              ),
            ],
          ),
          const SizedBox(height: Gap.xs),
          Text(text, style: context.text.bodySmall),
          const SizedBox(height: Gap.l),
          BigButton(
            label: 'Practise them',
            outlined: true,
            onPressed: () {
              final list = mistakeSet(progress);
              _solve(
                context,
                PuzzleListSet('Your mistakes', [
                  for (final x in list) PuzzleTask.personal(x),
                ], rated: false),
              );
            },
          ),
        ],
      ),
    );
  }
}
