import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learn_chess/app/active_clock.dart';

void main() {
  late DateTime now;
  ActiveClock clock({bool listen = false}) =>
      ActiveClock(now: () => now, listen: listen);
  void wait(int seconds) => now = now.add(Duration(seconds: seconds));

  setUp(() => now = DateTime(2026, 12, 23, 10));

  test('counts like a stopwatch while the learner is active', () {
    final c = clock()..start();
    wait(20);
    c.activity();
    wait(25);
    expect(c.elapsed, const Duration(seconds: 45));
    c.stop();
    wait(100);
    expect(c.elapsed, const Duration(seconds: 45));
  });

  test('does not count time in the background', () {
    final c = clock()..start();
    wait(30);
    c.lifecycleChanged(AppLifecycleState.inactive);
    c.lifecycleChanged(AppLifecycleState.hidden);
    c.lifecycleChanged(AppLifecycleState.paused);
    wait(3600);
    c.lifecycleChanged(AppLifecycleState.resumed);
    wait(10);
    expect(c.elapsed, const Duration(seconds: 40));
  });

  test('a screen left alone counts at most the idle cap', () {
    final c = clock()..start();
    wait(10);
    c.activity();
    wait(2 * 3600); // left open on the table
    c.activity();
    wait(5);
    expect(c.elapsed, const Duration(seconds: 10 + 180 + 5));
  });

  test('reset starts again from zero', () {
    final c = clock()..start();
    wait(50);
    c.reset();
    wait(7);
    expect(c.elapsed, const Duration(seconds: 7));
  });

  test('going to the background while stopped keeps it stopped', () {
    final c = clock()..start();
    wait(5);
    c.stop();
    c.lifecycleChanged(AppLifecycleState.paused);
    c.lifecycleChanged(AppLifecycleState.resumed);
    wait(60);
    expect(c.elapsed, const Duration(seconds: 5));
    expect(c.isRunning, isFalse);
  });

  testWidgets('follows the app lifecycle and input', (tester) async {
    final c = clock(listen: true)..start();
    addTearDown(c.dispose);
    wait(30);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    wait(1000);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    wait(20);
    expect(c.elapsed, const Duration(seconds: 50));

    // A tap counts as activity, so the idle cap starts over from it.
    await tester.pumpWidget(const SizedBox.expand());
    wait(150); // 170 s since the last input, under the cap
    await tester.tapAt(const Offset(10, 10));
    wait(150);
    expect(c.elapsed, const Duration(seconds: 50 + 150 + 150));
  });
}
