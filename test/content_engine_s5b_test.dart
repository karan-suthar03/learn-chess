// Engine checks for stage 5, units 5-8 (rook on the seventh, active rook
// defence, prophylaxis, two weaknesses).
//
// findMove exercises are checked in one of three ways:
// - mating lines (`goal: mate` with a `line`): every learner move keeps a
//   forced mate, the first move is a mating move the engine finds, and every
//   reply is a best defence (it delays the mate as long as possible);
// - ordinary exercises: every accepted move is within [_window] centipawns
//   of the engine's best move, and every move that is not accepted is more
//   than [_window] centipawns worse than the best. So all moves close to the
//   best are accepted, and the idea clearly stands out;
// - textbook rook endings ([_theory]): our engine is too shallow to see why
//   these defensive moves matter (the positions are standard theory: the
//   Philidor and Vancura defences, checks from the long side). Here we only
//   check that each accepted move is not a mistake in the engine's eyes:
//   within [_window] centipawns of its best move.
//
// Quizzes that ask for a move ([_moveQuizzes]) are checked too: the right
// choice must be the engine's best of the offered moves, by at least
// [_window] centipawns.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:learn_chess/chess/position.dart';
import 'package:learn_chess/engine/search.dart';

const _files = [
  'assets/course/stage5/u05_rook_seventh.json',
  'assets/course/stage5/u06_active_rook_defence.json',
  'assets/course/stage5/u07_prophylaxis.json',
  'assets/course/stage5/u08_two_weaknesses.json',
];

const _depth = 6;
const _nodes = 500000;
const _window = 60;

/// Textbook rook-ending moves: only checked for not being mistakes.
const _theory = {
  's5u06-l1-e3',
  's5u06-l2-e3',
  's5u06-l2-e4',
  's5u06-l3-e3',
  's5u06-l3-e4',
  's5u06-l4-e2',
  's5u06-l4-e3',
  's5u06-l4-e5',
};

/// Quiz id -> the offered moves in UCI, in the order of the choices.
const _moveQuizzes = {
  's5u07-l1-e3': ['c1e3', 'h2h3', 'a2a4'],
  's5u07-l2-e5': ['h7h6', 'b2a3', 'g8f8'],
  's5u07-l4-e2': ['c8e6', 'h7h6', 'a7a5'],
  's5u08-l4-e2': ['a4e4', 'f1d1', 'a2a3'],
};

SearchResult _search(Position p) =>
    search(p, maxDepth: _depth, nodeLimit: _nodes, exactRootScores: true);

String _top(Position p, SearchResult r) => r.rootMoves
    .take(6)
    .map((x) => '${p.san(x.move)}=${x.score}')
    .join(' ');

void main() {
  for (final path in _files) {
    final file = File(path);
    if (!file.existsSync()) continue;
    final unit = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    group(path, () {
      for (final l in unit['lessons'] as List) {
        for (final e in (l as Map<String, dynamic>)['exercises'] as List) {
          final ex = e as Map<String, dynamic>;
          final id = ex['id'] as String;
          if (ex['type'] == 'findMove') {
            test(id, () => _checkFindMove(ex));
          } else if (ex['type'] == 'quiz' && _moveQuizzes.containsKey(id)) {
            test(id, () => _checkMoveQuiz(ex, _moveQuizzes[id]!));
          }
        }
      }
    });
  }

  test('every listed exercise exists', () {
    final ids = <String>{};
    for (final path in _files) {
      final file = File(path);
      if (!file.existsSync()) continue;
      final unit = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      for (final l in unit['lessons'] as List) {
        for (final e in (l as Map<String, dynamic>)['exercises'] as List) {
          ids.add((e as Map<String, dynamic>)['id'] as String);
        }
      }
    }
    for (final id in [..._theory, ..._moveQuizzes.keys]) {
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
  for (final u in moves) {
    final m = Move.parseUci(u);
    expect(p.isLegal(m), isTrue, reason: '$u is not legal');
    scores.add(r.scoreOf(m)!);
  }
  for (var i = 0; i < moves.length; i++) {
    if (i == answer) continue;
    expect(scores[answer] - scores[i], greaterThanOrEqualTo(_window),
        reason: '${ex['id']}: ${moves[answer]}=${scores[answer]} vs '
            '${moves[i]}=${scores[i]}; ${_top(p, r)}');
  }
  expect(r.rootMoves.first.score - scores[answer], lessThanOrEqualTo(_window),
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
    expect(best - sc!, lessThanOrEqualTo(_window),
        reason: '$id: $s=$sc is not close to the best; ${_top(p, r)}');
  }
  if (_theory.contains(id)) return;
  for (final rm in r.rootMoves) {
    if (solutions.contains(rm.move.uci)) continue;
    expect(best - rm.score, greaterThan(_window),
        reason: '$id: ${p.san(rm.move)}=${rm.score} is also close to the '
            'best but not accepted; ${_top(p, r)}');
  }
  if (line.length > 1) {
    // The replies in a line must be the engine's choice (or as good).
    var q = p;
    for (var i = 0; i < line.length; i++) {
      final m = Move.parseUci(line[i]);
      if (i.isOdd) {
        final rr = _search(q);
        expect(rr.rootMoves.first.score - rr.scoreOf(m)!,
            lessThanOrEqualTo(_window),
            reason: '$id: reply ${line[i]} is not a good defence; '
                '${_top(q, rr)}');
      }
      q = q.play(m);
    }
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
      // Learner move: must keep a forced mate, as fast as the best one.
      final movesLeft = (line.length - i + 1) ~/ 2;
      expect(mateInMoves(sc), movesLeft,
          reason: '$id: ${line[i]} does not mate in $movesLeft; '
              '${_top(p, r)}');
      expect(r.rootMoves.first.score, sc, reason: '$id: faster mate exists');
    } else {
      // Defender: delays the mate as long as possible.
      expect(sc, r.rootMoves.first.score,
          reason: '$id: reply ${line[i]} is not the best defence; '
              '${_top(p, r)}');
    }
    p = p.play(m);
  }
}
