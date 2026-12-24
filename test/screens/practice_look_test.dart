// Puzzles, vision drills, game review and play: the task shows at a glance,
// and the computer's turn is unmistakable. Set SHOTS=/some/dir to also save
// screenshots.
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learn_chess/app/app_scope.dart';
import 'package:learn_chess/app/sound.dart';
import 'package:learn_chess/app/theme.dart';
import 'package:learn_chess/board/chess_board.dart';
import 'package:learn_chess/chess/position.dart';
import 'package:learn_chess/engine/bot.dart';
import 'package:learn_chess/lessons/model.dart';
import 'package:learn_chess/progress/progress.dart';
import 'package:learn_chess/screens/play_screen.dart';
import 'package:learn_chess/screens/puzzle_screen.dart';
import 'package:learn_chess/screens/review_screen.dart';
import 'package:learn_chess/screens/vision_screen.dart';
import 'package:learn_chess/ui/task_look.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

final outDir = Platform.environment['SHOTS'];
final boundaryKey = GlobalKey();

Future<void> loadFonts() async {
  Future<void> load(String family, Future<ByteData> data) =>
      (FontLoader(family)..addFont(data)).load();
  await load('Nunito', rootBundle.load('assets/fonts/Nunito.ttf'));
  await load('Fraunces', rootBundle.load('assets/fonts/Fraunces.ttf'));
  final root = Platform.environment['FLUTTER_ROOT'];
  final icons = File(
    '$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
  );
  if (icons.existsSync()) {
    await load(
      'MaterialIcons',
      Future.value(ByteData.sublistView(icons.readAsBytesSync())),
    );
  }
}

Future<void> settle(WidgetTester t, [int ms = 600]) async {
  for (var i = 0; i < ms ~/ 50; i++) {
    await t.pump(const Duration(milliseconds: 50));
  }
}

Future<void> shot(WidgetTester t, String name) async {
  if (outDir == null) return;
  // Let the piece images decode.
  await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
  await t.pump();
  await t.runAsync(() async {
    final b =
        boundaryKey.currentContext!.findRenderObject()!
            as RenderRepaintBoundary;
    final image = await b.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$outDir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

Future<Progress> open(
  WidgetTester t,
  Widget child, {
  Brightness brightness = Brightness.light,
  Size size = const Size(390, 844),
  double textScale = 1,
}) async {
  t.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
  t.view.physicalSize = size * 2;
  t.view.devicePixelRatio = 2;
  addTearDown(t.view.reset);
  SharedPreferences.setMockInitialValues({});
  final progress = Progress();
  await t.runAsync(progress.load);
  await t.pumpWidget(
    RepaintBoundary(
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
    ),
  );
  await settle(t);
  return progress;
}

ChessBoard board(WidgetTester t) =>
    t.widget<ChessBoard>(find.byType(ChessBoard).last);

/// Real taps on the board, so frames and strips can't shift the squares.
Future<void> move(WidgetTester t, String from, String to) async {
  final rect = t.getRect(find.byType(ChessBoard).last);
  final cell = rect.width / 8;
  final white = board(t).orientation == Side.white;
  Offset at(String name) {
    final s = parseSquare(name);
    final col = white ? fileOf(s) : 7 - fileOf(s);
    final row = white ? 7 - rankOf(s) : rankOf(s);
    return rect.topLeft + Offset((col + 0.5) * cell, (row + 0.5) * cell);
  }

  await t.tapAt(at(from));
  await t.pump();
  await t.tapAt(at(to));
  await t.pump();
}

PuzzleTask mateTask() => PuzzleTask(
  id: 'x',
  start: Position.fromFen('6k1/5ppp/8/8/8/8/8/R5K1 w - - 0 1'),
  line: [Move.parseUci('a1a8')],
  accepts: (_, m) => m.uci == 'a1a8',
  patterns: const ['back-rank-mate'],
  themes: const ['mateIn1'],
);

/// Answers when the test says so.
class ManualBot implements Bot {
  Completer<Move>? asked;
  @override
  Future<Move> chooseMove(Position p) => (asked = Completer<Move>()).future;
}

class BrokenBot implements Bot {
  @override
  Future<Move> chooseMove(Position p) async => throw StateError('no');
}

const pip = Opponent('Pip', 200, 'Beginner', 'Learning too.', PieceType.pawn);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    if (outDir != null) Directory(outDir!).createSync(recursive: true);
    await loadFonts();
  });

  group('puzzles', () {
    test('the look says no more than the text on screen', () {
      expect(puzzleKind('Checkmate in one'), TaskKind.mate);
      expect(puzzleKind('Rated puzzles'), TaskKind.move);
      expect(puzzleKind('Stalemate'), TaskKind.move);
    });

    testWidgets('a hidden mate stays "Best move"', (t) async {
      await open(t, PuzzleScreen(set: PuzzleListSet('Daily puzzle', [mateTask()])));
      expect(find.text('Best move'), findsOneWidget);
      expect(find.textContaining('mate'), findsNothing);
      expect(find.byType(TaskFrame), findsOneWidget);
      expect(find.byType(SideToMove), findsOneWidget);
      await shot(t, 'puzzle');
      await move(t, 'a1', 'a8');
      await settle(t);
      expect(find.text('Solved'), findsOneWidget);
    });

    testWidgets('a chosen checkmate theme says so; the answer is watched', (t) async {
      await open(
        t,
        PuzzleScreen(set: PuzzleListSet('Checkmate in one', [mateTask()])),
        brightness: Brightness.dark,
      );
      expect(find.text('Checkmate'), findsOneWidget);
      await shot(t, 'puzzle-mate-dark');
      await move(t, 'a1', 'a2');
      await settle(t);
      await t.tap(find.text('SHOW ME'));
      await t.pump(const Duration(milliseconds: 100));
      expect(find.text('Watch the idea'), findsOneWidget);
      await settle(t, 2000);
    });

    testWidgets('after "Show the move" the next move has hints again', (t) async {
      final task = PuzzleTask(
        id: 'fork',
        start: Position.fromFen('k7/8/8/7r/8/8/8/3Q2K1 w - - 0 1'),
        line: ['d1d5', 'a8b8', 'd5h5'].map(Move.parseUci).toList(),
        accepts: (i, m) => m.uci == ['d1d5', '', 'd5h5'][i],
      );
      await open(t, PuzzleScreen(set: PuzzleListSet('Two', [task])));
      for (final l in ['Hint', 'Which piece?', 'Show the move']) {
        await t.tap(find.text(l));
        await settle(t);
      }
      await move(t, 'd1', 'd5');
      await settle(t, 1200);
      await t.tap(find.text('Hint'));
      await settle(t);
      expect(find.text('Which piece?'), findsOneWidget);
      await move(t, 'd5', 'h5');
      await settle(t);
      expect(find.text('Now you\'ve seen it'), findsOneWidget);
    });
  });

  group('vision', () {
    test('every drill has its own look', () {
      expect({for (final d in VisionDrill.values) d.look}.length, 3);
    });

    testWidgets('menu', (t) async {
      await open(t, const VisionScreen());
      for (final d in VisionDrill.values) {
        expect(find.byIcon(d.look.icon), findsOneWidget);
      }
      await shot(t, 'vision-menu');
    });

    for (final d in VisionDrill.values) {
      testWidgets('${d.id} keeps its look, also on a small phone', (t) async {
        await open(
          t,
          VisionDrillScreen(drill: d, random: math.Random(3)),
          size: d == VisionDrill.nameSquare
              ? const Size(360, 600)
              : const Size(390, 844),
        );
        expect(find.byIcon(d.look.icon), findsOneWidget);
        await t.tap(find.text('START'));
        await settle(t);
        final b = t.widget<TaskBanner>(find.byType(TaskBanner));
        expect((b.kind, b.label), (d.look, d.ask));
        await shot(t, 'vision-${d.id}');
        await t.pumpWidget(const SizedBox());
      });
    }
  });

  for (final d in VisionDrill.values) {
    testWidgets('vision ${d.id}: a phone on its side', (t) async {
      await open(
        t,
        VisionDrillScreen(drill: d, random: math.Random(3)),
        size: const Size(844, 390),
      );
      await t.ensureVisible(find.text('START'));
      await t.tap(find.text('START'));
      await settle(t);
      await shot(t, 'vision-${d.id}-landscape');
      await t.sendKeyEvent(LogicalKeyboardKey.digit1);
      await settle(t, 200);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    });
  }

  for (final (scale, size) in const [
    (1.5, Size(390, 844)),
    (2.0, Size(390, 844)),
    (1.0, Size(844, 390)),
    (1.5, Size(320, 568)),
  ]) {
    testWidgets('play and its sheets fit at ${scale}x on $size', (t) async {
      final bots = <ManualBot>[];
      await open(
        t,
        Builder(
          builder: (context) => Center(
            child: TextButton(
              onPressed: () => startGame(context, pip),
              child: const Text('go'),
            ),
          ),
        ),
        size: size,
        textScale: scale,
      );
      await t.tap(find.text('go'));
      await settle(t);
      await t.ensureVisible(find.text('Surprise me'));
      await settle(t, 100);
      expect(find.text('Surprise me').hitTestable(), findsOneWidget);
      await t.pumpWidget(const SizedBox());

      await open(
        t,
        GameScreen(
          key: UniqueKey(),
          opponent: pip,
          learner: Side.white,
          makeBot: () => (bots..add(ManualBot())).last,
        ),
        size: size,
        textScale: scale,
      );
      final tag = '${scale}x-${size.width.round()}';
      await shot(t, 'play-$tag');
      Future<void> go(String from, String to) async {
        await t.ensureVisible(find.byType(ChessBoard));
        await settle(t, 100);
        board(t).onMove!(Move.parseUci('$from$to'));
        await settle(t, 1000);
      }

      await go('e2', 'e4');
      bots.last.asked!.complete(Move.parseUci('d7d5'));
      await settle(t, 1000);
      await go('d1', 'g4');
      expect(find.text('Are you sure?'), findsOneWidget);
      await t.ensureVisible(find.text('TAKE IT BACK'));
      await settle(t, 100);
      await t.tap(find.text('TAKE IT BACK'));
      await settle(t);
      await t.scrollUntilVisible(
        find.text('Resign'),
        100,
        scrollable: find.byType(Scrollable).first,
      );
      await t.tap(find.text('Resign'));
      await settle(t);
      await t.tap(find.text('Resign').last);
      await settle(t, 1500);
      await shot(t, 'play-end-$tag');
      await t.ensureVisible(find.text('PLAY AGAIN'));
      await settle(t, 100);
      expect(find.text('PLAY AGAIN').hitTestable(), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('review: trying again looks like a task', (t) async {
    await open(
      t,
      ReviewScreen(
        startFen: Position.initial().fen,
        moves: ['f2f3', 'e7e5', 'g2g4', 'd8h4'].map(Move.parseUci).toList(),
        learner: Side.white,
        opponentName: 'Pip',
        result: 0,
        savePuzzles: false,
      ),
    );
    for (var i = 0; i < 40 && find.text('FIND A BETTER MOVE').evaluate().isEmpty; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await t.pump(const Duration(milliseconds: 50));
    }
    expect(find.byType(TaskBanner), findsNothing);
    await shot(t, 'review-read');
    await t.ensureVisible(find.text('FIND A BETTER MOVE'));
    await t.tap(find.text('FIND A BETTER MOVE'));
    await settle(t);
    expect(find.text('Find a better move'), findsOneWidget);
    expect(find.byType(TaskFrame), findsOneWidget);
    await shot(t, 'review-retry');

    // A wrong try: the board waits, so nobody moves the other side's pieces.
    final before = board(t).position.fen;
    await move(t, 'g2', 'g4');
    await t.pump();
    expect(board(t).position.fen, isNot(before));
    expect(board(t).interactive, isFalse);
    await settle(t, 1200);
    expect(board(t).position.fen, before);
    expect(board(t).interactive, isTrue);

    // Moving on while the position is about to go back is safe.
    await move(t, 'g2', 'g4');
    await t.pump();
    await t.ensureVisible(find.text('NEXT'));
    await t.tap(find.text('NEXT'));
    await settle(t, 1500);
    expect(t.takeException(), isNull);
  });

  group('play', () {
    late List<ManualBot> bots;
    Future<Progress> game(WidgetTester t, {Side learner = Side.white, Bot Function()? make}) {
      bots = [];
      return open(
        t,
        GameScreen(
          opponent: pip,
          learner: learner,
          makeBot: make ?? () => (bots..add(ManualBot())).last,
        ),
      );
    }

    testWidgets('the learner\'s move shows first, then the thinking', (t) async {
      await game(t);
      expect(find.text('Your turn'), findsOneWidget);
      final rect = t.getRect(find.byType(ChessBoard));
      await shot(t, 'play-your-turn');
      await move(t, 'e2', 'e4');
      expect(board(t).position.pieceAt(parseSquare('e4')), isNotNull);
      expect(bots.isEmpty || bots.last.asked == null, isTrue);
      await settle(t);
      expect(bots.last.asked, isNotNull);
      expect(find.text('Pip is thinking'), findsOneWidget);
      expect(find.byType(ThinkingDots), findsOneWidget);
      expect(t.getRect(find.byType(ChessBoard)), rect, reason: 'layout moved');
      expect(board(t).interactive, isFalse);
      await shot(t, 'play-thinking');
      // It keeps going for as long as the computer thinks.
      await settle(t, 5000);
      expect(t.hasRunningAnimations, isTrue);
      bots.last.asked!.complete(Move.parseUci('e7e5'));
      await settle(t);
      expect(find.text('Your turn'), findsOneWidget);
      expect(find.byType(ThinkingDots), findsNothing);
      expect(t.getRect(find.byType(ChessBoard)), rect);
    });

    testWidgets('an instant answer still takes a moment', (t) async {
      await game(t, learner: Side.black);
      bots.last.asked!.complete(Move.parseUci('e2e4'));
      await settle(t, 1000);
      await move(t, 'e7', 'e5');
      await t.pump(const Duration(milliseconds: 260));
      await t.pump();
      bots.last.asked!.complete(Move.parseUci('g1f3'));
      await t.pump(const Duration(milliseconds: 100));
      expect(find.text('Pip is thinking'), findsOneWidget);
      await settle(t, 600);
      expect(find.text('Your turn'), findsOneWidget);
    });

    testWidgets('as Black, the computer\'s first move can\'t be taken back', (t) async {
      await game(t, learner: Side.black);
      bots.last.asked!.complete(Move.parseUci('e2e4'));
      await settle(t, 1000);
      await t.tap(find.text('Take back'));
      await settle(t);
      expect(find.text('Your turn'), findsOneWidget);
      expect(board(t).position.pieceAt(parseSquare('e4')), isNotNull);
    });

    testWidgets('take back while it thinks; the late answer is ignored', (t) async {
      await game(t);
      await move(t, 'e2', 'e4');
      await settle(t);
      final old = bots.last;
      await t.tap(find.text('Take back'));
      await settle(t);
      expect(find.text('Your turn'), findsOneWidget);
      old.asked!.complete(Move.parseUci('e7e5'));
      await settle(t, 1000);
      expect(board(t).position.fen, Position.initial().fen);
      await move(t, 'd2', 'd4');
      await settle(t);
      expect(bots.last, isNot(old));
      bots.last.asked!.complete(Move.parseUci('d7d5'));
      await settle(t, 1000);
      expect(find.text('Your turn'), findsOneWidget);
    });

    testWidgets('resign, or leave, while it thinks', (t) async {
      await game(t);
      await move(t, 'e2', 'e4');
      await settle(t);
      await t.tap(find.text('Resign'));
      await settle(t);
      await t.tap(find.text('Resign').last);
      await settle(t, 300);
      expect(find.text('You resigned.'), findsOneWidget);
      expect(find.byType(ThinkingDots), findsNothing);
      bots.first.asked!.complete(Move.parseUci('e7e5'));
      await settle(t, 1500);
      expect(board(t).position.pieceAt(parseSquare('e5')), isNull);

      await game(t, learner: Side.black);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 1));
      expect(t.takeException(), isNull);
    });

    testWidgets('a bot error doesn\'t leave the game stuck', (t) async {
      await game(t, make: BrokenBot.new);
      await move(t, 'e2', 'e4');
      await settle(t, 1200);
      expect(find.text('Your turn'), findsOneWidget);
      expect(board(t).position.fullmoveNumber, 2);
    });

    testWidgets('a risky move shows, asks, and goes back', (t) async {
      await game(t);
      await move(t, 'e2', 'e4');
      await settle(t);
      bots.last.asked!.complete(Move.parseUci('d7d5'));
      await settle(t, 1000);
      final fen = board(t).position.fen;
      await move(t, 'd1', 'g4'); // c8 takes the queen.
      expect(board(t).position.pieceAt(parseSquare('g4')), isNotNull);
      await settle(t, 1000);
      expect(find.text('Are you sure?'), findsOneWidget);
      // The piece in danger stays in view above the sheet.
      expect(
        t.getRect(find.byType(BottomSheet)).top,
        greaterThan(t.getRect(find.byType(ChessBoard)).bottom),
      );
      await shot(t, 'play-sure');
      await t.tap(find.text('TAKE IT BACK'));
      await settle(t);
      expect(board(t).position.fen, fen);
      expect(board(t).interactive, isTrue);
    });
  });
}
