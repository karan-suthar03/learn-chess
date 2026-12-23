import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'app/app_scope.dart';
import 'app/smooth_wheel.dart';
import 'app/sound.dart';
import 'app/theme.dart';
import 'lessons/model.dart';
import 'progress/progress.dart';
import 'puzzles/puzzle.dart';
import 'screens/account_screen.dart';
import 'screens/home_screen.dart';
import 'screens/onboarding_screen.dart';
import 'screens/progress_choice_screen.dart';
import 'sync/api.dart';
import 'sync/sync_service.dart';
import 'update/update_prompt.dart';
import 'update/updater.dart';

Future<void> main() async {
  // Like WidgetsFlutterBinding, with smooth mouse-wheel scrolling.
  SmoothWheelBinding.ensureInitialized();
  // The first screen needs the saved progress and the course outline (one
  // small file); a lesson's exercises are fetched when it is opened.
  final progress = Progress();
  final courseFuture = Course.load(rootBundle);
  await progress.load();
  final course = await courseFuture;
  SyncService? sync;
  if (syncUrl.isNotEmpty) {
    sync = SyncService(api: ChessApi(syncUrl), progress: progress);
    await sync.start();
  }
  // The Android app updates itself from GitHub Releases (not on the web).
  if (updatesSupported) Updater.instance = Updater(platform: AndroidUpdatePlatform());
  final sounds = Sounds.instance
    ..enabled = progress.settings.sound
    ..haptics = progress.settings.haptics;
  // Not awaited: sounds load in the background.
  sounds.init();
  // Puzzles (2 MB) are fetched the first time a screen needs them, such as
  // the Play tab; the same widget tree is then shown again with them, so
  // screens keep their state.
  Future<void>? puzzlesLoading;
  late Widget Function(PuzzleBank?) app;
  void loadPuzzles() {
    puzzlesLoading ??= _loadPuzzles().then((bank) {
      if (bank != null) runApp(app(bank));
    });
  }

  app = (puzzles) => LearnChessApp(
      course: course,
      progress: progress,
      sounds: sounds,
      puzzles: puzzles,
      sync: sync,
      loadPuzzles: loadPuzzles);
  runApp(app(null));
}

/// Puzzles are optional: if the packs are missing or broken the app still
/// runs and the puzzle screens say puzzles are on their way.
Future<PuzzleBank?> _loadPuzzles() async {
  try {
    return await PuzzleBank.load(rootBundle);
  } catch (e) {
    debugPrint('Could not load puzzles: $e');
    return null;
  }
}

final _navigator = GlobalKey<NavigatorState>();

class LearnChessApp extends StatelessWidget {
  const LearnChessApp({
    super.key,
    required this.course,
    required this.progress,
    required this.sounds,
    this.puzzles,
    this.sync,
    this.loadPuzzles,
  });

  final Course course;
  final Progress progress;
  final Sounds sounds;
  final PuzzleBank? puzzles;
  final SyncService? sync;
  final VoidCallback? loadPuzzles;

  @override
  Widget build(BuildContext context) {
    return AppScope(
      course: course,
      progress: progress,
      sounds: sounds,
      puzzles: puzzles,
      sync: sync,
      loadPuzzles: loadPuzzles,
      child: ListenableBuilder(
        listenable: progress,
        builder: (context, _) {
          final mode = switch (progress.settings.theme) {
            ThemePref.light => ThemeMode.light,
            ThemePref.dark => ThemeMode.dark,
            ThemePref.system => ThemeMode.system,
          };
          return MaterialApp(
            title: 'Learn Chess',
            debugShowCheckedModeBanner: false,
            theme: buildTheme(Brightness.light),
            darkTheme: buildTheme(Brightness.dark),
            themeMode: mode,
            navigatorKey: _navigator,
            // Esc goes back a screen on desktop and the web (dialogs and
            // sheets close first, as they handle Esc themselves).
            builder: (context, child) => Actions(
              actions: {
                DismissIntent: CallbackAction<DismissIntent>(
                    onInvoke: (_) => _navigator.currentState?.maybePop()),
              },
              child: child!,
            ),
            home: const _Root(),
          );
        },
      ),
    );
  }
}

class _Root extends StatefulWidget {
  const _Root();

  @override
  State<_Root> createState() => _RootState();
}

class _RootState extends State<_Root> with WidgetsBindingObserver {
  SyncService? _sync;
  bool _started = false;

  /// Past the sign-in screen. When an account server is set, everyone signs
  /// up or logs in first; a saved session goes straight in, also offline.
  bool _admitted = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _offerUpdate());
  }

  /// At most once a day, on launch or when the app comes back.
  void _offerUpdate() {
    final ctx = _navigator.currentContext;
    if (ctx != null && ctx.mounted) offerUpdateIfDue(ctx);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final sync = context.app.sync;
    if (_started && sync == _sync) return;
    _started = true;
    _sync?.removeListener(_syncChanged);
    _sync = sync;
    _admitted = sync == null || sync.signedIn;
    sync?.addListener(_syncChanged);
  }

  bool _choosing = false;

  void _syncChanged() {
    final sync = _sync;
    if (sync == null) return;
    // Logged out or the account was deleted: back to the sign-in screen.
    if (_admitted && !sync.signedIn) setState(() => _admitted = false);
    // Logged in with progress on both sides: the learner picks first.
    if ((sync.choice != null) != _choosing) setState(() => _choosing = sync.choice != null);
  }

  @override
  void dispose() {
    _sync?.removeListener(_syncChanged);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Pick up what another device saved while this one was in the background.
    if (state == AppLifecycleState.resumed) {
      AppScope.read(context).sync?.resumed();
      _offerUpdate();
    }
  }

  @override
  Widget build(BuildContext context) {
    final progress = context.app.progress;
    if (!_admitted) {
      // Stays up until signing in has finished (and the account's progress
      // has come down), so a returning learner goes straight home.
      return AccountScreen(onDone: () => setState(() => _admitted = true));
    }
    final choice = _sync?.choice;
    if (choice != null) return ProgressChoiceScreen(choice: choice);
    if (!progress.onboarded) {
      return OnboardingScreen(onDone: () => setState(() {}));
    }
    return const HomeScreen();
  }
}
