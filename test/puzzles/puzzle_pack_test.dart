// Checks the generated puzzle packs in assets/puzzles/ (read from disk).

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:learn_chess/chess/position.dart';
import 'package:learn_chess/engine/search.dart';
import 'package:learn_chess/puzzles/puzzle.dart';
import 'package:learn_chess/puzzles/puzzle_themes.dart';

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
      expect(p.rating, inInclusiveRange(400, 2000), reason: p.id);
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
      final all = bank.puzzles;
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
}
