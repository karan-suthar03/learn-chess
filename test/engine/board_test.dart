import 'package:flutter_test/flutter_test.dart';
import 'package:learn_chess/chess/position.dart';
import 'package:learn_chess/engine/board.dart';

int perft(String fen, int d) =>
    EngineBoard.fromPosition(Position.fromFen(fen)).perft(d);

int seeOf(String fen, String uci) {
  final p = Position.fromFen(fen);
  final b = EngineBoard.fromPosition(p);
  final m = b.findMove(Move.parseUci(uci));
  expect(m, isNot(-1), reason: 'illegal $uci');
  return b.see(m);
}

void main() {
  test('internal board perft matches known counts', () {
    expect(perft(startFen, 4), 197281);
    expect(
      perft(
        'r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1',
        3,
      ),
      97862,
    );
    expect(perft('8/2p5/3p4/KP5r/1R3p1k/8/4P1P1/8 w - - 0 1', 5), 674624);
    expect(
      perft(
        'r3k2r/Pppp1ppp/1b3nbN/nP6/BBP1P3/q4N2/Pp1P2PP/R2Q1RK1 w kq - 0 1',
        3,
      ),
      9467,
    );
    expect(
      perft('rnbq1k1r/pp1Pbppp/2p5/8/2B5/8/PPP1NnPP/RNBQK2R w KQ - 1 8', 3),
      62379,
    );
  });

  test('internal legal moves match Position.legalMoves', () {
    for (final fen in [
      startFen,
      'r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1',
      'rnbq1k1r/pp1Pbppp/2p5/8/2B5/8/PPP1NnPP/RNBQK2R w KQ - 1 8',
      '8/8/8/8/8/8/8/R7 w - - 0 1',
    ]) {
      final p = Position.fromFen(fen);
      final b = EngineBoard.fromPosition(p);
      final mine = b.legalMoves().map(toPublicMove).map((m) => m.uci).toSet();
      final theirs = p.legalMoves().map((m) => m.uci).toSet();
      expect(mine, theirs, reason: fen);
    }
  });

  test('make/unmake restores hash and board', () {
    final p = Position.fromFen(
      'r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1',
    );
    final b = EngineBoard.fromPosition(p);
    final h1 = b.hash1, h2 = b.hash2, str = b.toString();
    for (final m in b.legalMoves()) {
      b.make(m);
      final after = EngineBoard.fromPosition(p.play(toPublicMove(m)));
      expect(b.hash1, after.hash1, reason: '$m');
      expect(b.hash2, after.hash2, reason: '$m');
      b.unmake();
      expect(b.hash1, h1);
      expect(b.hash2, h2);
      expect(b.toString(), str);
    }
    expect(EngineBoard.hashOf(p), h1);
  });

  test('static exchange evaluation', () {
    // Pawn takes an undefended knight.
    expect(seeOf('4k3/8/8/3n4/4P3/8/8/4K3 w - - 0 1', 'e4d5'), 320);
    // Queen takes a pawn defended by a pawn: loses the queen for a pawn.
    expect(seeOf('4k3/8/2p5/3p4/8/8/3Q4/4K3 w - - 0 1', 'd2d5'), 100 - 900);
    // Rook takes a defended pawn, but it is backed up by a second rook:
    // RxP, RxR, RxR  => +100 - 500 + 500 = 100.
    expect(seeOf('3rk3/8/8/3p4/8/8/3R4/3RK3 w - - 0 1', 'd2d5'), 100);
    // Knight takes a pawn defended once: 100 - 320.
    expect(seeOf('4k3/8/4p3/3p4/8/4N3/8/4K3 w - - 0 1', 'e3d5'), 100 - 320);
    // Bishop for knight trade, knight defended by a pawn: 320 - 330 = -10.
    expect(seeOf('4k3/8/2p5/3n4/8/8/6B1/4K3 w - - 0 1', 'g2d5'), -10);
    // En passant capture of an undefended pawn.
    expect(seeOf('4k3/8/8/3pP3/8/8/8/4K3 w - d6 0 1', 'e5d6'), 100);
  });
}
