// The online game screen with a fake LiveGame: a game in progress (clocks,
// controls, draw offers, chat, claiming, leaving) and a finished one (result,
// rating change, review and rematch), on a phone and a wide screen.

import 'package:flutter_test/flutter_test.dart';
import 'package:learn_chess/app/theme.dart';
import 'package:learn_chess/chess/position.dart';
import 'package:learn_chess/online/game_screen.dart';
import 'package:learn_chess/online/live_game.dart';
import 'package:learn_chess/online/online_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_live_game.dart';

Widget app(Widget home) => MaterialApp(theme: buildTheme(Brightness.light), home: home);

/// Opens the game screen on top of a plain page, so leaving can be tested.
Widget launcher(LiveGame game, {Widget Function(LiveGame, bool)? review}) => app(Builder(
      builder: (context) => Scaffold(
        body: Center(
          child: TextButton(
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => OnlineGameScreen(game: game, reviewScreen: review),
            )),
            child: const Text('open'),
          ),
        ),
      ),
    ));

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    OnlineLocal.instance.reset();
  });

  void phone(WidgetTester tester) {
    tester.view.physicalSize = const Size(390, 844) * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
  }

  testWidgets('clockText and deadlineText', (tester) async {
    expect(clockText(const Duration(minutes: 9, seconds: 59, milliseconds: 100)), '10:00');
    expect(clockText(const Duration(seconds: 61)), '1:01');
    expect(clockText(const Duration(milliseconds: 9400)), '0:09.4');
    expect(clockText(const Duration(hours: 1, minutes: 2)), '1:02:00');
    expect(deadlineText(const Duration(days: 2, hours: 3)), '2 days left');
    expect(deadlineText(const Duration(hours: 5)), '5 hours left');
    expect(deadlineText(const Duration(minutes: 7)), '7 min left');
  });

  testWidgets('a game in progress: players, clocks and controls', (tester) async {
    phone(tester);
    final g = FakeLiveGame(moves: ['e2e4', 'e7e5'])
      ..clockRunning = Side.white
      ..clocks = {Side.white: const Duration(seconds: 15), Side.black: const Duration(minutes: 9, seconds: 30)};
    await tester.pumpWidget(app(OnlineGameScreen(game: g)));
    await tester.pump();

    expect(find.text('Against Rival'), findsOneWidget);
    expect(find.text('Learn Chess · 10 + 5 · casual'), findsOneWidget);
    expect(find.text('Karan (you)'), findsOneWidget);
    expect(find.text('Black · 1620'), findsOneWidget);
    expect(find.text('White · 1500?'), findsOneWidget);
    expect(find.text('0:15'), findsOneWidget);
    expect(find.text('9:30'), findsOneWidget);
    expect(find.text('Your move.'), findsOneWidget);
    expect(find.text('1. e4 e5'), findsOneWidget);
    // Low time shows in clay.
    final low = tester.widget<Text>(find.text('0:15'));
    expect(low.style!.color, Palette.light.clay);
    // No coach, hints or evaluation during a game against a person.
    expect(find.textContaining('coach', findRichText: true), findsNothing);
    // Abort only before both first moves.
    expect(find.byKey(const Key('online-abort')), findsNothing);

    // Offer a draw.
    await tester.tap(find.byKey(const Key('online-offer-draw')));
    expect(g.calls, ['offerDraw']);

    // Chat: preset lines only.
    await tester.tap(find.byKey(const Key('online-chat')));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    await tester.tap(find.byKey(const Key('online-chat-gl')));
    await tester.pumpAndSettle();
    expect(g.calls.last, 'chat gl');

    // Resign asks first.
    await tester.tap(find.byKey(const Key('online-resign')));
    await tester.pumpAndSettle();
    expect(find.text('Resign this game?'), findsOneWidget);
    await tester.tap(find.text('Keep playing'));
    await tester.pumpAndSettle();
    expect(g.calls.contains('resign'), isFalse);
    await tester.tap(find.byKey(const Key('online-resign')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('online-confirm-yes')));
    await tester.pumpAndSettle();
    expect(g.calls.last, 'resign');

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('first moves: abort, and the first-move countdown', (tester) async {
    phone(tester);
    final g = FakeLiveGame()..moveDeadline = const Duration(seconds: 24);
    await tester.pumpWidget(app(OnlineGameScreen(game: g)));
    await tester.pump();
    expect(find.textContaining('Make it within 24 s'), findsOneWidget);
    await tester.tap(find.byKey(const Key('online-abort')));
    expect(g.calls, ['abort']);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a draw offer, a lost connection, and claiming the win', (tester) async {
    phone(tester);
    final g = FakeLiveGame(moves: ['e2e4', 'e7e5', 'g1f3']);
    await tester.pumpWidget(app(OnlineGameScreen(game: g)));
    expect(find.textContaining('Waiting for Rival'), findsOneWidget);

    g
      ..opponentOffersDraw = true
      ..changed();
    await tester.pump();
    expect(find.text('Rival offers a draw.'), findsOneWidget);
    await tester.tap(find.byKey(const Key('online-draw-decline')));
    expect(g.calls.last, 'answerDraw false');
    await tester.tap(find.byKey(const Key('online-draw-accept')));
    expect(g.calls.last, 'answerDraw true');

    g
      ..opponentOffersDraw = false
      ..opponentConnected = false
      ..reconnecting = true
      ..problem = 'That move didn\'t reach the server. Please try it again.'
      ..changed();
    await tester.pump();
    expect(find.byKey(const Key('online-reconnecting')), findsOneWidget);
    expect(find.byKey(const Key('online-problem')), findsOneWidget);
    expect(find.byKey(const Key('online-opponent-away')), findsOneWidget);
    expect(find.byKey(const Key('online-claim')), findsNothing);
    g
      ..canClaimVictory = true
      ..changed();
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('online-claim')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('online-claim')));
    expect(g.calls.last, 'claim');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('leaving an active game asks first', (tester) async {
    phone(tester);
    final g = FakeLiveGame(moves: ['e2e4']);
    await tester.pumpWidget(launcher(g));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Against Rival'), findsOneWidget);

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('Leave this game?'), findsOneWidget);
    await tester.tap(find.text('Stay'));
    await tester.pumpAndSettle();
    expect(find.text('Against Rival'), findsOneWidget);

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('online-confirm-yes')));
    await tester.pumpAndSettle();
    expect(find.text('open'), findsOneWidget);
  });

  testWidgets('a daily game shows days left instead of a clock', (tester) async {
    phone(tester);
    final g = FakeLiveGame(moves: ['e2e4', 'e7e5'])
      ..daily = true
      ..clocks = null
      ..timeControl = '3 days a move'
      ..moveDeadline = const Duration(days: 2, hours: 4);
    await tester.pumpWidget(app(OnlineGameScreen(game: g)));
    await tester.pump();
    expect(find.text('2 days left'), findsOneWidget);
    expect(find.textContaining('2 days left to make it'), findsOneWidget);
    expect(find.byKey(const Key('online-my-clock')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a finished game: result, rating change, review and rematch', (tester) async {
    phone(tester);
    final g = FakeLiveGame(moves: ['e2e4', 'e7e5', 'd1h5', 'b8c6', 'f1c4', 'g8f6', 'h5f7'], status: LiveStatus.finished)
      ..rated = true
      ..myScore = 1
      ..resultText = 'Checkmate. White wins.'
      ..myRatingChange = 12
      ..canRematch = true;
    final next = FakeLiveGame(id: 'fake2', mySide: Side.black)..opponent = const LivePlayer(name: 'Rival', rating: 1608);
    g.rematchGame = next;
    final reviews = <bool>[];
    await tester.pumpWidget(launcher(g, review: (game, save) {
      reviews.add(save);
      return Scaffold(body: Text('review of ${game.id} with ${game.moves.length} moves'));
    }));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('You won!'), findsOneWidget);
    expect(find.text('Checkmate. White wins.'), findsWidgets);
    expect(find.text('Your rating: 1500 → 1512 (+12)'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('online-review')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('online-review')));
    await tester.pumpAndSettle();
    expect(find.text('review of fake1 with 7 moves'), findsOneWidget);
    expect(reviews, [true]); // mistakes become practice the first time
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pumpAndSettle();

    // A second review doesn't add the same positions again.
    await tester.ensureVisible(find.byKey(const Key('online-review')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('online-review')));
    await tester.pumpAndSettle();
    expect(reviews, [true, false]);
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.byKey(const Key('online-rematch')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('online-rematch')));
    await tester.pumpAndSettle();
    expect(g.calls, ['rematch']);
    // The screen now shows the new game.
    expect(find.text('Your move.'), findsNothing);
    expect(find.textContaining('Waiting for Rival'), findsOneWidget);
    expect(find.text('Black · 1608'), findsNothing); // the opponent plays White now
    expect(find.text('White · 1608'), findsOneWidget);

    // Leaving closes the game it started.
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('online-confirm-yes')));
    await tester.pumpAndSettle();
    expect(next.closed, isTrue);
  });

  testWidgets('an aborted game and a wide screen', (tester) async {
    tester.view.physicalSize = const Size(1366, 860) * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final g = FakeLiveGame(moves: ['e2e4'], status: LiveStatus.aborted)
      ..resultText = 'The game was called off before it really started. No result, no rating change.';
    await tester.pumpWidget(app(OnlineGameScreen(game: g)));
    await tester.pump();
    expect(find.text('Game called off'), findsOneWidget);
    expect(find.byKey(const Key('online-review')), findsNothing);
    expect(find.byKey(const Key('online-back')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
