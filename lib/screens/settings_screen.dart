import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/app_scope.dart';
import '../app/theme.dart';
import '../progress/progress.dart';
import '../sync/api.dart';
import '../sync/sync_service.dart';
import '../ui/widgets.dart';
import '../update/update_prompt.dart';
import '../update/updater.dart';
import 'account_screen.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final app = context.app;
    final progress = app.progress;
    final s = progress.settings;

    void update(VoidCallback change) {
      change();
      app.sounds.enabled = s.sound;
      app.sounds.haptics = s.haptics;
      progress.save();
    }

    Widget toggle(String title, String subtitle, bool value, ValueChanged<bool> onChanged) =>
        SwitchListTile(
          value: value,
          onChanged: (v) => update(() => onChanged(v)),
          activeThumbColor: p.moss,
          title: Text(title, style: context.text.titleMedium),
          subtitle: Text(subtitle, style: context.text.bodySmall),
        );

    return Scaffold(
      backgroundColor: p.paper,
      appBar: AppBar(title: Text('Settings', style: context.text.titleLarge)),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: Gap.m),
        children: [
          Readable(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (app.sync != null) _AccountSection(app.sync!),
                _Section('Learning'),
                ListTile(
                  title: Text('Daily goal', style: context.text.titleMedium),
                  subtitle: Text('A small goal you can meet on busy days',
                      style: context.text.bodySmall),
                  trailing: DropdownButton<int>(
                    value: s.dailyMinutes,
                    underline: const SizedBox(),
                    items: [
                      for (final m in const [5, 10, 15, 20, 30])
                        DropdownMenuItem(value: m, child: Text('$m min')),
                    ],
                    onChanged: (v) => update(() => s.dailyMinutes = v ?? 10),
                  ),
                ),
                toggle('Coach during games',
                    'Asks "Are you sure?" before a move that loses a piece', s.coach,
                    (v) => s.coach = v),
                toggle('Show my rating',
                    'Shown as a range once it has settled', s.showRating,
                    (v) => s.showRating = v),
                _Section('Board'),
                toggle('Coordinates', 'Letters and numbers on the board edge',
                    s.coordinates, (v) => s.coordinates = v),
                toggle('Show possible moves', 'Dots on squares a piece can move to',
                    s.legalMoves, (v) => s.legalMoves = v),
                _Section('Sound and feel'),
                toggle('Sounds', 'Soft wooden move sounds and chimes', s.sound,
                    (v) => s.sound = v),
                toggle('Vibration', 'Gentle taps on Android', s.haptics,
                    (v) => s.haptics = v),
                ListTile(
                  title: Text('Theme', style: context.text.titleMedium),
                  trailing: SegmentedButton<ThemePref>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(value: ThemePref.system, label: Text('Auto')),
                      ButtonSegment(value: ThemePref.light, label: Text('Light')),
                      ButtonSegment(value: ThemePref.dark, label: Text('Dark')),
                    ],
                    selected: {s.theme},
                    onSelectionChanged: (v) => update(() => s.theme = v.first),
                  ),
                ),
                _Section('Your data'),
                ListTile(
                  leading: Icon(Icons.download_rounded, color: p.inkSoft),
                  title: Text('Copy a backup', style: context.text.titleMedium),
                  subtitle: Text(
                      app.sync?.signedIn == true
                          ? 'Saved on this device and in your account. A copy is handy too.'
                          : 'Everything is stored on this device. Keep a copy to move it.',
                      style: context.text.bodySmall),
                  onTap: () async {
                    await Clipboard.setData(ClipboardData(text: progress.export()));
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Backup copied to the clipboard')));
                    }
                  },
                ),
                ListTile(
                  leading: Icon(Icons.upload_rounded, color: p.inkSoft),
                  title: Text('Restore a backup', style: context.text.titleMedium),
                  onTap: () => _restore(context),
                ),
                ListTile(
                  leading: Icon(Icons.delete_outline_rounded, color: p.clay),
                  title: Text('Start over', style: context.text.titleMedium!.copyWith(color: p.clay)),
                  subtitle: Text(
                      app.sync?.signedIn == true
                          ? 'Deletes all progress on this device and in your account'
                          : 'Deletes all progress on this device',
                      style: context.text.bodySmall),
                  onTap: () => _reset(context),
                ),
                _Section('About'),
                ListTile(
                  title: Text('Learn Chess', style: context.text.titleMedium),
                  subtitle: Text(
                      'Free software under the GPL-3.0 license. Pieces by Colin M.L. Burnett. Sounds made for this app.',
                      style: context.text.bodySmall),
                  onTap: () => showLicensePage(context: context, applicationName: 'Learn Chess'),
                ),
                if (Updater.instance != null)
                  ListTile(
                    key: const Key('check-updates'),
                    leading: Icon(Icons.system_update_rounded, color: context.palette.moss),
                    title: Text('Check for updates', style: context.text.titleMedium),
                    subtitle: Text('The app also checks once a day by itself',
                        style: context.text.bodySmall),
                    onTap: () => checkForUpdatesNow(context),
                  ),
                const SizedBox(height: Gap.xl),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _restore(BuildContext context) async {
    final controller = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: ctx.palette.surface,
        title: const Text('Restore a backup'),
        content: TextField(
          controller: controller,
          maxLines: 6,
          decoration: const InputDecoration(hintText: 'Paste your backup here'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Restore')),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    final done = await context.app.progress.import(controller.text);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(done ? 'Backup restored' : 'That doesn\'t look like a backup')));
    }
  }

  Future<void> _reset(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: ctx.palette.surface,
        title: const Text('Start over?'),
        content: Text(context.app.sync?.signedIn == true
            ? 'This deletes your lessons, reviews, games and streak on this device and in your account, on every device you use. It can\'t be undone.'
            : 'This deletes your lessons, reviews, games and streak on this device. It can\'t be undone.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text('Delete everything', style: TextStyle(color: ctx.palette.clay))),
        ],
      ),
    );
    if (ok == true && context.mounted) {
      await context.app.progress.reset();
      if (context.mounted) Navigator.of(context).popUntil((r) => r.isFirst);
    }
  }
}

/// Logged out: an invitation to save progress to an account. Logged in: the
/// account, whether it's up to date, and ways to log out or delete it.
class _AccountSection extends StatelessWidget {
  const _AccountSection(this.sync);
  final SyncService sync;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: sync,
      builder: (context, _) {
        final p = context.palette;
        if (!sync.signedIn) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _Section('Account'),
              ListTile(
                key: const Key('account-create'),
                leading: Icon(Icons.cloud_upload_outlined, color: p.moss),
                title: Text('Save your progress to an account', style: context.text.titleMedium),
                subtitle: Text('Then carry on from the web or another phone',
                    style: context.text.bodySmall),
                onTap: () => _open(context, create: true),
              ),
              ListTile(
                key: const Key('account-login'),
                leading: Icon(Icons.login_rounded, color: p.inkSoft),
                title: Text('Log in', style: context.text.titleMedium),
                onTap: () => _open(context, create: false),
              ),
            ],
          );
        }
        final (status, icon, color) = switch (sync.state) {
          SyncState.syncing => ('Saving to your account…', Icons.sync_rounded, p.inkSoft),
          SyncState.offline => (
              'Saved on this device. It goes to your account when you\'re back online.',
              Icons.cloud_off_rounded,
              p.amber
            ),
          SyncState.needsLogin => (
              'Log in again to keep saving to your account.',
              Icons.cloud_off_rounded,
              p.clay
            ),
          SyncState.error => (
              sync.message ?? 'Couldn\'t save to your account.',
              Icons.error_outline_rounded,
              p.clay
            ),
          _ => (
              sync.lastSynced == null ? 'Saved to your account' : 'Saved to your account ${_ago(sync.lastSynced!)}',
              Icons.cloud_done_outlined,
              p.moss
            ),
        };
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _Section('Account'),
            ListTile(
              key: const Key('account-status'),
              leading: Icon(icon, color: color),
              title: Text(sync.email ?? '', style: context.text.titleMedium),
              subtitle: Text(status, style: context.text.bodySmall),
              trailing: sync.state == SyncState.needsLogin
                  ? TextButton(
                      onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                          builder: (_) => AccountScreen(createAccount: false, email: sync.email))),
                      child: const Text('Log in'))
                  : IconButton(
                      tooltip: 'Save now',
                      icon: Icon(Icons.refresh_rounded, color: p.inkSoft),
                      onPressed: sync.state == SyncState.syncing ? null : sync.syncNow,
                    ),
            ),
            if (sync.replacedCopy() case final b?)
              ListTile(
                key: const Key('account-restore-replaced'),
                leading: Icon(Icons.history_rounded, color: p.inkSoft),
                title: Text('Bring back the replaced progress', style: context.text.titleMedium),
                subtitle: Text(
                    'The progress ${b.from == 'account' ? 'your account had' : 'this device had'} before you chose at log in',
                    style: context.text.bodySmall),
                onTap: () => _restoreReplaced(context),
              ),
            ListTile(
              key: const Key('account-logout'),
              leading: Icon(Icons.logout_rounded, color: p.inkSoft),
              title: Text('Log out', style: context.text.titleMedium),
              subtitle: Text('Your progress stays in your account', style: context.text.bodySmall),
              onTap: () => _logOut(context),
            ),
            ListTile(
              key: const Key('account-delete'),
              leading: Icon(Icons.person_remove_outlined, color: p.clay),
              title: Text('Delete account', style: context.text.titleMedium!.copyWith(color: p.clay)),
              subtitle: Text('Removes your account and its saved progress from the server',
                  style: context.text.bodySmall),
              onTap: () => _delete(context),
            ),
          ],
        );
      },
    );
  }

  static String _ago(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 1) return 'just now';
    if (d.inMinutes < 60) return '${d.inMinutes} min ago';
    if (d.inHours < 24) return '${d.inHours} h ago';
    return '${d.inDays} d ago';
  }

  Future<void> _open(BuildContext context, {required bool create}) async {
    final ok = await Navigator.of(context)
        .push<bool>(MaterialPageRoute(builder: (_) => AccountScreen(createAccount: create)));
    if (ok == true && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(create ? 'Account created. Your progress is saved.' : 'Logged in. Your progress is back.')));
    }
  }

  Future<void> _restoreReplaced(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: ctx.palette.surface,
        title: const Text('Bring back the replaced progress?'),
        content: const Text(
            'It replaces your current progress here and in your account. Your current progress is kept as a copy, so you can switch back the same way.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Bring it back')),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    if (await sync.restoreReplaced()) {
      messenger.showSnackBar(const SnackBar(content: Text('Your earlier progress is back.')));
    }
  }

  Future<void> _logOut(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    if (await sync.logOut()) {
      messenger.showSnackBar(const SnackBar(content: Text('Logged out. Your progress is safe in your account.')));
      if (context.mounted) Navigator.of(context).popUntil((r) => r.isFirst);
      return;
    }
    if (!context.mounted) return;
    final force = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: ctx.palette.surface,
        title: const Text('Log out anyway?'),
        content: const Text(
            'Your latest progress hasn\'t reached your account yet, because the server can\'t be reached. If you log out now, what you did since the last save stays behind.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Stay logged in')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text('Log out', style: TextStyle(color: ctx.palette.clay))),
        ],
      ),
    );
    if (force == true) {
      await sync.logOut(force: true);
      if (context.mounted) Navigator.of(context).popUntil((r) => r.isFirst);
    }
  }

  Future<void> _delete(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: ctx.palette.surface,
        title: const Text('Delete your account?'),
        content: Text(
            'This removes ${sync.email} and its saved progress from the server, for every device. Progress on this device stays here. It can\'t be undone.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text('Delete account', style: TextStyle(color: ctx.palette.clay))),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      await sync.deleteAccount();
      messenger.showSnackBar(const SnackBar(content: Text('Account deleted')));
      if (context.mounted) Navigator.of(context).popUntil((r) => r.isFirst);
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }
}

class _Section extends StatelessWidget {
  const _Section(this.title);
  final String title;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(Gap.l, Gap.xl, Gap.l, Gap.s),
        child: Text(title.toUpperCase(),
            style: context.text.labelMedium!.copyWith(color: context.palette.moss)),
      );
}
