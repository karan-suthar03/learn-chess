// Engine checks for stage 7 units 1, 7 and 8 (hard calculation, master
// thinking, preparation).
//
// - Mating lines (`goal: mate` with a `line`): every learner move keeps a
//   forced mate in the number of moves left and is as fast as the best
//   move; every other move that mates just as fast is listed in
//   `lineAccept` (except on the last step, where the app accepts any mate);
//   every reply is a best defence (it delays the mate as long as possible).
// - Other findMove exercises: at every learner step, each accepted move is
//   within [_window] centipawns of the engine's best move and every move
//   that is not accepted is more than [_window] worse, so the idea clearly
//   stands out. Replies in a line are a best defence (within [_window]).
// - Textbook study lines ([_theory]): our engine needs depth to see them, so
//   each learner move must be within [_window] of the best and keep White
//   ahead, and the final position must be clearly won. The replies are the
//   study's main line (Saavedra: ...Rd4 sets the stalemate trap; the engine
//   prefers giving up the rook for the new queen later, which also loses).
// - guessMove: no learner-side game move is more than 200 centipawns worse
//   than the engine's best at depth 5, and the last move of a game given as
//   ending in mate does mate.
// - Quizzes: the claims in [_claims] are checked.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:learn_chess/chess/position.dart';
import 'package:learn_chess/engine/search.dart';

const _files = [
  'assets/course/stage7/u01_hard_calculation.json',
  'assets/course/stage7/u07_master_thinking.json',
  'assets/course/stage7/u08_preparation.json',
];

const _depth = 6;
const _nodes = 500000;
const _window = 80;

/// Exercises that need a deeper search (small endgame positions).
const _deep = {'s7u01-l3-e4': 12, 's7u01-l4-e2': 10};

/// Textbook study lines: alternatives that also win are not rejected.
const _theory = {'s7u01-l4-e2'};

/// guessMove exercises whose game ends in mate.
const _gameMates = {'s7u07-l2-e4'};

/// Quiz claims:
/// - 'better:A>B:N': move A scores at least N centipawns more than move B;
/// - 'mateAfter:M': after move M the side to move has a forced mate;
/// - 'reply:M:R:N': after move M, reply R is within 30 centipawns of the
///   best reply, and the best reply scores at least N for the replying side.
const Map<String, List<String>> _claims = {
  's7u01-l2-e2': ['better:d4c5>d3h7:120'],
  's7u01-l2-e3': ['better:f7e7>f7g7:300'],
  's7u01-l2-e4': ['better:c7c8r>c7c8q:300', 'better:c7c8r>c7c8n:300'],
  's7u01-l2-e5': ['mateAfter:f6e4'],
  's7u01-l5-e3': ['mateAfter:f6e4'],
  's7u01-l5-e5': ['better:c7c8r>c7c8q:300', 'better:c7c8r>c7c8b:300'],
  's7u07-l1-e2': ['reply:b2b3:d6h2:120'],
  's7u07-l1-e3': ['better:d2f3>b2b3:60'],
  's7u07-l5-e1': ['better:d2f3>b2b3:60'],
};

final Map<String, Map<String, dynamic>> _all = {};

SearchResult _search(Position p, [int depth = _depth]) => search(p,
    maxDepth: depth, nodeLimit: depth > _depth ? 800000 : _nodes,
    exactRootScores: true);

String _top(Position p, SearchResult r) => r.rootMoves
    .take(6)
    .map((x) => '${p.san(x.move)}=${x.score}')
    .join(' ');

void main() {
  for (final f in _files) {
    if (!File(f).existsSync()) continue;
    final unit = jsonDecode(File(f).readAsStringSync()) as Map<String, dynamic>;
    for (final l in unit['lessons'] as List) {
      for (final e in (l as Map<String, dynamic>)['exercises'] as List) {
        final ex = e as Map<String, dynamic>;
        _all[ex['id'] as String] = ex;
      }
    }
  }

  test('every listed exercise exists', () {
    for (final id in [
      ..._claims.keys,
      ..._deep.keys,
      ..._theory,
      ..._gameMates,
    ]) {
      expect(_all.containsKey(id), isTrue, reason: id);
    }
  });

  test('every position is legal', () {
    for (final e in _all.values) {
      final fen = e['fen'] as String?;
      if (fen == null) continue;
      final p = Position.fromFen(fen);
      final wk = p.kingSquare(Side.white), bk = p.kingSquare(Side.black);
      expect(wk, isNotNull, reason: e['id'] as String);
      expect(bk, isNotNull, reason: e['id'] as String);
      expect(p.inCheck(p.turn.opposite), isFalse,
          reason: '${e['id']}: the side not to move is in check');
      for (var sq = 0; sq < 64; sq++) {
        final pc = p.pieceAt(sq);
        if (pc != null && pc.type == PieceType.pawn) {
          expect(rankOf(sq), inInclusiveRange(1, 6),
              reason: '${e['id']}: pawn on the first or last row');
        }
      }
    }
  });

  for (final e in _all.values) {
    final id = e['id'] as String;
    switch (e['type']) {
      case 'findMove':
        test('$id findMove', () => _checkFindMove(e));
      case 'guessMove':
        test('$id guessMove', () => _checkGuess(e),
            timeout: const Timeout(Duration(seconds: 60)));
      case 'quiz':
        final claims = _claims[id];
        if (claims != null) {
          test('$id ${claims.join(' ')}', () {
            for (final c in claims) {
              _checkClaim(e, c);
            }
          });
        }
      default:
        break;
    }
  }
}

List<String> _strings(Object? o) => ((o as List?) ?? const []).cast<String>();

void _checkFindMove(Map<String, dynamic> ex) {
  final id = ex['id'] as String;
  final start = Position.fromFen(ex['fen'] as String);
  final line = _strings(ex['line']);
  final accept = (ex['lineAccept'] as Map<String, dynamic>?) ?? const {};
  if (ex['goal'] == 'mate' && line.isNotEmpty) {
    _checkMateLine(id, start, line, accept);
    return;
  }
  final depth = _deep[id] ?? _depth;
  final steps = line.isNotEmpty ? line : [_strings(ex['solutions']).first];
  var p = start;
  for (var i = 0; i < steps.length; i++) {
    final m = Move.parseUci(steps[i]);
    expect(p.isLegal(m), isTrue, reason: '$id: ${steps[i]} illegal');
    final r = _search(p, depth);
    final best = r.rootMoves.first.score;
    if (i.isEven) {
      final ok = line.isNotEmpty
          ? {steps[i], ..._strings(accept['${i ~/ 2}'])}
          : _strings(ex['solutions']).toSet();
      for (final u in ok) {
        final sc = r.scoreOf(Move.parseUci(u));
        expect(sc, isNotNull, reason: '$id: $u not searched');
        expect(best - sc!, lessThanOrEqualTo(_window),
            reason: '$id step $i: $u=$sc is not close to the best; '
                '${_top(p, r)}');
      }
      if (_theory.contains(id)) {
        expect(r.scoreOf(m)!, greaterThan(30),
            reason: '$id step $i: ${steps[i]} spoils the win; '
                '${_top(p, r)}');
      } else {
        for (final rm in r.rootMoves) {
          if (ok.contains(rm.move.uci)) continue;
          expect(best - rm.score, greaterThan(_window),
              reason: '$id step $i: ${p.san(rm.move)}=${rm.score} is also '
                  'close to the best but not accepted; ${_top(p, r)}');
        }
      }
    } else if (!_theory.contains(id)) {
      expect(best - r.scoreOf(m)!, lessThanOrEqualTo(_window),
          reason: '$id: reply ${steps[i]} is not a good defence; '
              '${_top(p, r)}');
    }
    p = p.play(m);
  }
  if (_theory.contains(id)) {
    // The learner has just moved: the opponent must be clearly lost.
    final r = _search(p, depth);
    expect(r.rootMoves.first.score, lessThanOrEqualTo(-500),
        reason: '$id: the final position is not clearly won; ${_top(p, r)}');
  }
}

void _checkMateLine(String id, Position start, List<String> line,
    Map<String, dynamic> accept) {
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
      final ok = {line[i], ..._strings(accept['${i ~/ 2}'])};
      for (final rm in r.rootMoves) {
        if (ok.contains(rm.move.uci)) continue;
        expect(rm.score, lessThan(sc),
            reason: '$id step $i: ${p.san(rm.move)} mates as fast but is '
                'not accepted; ${_top(p, r)}');
      }
    } else {
      expect(sc, r.rootMoves.first.score,
          reason: '$id: reply ${line[i]} is not the best defence; '
              '${_top(p, r)}');
    }
    p = p.play(m);
  }
}

void _checkGuess(Map<String, dynamic> ex) {
  final id = ex['id'] as String;
  final side = ex['side'] == 'white' ? Side.white : Side.black;
  var p = Position.fromFen(ex['fen'] as String);
  final game = _strings(ex['game']);
  for (var i = 0; i < game.length; i++) {
    final m = Move.parseUci(game[i]);
    expect(p.isLegal(m), isTrue, reason: '$id: ${game[i]} illegal');
    if (p.turn == side) {
      final r = search(p, maxDepth: 5, nodeLimit: 250000,
          exactRootScores: true);
      final sc = r.scoreOf(m)!;
      expect(r.rootMoves.first.score - sc, lessThanOrEqualTo(200),
          reason: '$id ply $i: ${p.san(m)}=$sc is a big mistake; '
              '${_top(p, r)}');
    }
    p = p.play(m);
  }
  if (_gameMates.contains(id)) {
    expect(p.isCheckmate, isTrue, reason: '$id: the game should end in mate');
  }
}

void _checkClaim(Map<String, dynamic> ex, String claim) {
  final id = ex['id'] as String;
  final p = Position.fromFen(ex['fen'] as String);
  final parts = claim.split(':');
  switch (parts[0]) {
    case 'better':
      final ab = parts[1].split('>');
      final r = _search(p);
      final a = r.scoreOf(Move.parseUci(ab[0]));
      final b = r.scoreOf(Move.parseUci(ab[1]));
      expect(a, isNotNull, reason: '$id: ${ab[0]} not legal');
      expect(b, isNotNull, reason: '$id: ${ab[1]} not legal');
      expect(a! - b!, greaterThanOrEqualTo(int.parse(parts[2])),
          reason: '$id: ${ab[0]}=$a vs ${ab[1]}=$b; ${_top(p, r)}');
    case 'mateAfter':
      final q = p.play(Move.parseUci(parts[1]));
      final r = _search(q);
      expect(mateInMoves(r.rootMoves.first.score), isNotNull,
          reason: '$id: no forced mate after ${parts[1]}; ${_top(q, r)}');
      expect(r.rootMoves.first.score, greaterThan(0), reason: id);
    case 'reply':
      final q = p.play(Move.parseUci(parts[1]));
      final r = _search(q);
      final best = r.rootMoves.first.score;
      final sc = r.scoreOf(Move.parseUci(parts[2]));
      expect(sc, isNotNull, reason: '$id: ${parts[2]} not legal');
      expect(best - sc!, lessThanOrEqualTo(30),
          reason: '$id: ${parts[2]}=$sc is not the best reply; ${_top(q, r)}');
      expect(best, greaterThanOrEqualTo(int.parse(parts[3])),
          reason: '$id: the reply does not gain enough; ${_top(q, r)}');
    default:
      fail('unknown claim $claim');
  }
}
