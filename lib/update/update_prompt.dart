import 'package:material_ui/material_ui.dart';

import '../app/theme.dart';
import '../ui/widgets.dart';
import 'updater.dart';

bool _busy = false;

/// Checks for an update (at most once a day) and, if there is one, offers it
/// in a gentle sheet. Safe to call often: on launch and when the app comes
/// back to the foreground.
Future<void> offerUpdateIfDue(BuildContext context, {Updater? updater}) async {
  final u = updater ?? Updater.instance;
  if (u == null || _busy) return;
  _busy = true;
  try {
    final Release? release;
    try {
      release = await u.check();
    } catch (e) {
      debugPrint('Update check failed: $e');
      return;
    }
    if (release == null || !context.mounted) return;
    await showUpdateSheet(context, u, release);
  } finally {
    _busy = false;
  }
}

/// "Check for updates" in Settings: always asks, and says when there's none.
Future<void> checkForUpdatesNow(BuildContext context, {Updater? updater}) async {
  final u = updater ?? Updater.instance;
  if (u == null || _busy) return;
  final messenger = ScaffoldMessenger.of(context);
  _busy = true;
  try {
    final Release? release;
    try {
      release = await u.check(force: true);
    } catch (e) {
      messenger.showSnackBar(const SnackBar(
          content: Text('Couldn\'t check for updates. Check your connection and try again.')));
      return;
    }
    if (!context.mounted) return;
    if (release == null) {
      final v = await u.platform.installedVersion();
      messenger.showSnackBar(SnackBar(content: Text('You have the latest version ($v).')));
      return;
    }
    await showUpdateSheet(context, u, release);
  } finally {
    _busy = false;
  }
}

Future<void> showUpdateSheet(BuildContext context, Updater u, Release r) async {
  final update = await showModalBottomSheet<bool>(
    context: context,
    backgroundColor: context.palette.surface,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Readable(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.xl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              CoachSays('A new version is ready: ${r.version}',
                  secondary: 'It takes a minute. Your progress stays as it is.'),
              const SizedBox(height: Gap.xl),
              BigButton(
                key: const Key('update-now'),
                label: 'Update now',
                onPressed: () => Navigator.pop(ctx, true),
              ),
              const SizedBox(height: Gap.s),
              TextButton(
                key: const Key('update-later'),
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Later'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
  if (update != true) {
    await u.postpone(r);
    return;
  }
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _UpdateDialog(updater: u, release: r),
  );
}

enum _Step { downloading, needsPermission, installing, failed }

class _UpdateDialog extends StatefulWidget {
  const _UpdateDialog({required this.updater, required this.release});
  final Updater updater;
  final Release release;

  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<_UpdateDialog> with WidgetsBindingObserver {
  _Step _step = _Step.downloading;
  double _progress = 0;
  String? _error;
  String? _path;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _download();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Back from the "Install unknown apps" switch: carry on by itself.
    if (state == AppLifecycleState.resumed && _step == _Step.needsPermission) _install();
  }

  Future<void> _download() async {
    setState(() {
      _step = _Step.downloading;
      _progress = 0;
      _error = null;
    });
    try {
      _path = await widget.updater.download(widget.release,
          onProgress: (p) => mounted ? setState(() => _progress = p) : null);
      await _install();
    } on UpdateException catch (e) {
      if (mounted) {
        setState(() {
          _step = _Step.failed;
          _error = e.message;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _step = _Step.failed;
          _error = 'The download didn\'t finish. Check your connection and try again.';
        });
      }
    }
  }

  Future<void> _install() async {
    final path = _path;
    if (path == null) return;
    try {
      final r = await widget.updater.install(path);
      if (!mounted) return;
      if (r == InstallResult.needsPermission) {
        setState(() => _step = _Step.needsPermission);
      } else {
        setState(() => _step = _Step.installing);
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _step = _Step.failed;
          _error = 'Android couldn\'t open the installer. Try again.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final (title, body) = switch (_step) {
      _Step.downloading => ('Downloading ${widget.release.version}', null),
      _Step.needsPermission => (
          'One-time step',
          'Android asks you to allow updates from Learn Chess once. Tap Open settings, '
              'switch on "Allow from this source", then come back here.'
        ),
      _Step.installing => (
          'Ready to install',
          'Tap Update on the Android screen. The app restarts on the new version.'
        ),
      _Step.failed => ('Update didn\'t finish', _error),
    };
    return AlertDialog(
      backgroundColor: p.surface,
      title: Text(title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_step == _Step.downloading) ...[
            LinearProgressIndicator(
              key: const Key('update-progress'),
              value: _progress,
              color: p.moss,
              backgroundColor: p.mossSoft,
            ),
            const SizedBox(height: Gap.s),
            Text('${(_progress * 100).round()}%', style: context.text.bodySmall),
          ],
          if (body != null) Text(body, key: const Key('update-message')),
        ],
      ),
      actions: switch (_step) {
        _Step.downloading => const [],
        _Step.needsPermission => [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Not now')),
            TextButton(
              key: const Key('update-open-settings'),
              onPressed: widget.updater.platform.openInstallSettings,
              child: const Text('Open settings'),
            ),
          ],
        _Step.installing => [
            TextButton(onPressed: _install, child: const Text('Open installer again')),
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
          ],
        _Step.failed => [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
            TextButton(
              key: const Key('update-retry'),
              onPressed: _download,
              child: const Text('Try again'),
            ),
          ],
      },
    );
  }
}
