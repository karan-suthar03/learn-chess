// A piece dropped by hand stays where it was dropped; a tapped move slides.
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learn_chess/app/theme.dart';
import 'package:learn_chess/board/chess_board.dart';
import 'package:learn_chess/chess/position.dart';
import 'package:material_ui/material_ui.dart';

class _Game extends StatefulWidget {
  const _Game(this.fen);
  final String fen;
  @override
  State<_Game> createState() => _GameState();
}

class _GameState extends State<_Game> {
  late Position pos = Position.fromFen(widget.fen);
  Move? last;

  void play(Move m) => setState(() {
        pos = pos.play(m);
        last = m;
      });

  @override
  Widget build(BuildContext context) =>
      ChessBoard(position: pos, lastMove: last, onMove: play);
}

void main() {
  Future<_GameState> open(WidgetTester t, String fen) async {
    await t.pumpWidget(MaterialApp(
      theme: buildTheme(Brightness.light),
      home: Center(child: SizedBox(width: 400, child: _Game(fen))),
    ));
    return t.state<_GameState>(find.byType(_Game));
  }

  Offset at(WidgetTester t, String sq) {
    final s = parseSquare(sq);
    return t.getTopLeft(find.byType(ChessBoard)) +
        Offset(fileOf(s) * 50 + 25, (7 - rankOf(s)) * 50 + 25);
  }

  Future<void> drag(WidgetTester t, String from, String to) async {
    final g = await t.startGesture(at(t, from), kind: PointerDeviceKind.mouse);
    await g.moveBy(const Offset(4, 0));
    await t.pump();
    await g.moveTo(at(t, to));
    await t.pump();
    await g.up();
    await t.pump();
  }

  final slides = find.byWidgetPredicate((w) => w is TweenAnimationBuilder<Offset>);

  testWidgets('a dropped piece does not slide, the reply does', (t) async {
    final game = await open(t, startFen);
    await drag(t, 'e2', 'e4');
    expect(game.last, Move.parseUci('e2e4'));
    expect(slides, findsNothing);
    game.play(Move.parseUci('e7e5'));
    await t.pump();
    expect(slides, findsOneWidget);
  });

  testWidgets('a tapped move still slides', (t) async {
    final game = await open(t, startFen);
    await t.tapAt(at(t, 'e2'));
    await t.pump();
    await t.tapAt(at(t, 'e4'));
    await t.pump();
    expect(game.last, Move.parseUci('e2e4'));
    expect(slides, findsOneWidget);
  });

  testWidgets('castling by drag slides only the rook', (t) async {
    final game = await open(t, '4k3/8/8/8/8/8/8/4K2R w K - 0 1');
    await drag(t, 'e1', 'g1');
    expect(game.last, Move.parseUci('e1g1'));
    expect(slides, findsOneWidget);
  });
}
