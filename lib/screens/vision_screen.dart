import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/app_scope.dart';
import '../app/theme.dart';
import '../board/chess_board.dart';
import '../chess/position.dart';
import '../progress/progress.dart';
import '../ui/task_look.dart';
import '../ui/widgets.dart';

// Drill logic (plain functions, tested directly) ------------------------------

/// The three one-minute board vision drills.
enum VisionDrill {
  squareColour(
    'colour',
    'Square colour',
    'A square name appears. Is that square light or dark?',
    TaskKind.quiz,
    'Light or dark?',
  ),
  nameSquare(
    'name',
    'Name the square',
    'A square lights up on a board with no letters or numbers. Pick its name.',
    TaskKind.guess,
    'Which square?',
  ),
  knightRoute(
    'knight',
    'Knight route',
    'How many knight moves does it take to reach the star?',
    TaskKind.collect,
    'Moves to the star?',
  );

  const VisionDrill(this.id, this.title, this.blurb, this.look, this.ask);

  /// Saved in progress; never change.
  final String id;
  final String title;
  final String blurb;

  /// The drill's colour and icon, from its menu tile through to the drill.
  final TaskKind look;

  /// The question, short enough for the banner.
  final String ask;
}

/// a1 is dark, h1 is light.
bool isLightSquare(int sq) => (fileOf(sq) + rankOf(sq)).isOdd;

const _knightJumps = [
  (1, 2), (2, 1), (2, -1), (1, -2), //
  (-1, -2), (-2, -1), (-2, 1), (-1, 2),
];

Iterable<int> _knightTargets(int sq) sync* {
  final f = fileOf(sq), r = rankOf(sq);
  for (final (df, dr) in _knightJumps) {
    final nf = f + df, nr = r + dr;
    if (nf >= 0 && nf < 8 && nr >= 0 && nr < 8) yield nr * 8 + nf;
  }
}

/// One shortest knight path from [from] to [to], both included.
List<int> knightPath(int from, int to) {
  if (from == to) return [from];
  final parent = <int, int>{from: -1};
  final queue = Queue<int>()..add(from);
  while (queue.isNotEmpty) {
    final sq = queue.removeFirst();
    for (final n in _knightTargets(sq)) {
      if (parent.containsKey(n)) continue;
      parent[n] = sq;
      if (n == to) {
        final path = <int>[to];
        var c = sq;
        while (c != -1) {
          path.add(c);
          c = parent[c]!;
        }
        return path.reversed.toList();
      }
      queue.add(n);
    }
  }
  return [from];
}

/// Fewest knight moves from [from] to [to] on an empty board.
int knightDistance(int from, int to) => knightPath(from, to).length - 1;

/// Four square names: [sq] and three near misses (same file, same rank or
/// the mirror square), in random order.
List<String> squareChoices(int sq, math.Random random) {
  final f = fileOf(sq), r = rankOf(sq);
  final pool = <int>{};
  void add(int ff, int rr) {
    if (ff < 0 || ff > 7 || rr < 0 || rr > 7) return;
    final s = rr * 8 + ff;
    if (s != sq) pool.add(s);
  }

  for (final d in const [-2, -1, 1, 2]) {
    add(f + d, r);
    add(f, r + d);
  }
  add(7 - f, r);
  add(f, 7 - r);
  add(f + 1, r + 1);
  add(f - 1, r - 1);
  final picks = (pool.toList()..shuffle(random)).take(3).toList();
  return ([sq, ...picks]..shuffle(random)).map(squareName).toList();
}

/// One question in a drill.
class VisionQuestion {
  const VisionQuestion({
    required this.square,
    this.target,
    required this.choices,
    required this.answer,
  });

  /// The square asked about (the knight's square in the knight drill).
  final int square;

  /// The knight's destination.
  final int? target;
  final List<String> choices;
  final String answer;
}

/// Makes questions for a drill, never the same one twice in a row.
class VisionQuiz {
  VisionQuiz(this.drill, {math.Random? random})
    : random = random ?? math.Random();
  final VisionDrill drill;
  final math.Random random;
  int? _last;

  VisionQuestion next() {
    switch (drill) {
      case VisionDrill.squareColour:
        final sq = _fresh();
        return VisionQuestion(
          square: sq,
          choices: const ['Light', 'Dark'],
          answer: isLightSquare(sq) ? 'Light' : 'Dark',
        );
      case VisionDrill.nameSquare:
        final sq = _fresh();
        return VisionQuestion(
          square: sq,
          choices: squareChoices(sq, random),
          answer: squareName(sq),
        );
      case VisionDrill.knightRoute:
        // Short routes are more common, so early answers come quickly.
        const wanted = [1, 2, 2, 2, 3, 3, 3, 3, 4, 4, 5];
        final d = wanted[random.nextInt(wanted.length)];
        var from = 0, to = 0;
        for (var i = 0; i < 400; i++) {
          from = random.nextInt(64);
          to = random.nextInt(64);
          if (from != _last && from != to && knightDistance(from, to) == d) {
            break;
          }
        }
        if (from == to) to = (from + 10) % 64;
        _last = from;
        return VisionQuestion(
          square: from,
          target: to,
          choices: const ['1', '2', '3', '4', '5', '6'],
          answer: '${knightDistance(from, to)}',
        );
    }
  }

  int _fresh() {
    var sq = random.nextInt(64);
    while (sq == _last) {
      sq = random.nextInt(64);
    }
    _last = sq;
    return sq;
  }
}

/// A board with one piece on it, for drawing.
Position _boardWith(int sq, String letter) {
  final rows = <String>[];
  for (var r = 7; r >= 0; r--) {
    if (rankOf(sq) != r) {
      rows.add('8');
      continue;
    }
    final f = fileOf(sq);
    rows.add('${f > 0 ? f : ''}$letter${f < 7 ? 7 - f : ''}');
  }
  return Position.fromFen('${rows.join('/')} w - - 0 1');
}

// Play tab entry ----------------------------------------------------------------

/// The Play tab card under Puzzles.
class VisionCard extends StatelessWidget {
  const VisionCard({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      button: true,
      label: 'Board vision. One-minute drills to see the board faster.',
      excludeSemantics: true,
      onTap: () => openVision(context),
      child: Panel(
        onTap: () => openVision(context),
        child: Row(
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: p.sky.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(18),
              ),
              child: Icon(Icons.visibility_rounded, color: p.sky, size: 30),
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
                      Text('Board vision', style: context.text.titleLarge),
                      Pill('1 min', color: p.sky),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Quick drills to know every square by heart.',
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

Future<void> openVision(BuildContext context) =>
    Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => const VisionScreen()));

// Hub ----------------------------------------------------------------------------

class VisionScreen extends StatelessWidget {
  const VisionScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final progress = context.app.progress;
    return Scaffold(
      backgroundColor: p.paper,
      appBar: AppBar(
        title: Text('Board vision', style: context.text.headlineSmall),
      ),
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
                      'Three one-minute drills. Strong players see the board '
                      'without thinking about it, and a minute a day builds '
                      'that habit.',
                      style: context.text.bodyMedium!.copyWith(
                        color: p.inkSoft,
                      ),
                    ),
                  ),
                  for (final d in VisionDrill.values)
                    Padding(
                      padding: const EdgeInsets.only(bottom: Gap.m),
                      child: _DrillTile(
                        drill: d,
                        best: progress.visionBests[d.id],
                      ),
                    ),
                  const SizedBox(height: Gap.s),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: Gap.s),
                    child: Text(
                      'Wrong answers cost nothing. Go at a pace that feels '
                      'easy; speed comes by itself.',
                      style: context.text.bodySmall,
                    ),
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

class _DrillTile extends StatelessWidget {
  const _DrillTile({required this.drill, required this.best});
  final VisionDrill drill;
  final int? best;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final c = drill.look.color(p);
    void open() => Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => VisionDrillScreen(drill: drill)));
    return Semantics(
      button: true,
      onTap: open,
      label:
          '${drill.title}. ${drill.blurb} '
          '${best == null ? 'Not tried yet.' : 'Personal best $best.'}',
      excludeSemantics: true,
      child: Panel(
        onTap: open,
        borderColor: c.withValues(alpha: 0.5),
        child: Row(
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: c,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Icon(drill.look.icon, color: p.surface, size: 26),
            ),
            const SizedBox(width: Gap.l),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(drill.title, style: context.text.titleLarge),
                  const SizedBox(height: 2),
                  Text(drill.blurb, style: context.text.bodySmall),
                ],
              ),
            ),
            const SizedBox(width: Gap.s),
            best == null
                ? Pill('New', color: c)
                : Pill('Best $best', color: p.moss, icon: Icons.star_rounded),
          ],
        ),
      ),
    );
  }
}

// One drill ------------------------------------------------------------------------

enum _Phase { ready, running, done }

const _digits = [
  LogicalKeyboardKey.digit1, LogicalKeyboardKey.digit2, //
  LogicalKeyboardKey.digit3, LogicalKeyboardKey.digit4,
  LogicalKeyboardKey.digit5, LogicalKeyboardKey.digit6,
  LogicalKeyboardKey.digit7, LogicalKeyboardKey.digit8,
  LogicalKeyboardKey.digit9,
];

class VisionDrillScreen extends StatefulWidget {
  const VisionDrillScreen({
    super.key,
    required this.drill,
    this.seconds = 60,
    this.random,
  });

  final VisionDrill drill;
  final int seconds;
  final math.Random? random;

  @override
  State<VisionDrillScreen> createState() => _VisionDrillScreenState();
}

class _VisionDrillScreenState extends State<VisionDrillScreen>
    with SingleTickerProviderStateMixin {
  late final VisionQuiz _quiz = VisionQuiz(widget.drill, random: widget.random);
  late final AnimationController _clock = AnimationController(
    vsync: this,
    duration: Duration(seconds: widget.seconds),
  )..addStatusListener(_onClock);
  final _focus = FocusNode(debugLabel: 'vision drill');

  _Phase _phase = _Phase.ready;
  VisionQuestion? _q;
  String? _picked;
  int _score = 0;
  int _answered = 0;
  bool _newBest = false;
  int? _bestBefore;
  Timer? _advance;

  @override
  void dispose() {
    _advance?.cancel();
    _clock.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _start() {
    _advance?.cancel();
    setState(() {
      _phase = _Phase.running;
      _score = 0;
      _answered = 0;
      _picked = null;
      _newBest = false;
      _q = _quiz.next();
    });
    _clock.forward(from: 0);
    _focus.requestFocus();
  }

  void _onClock(AnimationStatus s) {
    if (s == AnimationStatus.completed && _phase == _Phase.running) _finish();
  }

  Future<void> _finish() async {
    _advance?.cancel();
    final app = AppScope.read(context);
    final progress = app.progress;
    _bestBefore = progress.visionBests[widget.drill.id];
    final newBest = progress.recordVisionScore(widget.drill.id, _score);
    progress.recordActivity(
      Duration(seconds: widget.seconds),
      area: ActivityArea.drills,
      detail: widget.drill.title,
      good: _score,
    );
    if (newBest && _bestBefore != null) app.sounds.star();
    setState(() {
      _phase = _Phase.done;
      _newBest = newBest;
    });
    await progress.save();
  }

  void _answer(String choice) {
    final q = _q;
    if (_phase != _Phase.running || q == null || _picked != null) return;
    final right = choice == q.answer;
    final sounds = AppScope.read(context).sounds;
    if (right) {
      sounds.move();
    } else {
      sounds.wrong();
    }
    setState(() {
      _picked = choice;
      _answered++;
      if (right) _score++;
    });
    final pause = right
        ? const Duration(milliseconds: 380)
        : widget.drill == VisionDrill.knightRoute
        ? const Duration(milliseconds: 1500)
        : const Duration(milliseconds: 1100);
    _advance = Timer(pause, () {
      if (!mounted || _phase != _Phase.running) return;
      setState(() {
        _picked = null;
        _q = _quiz.next();
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Scaffold(
      backgroundColor: p.paper,
      appBar: AppBar(
        title: Text(widget.drill.title, style: context.text.headlineSmall),
      ),
      body: SafeArea(
        top: false,
        child: AnimatedSwitcher(
          duration: Motion.medium,
          child: switch (_phase) {
            _Phase.ready => _ready(context),
            _Phase.running => _running(context),
            _Phase.done => _done(context),
          },
        ),
      ),
    );
  }

  Widget _ready(BuildContext context) {
    final p = context.palette;
    final best = context.app.progress.visionBests[widget.drill.id];
    final c = widget.drill.look.color(p);
    return _Centered(
      key: const ValueKey('ready'),
      children: [
        Container(
          width: 96,
          height: 96,
          decoration: BoxDecoration(color: c, shape: BoxShape.circle),
          child: Icon(widget.drill.look.icon, color: p.surface, size: 48),
        ),
        const SizedBox(height: Gap.xl),
        Text(
          widget.drill.title,
          style: context.text.displaySmall,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: Gap.s),
        Text(
          widget.drill.blurb,
          style: context.text.bodyLarge!.copyWith(color: p.inkSoft),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: Gap.l),
        Wrap(
          spacing: Gap.s,
          alignment: WrapAlignment.center,
          children: [
            Pill(
              '${widget.seconds} seconds',
              icon: Icons.schedule_rounded,
              color: c,
            ),
            if (best != null)
              Pill('Best $best', icon: Icons.star_rounded, color: p.moss),
          ],
        ),
        const SizedBox(height: Gap.xxl),
        BigButton(label: 'Start', onPressed: _start),
      ],
    );
  }

  Widget _running(BuildContext context) {
    final p = context.palette;
    final q = _q!;
    final keys = <ShortcutActivator, VoidCallback>{
      for (var i = 0; i < q.choices.length && i < 9; i++)
        SingleActivator(_digits[i]): () => _answer(q.choices[i]),
      if (widget.drill == VisionDrill.squareColour) ...{
        const SingleActivator(LogicalKeyboardKey.keyL): () => _answer('Light'),
        const SingleActivator(LogicalKeyboardKey.keyD): () => _answer('Dark'),
      },
    };
    // A phone on its side: the question beside the answers.
    final screen = MediaQuery.sizeOf(context);
    final flat = screen.height < 500 && screen.width > screen.height;
    final banner = TaskBanner(widget.drill.look, label: widget.drill.ask);
    final clock = AnimatedBuilder(
      animation: _clock,
      builder: (context, _) {
        final left = (widget.seconds * (1 - _clock.value)).ceil();
        final low = left <= 10;
        return Column(
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Semantics(
                  liveRegion: true,
                  label: '$_score right',
                  excludeSemantics: true,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      AnimatedSwitcher(
                        duration: Motion.fast,
                        transitionBuilder: (c, a) =>
                            ScaleTransition(scale: a, child: c),
                        child: Text(
                          '$_score',
                          key: ValueKey(_score),
                          style: context.text.displaySmall,
                        ),
                      ),
                      const SizedBox(width: Gap.xs),
                      Text('right', style: context.text.bodySmall),
                    ],
                  ),
                ),
                const Spacer(),
                Semantics(
                  label: '$left seconds left',
                  excludeSemantics: true,
                  child: Row(
                    children: [
                      Icon(
                        Icons.schedule_rounded,
                        size: 18,
                        color: low ? p.clay : p.inkFaint,
                      ),
                      const SizedBox(width: Gap.xs),
                      Text(
                        '$left s',
                        style: context.text.titleMedium!.copyWith(
                          color: low ? p.clay : p.inkSoft,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: Gap.s),
            SoftProgress(
              value: 1 - _clock.value,
              height: 8,
              color: low ? p.clay : widget.drill.look.color(p),
            ),
          ],
        );
      },
    );
    return CallbackShortcuts(
      key: const ValueKey('running'),
      bindings: keys,
      child: Focus(
        focusNode: _focus,
        autofocus: true,
        child: Readable(
          maxWidth: flat ? 900 : 560,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(Gap.l, Gap.s, Gap.l, Gap.l),
            child: flat
                ? Row(
                    children: [
                      Expanded(child: _prompt(context, q)),
                      const SizedBox(width: Gap.xl),
                      Expanded(
                        child: Center(
                          child: SingleChildScrollView(
                            child: Column(
                              children: [
                                clock,
                                const SizedBox(height: Gap.m),
                                banner,
                                const SizedBox(height: Gap.l),
                                _choices(context, q),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  )
                : Column(
                    children: [
                      clock,
                      const SizedBox(height: Gap.m),
                      banner,
                      const SizedBox(height: Gap.m),
                      Expanded(child: _prompt(context, q)),
                      const SizedBox(height: Gap.l),
                      _choices(context, q),
                    ],
                  ),
          ),
        ),
      ),
    );
  }

  Widget _prompt(BuildContext context, VisionQuestion q) {
    final p = context.palette;
    final picked = _picked;
    final right = picked == q.answer;
    final String? feedback = picked == null
        ? null
        : switch (widget.drill) {
            VisionDrill.squareColour =>
              right
                  ? '${squareName(q.square)} is ${q.answer.toLowerCase()}'
                  : '${squareName(q.square)} is a ${q.answer.toLowerCase()} square',
            VisionDrill.nameSquare =>
              right ? 'Yes, ${q.answer}' : 'That one is ${q.answer}',
            VisionDrill.knightRoute =>
              right
                  ? '${q.answer} ${q.answer == '1' ? 'move' : 'moves'}'
                  : 'It takes ${q.answer}. Here is one way.',
          };
    final feedbackLine = SizedBox(
      height: 28,
      child: AnimatedSwitcher(
        duration: Motion.fast,
        child: feedback == null
            ? const SizedBox.shrink()
            : Semantics(
                liveRegion: true,
                child: Row(
                  key: ValueKey('$feedback$_answered'),
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      right ? Icons.check_rounded : Icons.close_rounded,
                      size: 18,
                      color: right ? p.moss : p.clay,
                    ),
                    const SizedBox(width: Gap.xs),
                    Text(
                      feedback,
                      style: context.text.labelLarge!.copyWith(
                        color: right ? p.moss : p.clay,
                      ),
                    ),
                  ],
                ),
              ),
      ),
    );

    if (widget.drill == VisionDrill.squareColour) {
      final shown = picked != null;
      final light = isLightSquare(q.square);
      return Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: AnimatedContainer(
                duration: Motion.medium,
                curve: Motion.curve,
                width: 200,
                height: 200,
                decoration: BoxDecoration(
                  color: shown
                      ? (light ? p.boardLight : p.boardDark)
                      : p.surface,
                  borderRadius: BorderRadius.circular(Radii.l),
                  border: Border.all(
                    color: widget.drill.look.color(p),
                    width: TaskFrame.width,
                  ),
                ),
                alignment: Alignment.center,
                child: AnimatedSwitcher(
                  duration: Motion.fast,
                  child: Text(
                    squareName(q.square),
                    key: ValueKey('${q.square}-$_answered'),
                    semanticsLabel: 'Square ${squareName(q.square)}',
                    style: context.text.displayLarge!.copyWith(
                      fontSize: 72,
                      color: !shown
                          ? p.ink
                          : (light ? p.boardCoordLight : p.boardCoordDark),
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: Gap.l),
          feedbackLine,
        ],
      );
    }

    final knight = widget.drill == VisionDrill.knightRoute;
    final path = knight && picked != null && !right
        ? knightPath(q.square, q.target!)
        : const <int>[];
    final marks = <int, MarkKind>{
      if (!knight)
        q.square: picked == null
            ? MarkKind.focus
            : (right ? MarkKind.good : MarkKind.bad),
      if (knight && picked != null)
        q.target!: right ? MarkKind.good : MarkKind.focus,
    };
    return Column(
      children: [
        Expanded(
          child: LayoutBuilder(
            builder: (context, c) {
              final size = math.min(c.maxWidth, c.maxHeight);
              return Center(
                child: SizedBox(
                  width: size,
                  height: size,
                  child: Semantics(
                    label: knight
                        ? 'Knight on ${squareName(q.square)}, star on ${squareName(q.target!)}'
                        : 'A highlighted square',
                    excludeSemantics: true,
                    child: TaskFrame(
                      widget.drill.look,
                      child: ChessBoard(
                        position: knight
                            ? _boardWith(q.square, 'N')
                            : Position.initial(),
                        hidePieces: !knight,
                        interactive: false,
                        animateLastMove: false,
                        showLegalMoves: false,
                        showCoordinates: knight
                            ? context.app.progress.settings.coordinates
                            : picked != null && !right,
                        marks: marks,
                        stars: knight ? {q.target!} : const {},
                        arrows: [
                          for (var i = 0; i + 1 < path.length; i++)
                            BoardArrow(
                              path[i],
                              path[i + 1],
                              kind: MarkKind.good,
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: Gap.s),
        feedbackLine,
      ],
    );
  }

  Widget _choices(BuildContext context, VisionQuestion q) {
    final p = context.palette;
    _ChoiceState stateOf(String c) {
      if (_picked == null) return _ChoiceState.idle;
      if (c == q.answer) return _ChoiceState.right;
      if (c == _picked) return _ChoiceState.wrong;
      return _ChoiceState.faded;
    }

    Widget button(String c, {Color? swatch}) => _ChoiceButton(
      label: c,
      swatch: swatch,
      state: stateOf(c),
      onTap: () => _answer(c),
    );

    switch (widget.drill) {
      case VisionDrill.squareColour:
        return Row(
          children: [
            Expanded(child: button('Light', swatch: p.boardLight)),
            const SizedBox(width: Gap.m),
            Expanded(child: button('Dark', swatch: p.boardDark)),
          ],
        );
      case VisionDrill.nameSquare:
        return Column(
          children: [
            for (var row = 0; row < 2; row++) ...[
              if (row > 0) const SizedBox(height: Gap.m),
              Row(
                children: [
                  Expanded(child: button(q.choices[row * 2])),
                  const SizedBox(width: Gap.m),
                  Expanded(child: button(q.choices[row * 2 + 1])),
                ],
              ),
            ],
          ],
        );
      case VisionDrill.knightRoute:
        return Row(
          children: [
            for (var i = 0; i < q.choices.length; i++) ...[
              if (i > 0) const SizedBox(width: Gap.s),
              Expanded(child: button(q.choices[i])),
            ],
          ],
        );
    }
  }

  Widget _done(BuildContext context) {
    final p = context.palette;
    final best = context.app.progress.visionBests[widget.drill.id] ?? _score;
    final firstTime = _bestBefore == null;
    final title = _newBest && !firstTime
        ? 'A new personal best'
        : firstTime
        ? 'Your first round'
        : 'Time';
    final String line;
    if (_answered == 0) {
      line = 'No answers this time. Whenever you are ready, try again.';
    } else if (_newBest && !firstTime) {
      line = 'Up from $_bestBefore. The board is getting more familiar.';
    } else if (firstTime) {
      line =
          'That score is your personal best for now. Try again tomorrow '
          'and see it grow.';
    } else {
      line = 'Your best is $best. Steady rounds like this build it up.';
    }
    return _Centered(
      key: const ValueKey('done'),
      children: [
        CoachAvatar(
          size: 72,
          mood: _newBest ? CoachMood.happy : CoachMood.calm,
        ),
        const SizedBox(height: Gap.l),
        Text(
          title,
          style: context.text.headlineMedium,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: Gap.l),
        Semantics(
          label: '$_score right out of $_answered',
          excludeSemantics: true,
          child: Column(
            children: [
              TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: _score.toDouble()),
                duration: Motion.slow,
                curve: Motion.curve,
                builder: (_, v, _) => Text(
                  '${v.round()}',
                  style: context.text.displayLarge!.copyWith(fontSize: 64),
                ),
              ),
              Text(
                _answered == 0 ? 'right' : '$_score of $_answered right',
                style: context.text.bodyLarge!.copyWith(color: p.inkSoft),
              ),
            ],
          ),
        ),
        const SizedBox(height: Gap.m),
        if (_newBest && !firstTime)
          Pill('Personal best', icon: Icons.star_rounded, color: p.amber)
        else
          Pill('Best $best', icon: Icons.star_rounded, color: p.moss),
        const SizedBox(height: Gap.l),
        Text(
          line,
          style: context.text.bodyMedium!.copyWith(color: p.inkSoft),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: Gap.xxl),
        BigButton(label: 'Go again', onPressed: _start),
        const SizedBox(height: Gap.m),
        BigButton(
          label: 'Done',
          outlined: true,
          onPressed: () => Navigator.of(context).maybePop(),
        ),
      ],
    );
  }
}

/// A centred, scrollable column for the ready and done screens.
class _Centered extends StatelessWidget {
  const _Centered({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) => SingleChildScrollView(
      padding: const EdgeInsets.all(Gap.xl),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minHeight: math.max(0, c.maxHeight - Gap.xl * 2),
        ),
        child: Readable(
          maxWidth: 440,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: children,
          ),
        ),
      ),
    ),
  );
}

enum _ChoiceState { idle, right, wrong, faded }

class _ChoiceButton extends StatelessWidget {
  const _ChoiceButton({
    required this.label,
    required this.state,
    required this.onTap,
    this.swatch,
  });

  final String label;
  final _ChoiceState state;
  final VoidCallback onTap;
  final Color? swatch;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final (bg, border) = switch (state) {
      _ChoiceState.idle => (p.surface, p.line),
      _ChoiceState.right => (p.mossSoft, p.moss),
      _ChoiceState.wrong => (p.claySoft, p.clay),
      _ChoiceState.faded => (p.surface, p.line),
    };
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      onTap: state == _ChoiceState.idle ? onTap : null,
      child: AnimatedOpacity(
        duration: Motion.fast,
        opacity: state == _ChoiceState.faded ? 0.5 : 1,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(Radii.m),
            onTap: state == _ChoiceState.idle ? onTap : null,
            child: AnimatedContainer(
              duration: Motion.fast,
              constraints: const BoxConstraints(minHeight: 60),
              padding: const EdgeInsets.symmetric(horizontal: Gap.s),
              decoration: BoxDecoration(
                color: bg,
                borderRadius: BorderRadius.circular(Radii.m),
                border: Border.all(color: border, width: 2),
                boxShadow: [
                  BoxShadow(
                    color: border.withValues(alpha: 0.6),
                    offset: const Offset(0, 3),
                  ),
                ],
              ),
              alignment: Alignment.center,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (swatch != null) ...[
                    Container(
                      width: 18,
                      height: 18,
                      decoration: BoxDecoration(
                        color: swatch,
                        borderRadius: BorderRadius.circular(5),
                        border: Border.all(color: p.line),
                      ),
                    ),
                    const SizedBox(width: Gap.s),
                  ],
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(label, style: context.text.titleLarge),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
