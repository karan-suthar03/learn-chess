// A collect drill must stay playable after "Start over".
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
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> settle(WidgetTester tester, [int ms = 600]) async {
  for (var i = 0; i < ms ~/ 100; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('collect drill can be played again after Start over',
      (tester) async {
    final ex = Exercise.fromJson({
      'id': 'test-collect',
      'type': 'collect',
      'fen': '8/8/8/8/8/8/8/2B5 w - - 0 1',
      'view': 'a1-e5',
      'stars': ['a3', 'c5'],
      'par': 2,
      'prompt': 'Collect both stars.',
      'hints': ['Which star can you reach first?'],
      'explain': 'A bishop zigzags.',
      'pattern': 'bishop-moves',
    });
    final progress = Progress();
    await tester.runAsync(progress.load);
    await tester.pumpWidget(AppScope(
      course: Course(const []),
      progress: progress,
      sounds: Sounds(useDefaultBackend: false)..haptics = false,
      child: MaterialApp(
        theme: buildTheme(Brightness.light),
        home: LessonScreen(title: 'Bishop', items: [SessionItem(ex)]),
      ),
    ));
    await settle(tester, 1500);

    ChessBoard board() => tester.widget<ChessBoard>(find.byType(ChessBoard));
    final c1 = parseSquare('c1');
    final a3 = parseSquare('a3');

    expect(board().movesFrom!(c1), isNotEmpty);
    board().onMove!(Move(c1, a3));
    await settle(tester);
    expect(board().position.pieceAt(a3)?.type, PieceType.bishop);
    expect(board().movesFrom!(a3), isNotEmpty);

    await tester.tap(find.text('Start over'));
    await settle(tester);

    expect(board().position.pieceAt(c1)?.type, PieceType.bishop);
    expect(board().movesFrom!(c1), isNotEmpty,
        reason: 'the bishop is back on c1 and must move again');
    expect(board().movesFrom!(a3), isEmpty);

    // The drill can still be finished.
    board().onMove!(Move(c1, a3));
    await settle(tester);
    board().onMove!(Move(a3, parseSquare('c5')));
    await settle(tester, 1500);
    expect(board().position.pieceAt(parseSquare('c5'))?.type, PieceType.bishop);
  });
}
