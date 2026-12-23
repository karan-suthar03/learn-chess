import 'package:material_ui/material_ui.dart';

import '../app/app_scope.dart';
import '../app/theme.dart';
import '../app/version.dart';
import '../lessons/model.dart';
import '../progress/progress.dart';
import '../sync/sync_service.dart';
import '../ui/widgets.dart';

/// What one copy of progress holds, in a few facts.
class ProgressSummary {
  ProgressSummary({
    required this.lessonsDone,
    required this.lessonsTotal,
    required this.place,
    required this.rating,
    required this.games,
    required this.puzzlesSolved,
    required this.lastActive,
    required this.savedBy,
  });

  factory ProgressSummary.of(Map<String, dynamic> json, Course course, {required String savedBy}) {
    final p = Progress.preview(json);
    final ids = course.lessons.map((l) => l.id).toSet();
    final next = p.nextLesson(course);
    String place;
    if (next == null) {
      place = 'Every lesson done';
    } else {
      final unit = course.unitOf(next);
      final stage = course.stages.firstWhere((s) => s.units.contains(unit));
      place = 'Stage ${stage.number}, ${unit.title}';
    }
    DateTime? last = p.updatedAt;
    if (last == null && p.activeDays.isNotEmpty) {
      last = DateTime.tryParse((p.activeDays.toList()..sort()).last);
    }
    return ProgressSummary(
      lessonsDone: p.lessons.keys.where(ids.contains).length,
      lessonsTotal: ids.length,
      place: place,
      rating: p.gameRating.rating.round(),
      games: p.games.length,
      puzzlesSolved: p.puzzlesSolved,
      lastActive: last?.toLocal(),
      savedBy: savedBy,
    );
  }

  final int lessonsDone;
  final int lessonsTotal;
  final String place;
  final int rating;
  final int games;
  final int puzzlesSolved;
  final DateTime? lastActive;
  final String savedBy;
}

String _date(DateTime? d) {
  if (d == null) return 'Not recorded';
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  final h = d.hour.toString().padLeft(2, '0'), m = d.minute.toString().padLeft(2, '0');
  return '${d.day} ${months[d.month - 1]} ${d.year}, $h:$m';
}

/// Who saved the account's copy, from the note the app adds when uploading.
String accountSavedBy(Map<String, dynamic> json) {
  final by = json['by'];
  if (by is Map && by['app'] is String) {
    final v = by['v'] is String ? ', version ${by['v']}' : '';
    return 'Saved by ${by['app']}$v';
  }
  return 'Saved by an earlier version of the app';
}

/// After logging in, when this device and the account hold different
/// progress: shows both side by side and lets the learner choose.
class ProgressChoiceScreen extends StatefulWidget {
  const ProgressChoiceScreen({super.key, required this.choice});
  final ProgressChoice choice;

  @override
  State<ProgressChoiceScreen> createState() => _ProgressChoiceScreenState();
}

class _ProgressChoiceScreenState extends State<ProgressChoiceScreen> {
  bool _busy = false;

  Future<void> _pick(ProgressPick pick, ProgressSummary device, ProgressSummary account) async {
    if (pick != ProgressPick.combine) {
      final keep = pick == ProgressPick.keepDevice;
      final gone = keep ? account : device;
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: ctx.palette.surface,
          title: Text(keep ? 'Replace your account\'s progress?' : 'Replace this device\'s progress?'),
          content: Text(
            '${keep ? 'Your account\'s' : 'This device\'s'} progress (${gone.lessonsDone} of ${gone.lessonsTotal} lessons, '
            '${gone.place}) will be replaced by ${keep ? 'this device\'s' : 'your account\'s'}, on every device. '
            'A copy of it stays on this device, and you can bring it back in Settings.',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Go back')),
            TextButton(
              key: const Key('choice-confirm'),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text('Replace it', style: TextStyle(color: ctx.palette.clay)),
            ),
          ],
        ),
      );
      if (ok != true) return;
    }
    if (!mounted) return;
    setState(() => _busy = true);
    try {
      await context.app.sync!.choose(pick);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final course = context.app.course;
    final device = ProgressSummary.of(widget.choice.device, course,
        savedBy: 'On $appPlatform, version $appVersion');
    final account = ProgressSummary.of(widget.choice.account, course,
        savedBy: accountSavedBy(widget.choice.account));
    final wide = MediaQuery.sizeOf(context).width >= 720;
    final cards = [
      _SummaryCard(key: const Key('choice-device'), title: 'On this device', icon: Icons.smartphone_rounded, s: device),
      _SummaryCard(key: const Key('choice-account'), title: 'In your account', icon: Icons.cloud_outlined, s: account),
    ];
    return Scaffold(
      backgroundColor: p.paper,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(Gap.xl),
          children: [
            Readable(
              maxWidth: 820,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('Your progress is in two places', style: context.text.displaySmall),
                  const SizedBox(height: Gap.s),
                  Text(
                    'This device and your account each have progress, and they differ. Choose what to keep. Nothing changes until you do.',
                    style: context.text.bodyLarge!.copyWith(color: p.inkSoft),
                  ),
                  const SizedBox(height: Gap.xl),
                  if (wide)
                    IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(child: cards[0]),
                          const SizedBox(width: Gap.l),
                          Expanded(child: cards[1]),
                        ],
                      ),
                    )
                  else ...[
                    cards[0],
                    const SizedBox(height: Gap.m),
                    cards[1],
                  ],
                  const SizedBox(height: Gap.xl),
                  BigButton(
                    key: const Key('choice-combine'),
                    label: 'Combine both',
                    onPressed: _busy ? null : () => _pick(ProgressPick.combine, device, account),
                  ),
                  const SizedBox(height: Gap.xs),
                  Text(
                    'Recommended. Keeps every lesson, game and review from both. Nothing is lost.',
                    style: context.text.bodySmall,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: Gap.l),
                  BigButton(
                    key: const Key('choice-device-keep'),
                    label: 'Keep this device\'s progress',
                    outlined: true,
                    onPressed: _busy ? null : () => _pick(ProgressPick.keepDevice, device, account),
                  ),
                  const SizedBox(height: Gap.xs),
                  Text('Replaces what\'s in your account.', style: context.text.bodySmall, textAlign: TextAlign.center),
                  const SizedBox(height: Gap.l),
                  BigButton(
                    key: const Key('choice-account-use'),
                    label: 'Use my account\'s progress',
                    outlined: true,
                    onPressed: _busy ? null : () => _pick(ProgressPick.useAccount, device, account),
                  ),
                  const SizedBox(height: Gap.xs),
                  Text('Replaces what\'s on this device.', style: context.text.bodySmall, textAlign: TextAlign.center),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({super.key, required this.title, required this.icon, required this.s});
  final String title;
  final IconData icon;
  final ProgressSummary s;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    Widget fact(String label, String value) => Padding(
          padding: const EdgeInsets.only(top: Gap.s),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(width: 110, child: Text(label, style: context.text.bodySmall)),
              Expanded(child: Text(value, style: context.text.bodyMedium)),
            ],
          ),
        );
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: p.moss),
              const SizedBox(width: Gap.s),
              Text(title, style: context.text.titleLarge),
            ],
          ),
          const SizedBox(height: Gap.s),
          SoftProgress(value: s.lessonsTotal == 0 ? 0 : s.lessonsDone / s.lessonsTotal, height: 8),
          fact('Lessons', '${s.lessonsDone} of ${s.lessonsTotal} done'),
          fact('Up to', s.place),
          fact('Game rating', s.games == 0 ? 'No games yet' : '${s.rating} (${s.games} game${s.games == 1 ? '' : 's'})'),
          fact('Puzzles', '${s.puzzlesSolved} solved'),
          fact('Last active', _date(s.lastActive)),
          fact('Saved', s.savedBy),
        ],
      ),
    );
  }
}
