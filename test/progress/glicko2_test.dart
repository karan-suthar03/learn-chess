import 'package:flutter_test/flutter_test.dart';
import 'package:learn_chess/progress/glicko2.dart';

void main() {
  test("Glickman's worked example", () {
    const p = Glicko(rating: 1500, rd: 200, volatility: 0.06);
    final r = p.update([
      (const Glicko(rating: 1400, rd: 30), 1),
      (const Glicko(rating: 1550, rd: 100), 0),
      (const Glicko(rating: 1700, rd: 300), 0),
    ]);
    expect(r.rating, closeTo(1464.06, 0.05));
    expect(r.rd, closeTo(151.52, 0.05));
    expect(r.volatility, closeTo(0.05999, 0.00001));
  });

  test('settles after games and decays with time away', () {
    var p = const Glicko();
    for (var i = 0; i < 25; i++) {
      p = p.update([(Glicko(rating: p.rating, rd: 50), i.isEven ? 1.0 : 0.0)]);
    }
    expect(p.isSettled, isTrue);
    expect(p.decay(50).rd, greaterThan(p.rd));
  });
}
