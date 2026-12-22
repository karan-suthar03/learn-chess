// Engine checks for stage 2, units 9-13 (discovered attacks, defending,
// active pieces, opening ideas and the stage 2 checkpoint).
//
// Every findMove exercise is searched at depth 5 with exact root scores:
// - tactic (one accepted move): it is the engine's best move and every other
//   move is at least 150 centipawns worse, or it is the only (fastest) mate;
// - defence (several accepted moves): every accepted move is within 110 of the
//   best, the best move is accepted, and every other move is at least 120
//   worse (so all calm defences are accepted and real mistakes are not);
// - activity (unit 11): the engine's best move is accepted and every accepted
//   move is within 80 of it;
// - opening (unit 12): every accepted move is within 90 of the best, so no
//   accepted move is an engine blunder; moves named in `wrong` are worse.
// Lines: each learner move passes the rule above and each reply is the
// defender's best or close to it.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:learn_chess/chess/position.dart';
import 'package:learn_chess/engine/search.dart';
import 'package:learn_chess/lessons/model.dart';

enum _Mode { tactic, defence, activity, opening }

const _files = {
  'assets/course/stage2/u09_discovered_attack.json': _Mode.tactic,
  'assets/course/stage2/u10_defending.json': _Mode.defence,
  'assets/course/stage2/u11_active_pieces.json': _Mode.activity,
  'assets/course/stage2/u12_opening_ideas.json': _Mode.opening,
  'assets/course/stage2/u13_checkpoint.json': _Mode.defence,
};

/// Opening exercises that are real tactics and get the strict check.
const _strictOpening = {'s2u12-l4-e7'};

SearchResult _search(Position p) {
  final r = search(p, maxDepth: 5, nodeLimit: 2000000, exactRootScores: true);
  // A found mate or a single legal move may end the search early.
  if (!r.isMate && r.rootMoves.length > 1) {
    expect(r.depth, greaterThanOrEqualTo(5), reason: 'search too shallow');
  }
  return r;
}

String _show(Position p, SearchResult r) => r.rootMoves
    .take(6)
    .map((m) => '${p.san(m.move)}=${m.score}')
    .join(' ');

/// Shorter mates are better: maps a score to something comparable where
/// mate scores keep their distance.
bool _isFasterOrEqualMate(int other, int best) =>
    isMateScore(other) && other > 0 && other >= best;

void _checkMoves(Position p, Set<Move> accepted, _Mode mode, String id,
    {bool anyMate = false}) {
  final r = _search(p);
  final best = r.rootMoves.first.score;
  final bestMove = r.rootMoves.first.move;
  final why = '$id: ${_show(p, r)}';
  bool ok(Move m) =>
      accepted.contains(m) || (anyMate && p.play(m).isCheckmate);

  switch (mode) {
    case _Mode.tactic:
      expect(ok(bestMove), isTrue, reason: 'best move not accepted. $why');
      for (final rm in r.rootMoves) {
        if (ok(rm.move)) {
          expect(rm.score, greaterThanOrEqualTo(best - 10),
              reason: 'accepted ${rm.move} is not best. $why');
        } else if (isMateScore(best) && best > 0) {
          expect(_isFasterOrEqualMate(rm.score, best), isFalse,
              reason: '${rm.move} mates as fast. $why');
        } else {
          expect(rm.score, lessThanOrEqualTo(best - 150),
              reason: '${rm.move} is nearly as good. $why');
        }
      }
    case _Mode.defence:
      expect(ok(bestMove), isTrue, reason: 'best move not accepted. $why');
      for (final rm in r.rootMoves) {
        if (ok(rm.move)) {
          expect(rm.score, greaterThanOrEqualTo(best - 110),
              reason: 'accepted ${rm.move} is too weak. $why');
        } else {
          expect(rm.score, lessThanOrEqualTo(best - 120),
              reason: '${rm.move} is a good defence too. $why');
        }
      }
    case _Mode.activity:
      expect(ok(bestMove), isTrue, reason: 'best move not accepted. $why');
      for (final m in accepted) {
        expect(r.scoreOf(m), greaterThanOrEqualTo(best - 80),
            reason: 'accepted $m is too weak. $why');
      }
    case _Mode.opening:
      for (final m in accepted) {
        expect(r.scoreOf(m), greaterThanOrEqualTo(best - 90),
            reason: 'accepted $m is an engine mistake. $why');
      }
  }
}

void _checkWrong(Exercise e, Position p) {
  if (e.wrong.isEmpty) return;
  final r = _search(p);
  final best = r.rootMoves.first.score;
  for (final w in e.wrong.keys) {
    final s = r.scoreOf(Move.parseUci(w))!;
    expect(s, lessThan(best - 30),
        reason: '${e.id}: wrong move $w is fine. ${_show(p, r)}');
  }
}

void main() {
  for (final entry in _files.entries) {
    final file = File(entry.key);
    if (!file.existsSync()) {
      test(entry.key, () {}, skip: 'not written yet');
      continue;
    }
    final unit = Unit.fromJson(
        jsonDecode(file.readAsStringSync()) as Map<String, dynamic>);
    group(entry.key, () {
      for (final lesson in unit.lessons) {
        for (final e in lesson.exercises) {
          if (e.type != ExerciseType.findMove) continue;
          test(e.id, () {
            var mode = entry.value;
            if (_strictOpening.contains(e.id)) mode = _Mode.tactic;
            if (mode == _Mode.defence && e.solutions.length <= 1) {
              mode = _Mode.tactic;
            }
            final start = Position.fromFen(e.fen!);
            if (e.line.isNotEmpty) {
              var p = start;
              final learnerMode =
                  entry.value == _Mode.opening ? _Mode.opening : _Mode.tactic;
              for (var i = 0; i < e.line.length; i++) {
                final m = Move.parseUci(e.line[i]);
                final last = i == e.line.length - 1;
                if (i.isEven) {
                  _checkMoves(p, {m}, learnerMode, '${e.id} step $i',
                      anyMate: last && e.goal == 'mate');
                } else {
                  final r = _search(p);
                  final best = r.rootMoves.first.score;
                  final s = r.scoreOf(m)!;
                  final close = isMateScore(best)
                      ? s == best
                      : s >= best - (learnerMode == _Mode.opening ? 90 : 50);
                  expect(close, isTrue,
                      reason: '${e.id} reply $m is weak. ${_show(p, r)}');
                }
                p = p.play(m);
              }
              if (e.goal == 'mate') expect(p.isCheckmate, isTrue);
              return;
            }
            if (e.goal == 'mate' && e.solutions.isEmpty) {
              final r = _search(start);
              expect(start.play(r.rootMoves.first.move).isCheckmate, isTrue,
                  reason: '${e.id}: no mate in one');
              return;
            }
            final accepted = e.solutions.map(Move.parseUci).toSet();
            _checkMoves(start, accepted, mode, e.id);
            if (entry.value == _Mode.opening) _checkWrong(e, start);
          });
        }
      }
    });
  }
}
