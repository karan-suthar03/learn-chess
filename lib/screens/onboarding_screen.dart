import 'package:material_ui/material_ui.dart';

import '../app/app_scope.dart';
import '../app/theme.dart';
import '../board/chess_board.dart';
import '../chess/position.dart';
import '../ui/widgets.dart';
import 'account_screen.dart';

/// A short, calm welcome: one question about experience and one about time,
/// then straight into the first lesson.
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key, required this.onDone});
  final VoidCallback onDone;

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  int _page = 0;
  String? _level;
  int _minutes = 10;

  void _finish() {
    final progress = context.app.progress;
    progress.settings.dailyMinutes = _minutes;
    progress.startLessonId = switch (_level) {
      'moves' => 'u08-l1',
      'games' => 'u12-l1',
      _ => null,
    };
    progress.onboarded = true;
    progress.save();
    widget.onDone();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Scaffold(
      backgroundColor: p.paper,
      body: SafeArea(
        child: Readable(
          child: Padding(
            padding: const EdgeInsets.all(Gap.xl),
            child: AnimatedSwitcher(
              duration: Motion.slow,
              child: KeyedSubtree(
                key: ValueKey(_page),
                child: switch (_page) {
                  0 => _welcome(),
                  1 => _experience(),
                  _ => _time(),
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _welcome() {
    final p = context.palette;
    return Column(
      children: [
        const Spacer(),
        SizedBox(
          width: 240,
          child: ChessBoard(
            position: Position.fromFen('8/8/8/3k4/8/2N5/8/4K3 w - - 0 1'),
            window: BoardWindow.parse('a1-f6'),
            interactive: false,
            showCoordinates: false,
            arrows: [BoardArrow(parseSquare('c3'), parseSquare('e4'), kind: MarkKind.good)],
          ),
        ),
        const SizedBox(height: Gap.xxl),
        Text('Learn chess, calmly', style: context.text.displayMedium, textAlign: TextAlign.center),
        const SizedBox(height: Gap.m),
        Text(
          'Short lessons on small boards, a coach who plays with you, and reviews that make sure you never forget what you learn.',
          style: context.text.bodyLarge!.copyWith(color: p.inkSoft),
          textAlign: TextAlign.center,
        ),
        const Spacer(),
        BigButton(label: 'Get started', onPressed: () => setState(() => _page = 1)),
        if (context.app.sync != null) ...[
          const SizedBox(height: Gap.m),
          TextButton(
            key: const Key('onboarding-login'),
            onPressed: () => Navigator.of(context).push<bool>(MaterialPageRoute(
                builder: (_) => const AccountScreen(createAccount: false))),
            child: const Text('I already have an account'),
          ),
        ],
      ],
    );
  }

  Widget _experience() {
    Widget option(String key, String title, String sub) {
      final p = context.palette;
      final selected = _level == key;
      return Padding(
        padding: const EdgeInsets.only(bottom: Gap.m),
        child: Panel(
          borderColor: selected ? p.moss : null,
          color: selected ? p.mossSoft : null,
          onTap: () => setState(() => _level = key),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: context.text.titleMedium),
                    Text(sub, style: context.text.bodySmall),
                  ],
                ),
              ),
              Icon(selected ? Icons.radio_button_checked : Icons.radio_button_off,
                  color: selected ? p.moss : p.inkFaint),
            ],
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Spacer(),
        const CoachSays('Hi, I\'m your coach. How much chess do you know?'),
        const SizedBox(height: Gap.xl),
        option('new', 'I\'m brand new', 'Start from the very first square.'),
        option('moves', 'I know how the pieces move', 'Skip ahead to capturing safely and checkmate.'),
        option('games', 'I\'ve played some games', 'Start with piece values and good habits.'),
        const Spacer(),
        BigButton(
          label: 'Continue',
          onPressed: _level == null ? null : () => setState(() => _page = 2),
        ),
      ],
    );
  }

  Widget _time() {
    final p = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Spacer(),
        const CoachSays('How much time would you like to spend on a normal day?',
            secondary: 'Small and steady beats long and rare. You can change this any time.'),
        const SizedBox(height: Gap.xl),
        for (final m in const [5, 10, 15, 20])
          Padding(
            padding: const EdgeInsets.only(bottom: Gap.m),
            child: Panel(
              borderColor: _minutes == m ? p.moss : null,
              color: _minutes == m ? p.mossSoft : null,
              onTap: () => setState(() => _minutes = m),
              child: Row(
                children: [
                  Text('$m minutes', style: context.text.titleMedium),
                  const Spacer(),
                  Text(switch (m) { 5 => 'Light', 10 => 'Steady', 15 => 'Keen', _ => 'Serious' },
                      style: context.text.bodySmall),
                ],
              ),
            ),
          ),
        const Spacer(),
        BigButton(label: 'Start learning', onPressed: _finish),
      ],
    );
  }
}
