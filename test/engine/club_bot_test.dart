import 'package:flutter_test/flutter_test.dart';
import 'package:learn_chess/chess/position.dart';
import 'package:learn_chess/engine/bot.dart';
import 'package:learn_chess/engine/club_bot.dart';
import 'package:learn_chess/engine/search.dart';

/// Realistic, messy middlegame positions: GentleBot 700 plays both sides
/// for [plies] plies from the start (fixed seeds, so always the same).
Future<List<Position>> samplePositions(int count, int plies) async {
  final out = <Position>[];
  for (var g = 0; out.length < count; g++) {
    final w = GentleBot(rating: 700, seed: 100 + g);
    final b = GentleBot(rating: 700, seed: 200 + g);
    var p = Position.initial();
    for (var i = 0; i < plies && p.legalMoves().isNotEmpty; i++) {
      p = p.play(await (p.turn == Side.white ? w : b).chooseMove(p));
    }
    if (p.legalMoves().length > 1) out.add(p);
  }
  return out;
}

void main() {
  test('botForRating picks GentleBot up to 800 and ClubBot above', () {
    expect(botForRating(150), isA<GentleBot>());
    expect(botForRating(800), isA<GentleBot>());
    expect(botForRating(1000), isA<ClubBot>());
    expect(botForRating(2000), isA<ClubBot>());
  });

  test('ClubBot knobs change smoothly and in the right direction', () {
    ClubBot at(int r) => ClubBot(rating: r);
    for (var r = 800; r < 2000; r += 100) {
      final a = at(r), b = at(r + 100);
      expect(b.temperature, lessThanOrEqualTo(a.temperature));
      expect(b.slipChance, lessThanOrEqualTo(a.slipChance));
      expect(b.deepNodes, greaterThanOrEqualTo(a.deepNodes));
      expect(b.exactDepth, greaterThanOrEqualTo(a.exactDepth));
    }
  });

  test('ClubBot plays legal moves through games at several ratings', () async {
    for (final rating in [900, 1400, 2000]) {
      final white = ClubBot(rating: rating, seed: rating);
      final black = ClubBot(rating: rating, seed: rating + 1);
      final history = <Position>[];
      var p = Position.initial();
      for (var ply = 0; ply < 30 && p.legalMoves().isNotEmpty; ply++) {
        final bot = p.turn == Side.white ? white : black;
        bot.history = history;
        final m = await bot.chooseMove(p);
        expect(p.isLegal(m), isTrue, reason: 'rating $rating ply $ply');
        history.add(p);
        p = p.play(m);
      }
    }
  });

  test('ClubBot is deterministic with a seed', () async {
    Future<List<String>> game(int seed) async {
      final a = ClubBot(rating: 1300, seed: seed, maxThinkTime: null);
      final b = ClubBot(rating: 1700, seed: seed + 7, maxThinkTime: null);
      var p = Position.initial();
      final out = <String>[];
      for (var i = 0; i < 24 && p.legalMoves().isNotEmpty; i++) {
        final m = await (p.turn == Side.white ? a : b).chooseMove(p);
        out.add(m.uci);
        p = p.play(m);
      }
      return out;
    }

    expect(await game(5), await game(5));
  });

  test('ClubBot at 2000 keeps within the time cap', () async {
    final positions = await samplePositions(4, 20);
    for (final p in positions) {
      final bot = ClubBot(rating: 2000, seed: 1);
      final sw = Stopwatch()..start();
      final m = await bot.chooseMove(p);
      sw.stop();
      expect(p.isLegal(m), isTrue);
      // 1.5 s cap plus a little slack for the last node batch.
      expect(sw.elapsedMilliseconds, lessThan(1800), reason: p.fen);
    }
  });

  test('ClubBot always takes a mate in one', () async {
    const fens = [
      '6k1/5ppp/8/8/8/8/5PPP/R5K1 w - - 0 1',
      'r1bqkb1r/pppp1ppp/2n2n2/4p2Q/2B1P3/8/PPPP1PPP/RNB1K1NR w KQkq - 4 4',
    ];
    for (final fen in fens) {
      for (var seed = 0; seed < 6; seed++) {
        final p = Position.fromFen(fen);
        final m = await ClubBot(
          rating: 900,
          seed: seed,
          maxThinkTime: null,
        ).chooseMove(p);
        expect(p.play(m).isCheckmate, isTrue, reason: '$fen seed $seed');
      }
    }
  });

  test('ClubBot gets stronger with rating (smaller average move loss)', () async {
    final positions = await samplePositions(8, 22);
    // Reference scores for every move.
    final refs = [
      for (final p in positions)
        search(p, maxDepth: 4, nodeLimit: 400000, exactRootScores: true)
            .scores,
    ];
    Future<double> meanLoss(int rating) async {
      var total = 0;
      var n = 0;
      for (var i = 0; i < positions.length; i++) {
        final ref = refs[i];
        final best = ref.values.reduce((a, b) => a > b ? a : b);
        for (var seed = 0; seed < 4; seed++) {
          final m = await ClubBot(
            rating: rating,
            seed: seed,
            maxThinkTime: null,
          ).chooseMove(positions[i]);
          total += (best - ref[m]!).clamp(0, 1000);
          n++;
        }
      }
      return total / n;
    }

    final low = await meanLoss(900);
    final mid = await meanLoss(1400);
    final high = await meanLoss(2000);
    expect(low, greaterThanOrEqualTo(mid), reason: '900: $low, 1400: $mid');
    expect(mid, greaterThanOrEqualTo(high), reason: '1400: $mid, 2000: $high');
    expect(low, greaterThan(high), reason: '900: $low, 2000: $high');
  }, timeout: const Timeout(Duration(minutes: 3)));
}
