import 'package:flutter_test/flutter_test.dart';
import 'package:learn_chess/chess/position.dart';

void main() {
  test('perft start position', () {
    final p = Position.initial();
    expect(p.perft(1), 20);
    expect(p.perft(2), 400);
    expect(p.perft(3), 8902);
    expect(p.perft(4), 197281);
  });

  test('perft kiwipete', () {
    final p = Position.fromFen(
        'r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1');
    expect(p.perft(1), 48);
    expect(p.perft(2), 2039);
    expect(p.perft(3), 97862);
  });

  test('perft position 3 (en passant, pins)', () {
    final p = Position.fromFen('8/2p5/3p4/KP5r/1R3p1k/8/4P1P1/8 w - - 0 1');
    expect(p.perft(1), 14);
    expect(p.perft(2), 191);
    expect(p.perft(3), 2812);
    expect(p.perft(4), 43238);
  });

  test('perft position 4 (promotions, castling)', () {
    final p = Position.fromFen(
        'r3k2r/Pppp1ppp/1b3nbN/nP6/BBP1P3/q4N2/Pp1P2PP/R2Q1RK1 w kq - 0 1');
    expect(p.perft(1), 6);
    expect(p.perft(2), 264);
    expect(p.perft(3), 9467);
  });

  test('perft position 5', () {
    final p = Position.fromFen(
        'rnbq1k1r/pp1Pbppp/2p5/8/2B5/8/PPP1NnPP/RNBQK2R w KQ - 1 8');
    expect(p.perft(1), 44);
    expect(p.perft(2), 1486);
    expect(p.perft(3), 62379);
  });

  test('FEN round trip and SAN', () {
    final p = Position.initial();
    expect(p.fen, startFen);
    final e4 = p.parseSan('e4')!;
    expect(e4.uci, 'e2e4');
    final p2 = p.play(e4);
    expect(p2.fen, 'rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq e3 0 1');
    final mate = Position.fromFen('6k1/5ppp/8/8/8/8/8/R5K1 w - - 0 1');
    expect(mate.san(Move.parseUci('a1a8')), 'Ra8#');
    expect(mate.play(Move.parseUci('a1a8')).isCheckmate, isTrue);
  });

  test('stalemate and insufficient material', () {
    final s = Position.fromFen('7k/5Q2/6K1/8/8/8/8/8 b - - 0 1');
    expect(s.isStalemate, isTrue);
    expect(Position.fromFen('8/8/4k3/8/8/3KB3/8/8 w - - 0 1')
        .hasInsufficientMaterial, isTrue);
  });

  test('positions without kings (mini lessons)', () {
    final p = Position.fromFen('8/8/8/8/8/8/8/R7 w - - 0 1');
    expect(p.legalMoves().length, 14);
  });
}
