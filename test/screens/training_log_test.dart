// Widget tests for the training log. Set SHOTS=/some/dir to also save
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
import 'package:learn_chess/lessons/model.dart';
import 'package:learn_chess/progress/progress.dart';
import 'package:learn_chess/puzzles/puzzle.dart';
import 'package:learn_chess/screens/progress_screen.dart';
import 'package:learn_chess/screens/puzzle_screen.dart';
import 'package:learn_chess/screens/training_log_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

final outDir = Platform.environment['SHOTS'];
final boundaryKey = GlobalKey();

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

// A free piece: the queen takes the undefended rook.
const freePiece = {
  'id': 'fx-free',
  'fen': 'k7/8/8/7r/8/8/8/3Q2K1 w - - 0 1',
  'moves': ['d1h5'],
  'rating': 400,
  'themes': ['hangingPiece'],
  'patterns': ['hanging-piece'],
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
  PuzzleBank? bank,
  required Widget child,
  Brightness brightness = Brightness.light,
}) => RepaintBoundary(
  key: boundaryKey,
  child: AppScope(
    course: Course(const []),
    progress: progress,
    sounds: Sounds(useDefaultBackend: false)..haptics = false,
    puzzles: bank,
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildTheme(brightness),
      home: child,
    ),
  ),
);

GameRecord game(DateTime at, double result) => GameRecord(
  at: at,
  botName: 'Pebble',
  botRating: 150,
  learnerSide: 'w',
  result: result,
  moves: const ['e2e4', 'e7e5'],
  startFen: 'rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1',
  piecesDropped: 1,
);

/// A learner with two weeks of varied practice. Today is Wednesday
/// 23 December 2026.
Progress busyLearner({int reviews = 3}) {
  var t = DateTime(2026, 12, 15, 18);
  final p = Progress(clock: () => t)..onboarded = true;
  p.recordActivity(
    const Duration(minutes: 12),
    area: ActivityArea.lessons,
    detail: 'Knight moves',
    lessonId: 'k1',
  );
  p.games.insert(0, game(t, 0));
  t = DateTime(2026, 12, 21, 19);
  p.recordActivity(
    const Duration(minutes: 9),
    area: ActivityArea.lessons,
    detail: 'Forks',
    lessonId: 'f1',
  );
  p.recordActivity(
    const Duration(minutes: 6),
    area: ActivityArea.puzzles,
    detail: 'Rated puzzles',
    good: 1,
  );
  p.setDayNote('2026-12-21', 'Forks finally make sense.');
  t = DateTime(2026, 12, 22, 20);
  p.recordActivity(
    const Duration(minutes: 14),
    area: ActivityArea.games,
    detail: 'Pebble',
    good: 0,
  );
  p.games.insert(0, game(t, 0));
  t = DateTime(2026, 12, 23, 8);
  p.recordActivity(
    const Duration(minutes: 7),
    area: ActivityArea.reviews,
    detail: 'Review',
    items: 6,
    good: 5,
  );
  p.recordActivity(
    const Duration(minutes: 1),
    area: ActivityArea.drills,
    detail: 'Square colour',
    good: 18,
  );
  for (var i = 0; i < reviews; i++) {
    t = DateTime(2026, 12, 23, 9, i);
    p.recordReview(
      opponent: 'Pebble',
      result: 0,
      motifs: i == 0 ? ['hanging-piece', 'fork'] : ['hanging-piece'],
    );
  }
  t = DateTime(2026, 12, 23, 10);
  return p;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    if (outDir != null) Directory(outDir!).createSync(recursive: true);
    await loadFonts();
  });
  setUp(() => SharedPreferences.setMockInitialValues({}));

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

  sizes('the Progress tab shows this week and opens the full log', (
    tester,
    tag,
  ) async {
    final bank =
        await tester.runAsync(() => fixtureBank([freePiece])) as PuzzleBank;
    final progress = busyLearner();
    await tester.pumpWidget(
      scoped(
        progress: progress,
        bank: bank,
        brightness: brightnessOf(tag),
        child: const Scaffold(body: ProgressTab()),
      ),
    );
    await settle(tester);
    expect(find.text('Your training'), findsOneWidget);
    expect(find.text('THIS WEEK'), findsOneWidget);
    // 9 + 6 + 14 + 7 + 1 minutes this week; 12 last week.
    expect(find.text('37 min'), findsOneWidget);
    expect(find.text('Up from 12 min last week'), findsOneWidget);
    expect(find.text('1 lesson · 1 puzzle solved · 1 game'), findsOneWidget);
    expect(find.byType(AreaSplitBar), findsOneWidget);
    expect(find.byType(WeeklyFocusCard), findsOneWidget);
    await reveal(tester, find.text('Your training'));
    await shot(tester, '$tag-t1-progress-tab');

    await tester.tap(find.text('THIS WEEK'));
    await settle(tester);
    expect(find.byType(TrainingLogScreen), findsOneWidget);
    await shot(tester, '$tag-t2-log');
    expect(find.text('This week'), findsOneWidget);
    expect(find.text('Minutes'), findsOneWidget);
    expect(find.text('Puzzles solved'), findsOneWidget);
    expect(find.text('Games played'), findsOneWidget);
    expect(find.text('Where your time went'), findsOneWidget);
    for (final a in ['Lessons', 'Reviews', 'Puzzles', 'Games']) {
      expect(find.text(a), findsWidgets);
    }
    expect(find.text('Vision drills'), findsOneWidget);
    // Today's sessions and the note field.
    expect(find.text('Review'), findsOneWidget);
    expect(find.text('5 of 6 ideas remembered'), findsOneWidget);
    expect(find.text('Square colour'), findsOneWidget);
    expect(find.text('A note for today'), findsOneWidget);
    // Earlier days.
    await reveal(tester, find.text('Recent days'));
    expect(find.text('Yesterday'), findsOneWidget);
    expect(find.text('Game vs Pebble'), findsOneWidget);
    expect(find.text('Mon 21 Dec'), findsOneWidget);
    expect(find.text('Forks'), findsOneWidget);
    expect(find.text('1 of 1 solved').evaluate().isEmpty, isTrue);
    expect(find.text('Solved'), findsOneWidget);
    expect(find.text('Forks finally make sense.'), findsOneWidget);
    expect(find.text('Tue 15 Dec'), findsOneWidget);
    await reveal(tester, find.text('Tue 15 Dec'));
    await shot(tester, '$tag-t3-log-days');
  });

  sizes('the weekly focus opens its puzzle theme', (tester, tag) async {
    final bank =
        await tester.runAsync(() => fixtureBank([freePiece])) as PuzzleBank;
    final progress = busyLearner();
    await tester.pumpWidget(
      scoped(
        progress: progress,
        bank: bank,
        brightness: brightnessOf(tag),
        child: const TrainingLogScreen(),
      ),
    );
    await settle(tester);
    expect(
      find.text('This week, your games were mostly lost to:'),
      findsOneWidget,
    );
    expect(find.text('Loose pieces'), findsOneWidget);
    expect(
      find.text('It came up in 3 of the 3 games you reviewed this week.'),
      findsOneWidget,
    );
    final button = find.text('PRACTISE FREE PIECES');
    expect(button, findsOneWidget);
    await reveal(tester, button);
    await shot(tester, '$tag-t4-focus');
    await tester.tap(button);
    await settle(tester);
    expect(find.byType(PuzzleScreen), findsOneWidget);
    expect(find.text('Free pieces'), findsWidgets);
  });

  sizes('no focus card before three reviewed games', (tester, tag) async {
    final progress = busyLearner(reviews: 2);
    await tester.pumpWidget(
      scoped(
        progress: progress,
        brightness: brightnessOf(tag),
        child: const Scaffold(body: ProgressTab()),
      ),
    );
    await settle(tester);
    expect(find.text('Your training'), findsOneWidget);
    expect(find.byType(WeeklyFocusCard), findsNothing);
    expect(find.text('WEEKLY FOCUS'), findsNothing);
  });

  sizes('a new learner sees a calm, empty log', (tester, tag) async {
    final t = DateTime(2026, 12, 23, 10);
    final progress = Progress(clock: () => t);
    await tester.pumpWidget(
      scoped(
        progress: progress,
        brightness: brightnessOf(tag),
        child: const Scaffold(body: ProgressTab()),
      ),
    );
    await settle(tester);
    expect(find.text('0 min'), findsOneWidget);
    expect(find.text('A fresh week'), findsOneWidget);
    expect(find.byType(AreaSplitBar), findsNothing);
    await tester.tap(find.text('THIS WEEK'));
    await settle(tester);
    await shot(tester, '$tag-t5-empty-log');
    expect(
      find.text('Nothing yet today. Even five minutes counts.'),
      findsOneWidget,
    );
    expect(
      find.text('The split fills in as you practise this week.'),
      findsOneWidget,
    );
    expect(find.text('Earlier days will gather here.'), findsOneWidget);
    expect(find.byType(WeeklyFocusCard), findsNothing);
  });

  testWidgets(
    'today\'s note saves as you type and past notes edit in a sheet',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844) * 2;
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final progress = busyLearner();
      await tester.runAsync(progress.load);
      await tester.pumpWidget(
        scoped(progress: progress, child: const TrainingLogScreen()),
      );
      await settle(tester);

      final field = find.byType(TextField);
      await reveal(tester, field);
      await tester.enterText(field, 'Slow and steady today.');
      await settle(tester, 900);
      expect(progress.dayNote('2026-12-23'), 'Slow and steady today.');
      expect(find.text('Saved'), findsOneWidget);

      // A typed note is kept even when leaving before the save timer.
      await tester.enterText(field, 'Changed my mind.');
      await tester.pumpWidget(const SizedBox());
      await settle(tester, 200);
      expect(progress.dayNote('2026-12-23'), 'Changed my mind.');

      await tester.pumpWidget(
        scoped(progress: progress, child: const TrainingLogScreen()),
      );
      await settle(tester);
      expect(find.text('Changed my mind.'), findsOneWidget);

      // Edit yesterday's (empty) note.
      final add = find.byTooltip('Add a note for Yesterday');
      await reveal(tester, add);
      await tester.tap(add);
      await settle(tester);
      expect(find.text('A note for yesterday'), findsOneWidget);
      await tester.enterText(find.byType(TextField).last, 'Lost to a fork.');
      await tester.tap(find.text('SAVE NOTE'));
      await settle(tester);
      expect(progress.dayNote('2026-12-22'), 'Lost to a fork.');
      expect(find.text('Lost to a fork.'), findsOneWidget);

      // And remove Monday's.
      await reveal(tester, find.text('Forks finally make sense.'));
      await tester.tap(find.text('Forks finally make sense.'));
      await settle(tester);
      await tester.tap(find.text('Remove note'));
      await settle(tester);
      expect(progress.dayNote('2026-12-21'), isNull);
      expect(find.text('Forks finally make sense.'), findsNothing);
    },
  );
}
