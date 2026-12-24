// The async search must find exactly what the sync one does, and never hold
// the UI thread for long.
import 'package:flutter_test/flutter_test.dart';
import 'package:learn_chess/chess/position.dart';
import 'package:learn_chess/engine/search.dart';

const fens = [
  'r1bqkbnr/pppp1ppp/2n5/4p3/2B1P3/5N2/PPPP1PPP/RNBQK2R b KQkq - 3 3',
  'r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1',
  '8/2p5/3p4/KP5r/1R3p1k/8/4P1P1/8 w - - 0 1',
  '8/8/8/4k3/8/8/4P3/4K3 w - - 0 1',
  '6k1/5ppp/8/8/8/8/5PPP/3R2K1 w - - 0 1',
];

void main() {
  for (final fen in fens) {
    for (final exact in [false, true]) {
      test('async matches sync: $fen exact=$exact', () async {
        final p = Position.fromFen(fen);
        final depth = exact ? 4 : 7;
        final a = Searcher().search(p,
            maxDepth: depth, nodeLimit: 60000, exactRootScores: exact);
        final b = await Searcher().searchAsync(p,
            maxDepth: depth, nodeLimit: 60000, exactRootScores: exact);
        expect(b.nodes, a.nodes);
        expect(b.depth, a.depth);
        expect(b.rootMoves.map((m) => '$m'), a.rootMoves.map((m) => '$m'));
        expect(b.pv, a.pv);
      });
    }
  }
}
