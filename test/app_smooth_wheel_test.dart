import 'package:flutter_test/flutter_test.dart';
import 'package:learn_chess/app/smooth_wheel.dart';

void main() {
  test('a wheel notch glides over a few frames and adds up exactly', () {
    var pending = const Offset(0, 100);
    var total = Offset.zero;
    var frames = 0;
    while (pending != Offset.zero) {
      final step = glideStep(pending);
      expect(step.dy, lessThanOrEqualTo(pending.dy));
      total += step;
      pending -= step;
      frames++;
    }
    expect(total.dy, closeTo(100, 1e-9));
    expect(frames, inInclusiveRange(8, 16));
  });

  test('only wheel notches glide; trackpad steps pass through', () {
    expect(isWheelNotch(const Offset(0, 100)), isTrue);
    expect(isWheelNotch(const Offset(0, -53)), isTrue);
    expect(isWheelNotch(const Offset(0, 4)), isFalse);
    expect(sameDirection(const Offset(0, 80), const Offset(0, 100)), isTrue);
    expect(sameDirection(const Offset(0, 80), const Offset(0, -100)), isFalse);
  });
}
