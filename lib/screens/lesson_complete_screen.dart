import 'package:material_ui/material_ui.dart';

import '../app/app_scope.dart';
import '../app/flows.dart';
import '../app/theme.dart';
import '../lessons/session.dart';
import '../ui/widgets.dart';

class LessonCompleteScreen extends StatelessWidget {
  const LessonCompleteScreen({
    super.key,
    required this.title,
    required this.result,
    required this.firstTime,
    required this.streakBefore,
    required this.isCheckpoint,
  });

  final String title;
  final SessionResult result;
  final bool firstTime;
  final int streakBefore;
  final bool isCheckpoint;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final app = context.app;
    final progress = app.progress;
    final streak = progress.streak;
    final minutes = result.duration.inSeconds / 60;
    final accuracy = (result.accuracy * 100).round();
    final patterns = result.patternRecall.length;
    final headline = isCheckpoint
        ? Flows.checkpointGrade(result.accuracy)
        : result.stars == 3
            ? 'Lesson complete'
            : 'Lesson done';
    final sub = isCheckpoint
        ? (result.accuracy >= 0.6
            ? 'You\'re ready for the next stage.'
            : 'Worth another pass before moving on. The ideas that slipped will come back in review.')
        : result.stars == 3
            ? 'Clean and steady.'
            : 'The trickier ideas will come back in your reviews, so they stick.';
    return Scaffold(
      backgroundColor: p.paper,
      body: SafeArea(
        child: Readable(
          child: Padding(
            padding: const EdgeInsets.all(Gap.xl),
            child: Column(
              children: [
                Expanded(
                  child: Center(
                    child: SingleChildScrollView(
                      child: Column(
                        children: [
                          TweenAnimationBuilder<double>(
                            tween: Tween(begin: 0.5, end: 1),
                            duration: const Duration(milliseconds: 700),
                            curve: Curves.elasticOut,
                            builder: (_, s, child) =>
                                Transform.scale(scale: s, child: child),
                            child: const CoachAvatar(size: 96, mood: CoachMood.happy),
                          ),
                          const SizedBox(height: Gap.xl),
                          Text(headline,
                              style: context.text.displaySmall,
                              textAlign: TextAlign.center),
                          const SizedBox(height: Gap.s),
                          Text(title,
                              style: context.text.titleSmall,
                              textAlign: TextAlign.center),
                          const SizedBox(height: Gap.l),
                          Stars(result.stars, size: 40),
                          const SizedBox(height: Gap.l),
                          Text(sub,
                              style: context.text.bodyLarge!.copyWith(color: p.inkSoft),
                              textAlign: TextAlign.center),
                          const SizedBox(height: Gap.xl),
                          Row(
                            children: [
                              Expanded(
                                  child: _Stat(
                                      label: 'First try',
                                      value: '$accuracy%',
                                      color: p.moss)),
                              const SizedBox(width: Gap.m),
                              Expanded(
                                  child: _Stat(
                                      label: 'Time',
                                      value: minutes < 1
                                          ? '<1 min'
                                          : '${minutes.round()} min',
                                      color: p.sky)),
                              const SizedBox(width: Gap.m),
                              Expanded(
                                  child: _Stat(
                                      label: 'Ideas saved',
                                      value: '$patterns',
                                      color: p.amber)),
                            ],
                          ),
                          if (streak > streakBefore && streak > 1) ...[
                            const SizedBox(height: Gap.l),
                            Pill('$streak days in a row',
                                color: p.amber, icon: Icons.local_fire_department_rounded),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: Gap.m),
                Text(
                  'Saved ideas come back for a quick review just before you\'d forget them.',
                  style: context.text.bodySmall,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: Gap.l),
                BigButton(
                  label: 'Continue',
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.label, required this.value, required this.color});
  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Panel(
      padding: const EdgeInsets.symmetric(vertical: Gap.m, horizontal: Gap.s),
      borderColor: color.withValues(alpha: 0.4),
      child: Column(
        children: [
          Text(label.toUpperCase(),
              style: context.text.labelSmall!.copyWith(color: color)),
          const SizedBox(height: Gap.xs),
          Text(value, style: context.text.headlineSmall),
        ],
      ),
    );
  }
}
