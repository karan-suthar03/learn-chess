// Engine checks for stage 7, units 5, 6, 9 and 10 (visualization,
// blindfold puzzles, beyond the app, stage check).
//
// Every findMove is checked on the position the question is about (after
// any blindfold moves):
// - one-move mates: every accepted move mates;
// - mate lines: each learner move keeps the fastest mate, and each reply is
//   the longest defence;
// - everything else: the engine's best move is accepted, every accepted move
//   is within [_window] of it, and every other move is at least [_margin]
//   centipawns worse.
// tapSquare answers after blindfold moves must name squares with pieces on
// them, and a few quiz answers about blindfold positions are checked
// directly.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:learn_chess/chess/position.dart';
import 'package:learn_chess/engine/search.dart';

const _files = [
  'assets/course/stage7/u05_visualization.json',
  'assets/course/stage7/u06_blindfold.json',
  'assets/course/stage7/u09_beyond_the_app.json',
  'assets/course/stage7/u10_checkpoint.json',
];

const _depth = 6;
const _nodes = 600000;
const _margin = 150;
const _window = 40;

const _start = 'rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1';

SearchResult _search(Position p) =>
    search(p, maxDepth: _depth, nodeLimit: _nodes, exactRootScores: true);

String _top(Position p, SearchResult r) => r.rootMoves
    .take(5)
    .map((x) => '${p.san(x.move)}=${x.score}')
    .join(' ');

Position _play(String fen, List<String> moves) {
  var p = Position.fromFen(fen);
  for (final u in moves) {
    final m = Move.parseUci(u);
    expect(p.isLegal(m), isTrue, reason: '$u in ${p.fen}');
    p = p.play(m);
  }
  return p;
}

Position _questionPos(Map<String, dynamic> ex) {
  final blind = ex['blind'] as Map<String, dynamic>?;
  final moves = (blind?['moves'] as List?)?.cast<String>() ?? const [];
  return _play(ex['fen'] as String, moves);
}

int _scoreOf(SearchResult r, String uci) =>
    r.rootMoves.firstWhere((x) => x.move.uci == uci).score;

void _checkFindMove(Map<String, dynamic> ex) {
  final pos = _questionPos(ex);
  final line = (ex['line'] as List?)?.cast<String>() ?? const [];
  final solutions = (ex['solutions'] as List?)?.cast<String>() ?? const [];
  final goal = ex['goal'] as String?;

  if (line.isNotEmpty) {
    expect(goal, 'mate', reason: 'only mate lines are used here');
    var p = pos;
    for (var i = 0; i < line.length; i++) {
      final r = _search(p);
      final s = _scoreOf(r, line[i]);
      expect(s, r.score, reason: 'ply $i ${line[i]}: ${_top(p, r)}');
      if (i.isEven) {
        expect(isMateScore(s) && s > 0, isTrue, reason: 'no mate: ${_top(p, r)}');
        expect(mateInMoves(s), (line.length - i + 1) ~/ 2,
            reason: 'mate length at ply $i');
      }
      p = p.play(Move.parseUci(line[i]));
    }
    expect(p.isCheckmate, isTrue);
    return;
  }

  if (goal == 'mate') {
    for (final s in solutions) {
      expect(pos.play(Move.parseUci(s)).isCheckmate, isTrue, reason: s);
    }
    return;
  }

  final r = _search(pos);
  expect(solutions, contains(r.bestMove!.uci), reason: _top(pos, r));
  for (final rm in r.rootMoves) {
    if (solutions.contains(rm.move.uci)) {
      expect(rm.score, greaterThanOrEqualTo(r.score - _window),
          reason: '${rm.move.uci}: ${_top(pos, r)}');
    } else {
      expect(rm.score, lessThanOrEqualTo(r.score - _margin),
          reason: '${rm.move.uci} is too close: ${_top(pos, r)}');
    }
  }
}

void main() {
  for (final path in _files) {
    final unit =
        jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;
    group(path, () {
      for (final l in unit['lessons'] as List) {
        for (final e in (l as Map<String, dynamic>)['exercises'] as List) {
          final ex = e as Map<String, dynamic>;
          final id = ex['id'] as String;
          if (ex['type'] == 'findMove') {
            test(id, () => _checkFindMove(ex));
          }
          final blind = ex['blind'] as Map<String, dynamic>?;
          if (ex['type'] == 'tapSquare' && blind?['moves'] != null) {
            test('$id taps a piece', () {
              final p = _questionPos(ex);
              for (final s in (ex['squares'] as List).cast<String>()) {
                expect(p.pieceAt(parseSquare(s)), isNotNull, reason: s);
              }
            });
          }
        }
      }
    });
  }

  test('blindfold quiz answers hold', () {
    // u05: after 1.e4 c5 2.Nf3 d6 3.d4 cxd4 4.Nxd4 a knight is on d4.
    var p = _play(_start,
        ['e2e4', 'c7c5', 'g1f3', 'd7d6', 'd2d4', 'c5d4', 'f3d4']);
    expect(p.pieceAt(parseSquare('d4'))?.type, PieceType.knight);
    // u05: after castling the king is on g1.
    p = _play(_start,
        ['g1f3', 'd7d5', 'g2g3', 'c8g4', 'f1g2', 'e7e6', 'e1g1']);
    expect(p.kingSquare(Side.white), parseSquare('g1'));
    // u06: after 9...exd4 the pawn, knight and queen can all take on d4.
    p = _play(_start, ['e2e4', 'e7e5', 'g1f3', 'b8c6', 'f1c4', 'f8c5',
        'c2c3', 'g8f6', 'd2d4', 'e5d4']);
    final takers = p
        .legalMoves()
        .where((m) => m.to == parseSquare('d4'))
        .map((m) => squareName(m.from))
        .toSet();
    expect(takers, {'c3', 'f3', 'd1'});
    // u10: the back-rank threat ...Rd1 is mate.
    expect(
        _play('3r2k1/5ppp/8/8/2R5/8/5PPP/6K1 b - - 0 1', ['d8d1'])
            .isCheckmate,
        isTrue);
  });
}
