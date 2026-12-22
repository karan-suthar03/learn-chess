import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'app/app_scope.dart';
import 'app/sound.dart';
import 'app/theme.dart';
import 'lessons/model.dart';
import 'progress/progress.dart';
import 'screens/home_screen.dart';
import 'screens/onboarding_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final course = await Course.load(rootBundle);
  final progress = Progress();
  await progress.load();
  final sounds = Sounds.instance
    ..enabled = progress.settings.sound
    ..haptics = progress.settings.haptics;
  // Not awaited: sounds load in the background.
  sounds.init();
  runApp(LearnChessApp(course: course, progress: progress, sounds: sounds));
}

class LearnChessApp extends StatelessWidget {
  const LearnChessApp({
    super.key,
    required this.course,
    required this.progress,
    required this.sounds,
  });

  final Course course;
  final Progress progress;
  final Sounds sounds;

  @override
  Widget build(BuildContext context) {
    return AppScope(
      course: course,
      progress: progress,
      sounds: sounds,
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

class _RootState extends State<_Root> {
  @override
  Widget build(BuildContext context) {
    final progress = context.app.progress;
    if (!progress.onboarded) {
      return OnboardingScreen(onDone: () => setState(() {}));
    }
    return const HomeScreen();
  }
}
