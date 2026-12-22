import 'dart:math' as math;

/// Glicko-2 rating (Glickman, http://www.glicko.net/glicko/glicko2.pdf).
///
/// Ratings are updated after every game or puzzle (one-game rating periods),
/// and rating deviation grows with time away, as on Lichess.
class Glicko {
  const Glicko({this.rating = 1500, this.rd = 350, this.volatility = 0.06});

  final double rating;
  final double rd;
  final double volatility;

  static const double _scale = 173.7178;
  static const double tau = 0.5;

  /// Rating deviation below which the rating is considered settled.
  static const double settledRd = 110;

  bool get isSettled => rd < settledRd;

  /// 95% range, rounded to 50.
  (int, int) get range {
    double r50(double v) => (v / 50).round() * 50.0;
    return (r50(rating - 2 * rd).toInt(), r50(rating + 2 * rd).toInt());
  }

  Map<String, dynamic> toJson() =>
      {'r': rating, 'rd': rd, 'v': volatility};

  factory Glicko.fromJson(Map<String, dynamic> j) => Glicko(
        rating: (j['r'] as num).toDouble(),
        rd: (j['rd'] as num).toDouble(),
        volatility: (j['v'] as num).toDouble(),
      );

  /// RD grows when a player has been away for [periods] rating periods.
  Glicko decay(double periods) {
    if (periods <= 0) return this;
    final phi = rd / _scale;
    final grown = math.sqrt(phi * phi + periods * volatility * volatility);
    return Glicko(
        rating: rating,
        rd: math.min(350, grown * _scale),
        volatility: volatility);
  }

  /// Expected score against [opp].
  double expected(Glicko opp) {
    final mu = (rating - 1500) / _scale;
    final muJ = (opp.rating - 1500) / _scale;
    final phiJ = opp.rd / _scale;
    return 1 / (1 + math.exp(-_g(phiJ) * (mu - muJ)));
  }

  /// Updates after results against opponents (score 1 win, 0.5 draw, 0 loss).
  Glicko update(List<(Glicko, double)> results) {
    if (results.isEmpty) return decay(1);
    final mu = (rating - 1500) / _scale;
    final phi = rd / _scale;
    var vInv = 0.0;
    var deltaSum = 0.0;
    for (final (opp, score) in results) {
      final muJ = (opp.rating - 1500) / _scale;
      final phiJ = opp.rd / _scale;
      final g = _g(phiJ);
      final e = 1 / (1 + math.exp(-g * (mu - muJ)));
      vInv += g * g * e * (1 - e);
      deltaSum += g * (score - e);
    }
    final v = 1 / vInv;
    final delta = v * deltaSum;

    // New volatility (Illinois algorithm).
    final a = math.log(volatility * volatility);
    double f(double x) {
      final ex = math.exp(x);
      final num = ex * (delta * delta - phi * phi - v - ex);
      final den = 2 * math.pow(phi * phi + v + ex, 2);
      return num / den - (x - a) / (tau * tau);
    }

    const eps = 0.000001;
    var A = a;
    double B;
    if (delta * delta > phi * phi + v) {
      B = math.log(delta * delta - phi * phi - v);
    } else {
      var k = 1;
      while (f(a - k * tau) < 0) {
        k++;
      }
      B = a - k * tau;
    }
    var fA = f(A), fB = f(B);
    while ((B - A).abs() > eps) {
      final C = A + (A - B) * fA / (fB - fA);
      final fC = f(C);
      if (fC * fB <= 0) {
        A = B;
        fA = fB;
      } else {
        fA = fA / 2;
      }
      B = C;
      fB = fC;
    }
    final newVol = math.exp(A / 2);
    final phiStar = math.sqrt(phi * phi + newVol * newVol);
    final newPhi = 1 / math.sqrt(1 / (phiStar * phiStar) + 1 / v);
    final newMu = mu + newPhi * newPhi * deltaSum;
    return Glicko(
      rating: newMu * _scale + 1500,
      rd: math.max(30, newPhi * _scale),
      volatility: newVol,
    );
  }

  static double _g(double phi) =>
      1 / math.sqrt(1 + 3 * phi * phi / (math.pi * math.pi));
}
