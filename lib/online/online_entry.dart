// The way into playing people: a one-time age check, then the online page.

import 'package:material_ui/material_ui.dart';

import '../app/theme.dart';
import '../ui/widgets.dart';
import 'online_local.dart';
import 'online_screen.dart';

/// Opens the online page, after the age check the first time. With
/// [challengeId], the page shows that challenge (from a link).
Future<void> openOnline(BuildContext context, {String? challengeId}) async {
  final local = OnlineLocal.instance;
  await local.load();
  if (!context.mounted) return;
  if (!local.ageOk) {
    final ok = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => const AgeCheckScreen()),
    );
    if (ok != true || !context.mounted) return;
  }
  await Navigator.of(context).push(
    MaterialPageRoute<void>(builder: (_) => OnlineScreen(openChallenge: challengeId)),
  );
}

/// Asked once on this device before the first online game, on Learn Chess
/// or Lichess. Pops with true when online play is allowed.
class AgeCheckScreen extends StatelessWidget {
  const AgeCheckScreen({super.key});

  Future<void> _answer(BuildContext context, AgeAnswer a) async {
    await OnlineLocal.instance.setAge(a);
    if (context.mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Scaffold(
      backgroundColor: p.paper,
      appBar: AppBar(title: Text('Playing people', style: context.text.titleLarge)),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(Gap.xl),
          children: [
            Readable(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const CoachSays(
                    'Before you play people online',
                    secondary: 'Playing people online is for players 18 and over, or younger players '
                        'whose parent or guardian says it\'s OK.',
                  ),
                  const SizedBox(height: Gap.xl),
                  Panel(
                    child: Text(
                      'Chat in games is a few friendly preset lines, so nobody can type anything unkind. '
                      'You can always play the computer players instead.',
                      style: context.text.bodyMedium!.copyWith(color: p.inkSoft),
                    ),
                  ),
                  const SizedBox(height: Gap.xl),
                  BigButton(
                    key: const Key('age-adult'),
                    label: 'I\'m 18 or over',
                    onPressed: () => _answer(context, AgeAnswer.adult),
                  ),
                  const SizedBox(height: Gap.m),
                  BigButton(
                    key: const Key('age-guardian'),
                    label: 'My parent or guardian says it\'s OK',
                    outlined: true,
                    onPressed: () => _answer(context, AgeAnswer.guardian),
                  ),
                  const SizedBox(height: Gap.m),
                  TextButton(
                    key: const Key('age-not-now'),
                    onPressed: () => Navigator.of(context).pop(false),
                    child: const Text('Not now'),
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
