// Widget tests for the puzzle trainer. Set SHOTS=/some/dir to also save
// screenshots for visual review.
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
import 'package:learn_chess/main.dart';
import 'package:learn_chess/screens/home_screen.dart' show preloadScreens;
import 'package:learn_chess/progress/progress.dart';
import 'package:learn_chess/puzzles/puzzle.dart';
import 'package:learn_chess/screens/puzzle_screen.dart';
import 'package:learn_chess/screens/puzzles_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

final outDir = Platform.environment['SHOTS'];
final boundaryKey = GlobalKey();

/// Serves a small puzzle pack from memory. Any key ending in a known file
/// name matches, so it works whatever folder the loader puts in front.
class FixtureBundle extends CachingAssetBundle {
  FixtureBundle(this.files);
  final Map<String, String> files;

  String _find(String key) {
    for (final e in files.entries) {
      if (key == e.key || key.endsWith('/${e.key}')) return e.value;
    }
    throw FlutterError('No fixture for $key');
  }

  @override
  Future<ByteData> load(String key) async =>
      ByteData.sublistView(Uint8List.fromList(utf8.encode(_find(key))));

  @override
  Future<String> loadString(String key, {bool cache = true}) async =>
      _find(key);
}

// Queen check that also attacks the rook, then take it.
const forkPuzzle = {
  'id': 'fx-fork',
  'fen': 'k7/8/8/7r/8/8/8/3Q2K1 w - - 0 1',
  'moves': ['d1d5', 'a8b8', 'd5h5'],
  'rating': 600,
  'themes': ['fork'],
  'patterns': ['fork'],
};

// Back-rank mate in one.
const backRankPuzzle = {
  'id': 'fx-backrank',
  'fen': '6k1/5ppp/8/8/8/8/8/R5K1 w - - 0 1',
  'moves': ['a1a8'],
  'rating': 500,
  'themes': ['backRankMate', 'mateIn1'],
  'patterns': ['back-rank-mate', 'mate-in-one'],
};

Future<PuzzleBank> fixtureBank(List<Map<String, Object>> puzzles) =>
    PuzzleBank.load(
      FixtureBundle({
        'index.json': jsonEncode({
          'packs': [
            {'id': 'fixture', 'file': 'fixture.json', 'count': puzzles.length},
          ],
        }),
        'fixture.json': jsonEncode({'puzzles': puzzles}),
      }),
    );

Future<PuzzleBank> emptyBank() => PuzzleBank.load(
  FixtureBundle({
    'index.json': jsonEncode({'packs': []}),
  }),
);

Sounds quietSounds() => Sounds(useDefaultBackend: false)..haptics = false;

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
  await settle(tester, 400);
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

/// Taps [from] then [to] on the (only) board, white at the bottom.
Future<void> move(WidgetTester tester, String from, String to) async {
  final rect = tester.getRect(find.byType(ChessBoard).last);
  final cell = rect.width / 8;
  Offset at(String sq) {
    final s = parseSquare(sq);
    return rect.topLeft +
        Offset((fileOf(s) + 0.5) * cell, (7 - rankOf(s) + 0.5) * cell);
  }

  await tester.tapAt(at(from));
  await tester.pump(const Duration(milliseconds: 50));
  await tester.tapAt(at(to));
  await tester.pump(const Duration(milliseconds: 300));
}

Widget scoped({
  required Progress progress,
  required PuzzleBank? bank,
  required Widget child,
  Course? course,
  Brightness brightness = Brightness.light,
}) => RepaintBoundary(
  key: boundaryKey,
  child: AppScope(
    course: course ?? Course(const []),
    progress: progress,
    sounds: quietSounds(),
    puzzles: bank,
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildTheme(brightness),
      home: child,
    ),
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await preloadScreens();
    if (outDir != null) Directory(outDir!).createSync(recursive: true);
    await loadFonts();
  });
  setUp(() => SharedPreferences.setMockInitialValues({}));

  void sizes(String name, Future<void> Function(WidgetTester, String) body) {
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

  sizes('the hub opens from the Play tab and lists every section', (
    tester,
    tag,
  ) async {
    final (course, progress, bank) = await tester.runAsync(() async {
      final course = await Course.load(rootBundle);
      final progress = Progress()..onboarded = true;
      await progress.load();
      progress.onboarded = true;
      progress.recordPattern('back-rank-mate', Recall.good);
      progress.addPersonalPuzzle(
        PersonalPuzzle(
          id: 'g1',
          fen: '6k1/5ppp/8/8/8/8/8/R5K1 w - - 0 1',
          accepted: ['a1a8'],
          message: 'The rook could mate on the back rank.',
          motif: 'back-rank',
          createdAt: DateTime(2026, 12, 1),
        ),
      );
      final bank = await fixtureBank([forkPuzzle, backRankPuzzle]);
      return (course, progress, bank);
    }) as (Course, Progress, PuzzleBank);

    await tester.pumpWidget(
      RepaintBoundary(
        key: boundaryKey,
        child: LearnChessApp(
          course: course,
          progress: progress,
          sounds: quietSounds(),
          puzzles: bank,
        ),
      ),
    );
    await settle(tester);
    await tester.tap(find.text('Play').last);
    await shot(tester, '$tag-p1-play-tab');
    expect(find.byType(PuzzlesCard), findsOneWidget);
    expect(find.text('Today\'s puzzle'), findsOneWidget);

    await tester.tap(find.byType(PuzzlesCard));
    await shot(tester, '$tag-p2-hub');
    expect(find.text('Rated puzzles'), findsOneWidget);
    expect(find.text('Getting stronger'), findsOneWidget);
    expect(find.text('Daily puzzle'), findsOneWidget);
    expect(find.text('Practice a theme'), findsOneWidget);
    expect(find.text('Back-rank checkmate'), findsOneWidget);
    expect(find.text('Your mistakes'), findsOneWidget);
    expect(find.text('Positions from your games'), findsOneWidget);
    // A pattern that has puzzles but hasn't been met isn't offered.
    expect(find.text('Fork'), findsNothing);
    expect(progress.dailyId, isNotNull);

    // Practise the theme: solve the mate in one.
    await tester.tap(find.text('Back-rank checkmate'));
    await settle(tester);
    expect(find.byType(PuzzleScreen), findsOneWidget);
    await shot(tester, '$tag-p3-theme');
    await move(tester, 'a1', 'a8');
    await shot(tester, '$tag-p4-theme-solved');
    expect(find.text('Solved'), findsOneWidget);
    expect(
      find.text('The king was trapped behind its own pawns on the back rank.'),
      findsOneWidget,
    );
    expect(progress.hasSeenPuzzle('fx-backrank'), isTrue);
    expect(progress.cards['back-rank-mate']!.reviews, 2);

    await tester.tap(find.text('FINISH'));
    await settle(tester);
    expect(find.text('You solved 1 of 1 without help.'), findsOneWidget);
    await tester.tap(find.text('BACK TO PUZZLES'));
    await settle(tester);
    expect(find.text('Rated puzzles'), findsOneWidget);
  });

  sizes('solving a three-move puzzle moves the rating up', (tester, tag) async {
    final bank =
        await tester.runAsync(() => fixtureBank([forkPuzzle])) as PuzzleBank;
    final progress = Progress();
    await tester.pumpWidget(
      scoped(
        progress: progress,
        bank: bank,
        child: PuzzleScreen(set: RatedPuzzleSet()),
      ),
    );
    await settle(tester);
    await shot(tester, '$tag-p5-solving');
    expect(find.text('White to move. Find the best move.'), findsOneWidget);

    await move(tester, 'd1', 'd5');
    // The opponent replies by itself.
    await settle(tester, 700);
    expect(
      find.text('Good. Your opponent replied. Keep going.'),
      findsOneWidget,
    );
    final board = tester.widget<ChessBoard>(find.byType(ChessBoard));
    expect(board.position.pieceAt(parseSquare('b8'))?.type, PieceType.king);
    expect(board.lastMove?.uci, 'a8b8');

    await move(tester, 'd5', 'h5');
    await shot(tester, '$tag-p6-solved');
    expect(find.text('Solved'), findsOneWidget);
    expect(
      find.text('One piece attacked two at once, and only one could be saved.'),
      findsOneWidget,
    );
    expect(progress.puzzleRating.rating, greaterThan(400));
    expect(progress.hasSeenPuzzle('fx-fork'), isTrue);
    expect(progress.puzzlesSolved, 1);
  });

  sizes('a wrong move, a retry, another wrong move, then show me', (
    tester,
    tag,
  ) async {
    final bank =
        await tester.runAsync(() => fixtureBank([forkPuzzle])) as PuzzleBank;
    final progress = Progress()..recordPattern('fork', Recall.good);
    final lapses = progress.cards['fork']!.lapses;
    await tester.pumpWidget(
      scoped(
        progress: progress,
        bank: bank,
        brightness: tag == 'phone' ? Brightness.dark : Brightness.light,
        child: PuzzleScreen(set: RatedPuzzleSet()),
      ),
    );
    await settle(tester);

    await move(tester, 'g1', 'g2');
    await shot(tester, '$tag-p7-wrong');
    expect(find.text('Not quite'), findsOneWidget);
    expect(find.text('TRY AGAIN'), findsOneWidget);
    await tester.tap(find.text('TRY AGAIN'));
    await settle(tester);
    // Back to the start position.
    final board = tester.widget<ChessBoard>(find.byType(ChessBoard));
    expect(board.position.pieceAt(parseSquare('g1'))?.type, PieceType.king);

    await move(tester, 'g1', 'f1');
    await settle(tester, 400);
    expect(find.text('Not this time'), findsOneWidget);
    expect(find.text('TRY AGAIN'), findsNothing);
    await tester.tap(find.text('SHOW ME'));
    await settle(tester, 1000);
    expect(find.byType(ChessBoard), findsOneWidget);
    expect(
      tester.widget<ChessBoard>(find.byType(ChessBoard)).arrows,
      isNotEmpty,
    );
    await settle(tester, 4000);
    await shot(tester, '$tag-p8-shown');
    expect(find.text('Now you\'ve seen it'), findsOneWidget);
    final end = tester.widget<ChessBoard>(find.byType(ChessBoard));
    expect(end.position.pieceAt(parseSquare('h5'))?.type, PieceType.queen);
    expect(progress.puzzleRating.rating, lessThan(400));
    expect(progress.cards['fork']!.lapses, lapses + 1);
    expect(progress.puzzlesSolved, 0);
  });

  testWidgets('hints go from a nudge to the piece to the move', (tester) async {
    final bank =
        await tester.runAsync(() => fixtureBank([forkPuzzle])) as PuzzleBank;
    final progress = Progress();
    await tester.pumpWidget(
      scoped(
        progress: progress,
        bank: bank,
        child: PuzzleScreen(set: RatedPuzzleSet()),
      ),
    );
    await settle(tester);
    ChessBoard board() => tester.widget<ChessBoard>(find.byType(ChessBoard));

    await tester.tap(find.text('Hint'));
    await settle(tester, 300);
    expect(find.text('Look for checks, captures and threats.'), findsOneWidget);
    expect(board().highlightPiece, isNull);

    await tester.tap(find.text('Which piece?'));
    await settle(tester, 300);
    expect(find.text('This piece has the answer.'), findsOneWidget);
    expect(board().highlightPiece, parseSquare('d1'));

    await tester.tap(find.text('Show the move'));
    await settle(tester, 300);
    expect(board().arrows.single.to, parseSquare('d5'));

    await move(tester, 'd1', 'd5');
    await settle(tester, 700);
    await move(tester, 'd5', 'h5');
    await settle(tester);
    // Played, but the answer was shown: no rating gain.
    expect(find.text('Now you\'ve seen it'), findsOneWidget);
    expect(progress.puzzleRating.rating, lessThan(400));
  });

  testWidgets('your mistakes are practised without touching the rating', (
    tester,
  ) async {
    final bank = await tester.runAsync(() => emptyBank()) as PuzzleBank;
    final progress = Progress()
      ..addPersonalPuzzle(
        PersonalPuzzle(
          id: 'g1',
          fen: '6k1/5ppp/8/8/8/8/8/R5K1 w - - 0 1',
          accepted: ['a1a8'],
          message: 'The rook could mate on the back rank.',
          motif: 'back-rank',
          createdAt: DateTime(2026, 12, 1),
        ),
      );
    await tester.pumpWidget(
      scoped(progress: progress, bank: bank, child: const PuzzlesScreen()),
    );
    await settle(tester);
    await shot(tester, 'phone-p9-empty-bank');
    expect(find.text('Puzzles are on their way'), findsOneWidget);
    expect(find.text('Rated puzzles'), findsNothing);

    await tester.tap(find.text('PRACTISE THEM'));
    await settle(tester);
    expect(
      find.text('From one of your games. Find a better move.'),
      findsOneWidget,
    );
    await move(tester, 'a1', 'a8');
    await settle(tester);
    expect(find.text('Solved'), findsOneWidget);
    expect(find.text('The rook could mate on the back rank.'), findsOneWidget);
    expect(progress.puzzleRating.rating, 400);
    expect(progress.cards['mine-g1']!.reviews, 2);
  });

  testWidgets('with no puzzles at all the solving screen says so', (
    tester,
  ) async {
    await tester.pumpWidget(
      scoped(
        progress: Progress(),
        bank: null,
        child: PuzzleScreen(set: RatedPuzzleSet()),
      ),
    );
    await settle(tester);
    expect(find.text('Puzzles are on their way.'), findsOneWidget);
  });

  test('every pattern gets a friendly sentence and name', () {
    expect(
      explainPuzzle(['knight-fork'], const []),
      'Your knight attacked two pieces at once.',
    );
    expect(explainPuzzle(const ['unknown'], const ['pin']), contains('pinned'));
    expect(explainPuzzle(const [], const []), isNotEmpty);
    expect(patternName('knight-fork'), 'Knight fork');
    expect(patternName('discoveredAttack'), 'Discovered attack');
    expect(patternName('mate-in-one'), 'Checkmate in one');
  });

  test(
    'the daily puzzle is the same all day and prefers unseen ones',
    () async {
      final bank = await fixtureBank([forkPuzzle, backRankPuzzle]);
      var t = DateTime(2026, 12, 22, 8);
      final progress = Progress(clock: () => t);
      final a = dailyPuzzle(progress, bank)!;
      t = DateTime(2026, 12, 22, 21);
      expect(dailyPuzzle(progress, bank)!.id, a.id);
      final other = Progress(clock: () => t);
      expect(dailyPuzzle(other, bank)!.id, a.id);
      expect(dailyPuzzle(progress, await emptyBank()), isNull);
    },
  );
}
