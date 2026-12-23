// Engine checks for Stage 4 units 1-4 (decoy and deflection, clearance and
// interference, mating patterns, threats).
//
// For every findMove exercise the accepted move must be the engine's best
// move and clearly better than every move that is not accepted: at least
// [_margin] centipawns, or the only mate that fast. In a `line`, each reply
// must be the engine's best defence (or within [_replySlack] of it), and the
// line must end in mate or a clearly better position for the learner.
//
// The searches run in parallel isolates so the whole file stays fast.

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
import 'package:learn_chess/chess/position.dart';
import 'package:learn_chess/engine/search.dart';
import 'package:learn_chess/lessons/model.dart';
import 'package:learn_chess/lessons/rules.dart';

const _files = [
  'assets/course/stage4/u01_decoy_deflection.json',
  'assets/course/stage4/u02_clearance_interference.json',
  'assets/course/stage4/u03_mate_in_three.json',
  'assets/course/stage4/u04_threats.json',
];

const _depth = 5;
const _nodes = 600000;
const _margin = 150;
const _replySlack = 100;
const _finalEdge = 150;

/// One exercise to verify: everything plain so it can cross isolates.
class _Job {
  _Job(this.id, this.fen, this.solutions, this.line, this.goal);
  final String id;
  final String fen;
  final List<String> solutions;
  final List<String> line;
  final String? goal;
}

void main() {
  final jobs = <_Job>[];
  for (final path in _files) {
    final f = File(path);
    if (!f.existsSync()) continue;
    final unit = Unit.fromJson(
        jsonDecode(f.readAsStringSync()) as Map<String, dynamic>);
    for (final l in unit.lessons) {
      for (final e in l.exercises) {
        if (e.type != ExerciseType.findMove) continue;
        jobs.add(_Job(e.id, e.fen!, e.solutions, e.line, e.goal));
      }
    }
  }

  final results = <String, String?>{};

  setUpAll(() async {
    final workers = Platform.numberOfProcessors.clamp(1, 4);
    final buckets = List.generate(workers, (_) => <_Job>[]);
    for (var i = 0; i < jobs.length; i++) {
      buckets[i % workers].add(jobs[i]);
    }
    final out = await Future.wait(buckets.map((b) => Isolate.run(() {
          return {for (final j in b) j.id: _verify(j)};
        })));
    for (final m in out) {
      results.addAll(m);
    }
  });

  test('stage 4 units 1-4 have engine-checked exercises', () {
    expect(jobs.length, greaterThan(0));
  });

  for (final j in jobs) {
    test('${j.id} is sound', () {
      final err = results[j.id];
      expect(err, isNull, reason: err);
    });
  }
}

String _fmt(int s) {
  final m = mateInMoves(s);
  return m == null ? '$s' : 'M$m';
}

bool _accepted(_Job j, Position p, Move m, int step, bool lastStep) {
  if (j.line.isNotEmpty) {
    if (Move.parseUci(j.line[step * 2]) == m) return true;
    return lastStep && j.goal == 'mate' && p.play(m).isCheckmate;
  }
  if (j.solutions.contains(m.uci)) return true;
  return j.goal != null && meetsGoal(p, m, j.goal!);
}

/// Checks one learner decision. Returns an error or null.
String? _checkStep(_Job j, Position p, int step, bool lastStep) {
  final r = search(p,
      maxDepth: _depth, nodeLimit: _nodes, exactRootScores: true);
  int? bestOk;
  int? bestOther;
  Move? otherMove;
  for (final rm in r.rootMoves) {
    if (_accepted(j, p, rm.move, step, lastStep)) {
      if (bestOk == null || rm.score > bestOk) bestOk = rm.score;
    } else if (bestOther == null || rm.score > bestOther) {
      bestOther = rm.score;
      otherMove = rm.move;
    }
  }
  if (bestOk == null) return 'step $step: no accepted move is legal';
  if (bestOther == null) return null;
  final where = 'step $step in ${p.fen}';
  if (isMateScore(bestOk) && bestOk > 0) {
    // Another move must not mate as fast.
    if (isMateScore(bestOther) &&
        bestOther > 0 &&
        mateInMoves(bestOther)! <= mateInMoves(bestOk)!) {
      return '$where: ${p.san(otherMove!)} also mates (${_fmt(bestOther)})';
    }
    return null;
  }
  if (bestOk - bestOther < _margin) {
    return '$where: accepted ${_fmt(bestOk)} but ${p.san(otherMove!)} '
        'scores ${_fmt(bestOther)}';
  }
  return null;
}

String? _verify(_Job j) {
  try {
    var p = Position.fromFen(j.fen);
    if (j.line.isEmpty) return _checkStep(j, p, 0, true);
    final learner = p.turn;
    final steps = (j.line.length + 1) ~/ 2;
    for (var s = 0; s < steps; s++) {
      final err = _checkStep(j, p, s, s == steps - 1);
      if (err != null) return err;
      p = p.play(Move.parseUci(j.line[s * 2]));
      if (s * 2 + 1 < j.line.length) {
        final reply = Move.parseUci(j.line[s * 2 + 1]);
        final r = search(p,
            maxDepth: _depth - 1, nodeLimit: _nodes, exactRootScores: true);
        final sc = r.scoreOf(reply);
        if (sc == null) return 'reply ${reply.uci} is not legal';
        if (sc < r.score - _replySlack) {
          return 'reply ${p.san(reply)} (${_fmt(sc)}) is much weaker than '
              '${p.san(r.bestMove!)} (${_fmt(r.score)}) in ${p.fen}';
        }
        p = p.play(reply);
      }
    }
    if (p.isCheckmate) return null;
    if (j.goal == 'mate') return 'line does not end in mate';
    final r = search(p, maxDepth: _depth - 1, nodeLimit: _nodes);
    final forLearner = p.turn == learner ? r.score : -r.score;
    if (forLearner < _finalEdge) {
      return 'line ends at only ${_fmt(forLearner)} for the learner: ${p.fen}';
    }
    return null;
  } catch (e) {
    return 'error: $e';
  }
}
