// Engine check for stage 2 units 1-4 (is it safe, double attack, knight
// fork, pin): every findMove answer must be the engine's best move and
// clearly better than everything else, and every line must hold up against
// the engine's defence.
//
// Rules (search depth 5, exact root scores):
// - solutions: each accepted move scores within [slack] of the best move, and
//   every other move scores at least [margin] below the best (a longer forced
//   mate counts as clearly worse than a shorter one). With goal "mate" any
//   mate in one is accepted, so it's enough that one exists.
// - line: each learner move is the best move and beats every other move by
//   [margin] (the last move may be any mate when the goal is mate); each
//   reply is within 60 cp of the engine's best defence; the final position is
//   at least +200 for the learner unless the line ends in mate.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:learn_chess/chess/position.dart';
import 'package:learn_chess/engine/search.dart';

const _files = [
  'assets/course/stage2/u01_is_it_safe.json',
  'assets/course/stage2/u02_double_attack.json',
  'assets/course/stage2/u03_knight_fork.json',
  'assets/course/stage2/u04_pin.json',
];

const int _depth = 5;
const int _nodes = 600000;
const int margin = 150;
const int slack = 130;

String _s(int v) {
  final m = mateInMoves(v);
  return m != null ? 'M$m' : '$v';
}

bool _longerMate(int best, int other) =>
    isMateScore(best) &&
    best > 0 &&
    isMateScore(other) &&
    other > 0 &&
    mateInMoves(other)! > mateInMoves(best)!;

SearchResult _search(Position p) =>
    search(p, maxDepth: _depth, nodeLimit: _nodes, exactRootScores: true);

List<String> _verify(
    String fen, List<String> solutions, List<String> line, String? goal) {
  final out = <String>[];
  final start = Position.fromFen(fen);
  if (start.inCheck(start.turn.opposite)) {
    out.add('side not to move is in check');
  }
  if (line.isEmpty) {
    if (goal == 'mate') {
      if (!start.legalMoves().any((m) => start.play(m).isCheckmate)) {
        out.add('no mate in one');
      }
      return out;
    }
    final r = _search(start);
    if (r.depth < _depth) out.add('search reached depth ${r.depth} only');
    final best = r.rootMoves.first.score;
    for (final rm in r.rootMoves) {
      final ok = solutions.contains(rm.move.uci);
      if (ok && rm.score < best - slack && !_longerMate(best, rm.score)) {
        out.add('solution ${rm.move.uci} ${_s(rm.score)}, best ${_s(best)}');
      }
      if (!ok && rm.score > best - margin && !_longerMate(best, rm.score)) {
        out.add('other move ${rm.move.uci} ${_s(rm.score)}, best ${_s(best)}');
      }
    }
    return out;
  }
  var p = start;
  for (var i = 0; i < line.length; i++) {
    final m = Move.parseUci(line[i]);
    if (!p.isLegal(m)) return [...out, 'line move ${line[i]} is illegal'];
    final last = i == line.length - 1;
    if (i.isEven && last && goal == 'mate') {
      if (!p.play(m).isCheckmate) out.add('last move is not mate');
    } else {
      final r = _search(p);
      final best = r.rootMoves.first.score;
      final mine = r.scoreOf(m)!;
      if (i.isEven) {
        if (mine < best - 10) {
          out.add('step $i ${line[i]} ${_s(mine)} is not best ${_s(best)}');
        }
        for (final rm in r.rootMoves) {
          if (rm.move == m) continue;
          if (rm.score > mine - margin && !_longerMate(mine, rm.score)) {
            out.add('step $i other ${rm.move.uci} ${_s(rm.score)} vs ${_s(mine)}');
          }
        }
      } else if (mine < best - 60 && !(isMateScore(best) && best < 0)) {
        out.add('reply ${line[i]} ${_s(mine)} is weak, best ${_s(best)}');
      }
    }
    p = p.play(m);
  }
  if (goal != 'mate') {
    final r = search(p, maxDepth: _depth, nodeLimit: _nodes);
    if (-r.score < 200) out.add('final position only ${_s(-r.score)}');
  }
  return out;
}

void main() {
  for (final path in _files) {
    final unit = jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;
    group(path, () {
      for (final l in unit['lessons'] as List) {
        for (final e in (l as Map<String, dynamic>)['exercises'] as List) {
          final ex = e as Map<String, dynamic>;
          if (ex['type'] != 'findMove') continue;
          test('${ex['id']} is sound', () {
            final problems = _verify(
              ex['fen'] as String,
              ((ex['solutions'] ?? const []) as List).cast<String>(),
              ((ex['line'] ?? const []) as List).cast<String>(),
              ex['goal'] as String?,
            );
            expect(problems, isEmpty, reason: problems.join('; '));
          });
        }
      }
    });
  }
}
