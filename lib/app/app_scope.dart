import 'package:material_ui/material_ui.dart';

import '../lessons/model.dart';
import '../progress/progress.dart';
import '../puzzles/puzzle.dart';
import '../sync/sync_service.dart';
import 'sound.dart';

/// Gives every screen access to the course, the learner's progress and sound.
class AppScope extends InheritedNotifier<Progress> {
  const AppScope({
    super.key,
    required this.course,
    required Progress progress,
    required this.sounds,
    this.puzzles,
    this.sync,
    required super.child,
  }) : super(notifier: progress);

  final Course course;
  final Sounds sounds;

  /// The puzzle packs, or null when none could be loaded.
  final PuzzleBank? puzzles;

  /// Accounts and syncing, or null when the app was built without a server
  /// address (progress then stays on this device only).
  final SyncService? sync;

  Progress get progress => notifier!;

  // The puzzles arrive after the first screen (see main.dart): screens that
  // use them rebuild then.
  @override
  bool updateShouldNotify(AppScope oldWidget) =>
      super.updateShouldNotify(oldWidget) ||
      oldWidget.puzzles != puzzles ||
      oldWidget.sync != sync ||
      oldWidget.course != course;

  static AppScope of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppScope>()!;

  /// Reads without subscribing to changes.
  static AppScope read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<AppScope>()!;
}

extension AppContext on BuildContext {
  AppScope get app => AppScope.of(this);
}
