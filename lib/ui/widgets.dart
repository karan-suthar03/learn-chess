import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/theme.dart';
import '../board/chess_board.dart';
import '../chess/position.dart';

/// A large, tactile button with a soft "pressed" depth.
class BigButton extends StatefulWidget {
  const BigButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.color,
    this.textColor,
    this.icon,
    this.expand = true,
    this.outlined = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final Color? color;
  final Color? textColor;
  final IconData? icon;
  final bool expand;
  final bool outlined;

  @override
  State<BigButton> createState() => _BigButtonState();
}

class _BigButtonState extends State<BigButton> {
  bool _down = false;
  bool _hover = false;
  bool _focus = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final enabled = widget.onPressed != null;
    final base = widget.outlined ? p.surface : (widget.color ?? p.moss);
    final fg = widget.outlined
        ? (widget.textColor ?? p.ink)
        : (widget.textColor ?? (ThemeData.estimateBrightnessForColor(base) == Brightness.dark ? Colors.white : const Color(0xFF1B1D1A)));
    final shadow = widget.outlined
        ? p.line
        : Color.lerp(base, Colors.black, 0.25)!;
    const depth = 4.0;
    final child = Row(
      mainAxisSize: widget.expand ? MainAxisSize.max : MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (widget.icon != null) ...[
          Icon(widget.icon, color: fg, size: 20),
          const SizedBox(width: Gap.s),
        ],
        Flexible(
          child: Text(
            widget.label.toUpperCase(),
            textAlign: TextAlign.center,
            style: context.text.labelLarge!.copyWith(
              color: enabled ? fg : p.inkFaint,
              letterSpacing: 0.8,
              fontSize: 15,
            ),
          ),
        ),
      ],
    );
    // Hover lightens the face a little; a keyboard focus ring shows where
    // Tab has landed. Enter or Space presses the button.
    final face = !enabled
        ? p.line
        : _hover
            ? Color.lerp(base, widget.outlined ? p.mossSoft : Colors.white, 0.08)!
            : base;
    return Semantics(
      button: true,
      enabled: enabled,
      label: widget.label,
      child: FocusableActionDetector(
        enabled: enabled,
        mouseCursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.forbidden,
        onShowHoverHighlight: (v) => setState(() => _hover = v),
        onShowFocusHighlight: (v) => setState(() => _focus = v),
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) {
            widget.onPressed?.call();
            return null;
          }),
        },
        child: GestureDetector(
          onTapDown: enabled ? (_) => setState(() => _down = true) : null,
          onTapCancel: enabled ? () => setState(() => _down = false) : null,
          onTapUp: enabled
              ? (_) {
                  setState(() => _down = false);
                  HapticFeedback.selectionClick();
                  widget.onPressed!();
                }
              : null,
          child: AnimatedContainer(
            duration: Motion.fast,
            margin: EdgeInsets.only(top: _down ? depth : 0),
            padding: const EdgeInsets.symmetric(horizontal: Gap.xl, vertical: 15),
            decoration: BoxDecoration(
              color: face,
              borderRadius: BorderRadius.circular(Radii.m),
              border: _focus
                  ? Border.all(color: p.ink, width: 2)
                  : widget.outlined
                      ? Border.all(color: p.line, width: 2)
                      : null,
              boxShadow: [
                if (!_down && enabled)
                  BoxShadow(color: shadow, offset: const Offset(0, depth)),
              ],
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// Makes any widget behave like a button on desktop and the web as well as
/// on phones: a hand cursor, Tab focus with a visible ring, Enter or Space
/// to press. [builder] gets whether the mouse is over it, to show hover.
class Tappable extends StatefulWidget {
  const Tappable({
    super.key,
    required this.onTap,
    required this.builder,
    this.focusRadius = Radii.m,
  });

  final VoidCallback? onTap;
  final Widget Function(BuildContext context, bool hover) builder;
  final double focusRadius;

  @override
  State<Tappable> createState() => _TappableState();
}

class _TappableState extends State<Tappable> {
  bool _hover = false;
  bool _focus = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    return FocusableActionDetector(
      enabled: enabled,
      mouseCursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
      onShowHoverHighlight: (v) => setState(() => _hover = v),
      onShowFocusHighlight: (v) => setState(() => _focus = v),
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) {
          widget.onTap?.call();
          return null;
        }),
      },
      child: GestureDetector(
        onTap: widget.onTap,
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(widget.focusRadius),
            border: _focus ? Border.all(color: context.palette.ink, width: 2) : null,
          ),
          child: widget.builder(context, _hover && enabled),
        ),
      ),
    );
  }
}

/// The coach's avatar: a knight in a soft circle.
class CoachAvatar extends StatelessWidget {
  const CoachAvatar({super.key, this.size = 44, this.mood = CoachMood.calm});
  final double size;
  final CoachMood mood;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final bg = switch (mood) {
      CoachMood.calm => p.mossSoft,
      CoachMood.happy => p.amberSoft,
      CoachMood.concerned => p.claySoft,
    };
    return AnimatedContainer(
      duration: Motion.medium,
      width: size,
      height: size,
      decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
      padding: EdgeInsets.all(size * 0.1),
      child: AnimatedRotation(
        turns: mood == CoachMood.happy ? -0.02 : 0,
        duration: Motion.medium,
        child: PieceIcon(const Piece(Side.white, PieceType.knight),
            size: size * 0.8),
      ),
    );
  }
}

enum CoachMood { calm, happy, concerned }

/// The coach speaking: avatar plus a speech bubble.
class CoachSays extends StatelessWidget {
  const CoachSays(this.text,
      {super.key, this.mood = CoachMood.calm, this.secondary});
  final String text;
  final String? secondary;
  final CoachMood mood;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        CoachAvatar(mood: mood),
        const SizedBox(width: Gap.m),
        Expanded(
          child: AnimatedSwitcher(
            duration: Motion.medium,
            transitionBuilder: (c, a) => FadeTransition(
              opacity: a,
              child: SlideTransition(
                position: Tween(begin: const Offset(0.04, 0), end: Offset.zero)
                    .animate(a),
                child: c,
              ),
            ),
            child: Container(
              key: ValueKey(text),
              padding: const EdgeInsets.symmetric(
                  horizontal: Gap.l, vertical: Gap.m),
              decoration: BoxDecoration(
                color: p.surface,
                borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(4),
                  topRight: Radius.circular(Radii.m),
                  bottomLeft: Radius.circular(Radii.m),
                  bottomRight: Radius.circular(Radii.m),
                ),
                border: Border.all(color: p.line),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(text, style: context.text.bodyLarge),
                  if (secondary != null) ...[
                    const SizedBox(height: Gap.xs),
                    Text(secondary!, style: context.text.bodySmall),
                  ],
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Thin rounded progress bar.
class SoftProgress extends StatelessWidget {
  const SoftProgress(
      {super.key, required this.value, this.color, this.height = 12});
  final double value;
  final Color? color;
  final double height;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      value: '${(value * 100).round()}%',
      child: ClipRRect(
        borderRadius: BorderRadius.circular(height),
        child: Container(
          height: height,
          color: p.line,
          alignment: Alignment.centerLeft,
          child: TweenAnimationBuilder<double>(
            tween: Tween(end: value.clamp(0, 1)),
            duration: Motion.slow,
            curve: Motion.curve,
            builder: (_, v, _) => FractionallySizedBox(
              widthFactor: v,
              child: Container(
                decoration: BoxDecoration(
                  color: color ?? p.moss,
                  borderRadius: BorderRadius.circular(height),
                ),
                alignment: Alignment.topCenter,
                padding: EdgeInsets.only(
                    top: height * 0.2, left: height * 0.6, right: height * 0.6),
                child: Container(
                  height: height * 0.25,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.28),
                    borderRadius: BorderRadius.circular(height),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class Stars extends StatelessWidget {
  const Stars(this.count, {super.key, this.size = 22, this.max = 3});
  final int count;
  final int max;
  final double size;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      label: '$count of $max stars',
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < max; i++)
            Icon(Icons.star_rounded,
                size: size, color: i < count ? p.star : p.line),
        ],
      ),
    );
  }
}

/// A calm card surface.
class Panel extends StatelessWidget {
  const Panel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(Gap.l),
    this.color,
    this.onTap,
    this.borderColor,
  });
  final Widget child;
  final EdgeInsets padding;
  final Color? color;
  final Color? borderColor;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final content = Container(
      padding: padding,
      decoration: BoxDecoration(
        color: color ?? p.surface,
        borderRadius: BorderRadius.circular(Radii.l),
        border: Border.all(color: borderColor ?? p.line, width: 1.5),
      ),
      child: child,
    );
    if (onTap == null) return content;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(Radii.l),
        onTap: onTap,
        child: content,
      ),
    );
  }
}

/// Keeps content at a comfortable reading width on large screens.
class Readable extends StatelessWidget {
  const Readable({super.key, required this.child, this.maxWidth = 560});
  final Widget child;
  final double maxWidth;

  @override
  Widget build(BuildContext context) => Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth),
          child: child,
        ),
      );
}

class Pill extends StatelessWidget {
  const Pill(this.label, {super.key, this.color, this.icon});
  final String label;
  final Color? color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final c = color ?? p.inkSoft;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: Gap.m, vertical: 5),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(99),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 15, color: c),
            const SizedBox(width: 5),
          ],
          Text(label,
              style: context.text.labelMedium!.copyWith(color: c)),
        ],
      ),
    );
  }
}

/// A page's content as one column on phones and two side by side on wide
/// screens, so a desktop window isn't a narrow strip in the middle.
class TwoColumns extends StatelessWidget {
  const TwoColumns({
    super.key,
    this.header,
    required this.left,
    required this.right,
    this.breakpoint = 1100,
  });

  /// Spans the full width above both columns.
  final Widget? header;
  final List<Widget> left;
  final List<Widget> right;
  final double breakpoint;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      if (c.maxWidth < breakpoint) {
        return ListView(
          padding: const EdgeInsets.all(Gap.l),
          children: [
            Readable(
              maxWidth: 640,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [?header, ...left, ...right],
              ),
            ),
          ],
        );
      }
      return ListView(
        padding: const EdgeInsets.symmetric(horizontal: Gap.xl, vertical: Gap.l),
        children: [
          Readable(
            maxWidth: 1240,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ?header,
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: left)),
                    const SizedBox(width: Gap.xl),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: right)),
                  ],
                ),
              ],
            ),
          ),
        ],
      );
    });
  }
}
