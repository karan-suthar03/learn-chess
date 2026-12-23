// The door to online play in the Play tab: locked until stage 1 is done,
// then the one-time age check, then the online page. And a challenge link
// that waits until it can be shown.

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learn_chess/app/sound.dart';
import 'package:learn_chess/lessons/model.dart';
import 'package:learn_chess/main.dart';
import 'package:learn_chess/online/online_local.dart';
import 'package:learn_chess/progress/progress.dart';
import 'package:learn_chess/screens/home_screen.dart' show preloadScreens;
import 'package:learn_chess/sync/api.dart';
import 'package:learn_chess/sync/sync_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../sync/fake_server.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Course course;

  setUpAll(() async {
    await preloadScreens();
    course = await Course.load(rootBundle);
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    OnlineLocal.instance.reset();
  });

  List<Lesson> stage1() => course.stages.first.units.expand((u) => u.lessons).toList();

  Future<Progress> progress({bool stage1Done = false}) async {
    final p = Progress();
    await p.load();
    p.onboarded = true;
    if (stage1Done) {
      for (final l in stage1()) {
        p.completeLesson(l, stars: 3, accuracy: 1);
      }
    }
    return p;
  }

  void tall(WidgetTester tester) {
    tester.view.physicalSize = const Size(420, 3200) * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 300));
    }
  }

  test('online opens after every stage 1 lesson, or a placement past it', () async {
    final p = await progress();
    expect(onlineUnlocked(course, p), isFalse);
    final lessons = stage1();
    for (final l in lessons.take(lessons.length - 1)) {
      p.completeLesson(l, stars: 2, accuracy: 0.8);
    }
    expect(onlineUnlocked(course, p), isFalse);
    p.completeLesson(lessons.last, stars: 1, accuracy: 0.5);
    expect(onlineUnlocked(course, p), isTrue);

    // Placed into stage 2: stage 1 counts as done.
    final placed = await progress();
    placed.startLessonId = course.stages[1].units.first.lessons.first.id;
    expect(onlineUnlocked(course, placed), isTrue);
    placed.startLessonId = lessons[3].id;
    expect(onlineUnlocked(course, placed), isFalse);
  });

  testWidgets('the Play tab: locked, then open, with the age check first', (tester) async {
    tall(tester);
    final p = await tester.runAsync(() => progress()) as Progress;
    await tester.pumpWidget(LearnChessApp(course: course, progress: p, sounds: Sounds()));
    await tester.tap(find.text('Play').last);
    await settle(tester);

    // Below the computer players, and locked.
    expect(find.text('Play people'), findsOneWidget);
    expect(find.byKey(const Key('play-people-locked')), findsOneWidget);
    expect(find.text('Opens after stage 1'), findsOneWidget);
    final people = tester.getTopLeft(find.text('Play people')).dy;
    expect(people, greaterThan(tester.getTopLeft(find.text('Everyone')).dy));
    expect(people, greaterThan(tester.getTopLeft(find.text('Summit')).dy));
    await tester.tap(find.byKey(const Key('play-people-locked')));
    await settle(tester);
    expect(find.text('Playing people opens after stage 1'), findsOneWidget);
    await tester.tap(find.text('OKAY'));
    await settle(tester);

    // Finish stage 1: it opens.
    for (final l in stage1()) {
      p.completeLesson(l, stars: 3, accuracy: 1);
    }
    await tester.runAsync(p.save);
    await settle(tester);
    expect(find.byKey(const Key('play-people-open')), findsOneWidget);

    // The age check, once. "Not now" asks again next time.
    await tester.tap(find.byKey(const Key('play-people-open')));
    await settle(tester);
    expect(find.textContaining('for players 18 and over'), findsOneWidget);
    await tester.tap(find.byKey(const Key('age-not-now')));
    await settle(tester);
    expect(find.byKey(const Key('play-people-open')), findsOneWidget);
    expect(OnlineLocal.instance.age, isNull);

    await tester.tap(find.byKey(const Key('play-people-open')));
    await settle(tester);
    await tester.tap(find.byKey(const Key('age-guardian')));
    await settle(tester);
    // This build has no server: the online page says so and offers Lichess.
    expect(find.textContaining('needs the app\'s server'), findsOneWidget);
    expect(OnlineLocal.instance.age, AgeAnswer.guardian);
    final prefs = await tester.runAsync(SharedPreferences.getInstance) as SharedPreferences;
    expect(prefs.getString('online.age'), 'guardian');

    // Next time, straight in.
    await tester.pageBack();
    await settle(tester);
    await tester.tap(find.byKey(const Key('play-people-open')));
    await settle(tester);
    expect(find.textContaining('for players 18 and over'), findsNothing);
    expect(find.textContaining('needs the app\'s server'), findsOneWidget);
  });

  testWidgets('a challenge link waits, with a note, until online is open', (tester) async {
    tall(tester);
    final p = await tester.runAsync(() async {
      await OnlineLocal.instance.load();
      await OnlineLocal.instance.keepChallenge('abc12345');
      return progress();
    }) as Progress;
    await tester.pumpWidget(LearnChessApp(course: course, progress: p, sounds: Sounds()));
    await settle(tester);
    expect(find.text('A friend sent you a game'), findsOneWidget);
    // No server in this build, so it can't ever be answered here.
    expect(find.byKey(const Key('pending-challenge-why')), findsOneWidget);
    expect(OnlineLocal.instance.pendingChallenge, isNull);
  });

  testWidgets('with a server: the link stays kept until stage 1 is done', (tester) async {
    tall(tester);
    final p = await tester.runAsync(() async {
      await OnlineLocal.instance.load();
      await OnlineLocal.instance.keepChallenge('abc12345');
      return progress();
    }) as Progress;
    final sync = SyncService(api: ChessApi('http://server', client: FakeServer().client()), progress: p);
    await tester.pumpWidget(LearnChessApp(course: course, progress: p, sounds: Sounds(), sync: sync));
    await settle(tester);
    expect(find.text('A friend sent you a game'), findsOneWidget);
    expect(find.textContaining('open after stage 1'), findsOneWidget);
    expect(OnlineLocal.instance.pendingChallenge, 'abc12345');
  });
}
