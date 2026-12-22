import 'package:flutter_test/flutter_test.dart';
import 'package:learn_chess/chess/position.dart';
import 'package:learn_chess/engine/bot.dart';
import 'package:learn_chess/engine/motifs.dart';

void main() {
  test(
    'GentleBot plays legal moves at several ratings through a game',
    () async {
      for (final rating in [100, 300, 500, 800]) {
        final white = GentleBot(rating: rating, seed: rating);
        final black = GentleBot(rating: rating, seed: rating + 1);
        var p = Position.initial();
        for (var ply = 0; ply < 40; ply++) {
          if (p.legalMoves().isEmpty) break;
          final bot = p.turn == Side.white ? white : black;
          final m = await bot.chooseMove(p);
          expect(p.isLegal(m), isTrue, reason: 'rating $rating ply $ply');
          p = p.play(m);
        }
      }
    },
  );

  test('GentleBot is deterministic with a seed', () async {
    Future<List<String>> game(int seed) async {
      final a = GentleBot(rating: 400, seed: seed);
      final b = GentleBot(rating: 400, seed: seed + 7);
      var p = Position.initial();
      final out = <String>[];
      for (var i = 0; i < 16 && p.legalMoves().isNotEmpty; i++) {
        final m = await (p.turn == Side.white ? a : b).chooseMove(p);
        out.add(m.uci);
        p = p.play(m);
      }
      return out;
    }

    expect(await game(42), await game(42));
  });

  test('GentleBot opens with book moves', () async {
    final seen = <String>{};
    for (var seed = 0; seed < 20; seed++) {
      final m = await GentleBot(
        rating: 600,
        seed: seed,
      ).chooseMove(Position.initial());
      seen.add(m.uci);
    }
    expect(seen.difference({'e2e4', 'd2d4', 'g1f3', 'c2c4'}), isEmpty);
    expect(seen.length, greaterThan(1)); // variety
    // Natural reply to 1.e4.
    final afterE4 = Position.initial().play(Move.parseUci('e2e4'));
    final r = await GentleBot(rating: 600, seed: 3).chooseMove(afterE4);
    expect(['e7e5', 'c7c5', 'e7e6', 'c7c6', 'd7d5'], contains(r.uci));
  });

  test('GentleBot at 800 takes a free queen most of the time', () async {
    // White's queen on d5 is attacked by the e6 pawn and undefended.
    const fen =
        'rnbqkbnr/pppp1ppp/4p3/3Q4/4P3/8/PPPP1PPP/RNB1KBNR b KQkq - 0 3';
    var took = 0;
    const n = 30;
    for (var seed = 0; seed < n; seed++) {
      final m = await GentleBot(
        rating: 800,
        seed: seed,
      ).chooseMove(Position.fromFen(fen));
      if (m.uci == 'e6d5') took++;
    }
    expect(took, greaterThanOrEqualTo(24));
  });

  test('GentleBot always takes mate in one above 400', () async {
    const fen = '6k1/5ppp/8/8/8/8/5PPP/R5K1 w - - 0 1';
    for (var seed = 0; seed < 10; seed++) {
      final m = await GentleBot(
        rating: 450,
        seed: seed,
      ).chooseMove(Position.fromFen(fen));
      expect(m.uci, 'a1a8');
    }
  });

  test(
    'GentleBot at 600+ never drops a piece on an empty square for nothing',
    () async {
      // Quiet middlegame; check that no chosen move hangs the moved piece.
      const fens = [
        'r1bqkb1r/pppp1ppp/2n2n2/4p3/2B1P3/5N2/PPPP1PPP/RNBQK2R w KQkq - 4 4',
        'r1bq1rk1/pp2bppp/2n1pn2/3p4/2PP4/2N1PN2/PP1B1PPP/R2QKB1R w KQ - 0 8',
        'rnbqk2r/ppp2ppp/3p1n2/2b1p3/2B1P3/2NP1N2/PPP2PPP/R1BQK2R b KQkq - 0 5',
      ];
      for (final rating in [600, 800]) {
        for (final fen in fens) {
          for (var seed = 0; seed < 12; seed++) {
            final p = Position.fromFen(fen);
            final m = await GentleBot(rating: rating, seed: seed).chooseMove(p);
            if (p.isCapture(m)) continue;
            final after = p.play(m);
            final lost = hangingPieces(
              after,
              p.turn,
            ).where((h) => h.square == m.to).toList();
            expect(lost, isEmpty, reason: '$rating $fen $m');
          }
        }
      }
    },
  );

  test('DefenderBot avoids stepping into mate in one', () async {
    const fens = [
      '8/2Q5/8/8/5K2/7k/8/8 b - - 0 1',
      '8/8/8/8/7Q/8/k7/2K5 b - - 0 1',
      'Q7/8/8/8/8/3K4/1k6/8 b - - 0 1',
      '8/3Q4/8/8/8/8/k7/2K5 b - - 0 1',
      '8/3k4/5K2/8/2Q5/8/8/8 b - - 0 1',
    ];
    for (final fen in fens) {
      final p = Position.fromFen(fen);
      final m = await DefenderBot().chooseMove(p);
      expect(p.isLegal(m), isTrue);
      expect(matesInOne(p.play(m)), isEmpty, reason: '$fen $m');
    }
  });

  test('DefenderBot stays central and grabs a loose piece', () async {
    // Lone king: prefers the centre over the corner.
    final p = Position.fromFen('8/8/8/3k4/8/8/8/R3K3 b - - 0 1');
    final m = await DefenderBot().chooseMove(p);
    final after = p.play(m);
    final k = after.kingSquare(Side.black)!;
    expect(rankOf(k), inInclusiveRange(2, 5));
    expect(fileOf(k), inInclusiveRange(2, 5));
    // Undefended rook next to the king gets taken.
    final q = Position.fromFen('8/8/8/3k4/4R3/8/8/Q3K3 b - - 0 1');
    final grab = await DefenderBot().chooseMove(q);
    expect(grab.uci, 'd5e4');
  });

  test('DefenderBot chases a passed pawn', () async {
    // Black king must head for the pawn's path.
    final p = Position.fromFen('8/8/8/5k2/8/8/1P6/6K1 b - - 0 1');
    final m = await DefenderBot().chooseMove(p);
    final k = p.play(m).kingSquare(Side.black)!;
    expect(fileOf(k), lessThanOrEqualTo(fileOf(parseSquare('f5'))));
    expect(fileOf(k) < 5 || rankOf(k) < 4, isTrue, reason: '$m');
  });

  test('bots handle mini-boards without kings', () async {
    // Pawn game on a mini-board: no kings at all.
    var p = Position.fromFen('8/pppp4/8/8/8/8/PPPP4/8 w - - 0 1');
    final bot = GentleBot(rating: 300, seed: 9);
    for (var i = 0; i < 6 && p.legalMoves().isNotEmpty; i++) {
      final m = await bot.chooseMove(p);
      expect(p.isLegal(m), isTrue);
      p = p.play(m);
    }
    final d = await DefenderBot().chooseMove(
      Position.fromFen('8/pppp4/8/8/8/8/PPPP4/8 b - - 0 1'),
    );
    expect(d, isNotNull);
  });
}
