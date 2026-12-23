// Widget tests for the later-stage lesson tools: guess the move, thinking
// time and blindfold play. Set SHOTS=/some/dir to also save screenshots.
import 'dart:convert';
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
import 'package:learn_chess/lessons/model.dart';
import 'package:learn_chess/lessons/session.dart';
import 'package:learn_chess/progress/progress.dart';
import 'package:learn_chess/screens/lesson_screen.dart';
import 'package:learn_chess/ui/lesson_tools.dart';
import 'package:learn_chess/ui/widgets.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

final outDir = Platform.environment['SHOTS'];
final boundaryKey = GlobalKey();

final demo = Unit.fromJson(
    jsonDecode(File('test/fixtures/lesson_tools_demo.json').readAsStringSync())
        as Map<String, dynamic>);
Exercise demoEx(String id) =>
    demo.lessons.single.exercises.firstWhere((e) => e.id == 'tools-l1-$id');

Future<void> loadFonts() async {
  Future<void> load(String family, String asset) async {
    final loader = FontLoader(family)..addFont(rootBundle.load(asset));
    await loader.load();
  }

  await load('Nunito', 'assets/fonts/Nunito.ttf');
  await load('Fraunces', 'assets/fonts/Fraunces.ttf');
  final root = Platform.environment['FLUTTER_ROOT'] ?? '/opt/flutter';
  final icons =
      File('$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
  if (!icons.existsSync()) return;
  final loader = FontLoader('MaterialIcons')
    ..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync())));
  await loader.load();
}

Future<void> settle(WidgetTester tester, [int ms = 600]) async {
  for (var i = 0; i < ms ~/ 100; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> shot(WidgetTester tester, String name) async {
  await settle(tester, 300);
  if (outDir == null) return;
  await tester.runAsync(() async {
    final boundary = boundaryKey.currentContext!.findRenderObject()!
        as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$outDir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

ChessBoard board(WidgetTester tester) =>
    tester.widget<ChessBoard>(find.byType(ChessBoard).last);

Offset squareCenter(WidgetTester tester, String sq) {
  final rect = tester.getRect(find.byType(ChessBoard).last);
  final cell = rect.width / 8;
  final s = parseSquare(sq);
  final white = board(tester).orientation == Side.white;
  final col = white ? fileOf(s) : 7 - fileOf(s);
  final row = white ? 7 - rankOf(s) : rankOf(s);
  return rect.topLeft + Offset((col + 0.5) * cell, (row + 0.5) * cell);
}

Future<void> tapSquare(WidgetTester tester, String sq) async {
  await tester.tapAt(squareCenter(tester, sq));
  await tester.pump(const Duration(milliseconds: 100));
}

/// Plays [uci] by tapping its two squares (and the promotion piece).
Future<void> play(WidgetTester tester, String uci) async {
  await tapSquare(tester, uci.substring(0, 2));
  await tapSquare(tester, uci.substring(2, 4));
  if (uci.length == 5) {
    final type = PieceType.fromLetter(uci[4]);
    final side = board(tester).position.turn;
    await tester.tap(find.byWidgetPredicate(
        (w) => w is PieceIcon && w.piece == Piece(side, type)));
    await tester.pump(const Duration(milliseconds: 100));
  }
  await settle(tester, 300);
}

Future<void> tapButton(WidgetTester tester, String label) async {
  await tester.tap(find.text(label.toUpperCase()).last);
  await settle(tester, 300);
}

/// Hosts a [LessonScreen] and keeps the result it returns.
class Host extends StatefulWidget {
  const Host({super.key, required this.items});
  final List<SessionItem> items;

  @override
  State<Host> createState() => HostState();
}

class HostState extends State<Host> {
  SessionResult? result;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final r = await Navigator.of(context).push<SessionResult>(
          MaterialPageRoute(
              builder: (_) =>
                  LessonScreen(title: 'Tools', items: widget.items)));
      if (mounted) setState(() => result = r);
    });
  }

  @override
  Widget build(BuildContext context) =>
      Scaffold(body: Center(child: Text(result == null ? 'host' : 'done')));
}

final hostKey = GlobalKey<HostState>();

Future<void> start(WidgetTester tester, List<Exercise> exercises,
    {Brightness brightness = Brightness.light}) async {
  final progress = Progress();
  await tester.runAsync(progress.load);
  await tester.pumpWidget(RepaintBoundary(
    key: boundaryKey,
    child: AppScope(
      course: Course(const []),
      progress: progress,
      sounds: Sounds(useDefaultBackend: false)..haptics = false,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildTheme(brightness),
        home: Host(
            key: hostKey, items: exercises.map(SessionItem.new).toList()),
      ),
    ),
  ));
  await settle(tester, 800);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    if (outDir != null) Directory(outDir!).createSync(recursive: true);
    await loadFonts();
  });
  setUp(() => SharedPreferences.setMockInitialValues({}));

  void sizes(String name, Future<void> Function(WidgetTester, String) body,
      {bool dark = false}) {
    for (final (tag, size) in const [
      ('phone', Size(390, 844)),
      ('desk', Size(1366, 860)),
    ]) {
      testWidgets('$name ($tag)', (tester) async {
        tester.view.physicalSize = size * 2;
        tester.view.devicePixelRatio = 2;
        addTearDown(tester.view.reset);
        await body(tester, tag);
      });
    }
  }

  sizes('guess the move: matches, an accepted move, a miss and a hint',
      (tester, tag) async {
    await start(tester, [demoEx('e2')],
        brightness: tag == 'desk' ? Brightness.dark : Brightness.light);
    expect(find.text('8 moves to guess'), findsOneWidget);
    expect(board(tester).orientation, Side.white);
    await shot(tester, '$tag-tools-01-guess-start');

    // 1. e4 matches; Black's reply plays by itself.
    await play(tester, 'e2e4');
    await settle(tester, 1500);
    expect(board(tester).position.turn, Side.white);
    expect(find.text('Matched 1 of 1 so far'), findsOneWidget);

    await play(tester, 'g1f3');
    await settle(tester, 1500);

    // 3. Bc4 has a note: the game waits for "Next move".
    await play(tester, 'f1c4');
    expect(find.text('Yes, the game went Bc4.'), findsOneWidget);
    expect(find.textContaining('softest square'), findsWidgets);
    await shot(tester, '$tag-tools-02-guess-note');
    await tapButton(tester, 'Next move');
    await settle(tester, 1500);

    // 4. d3 is accepted; the game continues with its own move, c3.
    await play(tester, 'd2d3');
    await settle(tester, 1000);
    expect(find.text('That works too. The game continued c3.'), findsOneWidget);
    expect(board(tester).position.pieceAt(parseSquare('c3'))?.type,
        PieceType.pawn);
    await tapButton(tester, 'Next move');
    await settle(tester, 1500);

    // 5. Bxf7+ gives a piece away: the game move d4 is shown, no point.
    await play(tester, 'c4f7');
    await settle(tester, 1500);
    expect(find.text('The game continued d4.'), findsOneWidget);
    expect(find.textContaining("What does d4 do that Bxf7+ doesn't?"),
        findsOneWidget);
    expect(board(tester).arrows, hasLength(2));
    await shot(tester, '$tag-tools-03-guess-miss');
    await tapButton(tester, 'Next move');
    await settle(tester, 1500);

    await play(tester, 'c3d4');
    await settle(tester, 1500);
    // Black's check comes with a note from the coach.
    expect(find.textContaining('answers the centre'), findsOneWidget);

    // 7. Bd2 with the "Which piece?" hint earns half a point.
    await tester.pump(const Duration(seconds: 26));
    await tester.tap(find.text('Which piece?'));
    await settle(tester, 300);
    expect(board(tester).highlightPiece, parseSquare('c1'));
    await play(tester, 'c1d2');
    expect(find.text('Yes, the game went Bd2.'), findsOneWidget);
    expect(find.textContaining('Half a point'), findsOneWidget);
    await tapButton(tester, 'Next move');
    await settle(tester, 1500);

    // 8. Nbxd2 matches; the last Black move plays and the score shows.
    await play(tester, 'b1d2');
    await settle(tester, 2500);
    expect(find.text('You matched 6 of 8 moves'), findsOneWidget);
    expect(find.textContaining('One more was nearly as good.'), findsOneWidget);
    expect(find.byWidgetPredicate((w) => w is Stars && w.count == 3),
        findsOneWidget);
    await shot(tester, '$tag-tools-04-guess-done');

    await tapButton(tester, 'Continue');
    await settle(tester, 600);
    final r = hostKey.currentState!.result!;
    expect(r.outcomes.single.stars, 3);
    expect(r.outcomes.single.firstTry, isTrue);
    expect(r.outcomes.single.answerShown, isFalse);
    expect(r.outcomes.single.hintsUsed, 1);
  });

  testWidgets('guess the move for Black starts with the game\'s first move',
      (tester) async {
    await start(tester, [
      Exercise.fromJson({
        'id': 'b-l1-e1',
        'type': 'guessMove',
        'prompt': 'You are Black.',
        'fen': 'rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1',
        'side': 'black',
        'game': ['e2e4', 'c7c5'],
        'pattern': 'guess-the-move',
      })
    ]);
    expect(board(tester).orientation, Side.black);
    await settle(tester, 1200);
    expect(board(tester).position.turn, Side.black);
    expect(find.text('1. e4'), findsOneWidget);
    await play(tester, 'c7c5');
    await settle(tester, 800);
    expect(find.text('You matched 1 of 1 moves'), findsOneWidget);
  });

  sizes('thinking time: the board waits, Ready skips ahead, lineAccept works',
      (tester, tag) async {
    await start(tester, [demoEx('e3')]);
    expect(find.text('Think first'), findsOneWidget);
    expect(board(tester).interactive, isFalse);
    expect(find.text('10'), findsOneWidget);
    await shot(tester, '$tag-tools-05-think');
    // Input is ignored while thinking.
    await tapSquare(tester, 'e7');
    await tapSquare(tester, 'e8');
    expect(board(tester).position.pieceAt(parseSquare('e7'))?.type,
        PieceType.pawn);

    if (tag == 'phone') {
      await tapButton(tester, 'Ready');
    } else {
      // The countdown ends by itself.
      await tester.pump(const Duration(seconds: 4));
      expect(find.text('Think first'), findsOneWidget);
      expect(find.text('10'), findsNothing);
      await tester.pump(const Duration(seconds: 7));
      await settle(tester, 200);
    }
    expect(find.text('Think first'), findsNothing);
    expect(board(tester).interactive, isTrue);

    // A rook promotion is accepted by lineAccept; the line goes on.
    await play(tester, 'e7e8r');
    await settle(tester, 1000);
    expect(board(tester).position.pieceAt(parseSquare('f8'))?.type,
        PieceType.rook);
    await play(tester, 'e8f8');
    expect(find.textContaining('taking it is mate'), findsOneWidget);
    await tapButton(tester, 'Continue');
    await settle(tester, 600);
    expect(hostKey.currentState!.result!.outcomes.single.firstTry, isTrue);
  });

  sizes('blindfold: memorise, pieces fade, peek counts as a hint',
      (tester, tag) async {
    await start(tester, [demoEx('e4')],
        brightness: tag == 'desk' ? Brightness.dark : Brightness.light);
    expect(find.text('Take a good look'), findsOneWidget);
    expect(board(tester).hidePieces, isFalse);
    expect(board(tester).interactive, isFalse);
    expect(board(tester).showCoordinates, isTrue);
    await shot(tester, '$tag-tools-06-blind-look');

    await tester.pump(const Duration(seconds: 4));
    await settle(tester, 300);
    expect(find.text('Take a good look'), findsNothing);
    expect(board(tester).hidePieces, isTrue);
    expect(board(tester).showLegalMoves, isFalse);
    await settle(tester, 1000);
    await shot(tester, '$tag-tools-07-blind-hidden');

    // A wrong move: the pieces stay hidden, and trying again doesn't show
    // them again.
    await play(tester, 'a1a2');
    expect(find.text('Not quite'), findsOneWidget);
    expect(board(tester).hidePieces, isTrue);
    await tapButton(tester, 'Try again');
    expect(find.text('Take a good look'), findsNothing);
    expect(board(tester).hidePieces, isTrue);

    await tester.tap(find.text('Peek'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(board(tester).hidePieces, isFalse);
    await tester.pump(const Duration(seconds: 3));
    expect(board(tester).hidePieces, isTrue);

    await play(tester, 'a1a8');
    expect(board(tester).hidePieces, isFalse);
    await shot(tester, '$tag-tools-08-blind-solved');
    await tapButton(tester, 'Continue');
    await settle(tester, 600);
    final o = hostKey.currentState!.result!.outcomes.single;
    expect(o.firstTry, isFalse);
    expect(o.hintsUsed, 1);
  });

  sizes('blindfold: picture moves read aloud, then tap a square',
      (tester, tag) async {
    await start(tester, [demoEx('e5')]);
    expect(find.text('Take a good look'), findsNothing);
    expect(board(tester).hidePieces, isTrue);
    expect(board(tester).interactive, isFalse); // tap mode
    expect(find.text('1. e4'), findsOneWidget);
    expect(find.text('3. Bb5'), findsOneWidget);
    // The moves appear one by one.
    final last = tester.widget<AnimatedOpacity>(find
        .ancestor(of: find.text('3. Bb5'), matching: find.byType(AnimatedOpacity))
        .first);
    expect(last.opacity, 0);
    await settle(tester, 5000);
    expect(
        tester
            .widget<AnimatedOpacity>(find
                .ancestor(
                    of: find.text('3. Bb5'),
                    matching: find.byType(AnimatedOpacity))
                .first)
            .opacity,
        1);
    await shot(tester, '$tag-tools-09-read-aloud');
    // The board holds the position after the moves.
    expect(board(tester).position.pieceAt(parseSquare('b5'))?.type,
        PieceType.bishop);

    await tapSquare(tester, 'c6');
    await settle(tester, 300);
    expect(find.textContaining('looks at the knight'), findsOneWidget);
    expect(board(tester).hidePieces, isFalse);
    await shot(tester, '$tag-tools-10-read-aloud-done');
  });

  testWidgets('blindfold quiz with thinking time: look, think, answer',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844) * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await start(tester, [demoEx('e6')]);
    expect(find.text('Take a good look'), findsOneWidget);
    // The choices wait.
    await tester.tap(find.text('d2'), warnIfMissed: false);
    await settle(tester, 200);
    expect(find.text('That\'s it.'), findsNothing);

    await tapButton(tester, 'Hide now');
    expect(find.text('Take a good look'), findsNothing);
    expect(find.text('Think first'), findsOneWidget);
    expect(board(tester).hidePieces, isTrue);
    await shot(tester, 'phone-tools-11-quiz-think');

    await tapButton(tester, 'Ready');
    expect(find.text('Think first'), findsNothing);
    expect(find.text('Peek'), findsOneWidget);
    await tester.tap(find.text('d2'));
    await settle(tester, 400);
    expect(find.textContaining('still on its starting square'), findsOneWidget);
    expect(board(tester).hidePieces, isFalse);
  });

  testWidgets('countdown ring counts down and calls back once', (tester) async {
    var done = 0;
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(Brightness.light),
      home: Scaffold(
        body: CountdownRing(seconds: 3, onDone: () => done++),
      ),
    ));
    expect(find.text('3'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1500));
    expect(find.text('2'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('0'), findsOneWidget);
    expect(done, 1);
  });
}
