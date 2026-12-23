// Tests for the extra theme detectors and rating terms used by the hard
// puzzle packs (gen_6 and later). See docs/PUZZLES.md.

import 'package:flutter_test/flutter_test.dart';
import 'package:learn_chess/chess/position.dart';
import 'package:learn_chess/puzzles/puzzle_themes.dart';

List<Move> _moves(String uci) => [
  for (final u in uci.split(' ')) Move.parseUci(u),
];

List<String> _extra(String fen, String uci, {Position? prev, Move? last}) =>
    detectExtraThemes(
      Position.fromFen(fen),
      _moves(uci),
      previous: prev,
      lastMove: last,
    );

void main() {
  group('extra theme detectors', () {
    test('deflection: a check pulls the queen\'s guard away', () {
      // Rb8+ forces Bd8, and the bishop no longer guards d4: Qxd4.
      final t = _extra('6k1/5ppp/5b2/8/Q2q4/8/8/1R5K w - - 0 1',
          'b1b8 f6d8 a4d4');
      expect(t, contains('deflection'));
      expect(t, isNot(contains('attraction')));
    });

    test('attraction: the king is lured onto a forking square', () {
      // Rf8+ Kxf8 Ne6+ and Nxd8.
      final t = _extra('3q2k1/6pp/8/6N1/8/8/8/5RK1 w - - 0 1',
          'f1f8 g8f8 g5e6 f8e8 e6d8');
      expect(t, contains('attraction'));
      expect(t, contains('long'));
      expect(t, isNot(contains('deflection')));
    });

    test('clearance: the bishop gets out of the queen\'s way with check', () {
      // Bb5+ clears c4, and the queen goes through it: Qxf7+.
      final t = _extra('4k3/5p2/8/8/2B5/8/Q7/7K w - - 0 1', 'c4b5 e8e7 a2f7');
      expect(t, contains('clearance'));
      expect(t, isNot(contains('interference')));
    });

    test('interference: a knight cuts the bishop off from the rook', () {
      // Nd5 blocks b7-f3, then Rxf3 takes the rook it no longer guards.
      final t = _extra('6k1/1b5p/8/8/8/2N2r2/8/5RK1 w - - 0 1',
          'c3d5 h7h6 f1f3');
      expect(t, contains('interference'));
      expect(t, contains('quietMove'));
      expect(t, isNot(contains('clearance')));
    });

    test('intermezzo: a capture with check before taking back', () {
      final prev = Position.fromFen(
          '3qr1k1/5ppp/8/8/1b6/2N5/1P6/4R1K1 b - - 0 1');
      final last = Move.parseUci('b4c3');
      final start = prev.play(last);
      final t = _extra(start.fen, 'e1e8 d8e8 b2c3', prev: prev, last: last);
      expect(t, contains('intermezzo'));
      // Without the move before the puzzle there is nothing to delay.
      expect(_extra(start.fen, 'e1e8 d8e8 b2c3'), isNot(contains('intermezzo')));
      // Taking back at once is no intermezzo.
      expect(_extra(start.fen, 'b2c3', prev: prev, last: last),
          isNot(contains('intermezzo')));
    });

    test('a fork, pin or skewer that pays off a move later', () {
      expect(_extra('r3k3/8/8/3N4/8/8/8/4K3 w - - 0 1',
          'd5c7 e8d7 e1f2 d7e7 c7a8'), containsAll(['fork', 'knightFork']));
      expect(_extra('4k3/7p/2n5/8/8/3B4/8/4K3 w - - 0 1',
          'd3b5 h7h6 e1f2 h6h5 b5c6'), contains('pin'));
      expect(_extra('8/8/8/8/4k2r/8/8/RK6 w - - 0 1',
          'a1a4 e4e3 b1b2 e3e2 a4h4'), contains('skewer'));
      // The base rules need the payoff on the very next move.
      final start = Position.fromFen('8/8/8/8/4k2r/8/8/RK6 w - - 0 1');
      expect(detectThemes(start, _moves('a1a4 e4e3 b1b2 e3e2 a4h4')),
          isNot(contains('skewer')));
    });

    test('taking a defender, then the piece it guarded later on', () {
      // Without taking the guard first there is no such tag.
      final t = _extra('3k4/3r4/5n2/8/8/1B3B2/8/3QK3 w - - 0 1',
          'f3e4 f6e4 b3a4 e4f6 d1d7');
      expect(t, isNot(contains('capturingDefender')));
      // Bxf6 takes the knight that guarded d7, and Qxd7 follows later.
      final t2 = _extra('3k4/3r4/5n2/6B1/8/8/8/3QK3 w - - 0 1',
          'g5f6 d8c7 e1f2 c7b6 d1d7');
      expect(t2, contains('capturingDefender'));
    });

    test('plain captures and checks get none of the new motifs', () {
      // A simple fork line: Nc7+ and Nxa8.
      final t = _extra('r3k3/8/8/3N4/8/8/8/4K3 w - - 0 1', 'd5c7 e8d7 c7a8');
      for (final x in ['deflection', 'attraction', 'clearance',
          'interference', 'intermezzo', 'quietMove']) {
        expect(t, isNot(contains(x)), reason: x);
      }
    });
  });

  group('detectThemes', () {
    test('without the extra arguments it is unchanged', () {
      final start = Position.fromFen('r3k3/8/8/3N4/8/8/8/4K3 w - - 0 1');
      final moves = _moves('d5c7 e8d7 c7a8');
      final base = detectThemes(start, moves);
      expect(base, ['advantage', 'fork', 'knightFork', 'endgame']);
      final hard = detectThemes(start, moves, defensive: false);
      expect(hard.last, 'endgame');
      expect(hard.toSet().containsAll(base), isTrue);
    });

    test('a defensive puzzle is tagged defensiveMove, not advantage', () {
      final start =
          Position.fromFen('6k1/5ppp/8/8/8/8/5PPP/r5K1 w - - 0 1');
      // Not a real puzzle, only the tags matter here.
      final t = detectThemes(start, _moves('g1f1'), defensive: true);
      expect(t, contains('defensiveMove'));
      expect(t, isNot(contains('advantage')));
      expect(t, isNot(contains('oneMove')));
      expect(patternsForThemes(t), contains('defend-threat'));
    });

    test('new themes map to the app\'s pattern ids', () {
      expect(
        patternsForThemes(['deflection', 'attraction', 'clearance',
            'interference', 'intermezzo', 'quietMove']),
        ['deflection', 'decoy', 'clearance', 'interference', 'zwischenzug',
            'quiet-move'],
      );
    });
  });

  group('extended rating', () {
    RatingFeatures f({
      int solverMoves = 3,
      int findDepth = 5,
      bool capture = false,
      bool sacrifice = true,
      int laterQuiet = 0,
      bool defensive = false,
    }) => RatingFeatures(
      solverMoves: solverMoves,
      mateIn: null,
      findDepth: findDepth,
      firstIsCapture: capture,
      firstIsCheck: false,
      firstIsSacrifice: sacrifice,
      forcingAlternatives: 6,
      pieceCount: 24,
      freeCapture: false,
      laterQuietMoves: laterQuiet,
      defensive: defensive,
    );

    int rate(RatingFeatures x) =>
        estimateRating(x, maxRating: extendedMaxRating);

    test('goes above 2000 only with the extended cap', () {
      final x = f(solverMoves: 5, findDepth: 7, laterQuiet: 2);
      expect(estimateRating(x), 2000);
      expect(rate(x), extendedMaxRating);
      final y = f(findDepth: 6, laterQuiet: 1);
      expect(rate(y), greaterThan(2000));
      expect(rate(y), lessThan(extendedMaxRating));
    });

    test('is monotone in the new terms', () {
      expect(rate(f(solverMoves: 2, laterQuiet: 1)),
          greaterThan(rate(f(solverMoves: 2))));
      final one = f(solverMoves: 1, sacrifice: false, findDepth: 3);
      final defend = f(
          solverMoves: 1, sacrifice: false, findDepth: 3, defensive: true);
      expect(rate(defend), greaterThan(rate(one)));
      expect(rate(f(findDepth: 7, sacrifice: false)),
          greaterThan(rate(f(findDepth: 6, sacrifice: false))));
    });

    test('the default terms leave the first packs\' formula alone', () {
      final x = f(solverMoves: 2, findDepth: 3, capture: true, sacrifice: false);
      expect(estimateRating(x), estimateRating(x, maxRating: 2000));
      expect(estimateRating(x), lessThanOrEqualTo(2000));
    });
  });
}
