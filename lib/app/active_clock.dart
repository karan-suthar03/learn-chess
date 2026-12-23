import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Measures learning time: like a [Stopwatch], but it stops while the app is
/// in the background (another app, the phone locked, the browser tab hidden)
/// and it counts at most [idleCap] between two taps, scrolls or key presses,
/// so a screen left open on the table doesn't count as practice.
class ActiveClock {
  ActiveClock({
    this.idleCap = const Duration(minutes: 3),
    DateTime Function()? now,
    bool listen = true,
  }) : _now = now ?? DateTime.now {
    if (!listen) return;
    final state = WidgetsBinding.instance.lifecycleState;
    if (state != null) _foreground = _isForeground(state);
    _life = AppLifecycleListener(onStateChange: lifecycleChanged);
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
    HardwareKeyboard.instance.addHandler(_onKey);
    _listening = true;
  }

  /// The longest stretch without any input that still counts in full.
  final Duration idleCap;
  final DateTime Function() _now;

  Duration _total = Duration.zero;
  DateTime? _mark; // set while time is being counted
  bool _running = false;
  bool _foreground = true;
  bool _listening = false;
  AppLifecycleListener? _life;

  static bool _isForeground(AppLifecycleState s) =>
      s == AppLifecycleState.resumed;

  bool get isRunning => _running;

  /// Counted time so far.
  Duration get elapsed => _total + _pending();

  void start() {
    if (_running) return;
    _running = true;
    if (_foreground) _mark = _now();
  }

  void stop() {
    _bank();
    _running = false;
    _mark = null;
  }

  void reset() {
    _total = Duration.zero;
    if (_mark != null) _mark = _now();
  }

  /// The learner did something: time up to now counts (up to [idleCap]).
  void activity() => _bank();

  /// Pauses in the background and goes on when the app is back.
  void lifecycleChanged(AppLifecycleState state) {
    final fg = _isForeground(state);
    if (fg == _foreground) return;
    _foreground = fg;
    if (!fg) {
      _bank();
      _mark = null;
    } else if (_running) {
      _mark = _now();
    }
  }

  void dispose() {
    _life?.dispose();
    _life = null;
    if (_listening) {
      GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointer);
      HardwareKeyboard.instance.removeHandler(_onKey);
      _listening = false;
    }
  }

  Duration _pending() {
    final m = _mark;
    if (m == null) return Duration.zero;
    final d = _now().difference(m);
    if (d.isNegative) return Duration.zero;
    return d > idleCap ? idleCap : d;
  }

  void _bank() {
    _total += _pending();
    if (_mark != null) _mark = _now();
  }

  void _onPointer(PointerEvent e) {
    if (e is PointerDownEvent ||
        e is PointerSignalEvent ||
        e is PointerPanZoomStartEvent) {
      activity();
    }
  }

  bool _onKey(KeyEvent e) {
    if (e is KeyDownEvent) activity();
    return false;
  }
}
