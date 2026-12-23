// Checks the generated puzzle packs in assets/puzzles/ (read from disk).

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:learn_chess/chess/position.dart';
import 'package:learn_chess/engine/search.dart';
import 'package:learn_chess/puzzles/puzzle.dart';
import 'package:learn_chess/puzzles/puzzle_themes.dart';

/// Puzzles g000001..g009604 are the first packs (gen_1..gen_5), made by
/// the standard generator; later ids come from the hard generator.
const _firstPacksLastId = 9604;

int _idNumber(Puzzle p) => int.parse(p.id.substring(1));

bool _isFirstPacks(Puzzle p) => _idNumber(p) <= _firstPacksLastId;

Map<String, dynamic> _readJson(String path) =>
    (jsonDecode(File(path).readAsStringSync()) as Map).cast<String, dynamic>();

void main() {
  const dir = 'assets/puzzles';
  final index = _readJson('$dir/index.json');
  final packs = (index['packs'] as List).cast<Map<String, dynamic>>();
  final packJson = [for (final p in packs) _readJson('$dir/${p['file']}')];
  final bank = PuzzleBank.fromPacks(packJson);

  test('index lists every pack with the right count', () {
    expect(packs, isNotEmpty);
    final ids = <String>{};
    for (var i = 0; i < packs.length; i++) {
      expect(ids.add(packs[i]['id'] as String), isTrue);
      expect(
        (packJson[i]['puzzles'] as List).length,
        packs[i]['count'],
        reason: packs[i]['file'] as String,
      );
    }
    expect(bank.length, greaterThanOrEqualTo(3000));
  });

  test('ids unique, ratings in range, known patterns, consistent tags', () {
    final ids = <String>{};
    final fens = <String>{};
    for (final p in bank.puzzles) {
      expect(ids.add(p.id), isTrue, reason: 'duplicate id ${p.id}');
      expect(
        fens.add(p.fen.split(' ').take(4).join(' ')),
        isTrue,
        reason: 'duplicate position ${p.id}',
      );
      expect(
        p.rating,
        inInclusiveRange(400, _isFirstPacks(p) ? 2000 : extendedMaxRating),
        reason: p.id,
      );
      expect(p.themes, isNotEmpty, reason: p.id);
      for (final pat in p.patterns) {
        expect(knownPuzzlePatterns, contains(pat), reason: p.id);
      }
      expect(p.patterns, patternsForThemes(p.themes), reason: p.id);
    }
  });

  test('every puzzle is legal and ends with the solver', () {
    for (final p in bank.puzzles) {
      var pos = Position.fromFen(p.fen);
      final solver = pos.turn;
      expect(p.moves.length.isOdd, isTrue, reason: p.id);
      for (var i = 0; i < p.moves.length; i++) {
        expect(pos.turn, i.isEven ? solver : solver.opposite, reason: p.id);
        final m = Move.parseUci(p.moves[i]);
        expect(pos.isLegal(m), isTrue, reason: '${p.id} move $i ${p.moves[i]}');
        pos = pos.play(m);
      }
      // The last move was the solver's, so the opponent is to move now.
      expect(pos.turn, solver.opposite, reason: p.id);
      final mateTag = p.themes.where((t) => t.startsWith('mateIn')).toList();
      if (mateTag.isNotEmpty) {
        expect(pos.isCheckmate, isTrue, reason: p.id);
        expect(mateTag.single, 'mateIn${p.solverMoveCount}', reason: p.id);
      }
      expect(p.accepts(p.moves.length - 1, Move.parseUci(p.moves.last)),
          isTrue);
    }
  });

  test(
    'the first move is the engine\'s best by a margin (sample)',
    () {
      final rng = math.Random(20261222);
      // The first packs were checked at depth 4; the hard packs (below)
      // at depth 6.
      final all = bank.puzzles.where(_isFirstPacks).toList();
      final sample = <Puzzle>{};
      while (sample.length < math.min(100, all.length)) {
        sample.add(all[rng.nextInt(all.length)]);
      }
      for (final p in sample) {
        final start = p.position;
        final expected = Move.parseUci(p.moves.first);
        final mateInOne = p.moves.length == 1 && start.play(expected).isCheckmate;
        // The same search the generator checks every puzzle with.
        final r = search(
          start,
          maxDepth: 4,
          exactRootScores: true,
          nodeLimit: 1000000,
        );
        final best = r.rootMoves.first;
        if (mateInOne) {
          expect(start.play(best.move).isCheckmate, isTrue, reason: p.id);
          continue;
        }
        expect(best.move, expected, reason: '${p.id} ${p.fen}');
        if (r.rootMoves.length == 1) continue;
        final second = r.rootMoves[1].score;
        if (isMateScore(best.score) && best.score > 0) {
          expect(isMateScore(second) && second > 0, isFalse, reason: p.id);
        } else {
          expect(best.score, greaterThanOrEqualTo(200), reason: p.id);
          expect(second, lessThanOrEqualTo(best.score - 150), reason: p.id);
        }
      }
    },
    timeout: const Timeout(Duration(seconds: 60)),
  );

  group('hard packs (gen_6 and later)', () {
    final hard = [for (final p in bank.puzzles) if (!_isFirstPacks(p)) p];

    test('first packs unchanged, new ids continue in rating order', () {
      expect(packs.take(5).map((p) => p['count']), [2000, 2000, 2000, 2000, 1604]);
      expect(hard.length, greaterThanOrEqualTo(500));
      expect(hard.last.rating, lessThanOrEqualTo(extendedMaxRating));
      var expectedId = _firstPacksLastId + 1;
      for (var i = 5; i < packs.length; i++) {
        expect(packs[i]['file'], 'gen_${i + 1}.json');
        final list = (packJson[i]['puzzles'] as List).cast<Map>();
        var lastRating = 0;
        for (final j in list) {
          expect(j['id'], 'g${expectedId.toString().padLeft(6, '0')}');
          expectedId++;
          final r = j['rating'] as int;
          expect(r, greaterThanOrEqualTo(lastRating), reason: '${j['id']}');
          lastRating = r;
        }
      }
    });

    test('the hard packs are harder and carry the new patterns', () {
      // Every hard puzzle rates 1000 or more, unless it carries one of the
      // thin patterns (kept down to 700).
      const thin = {'pin', 'skewer', 'double-attack', 'remove-defender',
          'double-check', 'deflection', 'decoy', 'clearance',
          'interference', 'zwischenzug'};
      for (final p in hard) {
        if (p.rating < 1000) {
          expect(p.patterns.any(thin.contains), isTrue, reason: p.id);
        }
      }
      expect(hard.where((p) => p.rating >= 1400).length,
          greaterThanOrEqualTo(80));
      expect(hard.where((p) => p.solverMoveCount >= 3).length,
          greaterThanOrEqualTo(150));
      final counts = {
        'pin': 20,
        'skewer': 10,
        'double-check': 5,
        'deflection': 5,
        'decoy': 20,
        'clearance': 20,
        'defend-threat': 30,
        'quiet-move': 100,
      };
      for (final e in counts.entries) {
        expect(
          hard.where((p) => p.patterns.contains(e.key)).length,
          greaterThanOrEqualTo(e.value),
          reason: e.key,
        );
      }
    });

    test(
      'the first move is the only good move at depth 6 (sample)',
      () {
        final rng = math.Random(20261223);
        final sample = <Puzzle>{};
        while (sample.length < math.min(8, hard.length)) {
          sample.add(hard[rng.nextInt(hard.length)]);
        }
        for (final p in sample) {
          final start = p.position;
          final expected = Move.parseUci(p.moves.first);
          // The same search the hard generator checks every solver move
          // with.
          final r = search(
            start,
            maxDepth: 6,
            exactRootScores: true,
            nodeLimit: 5000000,
          );
          expect(r.depth, 6, reason: p.id);
          final best = r.rootMoves.first;
          expect(best.move, expected, reason: '${p.id} ${p.fen}');
          if (r.rootMoves.length == 1) continue;
          final second = r.rootMoves[1].score;
          if (p.themes.contains('defensiveMove')) {
            expect(best.score, inInclusiveRange(-150, 199), reason: p.id);
            expect(second, lessThanOrEqualTo(best.score - 250), reason: p.id);
          } else if (isMateScore(best.score) && best.score > 0) {
            expect(isMateScore(second) && second > 0, isFalse, reason: p.id);
          } else {
            expect(best.score, greaterThanOrEqualTo(200), reason: p.id);
            expect(second, lessThanOrEqualTo(best.score - 200), reason: p.id);
          }
        }
      },
      timeout: const Timeout(Duration(seconds: 90)),
    );
  });
}
