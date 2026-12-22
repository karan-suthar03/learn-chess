import 'package:material_ui/material_ui.dart';

import '../lessons/model.dart';
import '../progress/progress.dart';
import 'sound.dart';

/// Gives every screen access to the course, the learner's progress and sound.
class AppScope extends InheritedNotifier<Progress> {
  const AppScope({
    super.key,
    required this.course,
    required Progress progress,
    required this.sounds,
    required super.child,
  }) : super(notifier: progress);

  final Course course;
  final Sounds sounds;

  Progress get progress => notifier!;

  static AppScope of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppScope>()!;

  /// Reads without subscribing to changes.
  static AppScope read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<AppScope>()!;
}

extension AppContext on BuildContext {
  AppScope get app => AppScope.of(this);
}
