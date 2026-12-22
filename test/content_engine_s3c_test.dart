// Engine checks for stage 3, units 10-13 (simple plans, opening repertoire,
// learning from your games, stage check).
//
// Two kinds of findMove exercise are checked differently:
// - tactics: the accepted move is the engine's best and at least
//   [_tacticMargin] centipawns better than every other move (or the only
//   mate);
// - plans and openings: several moves may be accepted, and each accepted
//   move must be within [_planWindow] centipawns of the engine's best.
// Moves listed under `wrong` must be clearly worse than the best move.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:learn_chess/chess/position.dart';
import 'package:learn_chess/engine/search.dart';

const _files = [
  'assets/course/stage3/u10_simple_plans.json',
  'assets/course/stage3/u11_opening_repertoire.json',
  'assets/course/stage3/u12_learn_from_games.json',
  'assets/course/stage3/u13_checkpoint.json',
];

const _depth = 5;
const _nodes = 600000;
const _tacticMargin = 150;
const _planWindow = 80;

/// Patterns whose exercises accept any move close to the engine's best.
const _planPatterns = {
  'open-file',
  'weak-pawn',
  'worst-piece',
  'trade-when-ahead',
  'passed-pawn',
  'italian-game',
  'qgd-setup',
  'king-safety',
  'defend-threat',
  'blunder-check',
  'counting-trades',
  'rook-behind-pawn',
  'review-own-game',
};

/// Plan exercises where the accepted moves must also stand out: the best
/// accepted move is at least this much better than every other move.
const _clearPlans = {
  's3u10-l1-e5': 50,
  's3u10-l2-e3': 50,
  's3u10-l4-e6': 150,
  's3u13-l1-e3': 50,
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
          if (ex['type'] != 'findMove') continue;
          test(ex['id'] as String, () => _checkFindMove(ex));
        }
      }
    });
  }

  test('quiz and show claims hold', () {
    // u13: taking the knight on d7 lets Black mate on e1.
    _expectMateAfter('4r1k1/1p1n1ppp/pq6/8/8/2N5/PPQ2PPP/3R2K1 w - - 0 22',
        'd1d7', 1);
    // u11: Elephant trap, after Nxd5 Bxd8 Bb4+ Black wins a piece.
    final trap = Position.fromFen(
        'r1bqkb1r/pppn1ppp/5n2/3N2B1/3P4/8/PP2PPPP/R2QKBNR b KQkq - 0 6');
    final r = _search(trap);
    expect(r.bestMove?.uci, 'f6d5');
    expect(r.score, greaterThan(200));
    // u12: after 6.Bc3? Bb4 Black is winning.
    final englund = Position.fromFen(
        'r1b1k1nr/pppp1ppp/2n5/4P3/1b6/2B2N2/PqP1PPPP/RN1QKB1R w KQkq - 2 7');
    expect(_search(englund).score, lessThan(-200));
    // u12: Scholar's mate, after 3...Nf6 Qxf7 is mate.
    _expectMateAfter(
        'r1bqkbnr/pppp1ppp/2n5/4p2Q/2B1P3/8/PPPP1PPP/RNB1K1NR b KQkq - 3 3',
        'g8f6',
        1);
  });
}

/// After [uci], the side that did not move mates in [n].
void _expectMateAfter(String fen, String uci, int n) {
  final p = Position.fromFen(fen).play(Move.parseUci(uci));
  final r = _search(p);
  expect(r.mateIn, n, reason: 'after $uci: ${_top(p, r)}');
}

void _checkFindMove(Map<String, dynamic> ex) {
  final id = ex['id'] as String;
  final pattern = ex['pattern'] as String?;
  final goal = ex['goal'] as String?;
  final line = ((ex['line'] as List?) ?? const []).cast<String>();
  final solutions = ((ex['solutions'] as List?) ?? const []).cast<String>();
  final wrong = ((ex['wrong'] as Map?) ?? const {}).cast<String, String>();
  final plan = _planPatterns.contains(pattern);
  var p = Position.fromFen(ex['fen'] as String);

  if (line.isEmpty) {
    final r = _search(p);
    final top = _top(p, r);
    if (goal == 'mate') {
      expect(r.isMate && r.score > 0, isTrue, reason: '$id: no mate. $top');
      return;
    }
    _checkStep(id, p, r, solutions.toSet(), plan, top);
    final best = r.rootMoves.first.score;
    for (final w in wrong.keys) {
      final s = r.scoreOf(Move.parseUci(w))!;
      // A game's real mistake must be a real mistake; other wrong moves in
      // plans only need to be clearly worse than the best.
      final need = pattern == 'review-own-game' || !plan ? _tacticMargin : 40;
      expect(best - s, greaterThanOrEqualTo(need),
          reason: '$id: wrong move $w is not clearly worse ($s). $top');
    }
    return;
  }

  // A line: learner, reply, learner, ...
  if (goal == 'mate') {
    final learnerMoves = (line.length + 1) ~/ 2;
    for (var i = 0; i < line.length; i++) {
      final r = _search(p);
      final top = _top(p, r);
      final m = Move.parseUci(line[i]);
      if (i.isEven) {
        final left = learnerMoves - i ~/ 2;
        expect(r.mateIn, left, reason: '$id step $i: mate in $left? $top');
        expect(r.scoreOf(m), r.rootMoves.first.score,
            reason: '$id step $i: ${line[i]} is not the fastest mate. $top');
      } else {
        // The defence must last as long as possible.
        expect(r.scoreOf(m), r.rootMoves.first.score,
            reason: '$id step $i: ${line[i]} is not the best defence. $top');
      }
      p = p.play(m);
    }
    expect(p.isCheckmate, isTrue);
    return;
  }

  for (var i = 0; i < line.length; i++) {
    final r = _search(p);
    final top = _top(p, r);
    final m = Move.parseUci(line[i]);
    if (i.isEven) {
      _checkStep('$id step $i', p, r, {line[i]}, plan, top);
    } else {
      final best = r.rootMoves.first.score;
      expect(r.scoreOf(m)!, greaterThanOrEqualTo(best - _planWindow),
          reason: '$id step $i: reply ${line[i]} is not a reasonable '
              'defence. $top');
    }
    p = p.play(m);
  }
  if (!plan) {
    // A tactic line must end clearly ahead for the learner (the opponent
    // is to move now).
    final r = _search(p);
    expect(r.score, lessThan(-_tacticMargin),
        reason: '$id: line does not end clearly ahead. ${_top(p, r)}');
  }
}

void _checkStep(String id, Position p, SearchResult r, Set<String> accepted,
    bool plan, String top) {
  final best = r.rootMoves.first.score;
  final acc = r.rootMoves.where((x) => accepted.contains(x.move.uci));
  final rest = r.rootMoves.where((x) => !accepted.contains(x.move.uci));
  expect(acc.length, accepted.length, reason: '$id: illegal solution');
  if (plan) {
    for (final a in acc) {
      expect(a.score, greaterThanOrEqualTo(best - _planWindow),
          reason: '$id: ${p.san(a.move)} (${a.score}) is too far from the '
              'best move. $top');
    }
    final margin = _clearPlans[id.split(' ').first];
    if (margin != null && rest.isNotEmpty) {
      final bestAcc = acc.map((x) => x.score).reduce((a, b) => a > b ? a : b);
      expect(bestAcc - rest.first.score, greaterThanOrEqualTo(margin),
          reason: '$id: the plan move does not stand out. $top');
    }
    return;
  }
  expect(accepted, contains(r.bestMove!.uci),
      reason: '$id: engine prefers ${p.san(r.bestMove!)}. $top');
  if (isMateScore(best) && best > 0) {
    for (final x in rest) {
      expect(x.score, lessThan(best), reason: '$id: another mate. $top');
    }
    return;
  }
  if (rest.isNotEmpty) {
    expect(best - rest.first.score, greaterThanOrEqualTo(_tacticMargin),
        reason: '$id: solution is not clearly best. $top');
  }
}
