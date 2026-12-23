// Engine checks for stage 6, units 3-6 (rook endings with four against
// three, rook endings with pawns on both wings, minor piece endings,
// converting an advantage).
//
// Most of these units teach well-established endgame principles with show
// cards and quizzes, because our engine is too shallow to judge such
// endings. Every findMove exercise, though, is a concrete tactic or a trade
// into a won king and pawn ending, so the engine must confirm it:
// - mating lines (`goal: mate` with a `line`): every learner move keeps the
//   fastest forced mate, and every reply is a best defence;
// - other findMove exercises: every accepted move is within [_close]
//   centipawns of the engine's best move, and every move that is not
//   accepted is at least [_gap] centipawns worse than the best.
//
// Quizzes that ask for a move ([_moveQuizzes]) are checked too: the right
// choice must beat every other offered move by at least [_quizGap]
// centipawns and be within [_quizNearBest] of the engine's best move.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:learn_chess/chess/position.dart';
import 'package:learn_chess/engine/search.dart';

const _files = [
  'assets/course/stage6/u03_rook_four_three.json',
  'assets/course/stage6/u04_rook_three_two.json',
  'assets/course/stage6/u05_minor_piece_endings.json',
  'assets/course/stage6/u06_converting.json',
];

const _depth = 6;
const _nodes = 500000;
const _close = 60;
const _gap = 150;
const _quizGap = 50;
const _quizNearBest = 100;

/// Quiz id -> the offered moves in UCI, in the order of the choices.
const _moveQuizzes = {
  's6u04-l1-e3': ['e1a1', 'e1e7', 'e1e3'],
  's6u04-l2-e4': ['g7h7', 'g7f7', 'g7f6'],
  's6u06-l1-e2': ['h2h3', 'c7a7', 'c1d1'],
};

SearchResult _search(Position p) =>
    search(p, maxDepth: _depth, nodeLimit: _nodes, exactRootScores: true);

String _top(Position p, SearchResult r) => r.rootMoves
    .take(6)
    .map((x) => '${p.san(x.move)}=${x.score}')
    .join(' ');

List<Map<String, dynamic>> _exercises() {
  final out = <Map<String, dynamic>>[];
  for (final path in _files) {
    final unit = jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;
    for (final l in unit['lessons'] as List) {
      for (final e in (l as Map<String, dynamic>)['exercises'] as List) {
        out.add(e as Map<String, dynamic>);
      }
    }
  }
  return out;
}

void main() {
  final all = _exercises();
  for (final ex in all) {
    final id = ex['id'] as String;
    if (ex['type'] == 'findMove') {
      test(id, () => _checkFindMove(ex));
    } else if (ex['type'] == 'quiz' && _moveQuizzes.containsKey(id)) {
      test(id, () => _checkMoveQuiz(ex, _moveQuizzes[id]!));
    }
  }

  test('every listed quiz exists', () {
    final ids = all.map((e) => e['id'] as String).toSet();
    for (final id in _moveQuizzes.keys) {
      expect(ids, contains(id));
    }
  });
}

void _checkMoveQuiz(Map<String, dynamic> ex, List<String> moves) {
  final p = Position.fromFen(ex['fen'] as String);
  final r = _search(p);
  final answer = ex['answer'] as int;
  expect(moves.length, (ex['choices'] as List).length);
  final scores = <int>[];
  for (var i = 0; i < moves.length; i++) {
    final m = Move.parseUci(moves[i]);
    expect(p.isLegal(m), isTrue, reason: '${moves[i]} is not legal');
    expect(p.san(m), (ex['choices'] as List)[i],
        reason: 'choice $i does not match ${moves[i]}');
    scores.add(r.scoreOf(m)!);
  }
  for (var i = 0; i < moves.length; i++) {
    if (i == answer) continue;
    expect(scores[answer] - scores[i], greaterThanOrEqualTo(_quizGap),
        reason: '${ex['id']}: ${moves[answer]}=${scores[answer]} vs '
            '${moves[i]}=${scores[i]}; ${_top(p, r)}');
  }
  expect(r.rootMoves.first.score - scores[answer],
      lessThanOrEqualTo(_quizNearBest),
      reason: '${ex['id']}: answer is far from the best move; ${_top(p, r)}');
}

void _checkFindMove(Map<String, dynamic> ex) {
  final id = ex['id'] as String;
  final p = Position.fromFen(ex['fen'] as String);
  final line = ((ex['line'] as List?) ?? const []).cast<String>();
  if (ex['goal'] == 'mate' && line.isNotEmpty) {
    _checkMateLine(id, p, line);
    return;
  }
  final solutions = line.isNotEmpty
      ? [line.first]
      : ((ex['solutions'] as List?) ?? const []).cast<String>();
  expect(solutions, isNotEmpty);
  final r = _search(p);
  final best = r.rootMoves.first.score;
  for (final s in solutions) {
    final sc = r.scoreOf(Move.parseUci(s));
    expect(sc, isNotNull, reason: '$id: $s not searched');
    expect(best - sc!, lessThanOrEqualTo(_close),
        reason: '$id: $s=$sc is not close to the best; ${_top(p, r)}');
  }
  for (final rm in r.rootMoves) {
    if (solutions.contains(rm.move.uci)) continue;
    expect(best - rm.score, greaterThanOrEqualTo(_gap),
        reason: '$id: ${p.san(rm.move)}=${rm.score} is too close to the '
            'best but not accepted; ${_top(p, r)}');
  }
}

void _checkMateLine(String id, Position start, List<String> line) {
  var p = start;
  for (var i = 0; i < line.length; i++) {
    final m = Move.parseUci(line[i]);
    expect(p.isLegal(m), isTrue, reason: '$id: ${line[i]} illegal');
    if (i == line.length - 1) {
      expect(p.play(m).isCheckmate, isTrue, reason: '$id: no mate at the end');
      break;
    }
    final r = _search(p);
    final sc = r.scoreOf(m)!;
    if (i.isEven) {
      final movesLeft = (line.length - i + 1) ~/ 2;
      expect(mateInMoves(sc), movesLeft,
          reason: '$id: ${line[i]} does not mate in $movesLeft; '
              '${_top(p, r)}');
      expect(r.rootMoves.first.score, sc, reason: '$id: faster mate exists');
    } else {
      expect(sc, r.rootMoves.first.score,
          reason: '$id: reply ${line[i]} is not the best defence; '
              '${_top(p, r)}');
    }
    p = p.play(m);
  }
}
