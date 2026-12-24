// Controls answer taps wherever they are drawn, and screens fit small phones
// and large text. Set SHOTS=/some/dir to also save pictures of the home screen.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learn_chess/app/app_scope.dart';
import 'package:learn_chess/app/sound.dart';
import 'package:learn_chess/app/theme.dart';
import 'package:learn_chess/lessons/model.dart';
import 'package:learn_chess/lessons/session.dart';
import 'package:learn_chess/progress/progress.dart';
import 'package:learn_chess/screens/home_screen.dart';
import 'package:learn_chess/screens/lesson_complete_screen.dart';
import 'package:learn_chess/screens/onboarding_screen.dart';
import 'package:learn_chess/screens/settings_screen.dart';
import 'package:learn_chess/screens/training_log_screen.dart';
import 'package:learn_chess/ui/lesson_tools.dart';
import 'package:learn_chess/ui/widgets.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

final shots = Platform.environment['SHOTS'];
final _boundary = GlobalKey();

Lesson lesson(int i, {bool checkpoint = false}) => Lesson(
      id: 'l$i',
      title: checkpoint ? 'Checkpoint: the whole unit' : 'Lesson number $i',
      goal: 'Learn thing $i.',
      isCheckpoint: checkpoint,
      exercises: [
        Exercise.fromJson({'id': 'e$i', 'type': 'show', 'prompt': 'Look.'}),
      ],
    );

/// Ten lessons, so the wave reaches furthest right (third) and left (seventh).
Course course() => Course([
      Stage(
        id: 's',
        number: 1,
        title: 'First steps',
        band: '0-400',
        description: 'The pieces and how they move.',
        units: [
          Unit(id: 'u', title: 'Unit', subtitle: 'Moves', icon: 'r', lessons: [
            for (var i = 0; i < 10; i++) lesson(i, checkpoint: i == 4 || i == 9),
          ]),
        ],
      ),
    ]);

Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 8; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

Future<Progress> pump(
  WidgetTester t, {
  required Size size,
  required Widget home,
  double textScale = 1,
  int done = 8,
  Brightness brightness = Brightness.light,
}) async {
  t.view.physicalSize = size * 2;
  t.view.devicePixelRatio = 2;
  addTearDown(t.view.reset);
  SharedPreferences.setMockInitialValues({});
  final c = course();
  final progress = Progress();
  await t.runAsync(progress.load);
  for (final l in c.lessons.take(done)) {
    progress.completeLesson(l, stars: 3, accuracy: 1);
  }
  await t.pumpWidget(AppScope(
    course: c,
    progress: progress,
    sounds: Sounds(useDefaultBackend: false)..haptics = false,
    child: RepaintBoundary(
      key: _boundary,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildTheme(brightness),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: home,
      ),
    ),
  ));
  await settle(t);
  return progress;
}

Future<void> shot(WidgetTester t, String name) async {
  if (shots == null) return;
  for (var i = 0; i < 4; i++) {
    await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 60)));
    await t.pump(const Duration(milliseconds: 100));
  }
  await t.runAsync(() async {
    final b = _boundary.currentContext!.findRenderObject()!
        as RenderRepaintBoundary;
    final image = await b.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$shots/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await preloadScreens();
    // Real fonts: the test font is far wider than what people see.
    Future<void> load(String family, Future<ByteData> data) =>
        (FontLoader(family)..addFont(data)).load();
    await load('Nunito', rootBundle.load('assets/fonts/Nunito.ttf'));
    await load('Fraunces', rootBundle.load('assets/fonts/Fraunces.ttf'));
    final icons = File(
        '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
    if (icons.existsSync()) {
      await load('MaterialIcons',
          Future.value(ByteData.sublistView(icons.readAsBytesSync())));
    }
  });

  for (final size in const [Size(320, 640), Size(390, 844), Size(1200, 800)]) {
    testWidgets('lesson nodes open wherever they are tapped, ${size.width}',
        (t) async {
      await pump(t, size: size, home: const HomeScreen());
      final centres = <double>[];
      for (var i = 0; i <= 8; i++) {
        final node = find.byKey(ValueKey('lesson-node-l$i'));
        await t.ensureVisible(node);
        await settle(t);
        final r = t.getRect(node);
        centres.add(r.center.dx);
        for (final x in [r.center.dx, r.left + 4, r.right - 4]) {
          await t.tapAt(Offset(x, r.center.dy));
          await settle(t);
          expect(find.text('Learn thing $i.'), findsWidgets,
              reason: 'lesson $i tapped at $x of $r');
          expect(find.text(i == 8 ? 'START' : 'PRACTISE AGAIN'), findsWidgets);
          Navigator.of(t.element(find.byType(HomeScreen))).pop();
          await settle(t);
        }
      }
      // The wave is there: third furthest right, seventh furthest left.
      expect(centres[2], greaterThan(centres[0] + 20));
      expect(centres[6], lessThan(centres[0] - 20));
    });
  }

  testWidgets('done, next, locked and checkpoint nodes look different',
      (t) async {
    await pump(t, size: const Size(390, 1500), home: const HomeScreen(), done: 4);
    Finder icon(int i, IconData d) => find.descendant(
        of: find.byKey(ValueKey('lesson-node-l$i')), matching: find.byIcon(d));
    expect(icon(3, Icons.check_rounded), findsOneWidget);
    expect(icon(4, Icons.play_arrow_rounded), findsOneWidget);
    expect(icon(5, Icons.lock_rounded), findsOneWidget);
    expect(icon(9, Icons.lock_rounded), findsOneWidget);
    expect(find.byIcon(Icons.flag_rounded), findsNWidgets(2));
    await shot(t, 'home-nodes-light');
  });

  testWidgets('home pictures', (t) async {
    await pump(t,
        size: const Size(390, 1500),
        home: const HomeScreen(),
        done: 5,
        brightness: Brightness.dark);
    await shot(t, 'home-nodes-dark');
    await pump(t, size: const Size(320, 640), home: const HomeScreen());
    await shot(t, 'home-small');
  });

  testWidgets('with everything done, the main button opens the Play tab',
      (t) async {
    await pump(t, size: const Size(390, 844), home: const HomeScreen(), done: 10);
    await t.tap(find.text('PLAY A GAME'));
    await settle(t);
    expect(find.text('Everyone'), findsOneWidget);
  });

  testWidgets('pressing a big button moves nothing around it', (t) async {
    await pump(t,
        size: const Size(390, 844),
        home: Scaffold(
          body: Column(children: [
            BigButton(label: 'Press', onPressed: () {}),
            const Text('below'),
          ]),
        ));
    final before = t.getRect(find.text('below'));
    final g = await t.startGesture(t.getCenter(find.text('PRESS')));
    await settle(t);
    expect(t.getRect(find.text('below')), before);
    await g.up();
    await settle(t);
  });

  // Overflows fail these tests by themselves.
  for (final scale in const [1.0, 1.5, 2.0]) {
    group('small phone, text x$scale:', () {
      const size = Size(320, 568);

      testWidgets('home, its tabs and a lesson sheet', (t) async {
        await pump(t, size: size, home: const HomeScreen(), textScale: scale);
        await t.scrollUntilVisible(
            find.byKey(const ValueKey('lesson-node-l9')), 300,
            scrollable: find.byType(Scrollable).first);
        await t.ensureVisible(find.byKey(const ValueKey('lesson-node-l9')));
        await settle(t);
        await t.tap(find.byKey(const ValueKey('lesson-node-l9')));
        await settle(t);
        await t.ensureVisible(find.text('JUMP AHEAD'));
        Navigator.of(t.element(find.byType(HomeScreen))).pop();
        await settle(t);
        await t.tap(find.byIcon(Icons.insights_outlined));
        await settle(t);
        await t.drag(find.byType(ListView).last, const Offset(0, -600));
        await settle(t);
      });

      testWidgets('onboarding keeps its button in view', (t) async {
        await pump(t,
            size: size, home: OnboardingScreen(onDone: () {}), textScale: scale);
        await t.tap(find.text('GET STARTED'));
        await settle(t);
        await t.ensureVisible(find.text('I\'m brand new'));
        await settle(t);
        await t.tap(find.text('I\'m brand new'));
        await settle(t);
        await t.tap(find.text('CONTINUE'));
        await settle(t);
        expect(find.text('START LEARNING').hitTestable(), findsOneWidget);
      });

      testWidgets('lesson complete', (t) async {
        await pump(t,
            size: size,
            textScale: scale,
            home: LessonCompleteScreen(
              title: 'Checkpoint: the whole unit',
              result: SessionResult(const [], const Duration(minutes: 12)),
              firstTime: true,
              streakBefore: 0,
              isCheckpoint: false,
            ));
        expect(find.text('CONTINUE').hitTestable(), findsOneWidget);
      });

      testWidgets('settings', (t) async {
        await pump(t, size: size, home: const SettingsScreen(), textScale: scale);
        await t.ensureVisible(find.text('Dark'));
        await settle(t);
        await t.tap(find.text('Dark'));
        await settle(t);
      });

      testWidgets('training log', (t) async {
        await pump(t,
            size: size, home: const TrainingLogScreen(), textScale: scale);
        await t.drag(find.byType(ListView), const Offset(0, -500));
        await settle(t);
      });

      testWidgets('lesson tools', (t) async {
        await pump(t,
            size: size,
            textScale: scale,
            home: Scaffold(
              body: ListView(padding: const EdgeInsets.all(24), children: [
                TimedPanel(
                  seconds: 30,
                  title: 'Take a good look',
                  body: 'Remember where everything stands.',
                  actionLabel: 'Hide now',
                  icon: Icons.visibility_off_rounded,
                  onAction: () {},
                  onDone: () {},
                ),
                const MovesReadAloud(tokens: ['1. e4', 'e5', '2. Nf3']),
                const GuessStrip(
                  entries: [GuessEntry('1. e4', GuessMark.full)],
                  matched: 1,
                  guessed: 1,
                  total: 12,
                ),
              ]),
            ));
        await t.pumpWidget(const SizedBox());
      });
    });
  }
}
