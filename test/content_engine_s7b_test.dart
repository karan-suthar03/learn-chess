// Engine checks for stage 7, units 2-4 (rook endgame theory, minor piece
// endgame theory, queen endings).
//
// findMove exercises are checked in one of these ways:
// - mating lines (`goal: mate` with a `line`): every learner move keeps the
//   fastest forced mate and every reply delays it as long as possible;
// - single mates (`goal: mate` with `solutions`): the move mates (the
//   content test checks that) and nothing more is needed;
// - ordinary exercises: every accepted move is within [_window] centipawns
//   of the engine's best move, and every other move is more than [_window]
//   worse;
// - result exercises ([_gap]): the accepted moves keep a result (a win, or
//   a draw) that every other move throws away. Our engine's scores inside
//   a won or drawn ending differ for shallow reasons, so we only ask that
//   the worst accepted move is at least [_gapMargin] better than the best
//   move that is not accepted;
// - textbook moves ([_theory]): standard theory (the Vancura and Philidor
//   defences, Tarrasch's rule) that our shallow engine can't fully see.
//   Here each accepted move must only not be a mistake in its eyes: within
//   [_window] of its best move;
// - bishop and knight mate ([_kbnk]): the moves were taken from an exact
//   win/loss table for king, bishop and knight against king (they are the
//   fastest mates there). Our engine can't see that far, so here we check
//   that the moves are legal, never leave a piece hanging, never stalemate,
//   and that each line reply is legal.
// Perpetual checks ([_perpetual]) are checked exactly: after each check the
// defender has exactly one legal move, and the position repeats.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:learn_chess/chess/position.dart';
import 'package:learn_chess/engine/search.dart';

const _files = [
  'assets/course/stage7/u02_rook_endgame_theory.json',
  'assets/course/stage7/u03_minor_endgame_theory.json',
  'assets/course/stage7/u04_queen_endings.json',
];

const _depth = 6;
const _nodes = 500000;
const _window = 80;
const _gapMargin = 150;

const _theory = {
  's7u02-l1-e3',
  's7u02-l2-e3',
  's7u02-l3-e3',
  's7u02-l5-e2',
  's7u02-l5-e4',
};

const _gap = {
  's7u02-l2-e6',
  's7u02-l4-e3',
  's7u02-l5-e3',
  's7u03-l1-e3',
  's7u03-l2-e2',
  's7u03-l2-e4',
  's7u03-l3-e2',
  's7u03-l3-e3',
  's7u03-l5-e1',
  's7u03-l5-e2',
  's7u03-l5-e3',
  's7u04-l2-e3',
  's7u04-l4-e2',
  's7u04-l4-e4',
  's7u04-l5-e3',
};

const _kbnk = {'s7u03-l4-e6', 's7u03-l4-e7', 's7u03-l4-e8'};

/// Exercise id -> the checking moves of the perpetual, in UCI. Between
/// them the defender's move is forced (its only legal move).
const _perpetual = {
  's7u04-l4-e2': ['d2g5', 'g5f6', 'f6g5'],
  's7u04-l4-e4': ['e2b5', 'b5c6', 'c6b5'],
  's7u04-l5-e3': ['d7g4', 'g4f3', 'f3g4'],
};

SearchResult _search(Position p) =>
    search(p, maxDepth: _depth, nodeLimit: _nodes, exactRootScores: true);

String _top(Position p, SearchResult r) =>
    r.rootMoves.take(6).map((x) => '${p.san(x.move)}=${x.score}').join(' ');

List<Map<String, dynamic>> _exercises() {
  final out = <Map<String, dynamic>>[];
  for (final path in _files) {
    final unit =
        jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;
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
    if (ex['type'] != 'findMove') continue;
    final id = ex['id'] as String;
    test(id, () => _checkFindMove(ex));
  }

  test('every listed exercise exists', () {
    final ids = all.map((e) => e['id'] as String).toSet();
    for (final id in [..._theory, ..._gap, ..._kbnk, ..._perpetual.keys]) {
      expect(ids, contains(id));
    }
  });
}

void _checkFindMove(Map<String, dynamic> ex) {
  final id = ex['id'] as String;
  final p = Position.fromFen(ex['fen'] as String);
  final line = ((ex['line'] as List?) ?? const []).cast<String>();
  if (_kbnk.contains(id)) {
    _checkKbnk(
      id,
      p,
      line.isNotEmpty ? line : (ex['solutions'] as List).cast<String>(),
      line.isNotEmpty,
    );
    return;
  }
  if (ex['goal'] == 'mate') {
    if (line.isNotEmpty) _checkMateLine(id, p, line);
    return;
  }
  if (_perpetual.containsKey(id)) _checkPerpetual(id, p, _perpetual[id]!);
  final solutions = line.isNotEmpty
      ? [line.first]
      : ((ex['solutions'] as List?) ?? const []).cast<String>();
  expect(solutions, isNotEmpty);
  final r = _search(p);
  final best = r.rootMoves.first.score;
  final accepted = <int>[];
  for (final s in solutions) {
    final sc = r.scoreOf(Move.parseUci(s));
    expect(sc, isNotNull, reason: '$id: $s not searched');
    accepted.add(sc!);
  }
  final others = [
    for (final rm in r.rootMoves)
      if (!solutions.contains(rm.move.uci)) rm.score,
  ];
  if (_gap.contains(id) || _perpetual.containsKey(id)) {
    final worstAccepted = accepted.reduce((a, b) => a < b ? a : b);
    expect(
      accepted.contains(best),
      isTrue,
      reason: '$id: the best move is not accepted; ${_top(p, r)}',
    );
    if (others.isNotEmpty) {
      final bestOther = others.reduce((a, b) => a > b ? a : b);
      expect(
        worstAccepted - bestOther,
        greaterThanOrEqualTo(_gapMargin),
        reason: '$id: no clear gap; ${_top(p, r)}',
      );
    }
    return;
  }
  for (var i = 0; i < solutions.length; i++) {
    expect(
      best - accepted[i],
      lessThanOrEqualTo(_window),
      reason:
          '$id: ${solutions[i]}=${accepted[i]} is not close to the '
          'best; ${_top(p, r)}',
    );
  }
  if (_theory.contains(id)) return;
  for (final rm in r.rootMoves) {
    if (solutions.contains(rm.move.uci)) continue;
    expect(
      best - rm.score,
      greaterThan(_window),
      reason:
          '$id: ${p.san(rm.move)}=${rm.score} is also close to the '
          'best but not accepted; ${_top(p, r)}',
    );
  }
}

void _checkPerpetual(String id, Position start, List<String> checks) {
  var p = start;
  Position? afterFirst;
  for (var i = 0; i < checks.length; i++) {
    final m = Move.parseUci(checks[i]);
    expect(p.isLegal(m), isTrue, reason: '$id: ${checks[i]} illegal');
    p = p.play(m);
    expect(p.inCheck(), isTrue, reason: '$id: ${checks[i]} is not check');
    if (i == 0) {
      afterFirst = p;
    } else if (i == checks.length - 1) {
      expect(
        p.fen.split(' ').take(4),
        afterFirst!.fen.split(' ').take(4),
        reason: '$id: the position does not repeat',
      );
      break;
    }
    final replies = p.legalMoves();
    expect(replies.length, 1, reason: '$id: the defender has a choice');
    p = p.play(replies.first);
  }
}

void _checkKbnk(String id, Position start, List<String> moves, bool isLine) {
  var p = start;
  final candidates = isLine ? [moves.first] : moves;
  // Every accepted first move (and each later line move) must be safe.
  for (final u in candidates) {
    _expectSafe(id, p, Move.parseUci(u));
  }
  if (!isLine) return;
  for (var i = 0; i < moves.length; i++) {
    final m = Move.parseUci(moves[i]);
    expect(p.isLegal(m), isTrue, reason: '$id: ${moves[i]} illegal');
    if (i.isEven) _expectSafe(id, p, m);
    p = p.play(m);
  }
}

void _expectSafe(String id, Position p, Move m) {
  expect(p.isLegal(m), isTrue, reason: '$id: ${m.uci} illegal');
  final q = p.play(m);
  final replies = q.legalMoves();
  expect(replies, isNotEmpty, reason: '$id: ${m.uci} stalemates or mates');
  final before = q.material(p.turn);
  for (final r in replies) {
    expect(
      q.play(r).material(p.turn),
      before,
      reason: '$id: after ${m.uci}, ${q.san(r)} wins a piece',
    );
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
      expect(
        mateInMoves(sc),
        movesLeft,
        reason:
            '$id: ${line[i]} does not mate in $movesLeft; '
            '${_top(p, r)}',
      );
      expect(r.rootMoves.first.score, sc, reason: '$id: faster mate exists');
    } else {
      expect(
        sc,
        r.rootMoves.first.score,
        reason:
            '$id: reply ${line[i]} is not the best defence; '
            '${_top(p, r)}',
      );
    }
    p = p.play(m);
  }
}
