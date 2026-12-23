import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'app/app_scope.dart';
import 'app/sound.dart';
import 'app/theme.dart';
import 'lessons/model.dart';
import 'progress/progress.dart';
import 'puzzles/puzzle.dart';
import 'screens/home_screen.dart';
import 'screens/onboarding_screen.dart';
import 'sync/api.dart';
import 'sync/sync_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final puzzlesFuture = _loadPuzzles();
  final course = await Course.load(rootBundle);
  final puzzles = await puzzlesFuture;
  final progress = Progress();
  await progress.load();
  SyncService? sync;
  if (syncUrl.isNotEmpty) {
    sync = SyncService(api: ChessApi(syncUrl), progress: progress);
    await sync.start();
  }
  final sounds = Sounds.instance
    ..enabled = progress.settings.sound
    ..haptics = progress.settings.haptics;
  // Not awaited: sounds load in the background.
  sounds.init();
  runApp(LearnChessApp(
      course: course,
      progress: progress,
      sounds: sounds,
      puzzles: puzzles,
      sync: sync));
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

class LearnChessApp extends StatelessWidget {
  const LearnChessApp({
    super.key,
    required this.course,
    required this.progress,
    required this.sounds,
    this.puzzles,
    this.sync,
  });

  final Course course;
  final Progress progress;
  final Sounds sounds;
  final PuzzleBank? puzzles;
  final SyncService? sync;

  @override
  Widget build(BuildContext context) {
    return AppScope(
      course: course,
      progress: progress,
      sounds: sounds,
      puzzles: puzzles,
      sync: sync,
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
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Pick up what another device saved while this one was in the background.
    if (state == AppLifecycleState.resumed) AppScope.read(context).sync?.resumed();
  }

  @override
  Widget build(BuildContext context) {
    final progress = context.app.progress;
    if (!progress.onboarded) {
      return OnboardingScreen(onDone: () => setState(() {}));
    }
    return const HomeScreen();
  }
}
