import 'package:flutter_test/flutter_test.dart';
import 'package:learn_chess/chess/position.dart';
import 'package:learn_chess/engine/motifs.dart';
import 'package:learn_chess/engine/review.dart';

List<Move> sanLine(String fen, List<String> sans) {
  var p = Position.fromFen(fen);
  final out = <Move>[];
  for (final s in sans) {
    final m = p.parseSan(s);
    expect(m, isNotNull, reason: s);
    out.add(m!);
    p = p.play(m);
  }
  return out;
}

void main() {
  test('win percent formula', () {
    expect(winPercent(0), closeTo(50, 0.001));
    expect(winPercent(300), greaterThan(70));
    expect(winPercent(-300), lessThan(30));
    expect(winPercent(5000), winPercent(1000));
  });

  test('review finds the hung queen and the good capture', () {
    // White (the learner) wins a free knight, then hangs the queen.
    final moves = sanLine(startFen, [
      'e4',
      'Nf6',
      'e5',
      'Nd5',
      'c4',
      'Ne3',
      'dxe3',
      'd6',
      'Qg4',
      'Bxg4',
    ]);
    final r = reviewGame(startFen: startFen, moves: moves, learner: Side.white);
    expect(r.length, inInclusiveRange(2, 3));
    final good = r.where((m) => m.kind == MomentKind.good).toList();
    expect(good, isNotEmpty);
    expect(good.first.ply, 6); // dxe3
    expect(good.first.motif, Motif.wonMaterial);
    final bad = r.firstWhere((m) => m.ply == 8); // Qg4??
    expect(bad.kind, MomentKind.mistake);
    expect(bad.motif, Motif.hangingPiece);
    expect(bad.message, contains('queen on g4'));
    expect(bad.message, contains('bishop'));
    expect(bad.better, isNotNull);
    expect(bad.acceptedMoves, isNotEmpty);
    expect(bad.acceptedMoves, isNot(contains(bad.played)));
    // Moments come in game order.
    for (var i = 1; i < r.length; i++) {
      expect(r[i].ply, greaterThan(r[i - 1].ply));
    }
  });

  test('review spots a missed free piece', () {
    // 2...Ng4? leaves the knight free to Qxg4; the learner plays d4 instead.
    final moves = sanLine(startFen, [
      'e4',
      'Nf6',
      'e5',
      'Ng4',
      'd4',
      'd6',
      'h3',
      'Nh6',
    ]);
    final r = reviewGame(startFen: startFen, moves: moves, learner: Side.white);
    final missed = r.firstWhere((m) => m.ply == 4);
    expect(missed.kind, MomentKind.missed);
    expect(missed.motif, Motif.hangingPiece);
    expect(missed.better?.uci, 'd1g4');
    expect(missed.message, contains('knight on g4'));
    expect(missed.acceptedMoves, contains(Move.parseUci('d1g4')));
  });

  test('a finishing checkmate is a good moment', () {
    const fen = '6k1/5ppp/8/8/8/2n5/5PPP/R5K1 w - - 0 1';
    final moves = sanLine(fen, ['g3', 'Ne4', 'Ra8#']);
    final r = reviewGame(startFen: fen, moves: moves, learner: Side.white);
    expect(
      r.any((m) => m.kind == MomentKind.good && m.motif == Motif.mate),
      isTrue,
    );
  });

  test('missed mate in one is reported as missed-mate', () {
    const fen = '6k1/5ppp/8/8/8/8/5PPP/R5K1 w - - 0 1';
    final moves = sanLine(fen, ['Ra7', 'h6', 'Ra8+', 'Kh7']);
    final r = reviewGame(startFen: fen, moves: moves, learner: Side.white);
    final missed = r.where((m) => m.motif == Motif.missedMate).toList();
    expect(missed, isNotEmpty);
    expect(missed.first.ply, 0);
    expect(missed.first.better?.uci, 'a1a8');
  });

  test('async review gives the same result', () async {
    final moves = sanLine(startFen, [
      'e4',
      'Nf6',
      'e5',
      'Nd5',
      'c4',
      'Ne3',
      'dxe3',
      'd6',
      'Qg4',
      'Bxg4',
    ]);
    final a = await reviewGameAsync(
      startFen: startFen,
      moves: moves,
      learner: Side.white,
    );
    final s = reviewGame(startFen: startFen, moves: moves, learner: Side.white);
    expect(
      a.map((m) => m.toString()).toList(),
      s.map((m) => m.toString()).toList(),
    );
  });
}
