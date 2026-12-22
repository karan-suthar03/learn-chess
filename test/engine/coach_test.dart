import 'package:flutter_test/flutter_test.dart';
import 'package:learn_chess/chess/position.dart';
import 'package:learn_chess/engine/coach.dart';
import 'package:learn_chess/engine/motifs.dart';

List<CoachWarning> check(String fen, String uci) =>
    Coach().checkMove(Position.fromFen(fen), Move.parseUci(uci));

void main() {
  test('flags a queen move to a pawn-attacked square', () {
    // 1.e4 e6 2.Qf3 Nc6: Qf5?? walks into the e6 pawn.
    const fen =
        'r1bqkbnr/pppp1ppp/2n1p3/8/4P3/5Q2/PPPP1PPP/RNB1KBNR w KQkq - 2 3';
    final w = check(fen, 'f3f5');
    expect(w, isNotEmpty);
    expect(w.first.kind, CoachWarningKind.hangsPiece);
    expect(
      w.first.squares,
      containsAll([parseSquare('f5'), parseSquare('e6')]),
    );
    expect(w.first.message, contains('queen on f5'));
    expect(w.first.message, contains('pawn on e6'));
  });

  test('stays quiet for a fair trade and for a safe capture', () {
    // Ruy Lopez exchange: Bxc6 dxc6 is an even trade.
    expect(
      check(
        'r1bqkbnr/1ppp1ppp/p1n5/1B2p3/4P3/5N2/PPPP1PPP/RNBQK2R w KQkq - 0 4',
        'b5c6',
      ),
      isEmpty,
    );
    // Taking an undefended knight with a pawn.
    expect(check('4k3/8/8/3n4/4P3/8/8/4K3 w - - 0 1', 'e4d5'), isEmpty);
    // Recapturing a defended piece with a defended piece (RxR, RxR).
    expect(check('3rk3/8/8/8/8/8/8/3RK3 w - - 0 1', 'd1d8'), isEmpty);
    // A quiet developing move.
    expect(check(startFen, 'g1f3'), isEmpty);
    expect(check(startFen, 'e2e4'), isEmpty);
  });

  test('detects a back-rank blunder that allows mate', () {
    // The rook leaves the back rank; Re1 is mate.
    final w = check('4r1k1/5ppp/8/8/8/8/5PPP/3R2K1 w - - 0 1', 'd1d7');
    expect(w, isNotEmpty);
    expect(w.first.kind, CoachWarningKind.allowsMate);
    expect(w.first.squares, contains(parseSquare('e1')));
    expect(w.first.message, contains('back rank'));
  });

  test('reports a missed mate in one gently', () {
    // Ra8 is mate; Kf1 is not.
    final w = check('6k1/5ppp/8/8/8/8/8/R5K1 w - - 0 1', 'g1f1');
    expect(w.map((x) => x.kind), contains(CoachWarningKind.missesMate));
    final mm = w.firstWhere((x) => x.kind == CoachWarningKind.missesMate);
    expect(mm.suggestion?.uci, 'a1a8');
  });

  test('reports a missed free piece', () {
    // Black's knight on d5 is free (exd5); White plays h3 instead.
    final w = check(
      'rnbqkb1r/pppppppp/8/3n4/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 1 3',
      'h2h3',
    );
    expect(w.map((x) => x.kind), contains(CoachWarningKind.missesFreePiece));
  });

  test('ignoring an attacked piece is flagged as a threat', () {
    // The white knight on c3 is attacked by the b4 pawn; a3 does nothing.
    final w = check(
      'rnbqkbnr/p1pppppp/8/8/1p2P3/2N5/PPPP1PPP/R1BQKBNR w KQkq - 0 3',
      'h2h3',
    );
    expect(w, isNotEmpty);
    expect(w.first.kind, CoachWarningKind.ignoresThreat);
    expect(w.first.message, contains('knight on c3'));
  });

  test('praise for clearly good moves', () {
    final c = Coach();
    expect(
      c.praise(
        Position.fromFen('6k1/5ppp/8/8/8/8/8/R5K1 w - - 0 1'),
        Move.parseUci('a1a8'),
      ),
      contains('heckmate'),
    );
    final free = c.praise(
      Position.fromFen('4k3/8/8/3n4/4P3/8/8/4K3 w - - 0 1'),
      Move.parseUci('e4d5'),
    );
    expect(free, isNotNull);
    expect(free, contains('knight'));
    // Saving the attacked knight.
    final save = c.praise(
      Position.fromFen(
        'rnbqkbnr/p1pppppp/8/8/1p2P3/2N5/PPPP1PPP/R1BQKBNR w KQkq - 0 3',
      ),
      Move.parseUci('c3d5'),
    );
    expect(save, isNotNull);
    // Nothing special about a normal opening move.
    expect(c.praise(Position.initial(), Move.parseUci('a2a3')), isNull);
  });

  test('few false positives over a normal opening', () {
    // A quiet, sensible line: the coach should say nothing.
    var p = Position.initial();
    final c = Coach();
    for (final san in [
      'e4',
      'e5',
      'Nf3',
      'Nc6',
      'Bc4',
      'Bc5',
      'c3',
      'Nf6',
      'd3',
      'd6',
      'O-O',
      'O-O',
      'Re1',
      'a6',
      'Bb3',
      'Ba7',
      'h3',
      'h6',
      'Nbd2',
      'Re8',
    ]) {
      final m = p.parseSan(san)!;
      expect(c.checkMove(p, m), isEmpty, reason: san);
      p = p.play(m);
    }
  });

  test('motif helpers', () {
    final p = Position.fromFen('4k3/8/8/3n4/4P3/8/8/4K3 w - - 0 1');
    expect(staticExchange(p, Move.parseUci('e4d5')), 320);
    final h = hangingPieces(p, Side.black);
    expect(h.single.square, parseSquare('d5'));
    expect(h.single.defended, isFalse);
    // Knight fork on c7 of king e8 and rook a8.
    final f = Position.fromFen('r3k3/8/8/8/8/8/8/2N1K3 w - - 0 1');
    final after = f.play(Move.parseUci('c1b3')); // not a fork
    expect(forkFrom(after, parseSquare('b3')), isNull);
    final fork = Position.fromFen('r3k3/2N5/8/8/8/8/8/4K3 b - - 0 1');
    final fi = forkFrom(fork, parseSquare('c7'));
    expect(fi, isNotNull);
    expect(fi!.targets.toSet(), {parseSquare('e8'), parseSquare('a8')});
    // Pin: bishop b5 pins knight c6 to king e8.
    final pin = Position.fromFen('4k3/8/2n5/1B6/8/8/8/4K3 b - - 0 1');
    final lines = lineTacticsFrom(pin, parseSquare('b5'));
    expect(lines.single.motif, Motif.pin);
    // Skewer: rook a1 checks king a5, queen a8 behind it.
    final sk = Position.fromFen('q7/8/8/k7/8/8/8/R3K3 b - - 0 1');
    final sl = lineTacticsFrom(sk, parseSquare('a1'));
    expect(sl.single.motif, Motif.skewer);
    // Back rank.
    expect(
      backRankWeak(
        Position.fromFen('4r1k1/5ppp/8/8/8/8/5PPP/6K1 w - - 0 1'),
        Side.white,
      ),
      isTrue,
    );
    expect(
      backRankWeak(
        Position.fromFen('4r1k1/5ppp/8/8/8/7P/5PP1/6K1 w - - 0 1'),
        Side.white,
      ),
      isFalse,
    );
    expect(
      isBackRankMate(
        Position.fromFen('4r1k1/5ppp/8/8/8/8/5PPP/6K1 b - - 0 1'),
        Move.parseUci('e8e1'),
      ),
      isTrue,
    );
    expect(pickVariant(['a', 'b'], 0) != pickVariant(['a', 'b'], 1), isTrue);
  });
}
