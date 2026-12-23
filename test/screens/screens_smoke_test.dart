// Smoke test that walks the main screens on a phone and a desktop size.
// Set SHOTS=/some/dir to also save each screen as a PNG for visual review.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learn_chess/app/sound.dart';
import 'package:learn_chess/lessons/model.dart';
import 'package:learn_chess/main.dart';
import 'package:learn_chess/screens/home_screen.dart' show preloadScreens;
import 'package:learn_chess/progress/progress.dart';
import 'package:learn_chess/puzzles/puzzle.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

final outDir = Platform.environment['SHOTS'];
final boundaryKey = GlobalKey();

Future<void> loadFonts() async {
  Future<void> load(String family, String asset) async {
    final loader = FontLoader(family)..addFont(rootBundle.load(asset));
    await loader.load();
  }
  await load('Nunito', 'assets/fonts/Nunito.ttf');
  await load('Fraunces', 'assets/fonts/Fraunces.ttf');
  final root = Platform.environment['FLUTTER_ROOT'] ?? '/opt/flutter';
  final icons = File('$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
  if (!icons.existsSync()) return;
  final loader = FontLoader('MaterialIcons')
    ..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync())));
  await loader.load();
}

Future<void> shot(WidgetTester tester, String name) async {
  for (var i = 0; i < 6; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
    await tester.pump(const Duration(milliseconds: 300));
  }
  if (outDir == null) return;
  await tester.runAsync(() async {
    final boundary = boundaryKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$outDir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

Future<(Course, Progress)> boot({bool onboarded = false, void Function(Progress)? setup}) async {
  SharedPreferences.setMockInitialValues({});
  final course = await Course.load(rootBundle);
  final progress = Progress();
  await progress.load();
  progress.onboarded = onboarded;
  setup?.call(progress);
  return (course, progress);
}

PuzzleBank? bank;

Widget wrap(Course c, Progress p) => RepaintBoundary(
      key: boundaryKey,
      child: LearnChessApp(course: c, progress: p, sounds: Sounds(), puzzles: bank),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await preloadScreens();
    if (outDir == null) return; // Fonts only matter for saved pictures.
    Directory(outDir!).createSync(recursive: true);
    await loadFonts();
  });

  void sizes(String name, Future<void> Function(WidgetTester, String) body) {
    for (final (tag, size) in const [('phone', Size(390, 844)), ('desk', Size(1366, 860))]) {
      testWidgets('$name $tag', (tester) async {
        tester.view.physicalSize = size * 2;
        tester.view.devicePixelRatio = 2;
        addTearDown(tester.view.reset);
        await body(tester, tag);
      });
    }
  }

  sizes('onboarding', (tester, tag) async {
    final (c, p) = await tester.runAsync(() => boot()) as (Course, Progress);
    await tester.pumpWidget(wrap(c, p));
    await shot(tester, '$tag-01-welcome');
    await tester.tap(find.text('GET STARTED'));
    await shot(tester, '$tag-02-experience');
  });

  sizes('home', (tester, tag) async {
    final (c, p) = await tester.runAsync(() => boot(onboarded: true)) as (Course, Progress);
    for (final l in c.lessons.take(5)) {
      p.completeLesson(l, stars: 3, accuracy: 1);
    }
    p.recordActivity(const Duration(minutes: 6));
    await tester.pumpWidget(wrap(c, p));
    await shot(tester, '$tag-03-home');
  });

  sizes('lesson', (tester, tag) async {
    final (c, p) = await tester.runAsync(() => boot(onboarded: true)) as (Course, Progress);
    for (final l in c.lessons.take(4)) {
      p.completeLesson(l, stars: 3, accuracy: 1);
    }
    await tester.pumpWidget(wrap(c, p));
    await shot(tester, '$tag-04a-before');
    await tester.tap(find.text('CONTINUE').first);
    await shot(tester, '$tag-04-lesson-1');
    await tester.tap(find.text('CONTINUE').last);
    await shot(tester, '$tag-05-lesson-2');
  });

  sizes('play', (tester, tag) async {
    final (c, p) = await tester.runAsync(() => boot(onboarded: true)) as (Course, Progress);
    await tester.pumpWidget(wrap(c, p));
    await tester.tap(find.text('Play').last);
    await shot(tester, '$tag-06-play');
    await tester.tap(find.text('Progress').last);
    await shot(tester, '$tag-07-progress');
  });

  sizes('dark and later stages', (tester, tag) async {
    final (c, p) = await tester.runAsync(() => boot(onboarded: true)) as (Course, Progress);
    bank = await tester.runAsync(() => PuzzleBank.load(rootBundle));
    p.settings.theme = ThemePref.dark;
    for (final l in c.lessons.take(60)) {
      p.completeLesson(l, stars: 3, accuracy: 1);
    }
    await tester.pumpWidget(wrap(c, p));
    await shot(tester, '$tag-08-dark-home');
    await tester.tap(find.text('CONTINUE').first);
    await shot(tester, '$tag-09-dark-stage2-lesson');
    bank = null;
  });
}

