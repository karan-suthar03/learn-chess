import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learn_chess/chess/position.dart';
import 'package:learn_chess/puzzles/puzzle.dart';
import 'package:learn_chess/puzzles/puzzle_themes.dart';

Puzzle _p(String id, int rating, {List<String> patterns = const []}) =>
    Puzzle(
      id: id,
      fen: '6k1/5ppp/8/8/8/8/8/R3R1K1 w - - 0 1',
      moves: const ['a1a8'],
      rating: rating,
      patterns: patterns,
    );

class _FakeBundle extends CachingAssetBundle {
  _FakeBundle(this.files);
  final Map<String, String> files;

  @override
  Future<ByteData> load(String key) async {
    final s = files[key];
    if (s == null) throw StateError('missing $key');
    return ByteData.sublistView(Uint8List.fromList(s.codeUnits));
  }
}

void main() {
  // Two rooks: both Ra8 and Re8 mate.
  final mate = Puzzle(
    id: 'm1',
    fen: '6k1/5ppp/8/8/8/8/8/R3R1K1 w - - 0 1',
    moves: const ['a1a8'],
    rating: 500,
    themes: const ['mate', 'mateIn1', 'backRankMate'],
    patterns: const ['mate-in-one', 'back-rank-mate'],
  );
  // Knight fork: Nc7+ Kd7 Nxa8.
  final fork = Puzzle(
    id: 'f1',
    fen: 'r3k3/8/8/3N4/8/8/8/4K3 w - - 0 1',
    moves: const ['d5c7', 'e8d7', 'c7a8'],
    rating: 900,
    themes: const ['fork', 'knightFork', 'endgame'],
    patterns: const ['knight-fork'],
  );

  group('Puzzle', () {
    test('json round trip', () {
      final again = Puzzle.fromJson(fork.toJson());
      expect(again.toJson(), fork.toJson());
      expect(again.moves, fork.moves);
      expect(again.patterns, ['knight-fork']);
    });

    test('position and solver', () {
      expect(fork.position.fen, fork.fen);
      expect(fork.solver, Side.white);
      expect(fork.solverMoveCount, 2);
      expect(fork.solution.map((m) => m.uci), fork.moves);
      expect(fork.positionAt(2).turn, Side.white);
      expect(fork.positionAt(3).board[parseSquare('a8')]?.type,
          PieceType.knight);
    });

    test('isSolverMove', () {
      expect(fork.isSolverMove(0), isTrue);
      expect(fork.isSolverMove(1), isFalse);
      expect(fork.isSolverMove(2), isTrue);
      expect(fork.isSolverMove(3), isFalse);
      expect(fork.isSolverMove(-1), isFalse);
    });

    test('accepts only the expected move when it does not mate', () {
      expect(fork.accepts(0, Move.parseUci('d5c7')), isTrue);
      expect(fork.accepts(0, Move.parseUci('d5f6')), isFalse);
      expect(fork.accepts(1, Move.parseUci('e8d7')), isFalse);
      expect(fork.accepts(2, Move.parseUci('c7a8')), isTrue);
      expect(fork.accepts(2, Move.parseUci('c7b5')), isFalse);
    });

    test('accepts any checkmate when the expected move mates', () {
      expect(mate.accepts(0, Move.parseUci('a1a8')), isTrue);
      expect(mate.accepts(0, Move.parseUci('e1e8')), isTrue);
      expect(mate.accepts(0, Move.parseUci('a1a7')), isFalse);
      expect(mate.accepts(0, Move.parseUci('a1a2')), isFalse);
    });
  });

  group('PuzzleBank', () {
    final bank = PuzzleBank([
      _p('a', 450, patterns: ['hanging-piece']),
      _p('b', 600, patterns: ['hanging-piece', 'pin']),
      _p('c', 800, patterns: ['pin']),
      _p('d', 1000),
      _p('e', 1500, patterns: ['skewer']),
    ]);

    test('sorted by rating with lookups', () {
      expect(bank.length, 5);
      expect(bank.puzzles.map((p) => p.id), ['a', 'b', 'c', 'd', 'e']);
      expect(bank.byId('c')?.rating, 800);
      expect(bank.byId('zz'), isNull);
      expect(bank.patterns, {'hanging-piece', 'pin', 'skewer'});
    });

    test('byPattern and inRange', () {
      expect(bank.byPattern('pin').map((p) => p.id), ['b', 'c']);
      expect(bank.byPattern('fork'), isEmpty);
      expect(bank.inRange(600, 1000).map((p) => p.id), ['b', 'c', 'd']);
      expect(bank.inRange(1600, 2000), isEmpty);
    });

    test('pick stays near the rating', () {
      final rng = math.Random(1);
      for (var i = 0; i < 50; i++) {
        final p = bank.pick(rating: 800, random: rng)!;
        expect((p.rating - 800).abs(), lessThanOrEqualTo(150));
        expect(p.id, 'c');
      }
    });

    test('pick widens the window when nothing is near', () {
      final p = bank.pick(rating: 1250, random: math.Random(2))!;
      expect(['d', 'e'], contains(p.id));
      final far = bank.pick(rating: 2400, random: math.Random(3))!;
      expect(far.id, 'e');
    });

    test('pick by pattern and exclude', () {
      final rng = math.Random(4);
      final seen = <String>{};
      for (var i = 0; i < 40; i++) {
        seen.add(bank.pick(rating: 700, pattern: 'pin', random: rng)!.id);
      }
      expect(seen, {'b', 'c'});
      expect(
        bank.pick(rating: 800, pattern: 'pin', exclude: {'c'}, random: rng)!.id,
        'b',
      );
      expect(bank.pick(rating: 800, pattern: 'pin', exclude: {'b', 'c'}),
          isNull);
      expect(bank.pick(rating: 800, pattern: 'fork'), isNull);
    });

    test('fromPacks and packFiles', () {
      final b = PuzzleBank.fromPacks([
        {
          'puzzles': [fork.toJson()],
        },
        {
          'puzzles': [mate.toJson()],
        },
      ]);
      expect(b.puzzles.map((p) => p.id), ['m1', 'f1']);
      expect(
        PuzzleBank.packFiles({
          'packs': [
            {'id': 'gen-1', 'file': 'gen_1.json', 'count': 1},
            {'id': 'gen-2', 'file': 'gen_2.json', 'count': 1},
          ],
        }),
        ['gen_1.json', 'gen_2.json'],
      );
    });

    test('load reads the index and every pack from a bundle', () async {
      final bundle = _FakeBundle({
        'assets/puzzles/index.json':
            '{"packs":[{"id":"gen-1","file":"gen_1.json","count":1},'
            '{"id":"gen-2","file":"gen_2.json","count":1}]}',
        'assets/puzzles/gen_1.json':
            '{"puzzles":[{"id":"f1","fen":"${fork.fen}",'
            '"moves":["d5c7","e8d7","c7a8"],"rating":900,'
            '"themes":["fork"],"patterns":["knight-fork"]}]}',
        'assets/puzzles/gen_2.json':
            '{"puzzles":[{"id":"m1","fen":"${mate.fen}",'
            '"moves":["a1a8"],"rating":500,"themes":["mateIn1"],'
            '"patterns":["mate-in-one"]}]}',
      });
      final b = await PuzzleBank.load(bundle);
      expect(b.length, 2);
      expect(b.byPattern('knight-fork').single.id, 'f1');
      expect(b.byPattern('mate-in-one').single.id, 'm1');
    });
  });

  group('themes', () {
    test('patternsForThemes maps theme tags to pattern ids', () {
      expect(patternsForThemes(['fork', 'knightFork', 'middlegame']),
          ['knight-fork']);
      expect(patternsForThemes(['fork']), ['double-attack']);
      expect(patternsForThemes(['mateIn1', 'backRankMate']),
          ['back-rank-mate', 'mate-in-one']);
      expect(knownPuzzlePatterns, contains('remove-defender'));
    });

    test('detectThemes on the fixtures', () {
      expect(
        detectThemes(mate.position, mate.solution),
        containsAll(['mate', 'mateIn1', 'backRankMate', 'oneMove']),
      );
      expect(
        detectThemes(fork.position, fork.solution),
        containsAll(['fork', 'knightFork', 'advantage', 'endgame']),
      );
      // Re1 pins the queen to its king; it takes the rook and is taken.
      final pinStart = Position.fromFen('4k3/8/8/4q3/8/8/5K2/R7 w - - 0 1');
      final pinLine = [
        for (final u in ['a1e1', 'e5e1', 'f2e1']) Move.parseUci(u),
      ];
      expect(detectThemes(pinStart, pinLine), contains('pin'));
      expect(detectThemes(pinStart, pinLine), isNot(contains('fork')));
    });

    test('estimateRating is monotone in the main features', () {
      RatingFeatures f({
        int solverMoves = 1,
        int? mateIn,
        int findDepth = 1,
        bool capture = true,
        bool check = false,
      }) => RatingFeatures(
        solverMoves: solverMoves,
        mateIn: mateIn,
        findDepth: findDepth,
        firstIsCapture: capture,
        firstIsCheck: check,
        firstIsSacrifice: false,
        forcingAlternatives: 3,
        pieceCount: 20,
        freeCapture: false,
      );
      expect(estimateRating(f(solverMoves: 2)),
          greaterThan(estimateRating(f())));
      expect(estimateRating(f(findDepth: 4)),
          greaterThan(estimateRating(f(findDepth: 2))));
      expect(estimateRating(f(capture: false)),
          greaterThan(estimateRating(f())));
      expect(estimateRating(f(mateIn: 3, solverMoves: 3)),
          greaterThan(estimateRating(f(mateIn: 1))));
      for (final x in [f(), f(mateIn: 5, solverMoves: 5, findDepth: 6)]) {
        expect(estimateRating(x), inInclusiveRange(400, 2000));
      }
    });
  });
}
