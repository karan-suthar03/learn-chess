// Every exercise names its task at a glance, with live progress, and never
// says more than its prompt does.
import 'dart:async';
import 'dart:io';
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
import 'package:learn_chess/lessons/session.dart';
import 'package:learn_chess/progress/progress.dart';
import 'package:learn_chess/screens/lesson_screen.dart';
import 'package:learn_chess/ui/task_look.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

const start = 'rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1';

final samples = <String, Map<String, dynamic>>{
  'show': {'type': 'show', 'fen': start, 'prompt': 'This is the board.'},
  'collect': {
    'type': 'collect',
    'fen': '8/8/8/8/8/8/8/2B5 w - - 0 1',
    'view': 'a1-e5',
    'stars': ['a3', 'c5'],
    'par': 2,
    'prompt': 'Collect both stars.',
  },
  'capture': {
    'type': 'capture',
    'fen': '8/8/8/8/p3p3/8/8/R7 w - - 0 1',
    'par': 2,
    'prompt': 'Take both black pawns.',
  },
  'move': {
    'type': 'findMove',
    'fen': start,
    'solutions': ['e2e4'],
    'prompt': 'White to move. Take the centre.',
  },
  'quiz': {
    'type': 'quiz',
    'fen': start,
    'prompt': 'The start.',
    'question': 'Who moves first?',
    'choices': ['White', 'Black'],
    'answer': 0,
  },
  'tapAll': {
    'type': 'tapSquare',
    'fen': '8/8/8/8/8/8/8/N7 w - - 0 1',
    'goal': 'all',
    'squares': ['b3', 'c2'],
    'prompt': 'Tap every square the knight can jump to.',
  },
  'playout': {
    'type': 'playout',
    'fen': '8/8/8/4k3/8/4K3/4P3/8 w - - 0 1',
    'goal': 'promote',
    'maxMoves': 30,
    'prompt': 'Make a queen.',
  },
  'guess': {
    'type': 'guessMove',
    'fen': start,
    'side': 'black',
    'game': ['e2e4', 'e7e5'],
    'prompt': 'You are Black. Guess each move.',
  },
  'blind': {
    'type': 'findMove',
    'fen': start,
    'solutions': ['e2e4'],
    'blind': {'showFor': 5},
    'prompt': 'Remember the position. Then take the centre.',
  },
};

Exercise ex(String name, [Map<String, dynamic> change = const {}]) =>
    Exercise.fromJson({'id': 'test-$name', ...samples[name]!, ...change});

/// A computer opponent that answers when the test says so.
class SlowBot extends DefenderBot {
  final reply = Completer<Move>();

  @override
  Future<Move> chooseMove(Position p, {List<Position>? history}) =>
      reply.future;
}

Future<void> settle(WidgetTester t, [int ms = 1000]) async {
  for (var i = 0; i < ms ~/ 100; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

Future<void> show(WidgetTester t, Exercise e,
    {Size size = const Size(390, 844),
    DefenderBot Function() bot = DefenderBot.new}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final progress = Progress();
  await t.runAsync(progress.load);
  await t.pumpWidget(AppScope(
    course: Course(const []),
    progress: progress,
    sounds: Sounds(useDefaultBackend: false)..haptics = false,
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildTheme(Brightness.light),
      home: LessonScreen(
          title: 'Test', items: [SessionItem(e)], newDefender: bot),
    ),
  ));
  await settle(t);
}

TaskBanner banner(WidgetTester t) => t.widget(find.byType(TaskBanner));
TaskCount count(WidgetTester t) => t.widget(find.byType(TaskCount));
ChessBoard board(WidgetTester t) => t.widget(find.byType(ChessBoard));

Future<void> tapSq(WidgetTester t, String name) async {
  final b = board(t), sq = parseSquare(name), w = b.window;
  final r = t.getRect(find.byType(ChessBoard));
  final cell = r.width / w.files;
  await t.tapAt(r.topLeft +
      Offset((fileOf(sq) - w.minFile + 0.5) * cell,
          (w.maxRank - rankOf(sq) + 0.5) * cell));
  await settle(t, 600);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // Real fonts, so text takes the space it takes in the app.
  setUpAll(() async {
    Future<void> font(String family, String path) => (FontLoader(family)
          ..addFont(File(path).readAsBytes().then(ByteData.sublistView)))
        .load();
    await font('Nunito', 'assets/fonts/Nunito.ttf');
    await font('Fraunces', 'assets/fonts/Fraunces.ttf');
    final icons = Platform.environment['MATERIAL_ICONS'];
    if (icons != null) await font('MaterialIcons', icons);
  });
  setUp(() => SharedPreferences.setMockInitialValues({}));

  const kinds = {
    'show': TaskKind.learn,
    'collect': TaskKind.collect,
    'capture': TaskKind.capture,
    'move': TaskKind.move,
    'quiz': TaskKind.quiz,
    'tapAll': TaskKind.tapAll,
    'playout': TaskKind.promote,
    'guess': TaskKind.guess,
    'blind': TaskKind.move,
  };
  for (final size in const [Size(320, 568), Size(390, 844), Size(1200, 800)]) {
    kinds.forEach((name, kind) {
      testWidgets('$name at ${size.width.round()} wide', (t) async {
        await show(t, ex(name), size: size);
        expect(t.takeException(), isNull);
        expect(banner(t).kind, kind);
        expect(t.widget<TaskFrame>(find.byType(TaskFrame)).kind, kind);
        if (size.width >= 390) {
          // Above the footer, so the whole board shows without scrolling.
          final scroll = find.byType(SingleChildScrollView);
          expect(
              t.getRect(find.byType(TaskFrame)).bottom,
              lessThanOrEqualTo(size.width < 860
                  ? t.getRect(scroll.first).bottom
                  : size.height),
              reason: 'board is cut off');
        }
        await t.pumpWidget(const SizedBox());
      });
    });
  }

  testWidgets('stars fill in as they are collected', (t) async {
    await show(t, ex('collect'));
    expect((count(t).done, count(t).total), (0, 2));
    await tapSq(t, 'c1');
    await tapSq(t, 'a3');
    expect(count(t).done, 1);
    await t.tap(find.text('Start over'));
    await settle(t);
    expect(count(t).done, 0);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('captures count up and lose their crosshair', (t) async {
    await show(t, ex('capture'));
    expect(board(t).targets, {parseSquare('a4'), parseSquare('e4')});
    await tapSq(t, 'a1');
    await tapSq(t, 'a4');
    expect((count(t).done, count(t).total), (1, 2));
    expect(board(t).targets, {parseSquare('e4')});
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('squares found are counted without the total', (t) async {
    await show(t, ex('tapAll'));
    expect(find.byType(TaskCount), findsNothing);
    expect(find.text('0 found'), findsOneWidget);
    await tapSq(t, 'b3');
    expect(find.text('1 found'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('a total in the prompt is shown', (t) async {
    await show(t, ex('tapAll', {'prompt': 'Tap both squares.'}));
    await tapSq(t, 'b3');
    expect((count(t).done, count(t).total), (1, 2));
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('one square to tap does not say "all"', (t) async {
    await show(
        t,
        ex('tapAll', {
          'squares': ['a1'],
          'prompt': 'Tap the white piece it attacks.',
        }));
    expect(banner(t).kind, TaskKind.tap);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('mate is named only when it is the stated task', (t) async {
    Future<TaskKind> kind(String prompt, String? goal) async {
      await show(t, ex('move', {'prompt': prompt, 'goal': goal}));
      final k = banner(t).kind;
      await t.pumpWidget(const SizedBox());
      return k;
    }

    expect(await kind('White to move. Mate in two.', 'mate'), TaskKind.mate);
    expect(await kind('Find the strongest move.', 'mate'), TaskKind.move);
    expect(await kind('Stop the mate on h2.', null), TaskKind.move);
  });

  testWidgets('the learner\'s side is shown', (t) async {
    await show(t, ex('guess'));
    expect(t.widget<SideToMove>(find.byType(SideToMove)).side, Side.black);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('blindfold shows whether the pieces are hidden', (t) async {
    Finder icon(IconData i) =>
        find.descendant(of: find.byType(TaskBanner), matching: find.byIcon(i));
    await show(t, ex('blind'));
    expect(icon(Icons.visibility_rounded), findsOneWidget);
    await t.tap(find.text('HIDE NOW'));
    await settle(t);
    expect(icon(Icons.visibility_off_rounded), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  group('while the computer replies', () {
    final thinking = find.text('Computer thinking');

    for (final width in [320.0, 390.0]) {
      testWidgets('it says so without moving the board ($width)', (t) async {
        final bot = SlowBot();
        await show(t, ex('playout'), size: Size(width, 844), bot: () => bot);
        final before = t.getRect(find.byType(ChessBoard));
        await tapSq(t, 'e3');
        await tapSq(t, 'd3');
        expect(thinking, findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsOneWidget);
        expect(t.getRect(find.byType(ChessBoard)), before);
        bot.reply.complete(Move.parseUci('e5d5'));
        await settle(t);
        expect(thinking, findsNothing);
        expect(find.byType(SideToMove), findsOneWidget);
        expect(board(t).interactive, isTrue);
        await t.pumpWidget(const SizedBox());
      });
    }

    testWidgets('starting over drops the old reply', (t) async {
      final bots = <SlowBot>[];
      await show(t, ex('playout'), bot: () {
        bots.add(SlowBot());
        return bots.last;
      });
      final fen = board(t).position.fen;
      await tapSq(t, 'e3');
      await tapSq(t, 'd3');
      await t.tap(find.text('Start over'));
      await settle(t);
      expect(thinking, findsNothing);
      bots.first.reply.complete(Move.parseUci('e5d5'));
      await settle(t);
      expect(board(t).position.fen, fen);
      expect(board(t).interactive, isTrue);
      // The new game gets its own computer player.
      await tapSq(t, 'e3');
      await tapSq(t, 'd3');
      expect(bots, hasLength(2));
      bots.last.reply.complete(Move.parseUci('e5d5'));
      await settle(t);
      expect(board(t).position.pieceAt(parseSquare('d5')), isNotNull);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('an error still gives a legal reply', (t) async {
      final bot = SlowBot();
      await show(t, ex('playout'), bot: () => bot);
      await tapSq(t, 'e3');
      await tapSq(t, 'd3');
      bot.reply.completeError(StateError('broken'));
      await settle(t);
      expect(thinking, findsNothing);
      expect(board(t).position.turn, Side.white);
      expect(board(t).interactive, isTrue);
      await t.pumpWidget(const SizedBox());
    });
  });

  // TASK_LOOK_SHOTS=<folder> writes a picture of each kind of task.
  final shots = Platform.environment['TASK_LOOK_SHOTS'];
  if (shots != null) {
    for (final name in [...samples.keys, 'thinking']) {
      testWidgets('picture of $name', (t) async {
        final think = name == 'thinking';
        await show(t, ex(think ? 'playout' : name), bot: SlowBot.new);
        if (think) {
          await tapSq(t, 'e3');
          await tapSq(t, 'd3');
        }
        for (var i = 0; i < 5; i++) {
          await t.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 100)));
          await t.pump(const Duration(milliseconds: 100));
        }
        final layer = t.binding.renderViews.first.debugLayer! as OffsetLayer;
        await t.runAsync(() async {
          final img = await layer.toImage(Offset.zero & const Size(390, 844));
          final data = await img.toByteData(format: ui.ImageByteFormat.png);
          await File('$shots/$name.png')
              .writeAsBytes(data!.buffer.asUint8List());
        });
        await t.pumpWidget(const SizedBox());
      });
    }
  }
}
