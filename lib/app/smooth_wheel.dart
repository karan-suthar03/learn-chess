// Smooth mouse-wheel scrolling on desktop and the web.
//
// Flutter moves a list the whole distance of a wheel notch in one frame,
// which feels like jumping. Browsers glide instead. This binding catches
// each notch and hands it on as a few smaller steps over the next frames,
// a quick ease-out, so scrolling with a wheel feels like scrolling a web
// page. Trackpads already send small, frequent steps and pass straight
// through, and so does Ctrl + wheel.

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

class SmoothWheelBinding extends WidgetsFlutterBinding {
  /// Use instead of `WidgetsFlutterBinding.ensureInitialized()`, once, at
  /// the start of main().
  static WidgetsBinding ensureInitialized() {
    SmoothWheelBinding();
    return WidgetsBinding.instance;
  }

  Offset _pending = Offset.zero;
  PointerScrollEvent? _last;
  bool _scheduled = false;
  bool _replaying = false;

  @override
  void handlePointerEvent(PointerEvent event) {
    if (!_replaying &&
        event is PointerScrollEvent &&
        isWheelNotch(event.scrollDelta) &&
        !HardwareKeyboard.instance.isControlPressed &&
        !HardwareKeyboard.instance.isMetaPressed) {
      // A notch in the other direction cancels what's left of the glide.
      if (_pending != Offset.zero && !sameDirection(_pending, event.scrollDelta)) {
        _pending = Offset.zero;
      }
      _pending += event.scrollDelta;
      _last = event;
      _schedule();
      return;
    }
    super.handlePointerEvent(event);
  }

  void _schedule() {
    if (_scheduled) return;
    _scheduled = true;
    scheduleFrameCallback(_step);
    scheduleFrame();
  }

  void _step(Duration _) {
    _scheduled = false;
    final last = _last;
    if (last == null || _pending == Offset.zero) return;
    final step = glideStep(_pending);
    _pending -= step;
    _replaying = true;
    try {
      super.handlePointerEvent(PointerScrollEvent(
        timeStamp: last.timeStamp,
        kind: last.kind,
        device: last.device,
        position: last.position,
        scrollDelta: step,
        embedderId: last.embedderId,
        viewId: last.viewId,
      ));
    } finally {
      _replaying = false;
    }
    if (_pending != Offset.zero) _schedule();
  }
}

/// A wheel notch moves 50 pixels or more at once; trackpads send small steps.
bool isWheelNotch(Offset delta) => delta.dx.abs() >= 50 || delta.dy.abs() >= 50;

bool sameDirection(Offset a, Offset b) =>
    a.dx.sign * b.dx.sign >= 0 && a.dy.sign * b.dy.sign >= 0;

/// The part of [pending] to scroll this frame: 30 % of what's left, so a
/// notch glides over about 12 frames (200 ms), slowing down at the end.
Offset glideStep(Offset pending) {
  final step = pending * 0.3;
  final rest = pending - step;
  return rest.distance < 1.5 ? pending : step;
}
