// Widget tests for the board vision drills. Set SHOTS=/some/dir to also save
// screenshots for visual review.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learn_chess/app/app_scope.dart';
import 'package:learn_chess/app/sound.dart';
import 'package:learn_chess/app/theme.dart';
import 'package:learn_chess/lessons/model.dart';

import 'dart:math' as math;

import 'package:learn_chess/board/chess_board.dart';
import 'package:learn_chess/chess/position.dart';
import 'package:learn_chess/progress/progress.dart';
import 'package:learn_chess/screens/play_screen.dart';
import 'package:learn_chess/screens/puzzles_screen.dart';
import 'package:learn_chess/screens/vision_screen.dart';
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
  final icons = File(
    '/opt/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
  );
  if (icons.existsSync()) {
    final loader = FontLoader('MaterialIcons')
      ..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync())));
    await loader.load();
  }
}

Future<void> settle(WidgetTester tester, [int ms = 600]) async {
  for (var i = 0; i < ms ~/ 100; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> shot(WidgetTester tester, String name) async {
  await settle(tester, 500);
  if (outDir == null) return;
  await tester.runAsync(() async {
    final boundary =
        boundaryKey.currentContext!.findRenderObject()!
            as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$outDir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

Future<void> reveal(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.pump();
}

Widget scoped({
  required Progress progress,
  required Widget child,
  Brightness brightness = Brightness.light,
}) => RepaintBoundary(
  key: boundaryKey,
  child: AppScope(
    course: Course(const []),
    progress: progress,
    sounds: Sounds(useDefaultBackend: false)..haptics = false,
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildTheme(brightness),
      home: child,
    ),
  ),
);

/// The square the colour drill is asking about.
int shownSquare(WidgetTester tester) {
  final t = tester
      .widgetList<Text>(find.byType(Text))
      .firstWhere((t) => (t.semanticsLabel ?? '').startsWith('Square '));
  return parseSquare(t.data!);
}

ChessBoard board(WidgetTester tester) =>
    tester.widget<ChessBoard>(find.byType(ChessBoard));

int knightSquare(ChessBoard b) {
  for (var sq = 0; sq < 64; sq++) {
    if (b.position.pieceAt(sq)?.type == PieceType.knight) return sq;
  }
  throw StateError('no knight');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    if (outDir != null) Directory(outDir!).createSync(recursive: true);
    await loadFonts();
  });
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('drill logic', () {
    test('square colours', () {
      expect(isLightSquare(parseSquare('a1')), isFalse);
      expect(isLightSquare(parseSquare('h1')), isTrue);
      expect(isLightSquare(parseSquare('e4')), isTrue);
      expect(isLightSquare(parseSquare('d4')), isFalse);
      expect(isLightSquare(parseSquare('h8')), isFalse);
      expect(isLightSquare(parseSquare('a8')), isTrue);
    });

    test('knight distances and paths', () {
      int d(String a, String b) =>
          knightDistance(parseSquare(a), parseSquare(b));
      expect(d('g1', 'f3'), 1);
      expect(d('a1', 'b2'), 4);
      expect(d('a1', 'h8'), 6);
      expect(d('e4', 'e5'), 3);
      expect(d('b1', 'b1'), 0);
      // Every square is reachable within 6, and paths are real knight hops.
      for (var a = 0; a < 64; a++) {
        for (var b = 0; b < 64; b++) {
          final path = knightPath(a, b);
          expect(path.first, a);
          expect(path.last, b);
          expect(path.length - 1, lessThanOrEqualTo(6));
          for (var i = 0; i + 1 < path.length; i++) {
            final df = (fileOf(path[i]) - fileOf(path[i + 1])).abs();
            final dr = (rankOf(path[i]) - rankOf(path[i + 1])).abs();
            expect({df, dr}, {1, 2});
          }
        }
      }
    });

    test('square choices hold the answer and three different squares', () {
      final r = math.Random(4);
      for (var sq = 0; sq < 64; sq++) {
        final c = squareChoices(sq, r);
        expect(c, hasLength(4));
        expect(c.toSet(), hasLength(4));
        expect(c, contains(squareName(sq)));
      }
    });

    test('quizzes never repeat a question straight away', () {
      for (final drill in VisionDrill.values) {
        final quiz = VisionQuiz(drill, random: math.Random(7));
        var last = -1;
        for (var i = 0; i < 200; i++) {
          final q = quiz.next();
          expect(q.square, isNot(last));
          expect(q.choices, contains(q.answer));
          last = q.square;
          if (drill == VisionDrill.knightRoute) {
            expect(int.parse(q.answer), knightDistance(q.square, q.target!));
            expect(int.parse(q.answer), inInclusiveRange(1, 6));
          }
        }
      }
    });
  });

  void sizes(String name, Future<void> Function(WidgetTester, String) body) {
    for (final (tag, size, _) in const [
      ('phone-light', Size(390, 844), Brightness.light),
      ('phone-dark', Size(390, 844), Brightness.dark),
      ('desk-light', Size(1366, 860), Brightness.light),
      ('desk-dark', Size(1366, 860), Brightness.dark),
    ]) {
      testWidgets('$name ($tag)', (tester) async {
        tester.view.physicalSize = size * 2;
        tester.view.devicePixelRatio = 2;
        addTearDown(tester.view.reset);
        await body(tester, tag);
      });
    }
  }

  Brightness brightnessOf(String tag) =>
      tag.endsWith('dark') ? Brightness.dark : Brightness.light;

  sizes('the card sits under Puzzles and opens the three drills', (
    tester,
    tag,
  ) async {
    final progress = Progress()..visionBests['knight'] = 14;
    await tester.pumpWidget(
      scoped(
        progress: progress,
        brightness: brightnessOf(tag),
        child: const Scaffold(body: PlayTab()),
      ),
    );
    await settle(tester);
    expect(find.byType(VisionCard), findsOneWidget);
    final puzzles = tester.getRect(find.byType(PuzzlesCard));
    final vision = tester.getRect(find.byType(VisionCard));
    expect(vision.top, greaterThan(puzzles.bottom));
    expect(vision.top - puzzles.bottom, lessThan(24));
    await shot(tester, '$tag-v1-play-tab');

    await tester.tap(find.byType(VisionCard));
    await settle(tester);
    expect(find.byType(VisionScreen), findsOneWidget);
    for (final d in VisionDrill.values) {
      expect(find.text(d.title), findsOneWidget);
    }
    expect(find.text('New'), findsNWidgets(2));
    expect(find.text('Best 14'), findsOneWidget);
    await shot(tester, '$tag-v2-hub');

    await tester.tap(find.text('Square colour'));
    await settle(tester);
    expect(find.byType(VisionDrillScreen), findsOneWidget);
    expect(find.text('START'), findsOneWidget);
    expect(find.text('60 seconds'), findsOneWidget);
    await shot(tester, '$tag-v3-ready');
  });

  sizes('square colour: answer, score and set a personal best', (
    tester,
    tag,
  ) async {
    final progress = Progress();
    await tester.pumpWidget(
      scoped(
        progress: progress,
        brightness: brightnessOf(tag),
        child: VisionDrillScreen(
          drill: VisionDrill.squareColour,
          seconds: 20,
          random: math.Random(1),
        ),
      ),
    );
    await settle(tester);
    await tester.tap(find.text('START'));
    await settle(tester, 300);
    await shot(tester, '$tag-v4-colour');

    // Four right answers, then one wrong one.
    for (var i = 0; i < 5; i++) {
      final light = isLightSquare(shownSquare(tester));
      final right = light ? 'Light' : 'Dark';
      final wrong = light ? 'Dark' : 'Light';
      await tester.tap(find.text(i < 4 ? right : wrong));
      await tester.pump();
      if (i == 4) {
        expect(find.textContaining('square'), findsWidgets);
        await shot(tester, '$tag-v5-colour-wrong');
      }
      await settle(tester, 1200);
    }
    expect(find.text('4'), findsOneWidget);

    // Keyboard answers work too (L / D).
    final light = isLightSquare(shownSquare(tester));
    await tester.sendKeyEvent(
      light ? LogicalKeyboardKey.keyL : LogicalKeyboardKey.keyD,
    );
    await settle(tester, 500);
    expect(find.text('5'), findsOneWidget);

    // Let the clock run out.
    await settle(tester, 20000);
    expect(find.text('Your first round'), findsOneWidget);
    expect(find.text('5 of 6 right'), findsOneWidget);
    await shot(tester, '$tag-v6-done');
    expect(progress.visionBests['colour'], 5);
    final e = progress.activityLog.single;
    expect(e.area, ActivityArea.drills);
    expect(e.detail, 'Square colour');
    expect(e.good, 5);

    // A second round below the best keeps it.
    await tester.tap(find.text('GO AGAIN'));
    await settle(tester, 21000);
    expect(find.text('Time'), findsOneWidget);
    expect(find.text('Best 5'), findsOneWidget);
    expect(progress.visionBests['colour'], 5);
    await tester.tap(find.text('DONE'));
    await settle(tester);
  });

  sizes('name the square: the board highlights one square, no coordinates', (
    tester,
    tag,
  ) async {
    final progress = Progress()..visionBests['name'] = 1;
    await tester.pumpWidget(
      scoped(
        progress: progress,
        brightness: brightnessOf(tag),
        child: VisionDrillScreen(
          drill: VisionDrill.nameSquare,
          seconds: 15,
          random: math.Random(3),
        ),
      ),
    );
    await settle(tester);
    await tester.tap(find.text('START'));
    await settle(tester, 300);
    for (var i = 0; i < 3; i++) {
      final b = board(tester);
      expect(b.showCoordinates, isFalse);
      expect(b.hidePieces, isTrue);
      expect(b.marks, hasLength(1));
      final sq = b.marks.keys.single;
      if (i == 0) await shot(tester, '$tag-v7-name');
      await tester.tap(find.text(squareName(sq)));
      await tester.pump();
      expect(board(tester).marks[sq], MarkKind.good);
      await settle(tester, 600);
    }
    await settle(tester, 16000);
    expect(find.text('A new personal best'), findsOneWidget);
    expect(find.text('Personal best'), findsOneWidget);
    expect(progress.visionBests['name'], 3);
    await shot(tester, '$tag-v8-best');
  });

  sizes('knight route: count the jumps, see a route after a miss', (
    tester,
    tag,
  ) async {
    final progress = Progress();
    await tester.pumpWidget(
      scoped(
        progress: progress,
        brightness: brightnessOf(tag),
        child: VisionDrillScreen(
          drill: VisionDrill.knightRoute,
          seconds: 15,
          random: math.Random(5),
        ),
      ),
    );
    await settle(tester);
    await tester.tap(find.text('START'));
    await settle(tester, 300);

    var b = board(tester);
    var from = knightSquare(b), to = b.stars.single;
    var answer = knightDistance(from, to);
    await tester.tap(find.text('$answer'));
    await settle(tester, 600);
    expect(find.text('1'), findsWidgets);

    // A wrong answer shows one shortest route.
    b = board(tester);
    from = knightSquare(b);
    to = b.stars.single;
    answer = knightDistance(from, to);
    await tester.tap(find.text('${answer == 6 ? 5 : answer + 1}'));
    await tester.pump();
    expect(board(tester).arrows, hasLength(answer));
    expect(find.text('It takes $answer. Here is one way.'), findsOneWidget);
    await shot(tester, '$tag-v9-knight-route');
    await settle(tester, 1700);
    expect(board(tester).arrows, isEmpty);

    // Digit keys answer on a keyboard.
    b = board(tester);
    answer = knightDistance(knightSquare(b), b.stars.single);
    await tester.sendKeyEvent(
      [
        LogicalKeyboardKey.digit1,
        LogicalKeyboardKey.digit2,
        LogicalKeyboardKey.digit3,
        LogicalKeyboardKey.digit4,
        LogicalKeyboardKey.digit5,
        LogicalKeyboardKey.digit6,
      ][answer - 1],
    );
    await settle(tester, 600);

    await settle(tester, 15000);
    expect(find.text('2 of 3 right'), findsOneWidget);
    expect(progress.visionBests['knight'], 2);
  });
}
