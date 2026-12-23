// Online settings kept on this device only (not synced to the account):
//
// * the age check: someone on a shared family device can answer for
//   themselves, so it is asked per device;
// * which online games have been reviewed (so a second review doesn't add
//   the same practice positions twice);
// * a challenge link the app was opened with, kept until it can be shown.

import 'package:shared_preferences/shared_preferences.dart';

import '../lessons/model.dart';
import '../progress/progress.dart';

/// The answer to the age check.
enum AgeAnswer {
  /// "I'm 18 or over."
  adult,

  /// "My parent or guardian says it's OK."
  guardian,
}

class OnlineLocal {
  OnlineLocal._();

  static final instance = OnlineLocal._();

  static const _ageKey = 'online.age';
  static const _reviewedKey = 'online.reviewed';
  static const _pendingKey = 'online.pendingChallenge';
  static const _handledKey = 'online.handledChallenges';
  static const _maxKept = 200;

  SharedPreferences? _prefs;
  bool _loaded = false;
  AgeAnswer? _age;
  final List<String> _reviewed = [];
  final List<String> _handled = [];
  String? _pending;

  Future<void> load() async {
    final prefs = _prefs = await SharedPreferences.getInstance();
    _age = AgeAnswer.values.asNameMap()[prefs.getString(_ageKey)];
    _reviewed
      ..clear()
      ..addAll(prefs.getStringList(_reviewedKey) ?? const []);
    _handled
      ..clear()
      ..addAll(prefs.getStringList(_handledKey) ?? const []);
    _pending = prefs.getString(_pendingKey);
    _loaded = true;
  }

  /// Reads what is saved, the first time it is needed.
  Future<SharedPreferences> _p() async {
    if (!_loaded) await load();
    return _prefs!;
  }

  // Age check -------------------------------------------------------------------

  AgeAnswer? get age => _age;

  /// Online play is allowed on this device.
  bool get ageOk => _age != null;

  Future<void> setAge(AgeAnswer? a) async {
    _age = a;
    final prefs = await _p();
    if (a == null) {
      await prefs.remove(_ageKey);
    } else {
      await prefs.setString(_ageKey, a.name);
    }
  }

  // Reviews -----------------------------------------------------------------------

  bool wasReviewed(String key) => _reviewed.contains(key);

  Future<void> markReviewed(String key) async {
    if (_reviewed.contains(key)) return;
    _reviewed.add(key);
    if (!_loaded) {
      await load();
      if (!_reviewed.contains(key)) _reviewed.add(key);
    }
    while (_reviewed.length > _maxKept) {
      _reviewed.removeAt(0);
    }
    await _prefs!.setStringList(_reviewedKey, _reviewed);
  }

  // A challenge link ----------------------------------------------------------------

  /// The note about a kept challenge was shown in this session.
  bool pendingNoteShown = false;

  /// The challenge the app was opened with and hasn't shown yet.
  String? get pendingChallenge => _pending;

  /// Keeps [id] to show later, unless it was handled already.
  Future<void> keepChallenge(String id) async {
    if (_handled.contains(id) || _pending == id) return;
    _pending = id;
    await (await _p()).setString(_pendingKey, id);
  }

  /// The challenge was shown (or can't be any more): don't bring it up again.
  Future<void> challengeHandled(String id) async {
    final prefs = await _p();
    if (!_handled.contains(id)) {
      _handled.add(id);
      while (_handled.length > _maxKept) {
        _handled.removeAt(0);
      }
      await prefs.setStringList(_handledKey, _handled);
    }
    if (_pending == id) {
      _pending = null;
      await prefs.remove(_pendingKey);
    }
  }

  /// Forgets everything (tests).
  void reset() {
    _prefs = null;
    _loaded = false;
    pendingNoteShown = false;
    _age = null;
    _reviewed.clear();
    _handled.clear();
    _pending = null;
  }
}

/// The share link for a challenge.
String challengeLink(String id) => 'https://learn-chess.karansuthar.me/?challenge=$id';

/// Reads a challenge code from what the learner typed or pasted: a bare code
/// or a link with ?challenge=.
String? readChallengeCode(String text) {
  final t = text.trim();
  if (t.isEmpty) return null;
  if (t.contains('challenge=') || t.contains('://')) {
    final uri = Uri.tryParse(t);
    final c = uri?.queryParameters['challenge'];
    if (c != null && RegExp(r'^[A-Za-z0-9]{5,30}$').hasMatch(c)) return c;
    final m = RegExp(r'challenge=([A-Za-z0-9]{5,30})').firstMatch(t);
    return m?.group(1);
  }
  return RegExp(r'^[A-Za-z0-9]{5,30}$').hasMatch(t) ? t : null;
}

/// Playing people opens once the learner has finished stage 1 (their first
/// full game). Lessons before a placement start point count as done.
bool onlineUnlocked(Course course, Progress progress) {
  if (course.stages.isEmpty) return true;
  final stage1 = course.stages.first.units.expand((u) => u.lessons).toList();
  if (stage1.isEmpty) return true;
  final start = progress.startLessonId;
  var beforeStart = start != null;
  final skipped = <String>{};
  if (beforeStart) {
    for (final l in course.lessons) {
      if (l.id == start) {
        beforeStart = false;
        break;
      }
      skipped.add(l.id);
    }
    // A start point that isn't in the course skips nothing.
    if (beforeStart) skipped.clear();
  }
  return stage1.every((l) => progress.isDone(l.id) || skipped.contains(l.id));
}
