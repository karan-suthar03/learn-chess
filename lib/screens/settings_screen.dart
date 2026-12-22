import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/app_scope.dart';
import '../app/theme.dart';
import '../progress/progress.dart';
import '../ui/widgets.dart';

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
                  subtitle: Text('Everything is stored on this device. Keep a copy to move it.',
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
                  subtitle: Text('Deletes all progress on this device', style: context.text.bodySmall),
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
        content: const Text('This deletes your lessons, reviews, games and streak on this device. It can\'t be undone.'),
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
