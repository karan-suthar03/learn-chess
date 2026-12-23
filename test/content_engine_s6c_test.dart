// Engine and accuracy checks for stage 6, units 7-9 and 11 (guess the move
// through games by Capablanca, Rubinstein and other classic players, and
// the stage check).
//
// guessMove exercises: every game is stored below in SAN from move 1 and
// replayed with the rules engine. Each exercise's fen must be exactly the
// position before ply [_GuessRef.ply] of its game, and its moves must be
// the game's next moves. Every learner-side game move must be within
// [_blunderMargin] centipawns of the engine's best move at depth 5 (when the
// quick root scores disagree, both moves are searched one ply deeper from
// the position after them). `accept` moves must be about as good as the
// game move.
//
// findMove exercises: a single solution must be the engine's best move and
// at least [_tacticMargin] better than every other move (or a mate). For a
// line, every learner move is best (or mates) and every reply is the
// engine's best defence.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:learn_chess/chess/position.dart';
import 'package:learn_chess/engine/search.dart';

const _files = [
  'assets/course/stage6/u07_guess_capablanca.json',
  'assets/course/stage6/u08_guess_rubinstein.json',
  'assets/course/stage6/u09_guess_classics.json',
  'assets/course/stage6/u11_checkpoint.json',
];

const _depth = 5;
const _nodes = 200000;
const _blunderMargin = 200;
const _acceptWindow = 60;
const _tacticMargin = 150;
const _replyWindow = 30;

/// The games, in SAN from the first move, as played.
const _games = <String, String>{
  'tartakower': '''d4 e6 Nf3 f5 c4 Nf6 Bg5 Be7 Nc3 O-O e3 b6 Bd3 Bb7 O-O Qe8 Qe2 Ne4
Bxe7 Nxc3 bxc3 Qxe7 a4 Bxf3 Qxf3 Nc6 Rfb1 Rae8 Qh3 Rf6 f4 Na5 Qf3 d6 Re1 Qd7
e4 fxe4 Qxe4 g6 g3 Kf8 Kg2 Rf7 h4 d5 cxd5 exd5 Qxe8+ Qxe8 Rxe8+ Kxe8 h5 Rf6
hxg6 hxg6 Rh1 Kf8 Rh7 Rc6 g4 Nc4 g5 Ne3+ Kf3 Nf5 Bxf5 gxf5 Kg3 Rxc3+ Kh4 Rf3
g6 Rxf4+ Kg5 Re4 Kf6 Kg8 Rg7+ Kh8 Rxc7 Re8 Kxf5 Re4 Kf6 Rf4+ Ke5 Rg4 g7+ Kg8
Rxa7 Rg1 Kxd5 Rc1 Kd6 Rc2 d5 Rc1 Rc7 Ra1 Kc6 Rxa4 d6''',
  'bernstein': '''d4 d5 c4 e6 Nc3 Nf6 Nf3 Be7 Bg5 O-O e3 Nbd7 Rc1 b6 cxd5 exd5 Qa4 Bb7
Ba6 Bxa6 Qxa6 c5 Bxf6 Nxf6 dxc5 bxc5 O-O Qb6 Qe2 c4 Rfd1 Rfd8 Nd4 Bb4 b3 Rac8
bxc4 dxc4 Rc2 Bxc3 Rxc3 Nd5 Rc2 c3 Rdc1 Rc5 Nb3 Rc6 Nd4 Rc7 Nb5 Rc5 Nxc3 Nxc3
Rxc3 Rxc3 Rxc3 Qb2''',
  'marshall': '''e4 e5 Nf3 Nc6 Bb5 a6 Ba4 Nf6 O-O Be7 Re1 b5 Bb3 O-O c3 d5 exd5 Nxd5
Nxe5 Nxe5 Rxe5 Nf6 Re1 Bd6 h3 Ng4 Qf3 Qh4 d4 Nxf2 Re2 Bg4 hxg4 Bh2+ Kf1 Bg3
Rxf2 Qh1+ Ke2 Bxf2 Bd2 Bh4 Qh3 Rae8+ Kd3 Qf1+ Kc2 Bf2 Qf3 Qg1 Bd5 c5 dxc5 Bxc5
b4 Bd6 a4 a5 axb5 axb4 Ra6 bxc3 Nxc3 Bb4 b6 Bxc3 Bxc3 h6 b7 Re3 Bxf7+''',
  'rotlewi': '''d4 d5 Nf3 e6 e3 c5 c4 Nc6 Nc3 Nf6 dxc5 Bxc5 a3 a6 b4 Bd6 Bb2 O-O
Qd2 Qe7 Bd3 dxc4 Bxc4 b5 Bd3 Rd8 Qe2 Bb7 O-O Ne5 Nxe5 Bxe5 f4 Bc7 e4 Rac8
e5 Bb6+ Kh1 Ng4 Be4 Qh4 g3 Rxc3 gxh4 Rd2 Qxd2 Bxe4+ Qg2 Rh3''',
  'opera': '''e4 e5 Nf3 d6 d4 Bg4 dxe5 Bxf3 Qxf3 dxe5 Bc4 Nf6 Qb3 Qe7 Nc3 c6 Bg5 b5
Nxb5 cxb5 Bxb5+ Nbd7 O-O-O Rd8 Rxd7 Rxd7 Rd1 Qe6 Bxd7+ Nxd7 Qb8+ Nxb8 Rd8#''',
  'steinitz': '''e4 e5 Nf3 Nc6 Bc4 Bc5 c3 Nf6 d4 exd4 cxd4 Bb4+ Nc3 d5 exd5 Nxd5 O-O Be6
Bg5 Be7 Bxd5 Bxd5 Nxd5 Qxd5 Bxe7 Nxe7 Re1 f6 Qe2 Qd7 Rac1 c6 d5 cxd5 Nd4 Kf7
Ne6 Rhc8 Qg4 g6 Ng5+ Ke8 Rxe7+ Kf8 Rf7+ Kg8 Rg7+ Kh8 Rxh7+''',
  'zugzwang': '''d4 Nf6 c4 e6 Nf3 b6 g3 Bb7 Bg2 Be7 Nc3 O-O O-O d5 Ne5 c6 cxd5 cxd5
Bf4 a6 Rc1 b5 Qb3 Nc6 Nxc6 Bxc6 h3 Qd7 Kh2 Nh5 Bd2 f5 Qd1 b4 Nb1 Bb5 Rg1 Bd6
e4 fxe4 Qxh5 Rxf2 Qg5 Raf8 Kh1 R8f5 Qe3 Bd3 Rce1 h6''',
  'fischer6': '''c4 e6 Nf3 d5 d4 Nf6 Nc3 Be7 Bg5 O-O e3 h6 Bh4 b6 cxd5 Nxd5 Bxe7 Qxe7
Nxd5 exd5 Rc1 Be6 Qa4 c5 Qa3 Rc8 Bb5 a6 dxc5 bxc5 O-O Ra7 Be2 Nd7 Nd4 Qf8
Nxe6 fxe6 e4 d4 f4 Qe7 e5 Rb8 Bc4 Kh8 Qh3 Nf8 b3 a5 f5 exf5 Rxf5 Nh7
Rcf1 Qd8 Qg3 Re7 h4 Rbb7 e6 Rbc7 Qe5 Qe8 a4 Qd8 R1f2 Qe8 R2f3 Qd8 Bd3 Qe8
Qe4 Nf6 Rxf6 gxf6 Rxf6 Kg8 Bc4 Kh8 Qf4''',
};

class _GuessRef {
  const _GuessRef(this.game, this.ply);
  final String game;
  final int ply;
}

/// Which game and ply each guessMove exercise starts from.
const _guessRefs = <String, _GuessRef>{
  // Capablanca-Tartakower, New York 1924.
  's6u07-l1-e2': _GuessRef('tartakower', 44),
  's6u07-l2-e2': _GuessRef('tartakower', 58),
  's6u07-l2-e3': _GuessRef('tartakower', 68),
  // Bernstein-Capablanca, Moscow 1914.
  's6u07-l3-e2': _GuessRef('bernstein', 43),
  // Capablanca-Marshall, New York 1918.
  's6u07-l4-e2': _GuessRef('marshall', 36),
  // Rotlewi-Rubinstein, Lodz 1907.
  's6u08-l1-e2': _GuessRef('rotlewi', 0),
  's6u08-l2-e2': _GuessRef('rotlewi', 15),
  's6u08-l3-e2': _GuessRef('rotlewi', 27),
  's6u08-l4-e2': _GuessRef('rotlewi', 39),
  // Morphy's opera game, Paris 1858.
  's6u09-l1-e2': _GuessRef('opera', 0),
  's6u09-l1-e4': _GuessRef('opera', 16),
  // Steinitz-von Bardeleben, Hastings 1895.
  's6u09-l2-e2': _GuessRef('steinitz', 26),
  // Saemisch-Nimzowitsch, Copenhagen 1923.
  's6u09-l3-e2': _GuessRef('zugzwang', 33),
  // Fischer-Spassky, Reykjavik 1972, game 6.
  's6u09-l4-e2': _GuessRef('fischer6', 38),
  's6u09-l4-e3': _GuessRef('fischer6', 70),
  // Stage check fragments.
  's6u11-l1-e8': _GuessRef('tartakower', 68),
  's6u11-l1-e9': _GuessRef('rotlewi', 43),
};

/// Sacrifices whose point lies beyond the engine's horizon. They are
/// checked by their own test ('Rubinstein's 22...Rxc3 is sound') instead.
const _combinations = {
  '2rr2k1/1b3ppp/pb2p3/1p2P3/1P2BPnq/P1N3P1/1B2Q2P/R4R1K b - - 0 22 c8c3',
};

final Map<String, SearchResult> _cache = {};

/// A quick search for positions where one side has just lost a lot.
int _quick(Position p) =>
    search(p, maxDepth: 4, nodeLimit: 60000, exactRootScores: false).score;

SearchResult _search(Position p) => _cache.putIfAbsent(
    p.fen,
    () => search(p,
        maxDepth: _depth, nodeLimit: _nodes, exactRootScores: true));

int _scoreOf(SearchResult r, String uci) =>
    r.rootMoves.firstWhere((x) => x.move.uci == uci).score;

String _top(Position p, SearchResult r) => r.rootMoves
    .take(5)
    .map((x) => '${p.san(x.move)}=${x.score}')
    .join(' ');

/// Score of [uci] for the side to move, searched from the position after it.
int _deepScore(Position p, String uci) {
  final after = p.play(Move.parseUci(uci));
  if (after.isCheckmate) return 100000;
  return -search(after, maxDepth: _depth + 1, nodeLimit: 3 * _nodes).score;
}

List<String> _sans(String game) =>
    _games[game]!.split(RegExp(r'\s+')).where((s) => s.isNotEmpty).toList();

/// Replays [game] from the start and returns the positions before each ply
/// and the moves in UCI.
(List<Position>, List<String>) _replay(String game) {
  var p = Position.initial();
  final positions = <Position>[];
  final ucis = <String>[];
  for (final san in _sans(game)) {
    final m = p.parseSan(san);
    expect(m, isNotNull, reason: '$game: $san is not legal in ${p.fen}');
    // The check and mate signs written must match the board, too.
    expect(p.san(m!), san, reason: '$game: $san');
    positions.add(p);
    ucis.add(m.uci);
    p = p.play(m);
  }
  positions.add(p);
  return (positions, ucis);
}

void main() {
  final exercises = <String, Map<String, dynamic>>{};
  for (final path in _files) {
    final unit =
        jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;
    for (final l in unit['lessons'] as List) {
      for (final e in (l as Map<String, dynamic>)['exercises'] as List) {
        final ex = e as Map<String, dynamic>;
        exercises[ex['id'] as String] = ex;
      }
    }
  }

  test('every guessMove exercise has a game reference', () {
    final guesses = exercises.values
        .where((e) => e['type'] == 'guessMove')
        .map((e) => e['id'])
        .toSet();
    expect(guesses, _guessRefs.keys.toSet());
  });

  test('games replay legally from move 1', () {
    for (final g in _games.keys) {
      _replay(g);
    }
  });

  for (final entry in _guessRefs.entries) {
    test('${entry.key} matches the real game', () {
      final ex = exercises[entry.key]!;
      final ref = entry.value;
      final (positions, ucis) = _replay(ref.game);
      final game = (ex['game'] as List).cast<String>();
      expect(ex['fen'], positions[ref.ply].fen, reason: 'start position');
      expect(ref.ply + game.length, lessThanOrEqualTo(ucis.length));
      expect(game, ucis.sublist(ref.ply, ref.ply + game.length));
      // The learner plays the winner's side.
      final side = ex['side'] as String;
      final start = positions[ref.ply].turn;
      expect(game.length, inInclusiveRange(7, 17));
      // ... and the side to move first in fen is the learner when possible.
      expect(start.name.toLowerCase() == side || ref.ply == 0, isTrue,
          reason: 'fragment should start with a learner move');
    });
  }

  group('learner moves are not engine blunders', () {
    final checked = <String>{};
    for (final entry in _guessRefs.entries) {
      final ex = exercises[entry.key]!;
      final side = ex['side'] as String;
      final game = (ex['game'] as List).cast<String>();
      final notes = ((ex['notes'] as Map?) ?? {}).cast<String, String>();
      final accept = ((ex['accept'] as Map?) ?? {}).map(
          (k, v) => MapEntry(int.parse(k as String), (v as List).cast<String>()));
      var p = Position.fromFen(ex['fen'] as String);
      for (var i = 0; i < game.length; i++) {
        final q = p;
        final uci = game[i];
        final learner = (q.turn == Side.white) == (side == 'white');
        final key = '${q.fen} $uci';
        if (learner && checked.add(key)) {
          final ply = i;
          test('${entry.key} ply $ply ${q.san(Move.parseUci(uci))}', () {
            final r = _search(q);
            var best = r.score;
            var mine = _scoreOf(r, uci);
            if (best - mine > _blunderMargin) {
              // Compare both moves one ply deeper.
              final bestUci = r.bestMove!.uci;
              best = _deepScore(q, bestUci);
              mine = _deepScore(q, uci);
            }
            final marked = (notes['$ply'] ?? '').toLowerCase().contains('mistake');
            if (!marked && !_combinations.contains(key)) {
              expect(best - mine, lessThanOrEqualTo(_blunderMargin),
                  reason: '${q.fen}: ${_top(q, r)}');
            }
            for (final a in accept[ply] ?? const <String>[]) {
              expect(_scoreOf(r, a), greaterThanOrEqualTo(_scoreOf(r, uci) - _acceptWindow),
                  reason: 'accept $a: ${_top(q, r)}');
            }
          });
        }
        p = q.play(Move.parseUci(uci));
      }
    }
  });

  group('findMove', () {
    for (final ex in exercises.values.where((e) => e['type'] == 'findMove')) {
      test(ex['id'] as String, () => _checkFindMove(ex));
    }
  });

  test('claims in explanations hold', () {
    // Bernstein-Capablanca: after 29...Qb2 every White move loses heavily.
    final qb2 = Position.fromFen('3r2k1/p4ppp/8/8/8/2R1P3/Pq2QPPP/6K1 w - - 1 30');
    expect(_search(qb2).score, lessThan(-300));
    // After 30.Rc2 Qb1+ every block loses the rook or worse.
    final rc2 = _play('3r2k1/p4ppp/8/8/8/4P3/PqR1QPPP/6K1 b - - 2 30', ['b2b1']);
    for (final m in rc2.legalMoves()) {
      expect(-_search(rc2.play(m)).score, lessThan(-300), reason: rc2.san(m));
    }
    // Capablanca-Marshall: White ends with two minor pieces for a rook.
    final marshall = Position.fromFen(
        '4rrk1/2p2ppp/p7/1p1B4/3P2P1/2P2Q2/PPKB1bP1/RN4q1 b - - 11 26');
    expect(marshall.material(Side.white) - marshall.material(Side.black), 1);
    // Capablanca-Tartakower: material is level after the swaps.
    final tart = Position.fromFen(
        '4k3/p1p5/1p3rp1/n2p4/P2P1P2/2PB2P1/6K1/7R b - - 1 29');
    expect(tart.material(Side.white), tart.material(Side.black));
    // ... and with the king on f6, Rh8 would be mate.
    final kf6 = _play('5k2/p1p4R/1pr5/3p1pP1/P2P1P2/2P2K2/8/8 w - - 0 35',
        ['f3g3', 'c6c3', 'g3h4', 'c3f3', 'g5g6', 'f3f4', 'h4g5', 'f4e4', 'g5f6']);
    _expectMateAfter(kf6.withTurn(Side.white).fen, [], 'h7h8');
    // Rotlewi-Rubinstein: in the final position ...Rxh2 is mate if White
    // passes, and every White move loses a lot.
    final rot = Position.fromFen(
        '6k1/5ppp/pb2p3/1p2P3/1P2bPnP/P6r/1B4QP/R4R1K w - - 2 26');
    _expectMateAfter(rot.withTurn(Side.black).fen, [], 'h3h2');
    expect(_search(rot).score, lessThan(-900));
    // Fischer-Spassky: after 41.Qf4, Rf8+ is a mating threat.
    final fis = Position.fromFen(
        '4q2k/2r1r3/4PR1p/p1p5/P1Bp1Q1P/1P6/6P1/6K1 b - - 4 41');
    final threat = search(fis.withTurn(Side.white),
        maxDepth: 5, nodeLimit: 800000, exactRootScores: true);
    expect(threat.bestMove!.uci, 'f6f8');
    expect(isMateScore(threat.score), isTrue, reason: 'Fischer threat ${threat.score}');
    // Stage check: after ...Ne5, Qxh7 is mate; after ...Re8, White's attack
    // wins.
    _expectMateAfter(
        'r1b2rk1/pp1n1ppp/2p1p3/q2p3Q/3P4/2PB1N2/PP3PPP/R3R1K1 b - - 0 13',
        ['d7e5'], 'h5h7');
    final re8 = _play(
        'r1b2rk1/pp1n1ppp/2p1p3/q2p3Q/3P4/2PB1N2/PP3PPP/R3R1K1 b - - 0 13',
        ['f8e8']);
    expect(_search(re8).score, greaterThan(300));
  });

  test("Rubinstein's 22...Rxc3 is sound", () {
    // The engine sees the end of the combination only near the finish, so
    // walk the tree: after 22...Rxc3 no White reply leaves Black worse; after
    // 23.gxh4 Rd2 every reply but 24.Qxd2 loses heavily; after 24.Qxd2
    // Bxe4+ every reply but 25.Qg2 loses at least a rook's worth; and after
    // 25.Qg2 Rh3 White is lost.
    final c3 = _play(
        '2rr2k1/1b3ppp/pb2p3/1p2P3/1P2BPnq/P1N3P1/1B2Q2P/R4R1K b - - 0 22',
        ['c8c3']);
    for (final m in c3.legalMoves()) {
      if (m.uci == 'g3h4') continue; // The game move, followed below.
      final after = c3.play(m);
      expect(_quick(after), greaterThanOrEqualTo(0),
          reason: '23.${c3.san(m)}');
    }
    final d2 = _play(c3.fen, ['g3h4', 'd8d2']);
    for (final m in d2.legalMoves()) {
      if (m.uci == 'e2d2') continue;
      expect(-_quick(d2.play(m)), lessThan(-300),
          reason: '24.${d2.san(m)}');
    }
    final e4 = _play(d2.fen, ['e2d2', 'b7e4']);
    for (final m in e4.legalMoves()) {
      if (m.uci == 'd2g2') continue; // The game move, followed below.
      expect(-_quick(e4.play(m)), lessThan(-500),
          reason: '25.${e4.san(m)}');
    }
    // After 25.Qg2 Rh3 White can't avoid mate without heavy loss.
    final end = _play(e4.fen, ['d2g2', 'c3h3']);
    expect(_search(end).score, lessThan(-900));
  });

  test('stage check: the elimination quiz answer is the only good choice', () {
    final p = Position.fromFen(
        'r1b2rk1/pp1n1ppp/2p1p3/q2p3Q/3P4/2PB1N2/PP3PPP/R3R1K1 b - - 0 13');
    final r = _search(p);
    final good = _scoreOf(r, 'd7f6');
    expect(good, r.score);
    for (final bad in ['f8e8', 'd7e5']) {
      expect(good - _scoreOf(r, bad), greaterThanOrEqualTo(_tacticMargin),
          reason: _top(p, r));
    }
  });
}

Position _play(String fen, List<String> moves) {
  var p = Position.fromFen(fen);
  for (final u in moves) {
    final m = Move.parseUci(u);
    expect(p.isLegal(m), isTrue, reason: '$u in ${p.fen}');
    p = p.play(m);
  }
  return p;
}

void _expectMateAfter(String fen, List<String> moves, String mate) {
  final p = _play(fen, [...moves, mate]);
  expect(p.isCheckmate, isTrue, reason: 'not mate: ${p.fen}');
}

void _checkFindMove(Map<String, dynamic> ex) {
  final id = ex['id'] as String;
  final p = Position.fromFen(ex['fen'] as String);
  final solutions = ((ex['solutions'] as List?) ?? []).cast<String>();
  final line = ((ex['line'] as List?) ?? []).cast<String>();
  if (line.isNotEmpty) {
    var q = p;
    for (var i = 0; i < line.length; i++) {
      final m = Move.parseUci(line[i]);
      final r = _search(q);
      if (i.isEven) {
        final after = q.play(m);
        if (!after.isCheckmate) {
          expect(r.bestMove!.uci, line[i], reason: '$id step $i: ${_top(q, r)}');
          expect(isMateScore(r.score), isTrue, reason: '$id step $i: ${_top(q, r)}');
        }
      } else {
        expect(_scoreOf(r, line[i]), greaterThanOrEqualTo(r.score - _replyWindow),
            reason: '$id reply $i: ${_top(q, r)}');
      }
      q = q.play(m);
    }
    if (ex['goal'] == 'mate') expect(q.isCheckmate, isTrue, reason: id);
    return;
  }
  final r = _search(p);
  final best = r.rootMoves.first;
  expect(solutions, contains(best.move.uci), reason: '$id: ${_top(p, r)}');
  if (ex['goal'] == 'mate' && p.play(best.move).isCheckmate) return;
  for (final x in r.rootMoves) {
    if (solutions.contains(x.move.uci)) continue;
    expect(best.score - x.score, greaterThanOrEqualTo(_tacticMargin),
        reason: '$id: ${p.san(x.move)} is nearly as good: ${_top(p, r)}');
  }
}
