// The door to playing people, in the Play tab below the computer players.
// It opens once stage 1 of the course is done.

import 'package:material_ui/material_ui.dart';

import '../app/app_scope.dart';
import '../app/theme.dart';
import '../board/chess_board.dart';
import '../chess/position.dart';
import '../screens/account_screen.dart';
import '../ui/widgets.dart';
import 'online_entry.dart';
import 'online_local.dart';

class PlayPeopleCard extends StatelessWidget {
  const PlayPeopleCard({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final app = context.app;
    final open = onlineUnlocked(app.course, app.progress);
    final card = Panel(
      key: Key(open ? 'play-people-open' : 'play-people-locked'),
      onTap: open
          ? () => openOnline(context, challengeId: OnlineLocal.instance.pendingChallenge)
          : () => _showLocked(context),
      child: Row(
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(color: open ? p.mossSoft : p.paper, borderRadius: BorderRadius.circular(18)),
            padding: const EdgeInsets.all(6),
            child: Stack(
              children: const [
                Positioned(left: 0, top: 4, child: PieceIcon(Piece(Side.white, PieceType.king), size: 32)),
                Positioned(right: 0, bottom: 0, child: PieceIcon(Piece(Side.black, PieceType.king), size: 32)),
              ],
            ),
          ),
          const SizedBox(width: Gap.l),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: Gap.s,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text('Play people online', style: context.text.titleLarge),
                    if (!open) Pill('Opens after stage 1', key: const Key('play-people-pill'), icon: Icons.lock_outline_rounded),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  open
                      ? 'Friends and players near your level, on Learn Chess or Lichess. Your coach reviews every game with you.'
                      : 'Finish stage 1 first: by then you know a whole game, so games against people feel fair and fun.',
                  style: context.text.bodySmall,
                ),
              ],
            ),
          ),
          if (open) Icon(Icons.chevron_right_rounded, color: p.inkFaint),
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Play people', style: context.text.titleMedium),
        const SizedBox(height: Gap.m),
        open ? card : Opacity(opacity: 0.75, child: card),
      ],
    );
  }

  static Future<void> _showLocked(BuildContext context) => showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        backgroundColor: context.palette.surface,
        builder: (ctx) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.xl),
            child: Readable(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('Playing people opens after stage 1', style: ctx.text.headlineMedium),
                  const SizedBox(height: Gap.s),
                  Text(
                    'Stage 1 takes you from your first move to your first full game. After that, games '
                    'against people are a great way to practise, and the computer players are here until then.',
                    style: ctx.text.bodyMedium!.copyWith(color: ctx.palette.inkSoft),
                  ),
                  const SizedBox(height: Gap.xl),
                  BigButton(label: 'Okay', onPressed: () => Navigator.pop(ctx)),
                ],
              ),
            ),
          ),
        ),
      );
}

/// Shows the challenge the app was opened with (a link), once the learner is
/// past the welcome screen: the online page opens on it when online play is
/// open and they're logged in. Otherwise it stays kept, and a short note says
/// why.
Future<void> handlePendingChallenge(BuildContext context) async {
  final local = OnlineLocal.instance;
  await local.load();
  final id = local.pendingChallenge;
  if (id == null || !context.mounted) return;
  final app = AppScope.read(context);
  final unlocked = onlineUnlocked(app.course, app.progress);
  final sync = app.sync;
  if (sync == null) {
    // This copy has no server, so the link can never be answered here.
    await local.challengeHandled(id);
    if (!context.mounted) return;
  }
  if (unlocked && (sync?.signedIn ?? false)) {
    await openOnline(context, challengeId: id);
    return;
  }
  // Said once a session; the challenge stays kept.
  if (local.pendingNoteShown) return;
  local.pendingNoteShown = true;
  final canLogIn = unlocked && sync != null;
  final logIn = await showModalBottomSheet<bool>(
    context: context,
    showDragHandle: true,
    backgroundColor: context.palette.surface,
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.xl),
        child: Readable(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('A friend sent you a game', style: ctx.text.headlineMedium),
              const SizedBox(height: Gap.s),
              Text(
                sync == null
                    ? 'This copy of the app plays on its own, without the Learn Chess server, so it can\'t answer the challenge.'
                    : !unlocked
                        ? 'Games against people open after stage 1 of the course. Finish it, and the challenge will be waiting under Play, if it\'s still open.'
                        : 'Log in to your Learn Chess account to answer it.',
                key: const Key('pending-challenge-why'),
                style: ctx.text.bodyMedium!.copyWith(color: ctx.palette.inkSoft),
              ),
              const SizedBox(height: Gap.xl),
              if (canLogIn) ...[
                BigButton(label: 'Log in', onPressed: () => Navigator.pop(ctx, true)),
                const SizedBox(height: Gap.m),
              ],
              BigButton(label: 'Okay', outlined: canLogIn, onPressed: () => Navigator.pop(ctx, false)),
            ],
          ),
        ),
      ),
    ),
  );
  if (logIn != true || !context.mounted) return;
  final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => const AccountScreen()));
  if (ok == true && context.mounted && (sync?.signedIn ?? false)) {
    await openOnline(context, challengeId: id);
  }
}
