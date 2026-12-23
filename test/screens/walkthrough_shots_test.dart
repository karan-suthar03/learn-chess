// Takes screenshots of a first-time learner's path through the app at a phone
// size and three desktop widths. Run with SHOTS=/some/dir; without it the
// test only checks that each step works.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learn_chess/app/sound.dart';
import 'package:learn_chess/lessons/model.dart';
import 'package:learn_chess/main.dart';
import 'package:learn_chess/progress/progress.dart';
import 'package:learn_chess/screens/home_screen.dart';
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
    final image = await boundary.toImage(pixelRatio: 1);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$outDir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Course course;
  setUpAll(() async {
    await preloadScreens();
    course = await Course.load(rootBundle);
    if (outDir == null) return;
    Directory(outDir!).createSync(recursive: true);
    await loadFonts();
  });

  const sizes = [
    ('phone', Size(390, 844)),
    ('w1280', Size(1280, 800)),
    ('w1440', Size(1440, 900)),
    ('w1920', Size(1920, 1080)),
  ];
  const levels = [
    ('new', 'I\'m brand new'),
    ('moves', 'I know how the pieces move'),
    ('games', 'I\'ve played some games'),
  ];

  for (final (tag, size) in sizes) {
    for (final (level, label) in levels) {
      testWidgets('$tag after "$level" the next step is in view', (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        SharedPreferences.setMockInitialValues({});
        final p = (await tester.runAsync(() async {
          final p = Progress();
          await p.load();
          return p;
        }))!;
        await tester.pumpWidget(RepaintBoundary(
          key: boundaryKey,
          child: LearnChessApp(course: course, progress: p, sounds: Sounds()),
        ));
        await shot(tester, '$tag-$level-0-welcome');
        await tester.tap(find.text('GET STARTED'));
        await shot(tester, '$tag-$level-1-experience');
        await tester.tap(find.text(label));
        await tester.pump();
        await tester.tap(find.text('CONTINUE'));
        await shot(tester, '$tag-$level-2-time');
        await tester.tap(find.text('START LEARNING'));
        await shot(tester, '$tag-$level-3-home');

        final next = p.nextLesson(course)!;
        // The next lesson and its start button are on screen without scrolling.
        final title = find.text(next.title);
        expect(title, findsWidgets);
        final view = tester.view.physicalSize / tester.view.devicePixelRatio;
        final start = find.byKey(const Key('home-start'));
        expect(start, findsOneWidget);
        final r = tester.getRect(start);
        expect(r.bottom <= view.height && r.top >= 0, isTrue, reason: 'start button above the fold: $r');

        if (level != 'new') return;
        // The other tabs and the first lesson, once per size.
        await tester.tap(find.text('Play').last);
        await shot(tester, '$tag-4-play');
        await tester.tap(find.text('Progress').last);
        await shot(tester, '$tag-5-progress');
        await tester.tap(find.text('Learn').last);
        await shot(tester, '$tag-6-learn-again');
        await tester.tap(start);
        await shot(tester, '$tag-7-lesson');
      });
    }
  }
}
