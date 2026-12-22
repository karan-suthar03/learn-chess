import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:learn_chess/chess/position.dart';
import 'package:learn_chess/engine/search.dart';
import 'package:learn_chess/lessons/model.dart';
import 'package:learn_chess/lessons/rules.dart';

/// Engine checks for stage 2, units 5-8 (skewer, removing the defender,
/// back rank, mate in two).
///
/// For every findMove exercise:
/// - each learner move (the first move, or every learner move of a `line`)
///   must be the engine's best move, at least [_margin] centipawns better
///   than any move the app would not accept (for mates: every other move
///   mates more slowly or not at all);
/// - each automatic reply in a `line` must be the engine's best defence;
/// - a line must end in mate (goal "mate") or a clearly better position;
/// - a mate-in-two line must mate after every defence, not only the one
///   shown.
/// Every playout must start from a position the learner's side is winning.
const _files = [
  'assets/course/stage2/u05_skewer.json',
  'assets/course/stage2/u06_remove_defender.json',
  'assets/course/stage2/u07_back_rank.json',
  'assets/course/stage2/u08_mate_in_two.json',
];

const int _margin = 150;
const int _replySlack = 40;
const int _finalAdvantage = 150;

SearchResult _search(Position p) =>
    search(p, maxDepth: 6, nodeLimit: 120000, exactRootScores: true);

String _fmt(int s) => isMateScore(s) ? 'M${mateInMoves(s)}' : '$s';

String _top(SearchResult r) => r.rootMoves
    .take(5)
    .map((x) => '${x.move.uci}:${_fmt(x.score)}')
    .join(' ');

/// Checks that one of the [accepted] moves is the engine's best and that
/// every other move is clearly worse.
void _expectBest(Position p, bool Function(Move) accepted, String where) {
  final r = _search(p);
  final best = r.rootMoves.first;
  expect(accepted(best.move), isTrue,
      reason: '$where: engine prefers ${best.move.uci} (${_top(r)})');
  for (final x in r.rootMoves) {
    if (accepted(x.move)) continue;
    if (isMateScore(best.score) && best.score > 0) {
      expect(x.score, lessThan(best.score),
          reason: '$where: ${x.move.uci} mates as fast (${_top(r)})');
    } else {
      expect(x.score, lessThanOrEqualTo(best.score - _margin),
          reason: '$where: ${x.move.uci} is nearly as good (${_top(r)})');
    }
  }
}

void _checkFindMove(Exercise e) {
  final start = Position.fromFen(e.fen!);
  if (e.line.isEmpty) {
    _expectBest(start, (m) => isAcceptedMove(e, start, m), e.id);
    return;
  }
  var p = start;
  for (var i = 0; i < e.line.length; i++) {
    final m = Move.parseUci(e.line[i]);
    if (i.isEven) {
      final step = i ~/ 2;
      final before = p;
      _expectBest(before, (x) => isAcceptedMove(e, before, x, step: step),
          '${e.id} move ${step + 1}');
    } else {
      final r = _search(p);
      final best = r.rootMoves.first.score;
      final got = r.scoreOf(m)!;
      if (isMateScore(best)) {
        expect(got, best,
            reason: '${e.id}: reply ${m.uci} is not the longest defence '
                '(${_top(r)})');
      } else {
        expect(got, greaterThanOrEqualTo(best - _replySlack),
            reason: '${e.id}: reply ${m.uci} is not the best defence '
                '(${_top(r)})');
      }
    }
    p = p.play(m);
  }
  if (e.goal == 'mate') {
    expect(p.isCheckmate, isTrue, reason: '${e.id}: line does not mate');
    if (e.line.length == 3) {
      // Mate in two: every defence must allow a mate next move.
      final afterKey = start.play(Move.parseUci(e.line[0]));
      for (final d in afterKey.legalMoves()) {
        final q = afterKey.play(d);
        expect(q.legalMoves().any((x) => q.play(x).isCheckmate), isTrue,
            reason: '${e.id}: after ${d.uci} there is no mate in one');
      }
    }
  } else {
    // The opponent is to move: their score is our loss.
    final r = _search(p);
    expect(-r.score, greaterThanOrEqualTo(_finalAdvantage),
        reason: '${e.id}: line ends at ${_fmt(-r.score)} only');
  }
}

void main() {
  for (final path in _files) {
    if (!File(path).existsSync()) {
      test(path, () {}, skip: 'not written yet');
      continue;
    }
    final unit = Unit.fromJson(
        jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>);
    group(path, () {
      for (final l in unit.lessons) {
        for (final e in l.exercises) {
          if (e.type == ExerciseType.findMove) {
            test('${e.id} engine', () => _checkFindMove(e));
          } else if (e.type == ExerciseType.playout) {
            test('${e.id} playout is winning', () {
              final r = _search(Position.fromFen(e.fen!));
              expect(r.score, greaterThanOrEqualTo(300),
                  reason: '${e.id}: ${_fmt(r.score)}');
            });
          }
        }
      }
    });
  }
}
