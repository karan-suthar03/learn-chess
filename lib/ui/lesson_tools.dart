import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../app/theme.dart';
import 'widgets.dart';

/// Small widgets for the later-stage lesson tools: thinking time, blindfold
/// memorising, moves read aloud, and the guess-the-move score strip.

/// A calm ring that empties over [seconds] and calls [onDone] at the end.
/// The number in the middle counts the whole seconds left.
class CountdownRing extends StatefulWidget {
  const CountdownRing({
    super.key,
    required this.seconds,
    required this.onDone,
    this.size = 56,
    this.color,
  });

  final int seconds;
  final VoidCallback onDone;
  final double size;
  final Color? color;

  @override
  State<CountdownRing> createState() => _CountdownRingState();
}

class _CountdownRingState extends State<CountdownRing>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: Duration(seconds: math.max(1, widget.seconds)),
  )
    ..addStatusListener((s) {
      if (s == AnimationStatus.completed) widget.onDone();
    })
    ..forward();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final color = widget.color ?? p.moss;
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) {
        final left = (widget.seconds * (1 - _c.value)).ceil();
        return Semantics(
          label: '$left seconds left',
          child: SizedBox(
            width: widget.size,
            height: widget.size,
            child: CustomPaint(
              painter: _RingPainter(
                fraction: 1 - _c.value,
                track: p.line,
                color: color,
                stroke: widget.size * 0.09,
              ),
              child: Center(
                child: Text(
                  '$left',
                  style: context.text.titleLarge!.copyWith(
                    color: color,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter({
    required this.fraction,
    required this.track,
    required this.color,
    required this.stroke,
  });
  final double fraction;
  final Color track;
  final Color color;
  final double stroke;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final r = rect.deflate(stroke / 2);
    canvas.drawArc(
        r,
        0,
        math.pi * 2,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke
          ..color = track);
    canvas.drawArc(
        r,
        -math.pi / 2,
        math.pi * 2 * fraction.clamp(0, 1),
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke
          ..strokeCap = StrokeCap.round
          ..color = color);
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.fraction != fraction || old.color != color || old.track != track;
}

/// A countdown with a short explanation and one button that ends it early.
/// Used for thinking time ("Ready") and blindfold memorising ("Hide now").
class TimedPanel extends StatelessWidget {
  const TimedPanel({
    super.key,
    required this.seconds,
    required this.title,
    required this.body,
    required this.actionLabel,
    required this.onAction,
    required this.onDone,
    this.color,
    this.icon,
  });

  final int seconds;
  final String title;
  final String body;
  final String actionLabel;
  final VoidCallback onAction;
  final VoidCallback onDone;
  final Color? color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final c = color ?? p.moss;
    Widget button({required bool expand}) => BigButton(
          label: actionLabel,
          expand: expand,
          color: c,
          icon: icon,
          onPressed: onAction,
        );
    final info = Row(
      children: [
        CountdownRing(seconds: seconds, onDone: onDone, color: c),
        const SizedBox(width: Gap.l),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(title, style: context.text.titleMedium),
              const SizedBox(height: 2),
              Text(body, style: context.text.bodySmall),
            ],
          ),
        ),
      ],
    );
    // On a phone the text needs the width, so the button goes underneath.
    return LayoutBuilder(
      builder: (context, box) => Flex(
        direction: box.maxWidth < 440 ? Axis.vertical : Axis.horizontal,
        mainAxisSize: MainAxisSize.min,
        children: box.maxWidth < 440
            ? [info, const SizedBox(height: Gap.m), button(expand: true)]
            : [
                Expanded(child: info),
                const SizedBox(width: Gap.m),
                button(expand: false),
              ],
      ),
    );
  }
}

/// Moves "read aloud": numbered SAN tokens appear one by one, at a calm
/// reading pace, so the learner can follow them in their head. "Read again"
/// replays them.
class MovesReadAloud extends StatefulWidget {
  const MovesReadAloud({
    super.key,
    required this.tokens,
    this.title = 'Picture these moves',
    this.played = const [],
    this.perMove = const Duration(milliseconds: 900),
  });

  final List<String> tokens;
  final String title;

  /// Moves played during the exercise (also hidden), shown after the
  /// read-aloud moves.
  final List<String> played;
  final Duration perMove;

  @override
  State<MovesReadAloud> createState() => _MovesReadAloudState();
}

class _MovesReadAloudState extends State<MovesReadAloud>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: widget.perMove * math.max(1, widget.tokens.length),
  )..forward();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(Gap.l, Gap.m, Gap.s, Gap.m),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(Radii.m),
        border: Border.all(color: p.line),
      ),
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, _) {
          final n = widget.tokens.length;
          // The first move shows at once; the rest follow one by one.
          final shown = _c.isCompleted ? n : (_c.value * n).floor() + 1;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Icon(Icons.record_voice_over_rounded,
                      size: 18, color: p.sky),
                  const SizedBox(width: Gap.s),
                  Expanded(
                    child: Text(widget.title,
                        style: context.text.labelMedium!
                            .copyWith(color: p.sky)),
                  ),
                  TextButton.icon(
                    onPressed: _c.isAnimating ? null : () => _c.forward(from: 0),
                    style: TextButton.styleFrom(
                      foregroundColor: p.inkSoft,
                      textStyle: context.text.labelMedium,
                    ),
                    icon: const Icon(Icons.replay_rounded, size: 18),
                    label: const Text('Read again'),
                  ),
                ],
              ),
              const SizedBox(height: Gap.xs),
              Wrap(
                spacing: Gap.s,
                runSpacing: Gap.xs,
                children: [
                  for (var i = 0; i < n; i++)
                    AnimatedOpacity(
                      duration: Motion.slow,
                      opacity: i < shown ? 1 : 0,
                      child: Text(widget.tokens[i],
                          style: context.text.titleMedium!.copyWith(
                              fontFeatures: const [
                                FontFeature.tabularFigures()
                              ])),
                    ),
                ],
              ),
              if (widget.played.isNotEmpty) ...[
                const SizedBox(height: Gap.s),
                Text('Then: ${widget.played.join(' ')}',
                    style: context.text.bodyMedium!.copyWith(color: p.inkSoft)),
              ],
            ],
          );
        },
      ),
    );
  }
}

/// How one ply of a guess-the-move game went.
enum GuessMark { opponent, full, partial, none }

class GuessEntry {
  const GuessEntry(this.label, this.mark);
  final String label;
  final GuessMark mark;
}

/// The game so far as a strip of move chips (newest on the right, scrolled
/// into view), with a running "Matched 3 of 5" count.
class GuessStrip extends StatelessWidget {
  const GuessStrip({
    super.key,
    required this.entries,
    required this.matched,
    required this.guessed,
    required this.total,
  });

  final List<GuessEntry> entries;
  final int matched;
  final int guessed;
  final int total;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                guessed == 0
                    ? '$total ${total == 1 ? 'move' : 'moves'} to guess'
                    : 'Matched $matched of $guessed so far',
                style: context.text.labelMedium,
              ),
            ),
            Text('${math.min(guessed + 1, total)} / $total',
                style: context.text.labelMedium!.copyWith(color: p.inkFaint)),
          ],
        ),
        const SizedBox(height: Gap.s),
        SizedBox(
          height: 34 * math.max(1, MediaQuery.textScalerOf(context).scale(13) / 13),
          child: entries.isEmpty
              ? Align(
                  alignment: Alignment.centerLeft,
                  child: Text('The game starts here.',
                      style: context.text.bodySmall),
                )
              : SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  reverse: true,
                  child: Row(
                    children: [
                      for (final e in entries) ...[
                        _GuessChip(e),
                        const SizedBox(width: Gap.xs),
                      ],
                    ],
                  ),
                ),
        ),
      ],
    );
  }
}

class _GuessChip extends StatelessWidget {
  const _GuessChip(this.entry);
  final GuessEntry entry;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final (Color fg, Color bg, IconData? icon, String meaning) =
        switch (entry.mark) {
      GuessMark.opponent => (p.inkSoft, p.surface, null, 'played by the game'),
      GuessMark.full => (p.moss, p.mossSoft, Icons.check_rounded, 'matched'),
      GuessMark.partial =>
        (p.amber, p.amberSoft, Icons.contrast_rounded, 'nearly as good'),
      GuessMark.none => (p.clay, p.claySoft, Icons.close_rounded, 'missed'),
    };
    return Semantics(
      label: '${entry.label}, $meaning',
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: Gap.s, vertical: 5),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(99),
          border: Border.all(
              color: entry.mark == GuessMark.opponent ? p.line : bg),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 14, color: fg),
              const SizedBox(width: 3),
            ],
            Text(entry.label,
                style: context.text.labelMedium!.copyWith(color: fg)),
          ],
        ),
      ),
    );
  }
}
