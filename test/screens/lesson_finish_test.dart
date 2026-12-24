// Finishing a lesson always saves it and shows the complete screen, even when
// the button that opened it is gone by then.
import 'package:flutter_test/flutter_test.dart';
import 'package:learn_chess/app/app_scope.dart';
import 'package:learn_chess/app/sound.dart';
import 'package:learn_chess/app/theme.dart';
import 'package:learn_chess/lessons/model.dart';
import 'package:learn_chess/progress/progress.dart';
import 'package:learn_chess/screens/home_screen.dart';
import 'package:learn_chess/screens/lesson_complete_screen.dart';
import 'package:learn_chess/screens/lesson_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

Course course() => Course([
      for (var s = 0; s < 2; s++)
        Stage(
          id: 's$s',
          number: s + 1,
          title: 'Stage $s',
          band: '0-400',
          description: 'Moves.',
          units: [
            Unit(id: 'u$s', title: 'Unit $s', subtitle: 'Moves', icon: 'r', lessons: [
              for (var i = s * 2; i < s * 2 + 2; i++)
                Lesson(id: 'l$i', title: 'Lesson $i', goal: 'Learn thing $i.', exercises: [
                  Exercise.fromJson({'id': 'e$i', 'type': 'show', 'prompt': 'Look.'}),
                ]),
            ]),
          ],
        ),
    ]);

Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 10; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

/// Saving takes a moment, as it does on a phone, or fails.
class SlowProgress extends Progress {
  SlowProgress({this.fail = false});
  final bool fail;

  @override
  Future<void> save() async {
    notifyListeners();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    if (fail) throw StateError('storage is full');
  }
}

Future<Progress> pump(WidgetTester t, {int done = 0, bool fail = false}) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = const Size(600, 1000);
  addTearDown(t.view.reset);
  SharedPreferences.setMockInitialValues({});
  final c = course();
  final progress = SlowProgress(fail: fail);
  await t.runAsync(progress.load);
  for (final l in c.lessons.take(done)) {
    progress.completeLesson(l, stars: 3, accuracy: 1);
  }
  await t.pumpWidget(AppScope(
    course: c,
    progress: progress,
    sounds: Sounds(useDefaultBackend: false)..haptics = false,
    child: MaterialApp(theme: buildTheme(Brightness.light), home: const HomeScreen()),
  ));
  await settle(t);
  return progress;
}

/// Opens lesson [i] from its node on the path.
Future<void> open(WidgetTester t, int i) async {
  final node = find.byKey(ValueKey('lesson-node-l$i'));
  await t.ensureVisible(node);
  await settle(t);
  await t.tap(node);
  await settle(t);
  await t.tap(find.text('START').last);
  await settle(t);
  expect(find.byType(LessonScreen), findsOneWidget);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(preloadScreens);

  Future<void> finish(WidgetTester t, Progress progress, int i) async {
    await t.tap(find.text('CONTINUE'));
    await settle(t);
    expect(progress.isDone('l$i'), isTrue, reason: 'the lesson is saved');
    expect(find.byType(LessonCompleteScreen), findsOneWidget);
  }

  testWidgets('opened from its node', (t) async {
    final progress = await pump(t);
    await open(t, 0);
    await finish(t, progress, 0);
  });

  for (final button in ['node', 'main button']) {
    testWidgets('after the window was widened during it, from the $button', (t) async {
      final progress = await pump(t);
      if (button == 'node') {
        await open(t, 0);
      } else {
        await t.tap(find.text('CONTINUE'));
        await settle(t);
      }
      t.view.physicalSize = const Size(1200, 1000);
      await settle(t);
      await finish(t, progress, 0);
    });
  }

  testWidgets('the last lesson of a stage, which then folds away', (t) async {
    final progress = await pump(t, done: 1);
    await open(t, 1);
    await finish(t, progress, 1);
  });

  testWidgets('when saving to the device fails', (t) async {
    final progress = await pump(t, fail: true);
    await open(t, 0);
    await finish(t, progress, 0);
  });

  testWidgets('a double tap on the last Continue finishes once', (t) async {
    final progress = await pump(t);
    await open(t, 0);
    final at = t.getCenter(find.text('CONTINUE'));
    await t.tapAt(at);
    await t.tapAt(at);
    await settle(t);
    expect(progress.isDone('l0'), isTrue);
    expect(find.byType(LessonCompleteScreen), findsOneWidget);
    expect(find.byType(HomeScreen, skipOffstage: false), findsOneWidget);
  });
}
