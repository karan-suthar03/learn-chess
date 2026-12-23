// Accounts and syncing.
//
// Progress always lives on the device first, so the app works the same with
// or without a connection. When the learner is logged in, each save is sent
// to their account a few seconds later: the app downloads the account's copy,
// merges it with this device's copy (see merge.dart), keeps the result and
// uploads it. If another device saved in between, the server refuses the
// upload and the app merges again.

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app/version.dart';
import '../progress/progress.dart';
import 'api.dart';
import 'merge.dart';

enum SyncState {
  /// Not logged in.
  signedOut,

  /// Logged in and up to date (or nothing to send yet).
  idle,

  /// Talking to the server.
  syncing,

  /// Logged in, but the last try couldn't reach the server. Progress is safe
  /// on this device and goes up when the connection is back.
  offline,

  /// The session ended; the learner needs to log in again.
  needsLogin,

  /// The server refused for another reason.
  error,

  /// Just logged in, and this device and the account both have different
  /// progress: the learner picks which to keep ([choice]).
  needsChoice,
}

/// What to do with two different copies of progress after logging in.
enum ProgressPick {
  /// This device's copy replaces the account's.
  keepDevice,

  /// The account's copy replaces this device's.
  useAccount,

  /// Everything from both is kept.
  combine,
}

/// Both copies, for the learner to choose between.
class ProgressChoice {
  ProgressChoice({required this.device, required this.account});

  /// This device's progress (JSON).
  final Map<String, dynamic> device;

  /// The account's progress (JSON), with who saved it under "by".
  final Map<String, dynamic> account;
}

class SyncService extends ChangeNotifier {
  SyncService({
    required this.api,
    required this.progress,
    DateTime Function()? clock,
    this.debounce = const Duration(seconds: 4),
    this.interval = const Duration(minutes: 3),
  }) : _clock = clock ?? DateTime.now;

  static const _key = 'account_v1';

  /// The copy a choice after logging in replaced, kept so it can be undone.
  static const backupKey = 'progress_replaced_v1';

  final ChessApi api;
  final Progress progress;
  final Duration debounce;
  final Duration interval;
  final DateTime Function() _clock;

  SharedPreferences? _prefs;
  Session? _session;
  SyncState _state = SyncState.signedOut;
  String? _message;
  DateTime? _lastSynced;
  DateTime? _lastRefresh;

  /// True right after logging in: this device's progress may have been made
  /// as a guest, so it is merged into the account whatever its epoch.
  bool _adopt = false;

  Timer? _debounceTimer;
  Timer? _intervalTimer;
  Future<void>? _running;
  bool _again = false;
  ProgressChoice? _choice;

  Session? get session => _session;
  String? get email => _session?.email;
  bool get signedIn => _session != null;
  SyncState get state => _state;

  /// Waiting for the learner to pick between this device's progress and the
  /// account's (only right after logging in).
  ProgressChoice? get choice => _choice;

  /// What went wrong last, in plain words.
  String? get message => _message;
  DateTime? get lastSynced => _lastSynced;

  /// Loads a saved session, starts listening for saves and syncs once.
  Future<void> start() async {
    _prefs = await SharedPreferences.getInstance();
    final raw = _prefs!.getString(_key);
    if (raw != null) {
      try {
        final j = jsonDecode(raw) as Map<String, dynamic>;
        _session = Session.fromJson(j);
        _lastSynced = j['synced'] == null ? null : DateTime.tryParse(j['synced'] as String);
        _adopt = j['adopt'] == true;
      } catch (_) {}
    }
    progress.onSaved = _onSaved;
    if (_session != null) {
      _state = SyncState.idle;
      _startTimer();
      notifyListeners();
      unawaited(syncNow());
    }
  }

  // Accounts ------------------------------------------------------------------

  Future<void> signUp(String email, String password) async {
    await _signedIn(await api.signUp(email.trim(), password));
  }

  Future<void> logIn(String email, String password) async {
    final s = await api.logIn(email.trim(), password);
    final previous = _session;
    if (previous != null && previous.userId != s.userId) {
      // Logging in to a different account than the one whose session ended:
      // don't mix the two.
      await progress.clearLocal();
    }
    await _signedIn(s);
  }

  Future<void> requestPasswordReset(String email) => api.requestPasswordReset(email.trim());

  Future<void> _signedIn(Session s) async {
    _session = s;
    _lastRefresh = _clock();
    _adopt = true;
    _message = null;
    _state = SyncState.idle;
    await _persist();
    _startTimer();
    notifyListeners();
    await syncNow();
  }

  /// Logs out. Progress is uploaded first; then this device starts fresh, so
  /// the next person to use it doesn't see (or add to) this account.
  ///
  /// Returns false, and stays logged in, when the upload failed and [force]
  /// is false: the caller should warn that unsent progress would be lost.
  Future<bool> logOut({bool force = false}) async {
    if (_session == null) return true;
    if (!force) {
      await syncNow();
      if (_state != SyncState.idle) return false;
    }
    await _forget();
    await progress.clearLocal();
    return true;
  }

  /// Deletes the account and its saved progress on the server. Progress on
  /// this device stays, as a guest.
  Future<void> deleteAccount() async {
    final s = _session;
    if (s == null) return;
    await api.deleteAccount(s);
    await _forget();
  }

  Future<void> _forget() async {
    _choice = null;
    _debounceTimer?.cancel();
    _intervalTimer?.cancel();
    _session = null;
    _lastSynced = null;
    _adopt = false;
    _message = null;
    _state = SyncState.signedOut;
    await _prefs?.remove(_key);
    notifyListeners();
  }

  Future<void> _persist() async {
    final s = _session;
    if (s == null) return;
    await _prefs?.setString(
        _key,
        jsonEncode({
          ...s.toJson(),
          'synced': _lastSynced?.toIso8601String(),
          if (_adopt) 'adopt': true,
        }));
  }

  // Syncing -------------------------------------------------------------------

  void _onSaved() {
    if (_session == null || _choice != null) return;
    _debounceTimer?.cancel();
    _debounceTimer = Timer(debounce, () => unawaited(syncNow()));
  }

  void _startTimer() {
    _intervalTimer?.cancel();
    if (interval > Duration.zero) {
      _intervalTimer = Timer.periodic(interval, (_) => unawaited(syncNow()));
    }
  }

  /// Call when the app comes back to the foreground.
  void resumed() {
    if (_session != null) unawaited(syncNow());
  }

  /// Syncs now. Safe to call at any time; calls made while a sync runs make
  /// it run once more at the end.
  Future<void> syncNow() {
    // Nothing goes up or down until the learner has picked.
    if (_session == null || _choice != null) return Future.value();
    if (_running != null) {
      _again = true;
      return _running!;
    }
    _debounceTimer?.cancel();
    final f = _runLoop();
    _running = f;
    return f.whenComplete(() => _running = null);
  }

  Future<void> _runLoop() async {
    do {
      _again = false;
      await _syncOnce();
    } while (_again && _session != null);
  }

  Future<void> _syncOnce() async {
    _setState(SyncState.syncing);
    try {
      await _refreshIfOld();
      for (var attempt = 0; attempt < 5; attempt++) {
        final s = _session;
        if (s == null) return;
        try {
          if (!await _exchange(s)) {
            _setState(SyncState.needsChoice);
            return;
          }
          _adopt = false;
          _lastSynced = _clock();
          _message = null;
          await _persist();
          _setState(SyncState.idle);
          return;
        } on ApiException catch (e) {
          if (e.kind != ApiError.conflict) rethrow;
          // Another device saved first: read again and merge again.
        }
      }
      throw ApiException(ApiError.server, 'Couldn\'t save after several tries. Try again in a moment.');
    } on ApiException catch (e) {
      _message = e.message;
      _setState(switch (e.kind) {
        ApiError.offline => SyncState.offline,
        ApiError.loggedOut => SyncState.needsLogin,
        _ => SyncState.error,
      });
    } catch (e) {
      debugPrint('Sync failed: $e');
      _message = 'Something went wrong while saving to your account.';
      _setState(SyncState.error);
    }
  }

  Future<void> _refreshIfOld() async {
    final s = _session;
    if (s == null) return;
    final last = _lastRefresh;
    if (last != null && _clock().difference(last) < const Duration(hours: 12)) return;
    final fresh = await api.refresh(s);
    _session = fresh;
    _lastRefresh = _clock();
    await _persist();
  }

  /// One round of download, merge and upload. False when it stopped to let
  /// the learner choose ([choice]).
  Future<bool> _exchange(Session s) async {
    final local = progress.toJson();
    final remote = await api.fetchProgress(s);
    if (remote == null) {
      await api.createProgress(s, _stamped(local));
      return true;
    }
    final theirs = remote.data;
    if (_adopt) {
      // A first sync after logging in. When only one side has progress, or
      // both hold the same, there's nothing to ask.
      if (_isEmpty(local)) {
        await _keepAndSend(s, remote, local, theirs);
        return true;
      }
      if (!_isEmpty(theirs) && !sameProgress(_strip(local), _strip(theirs))) {
        _choice = ProgressChoice(device: local, account: theirs);
        notifyListeners();
        return false;
      }
      await _keepAndSend(s, remote, local, mergeProgress({...local, 'ep': theirs['ep'] ?? 0}, theirs));
      return true;
    }
    await _keepAndSend(s, remote, local, mergeProgress(local, theirs));
    return true;
  }

  /// Settles the choice after logging in. The copy that is replaced is kept on
  /// this device first (see [replacedCopy]), so the choice can be undone.
  Future<void> choose(ProgressPick pick) async {
    final c = _choice;
    final s = _session;
    if (c == null || s == null) return;
    final prefs = _prefs ?? await SharedPreferences.getInstance();
    final replaced = switch (pick) {
      ProgressPick.keepDevice => ('account', c.account),
      ProgressPick.useAccount || ProgressPick.combine => ('device', c.device),
    };
    await prefs.setString(
        backupKey,
        jsonEncode({
          'from': replaced.$1,
          'at': _clock().toUtc().toIso8601String(),
          'data': replaced.$2,
        }));
    final ep = math.max(_int(c.device['ep']), _int(c.account['ep']));
    switch (pick) {
      case ProgressPick.keepDevice:
        // A higher epoch makes this copy replace the account's whole.
        await progress.applySynced({...c.device, 'ep': ep + 1});
      case ProgressPick.useAccount:
        await progress.applySynced({...c.account, 'ep': ep});
      case ProgressPick.combine:
        await progress.applySynced(mergeProgress({...c.device, 'ep': ep}, {...c.account, 'ep': ep}));
    }
    _choice = null;
    _adopt = false;
    await _persist();
    notifyListeners();
    await syncNow();
  }

  /// The copy the last choice replaced, if one is kept: where it was
  /// ("device" or "account"), when, and the progress itself.
  ({String from, DateTime at, Map<String, dynamic> data})? replacedCopy() {
    final raw = _prefs?.getString(backupKey);
    if (raw == null) return null;
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      return (
        from: j['from'] as String,
        at: DateTime.parse(j['at'] as String),
        data: Map<String, dynamic>.from(j['data'] as Map),
      );
    } catch (_) {
      return null;
    }
  }

  /// Brings back the copy the last choice replaced. It then replaces the
  /// current progress here and in the account (the current one is kept as
  /// the new backup, so this can be undone too).
  Future<bool> restoreReplaced() async {
    final b = replacedCopy();
    if (b == null) return false;
    final current = progress.toJson();
    await _prefs?.setString(
        backupKey,
        jsonEncode({'from': 'device', 'at': _clock().toUtc().toIso8601String(), 'data': current}));
    await progress.applySynced({...b.data, 'ep': math.max(_int(current['ep']), _int(b.data['ep'])) + 1});
    await progress.save();
    await syncNow();
    return true;
  }

  static int _int(Object? v) => v is num ? v.toInt() : 0;

  /// Without who-saved-it, which differs between copies of the same progress.
  static Map<String, dynamic> _strip(Map<String, dynamic> j) => {...j}..remove('by');

  /// Notes which app saved this copy, for the choice screen on other devices.
  Map<String, dynamic> _stamped(Map<String, dynamic> j) => {
        ...j,
        'by': {'app': appPlatform, 'v': appVersion, 't': _clock().toUtc().toIso8601String()},
      };

  Future<void> _keepAndSend(Session s, RemoteProgress remote, Map<String, dynamic> local,
      Map<String, dynamic> merged) async {
    if (!sameProgress(_strip(merged), _strip(local))) {
      // Only overwrite this device if nothing changed while we were away.
      if (!sameProgress(progress.toJson(), local)) {
        _again = true;
        throw ApiException(ApiError.conflict, 'Changed while syncing.');
      }
      await progress.applySynced(merged);
    }
    if (!sameProgress(_strip(merged), _strip(remote.data))) {
      await api.updateProgress(s, remote, _stamped(merged));
    }
  }

  /// A device that never got past the welcome screen has nothing to add.
  bool _isEmpty(Map<String, dynamic> j) =>
      j['onboarded'] != true &&
      ((j['lessons'] as Map?)?.isEmpty ?? true) &&
      ((j['games'] as List?)?.isEmpty ?? true) &&
      ((j['cards'] as Map?)?.isEmpty ?? true);

  void _setState(SyncState s) {
    if (_state == s) return;
    _state = s;
    notifyListeners();
  }

  @override
  void dispose() {
    _debounceTimer?.cancel();
    _intervalTimer?.cancel();
    if (progress.onSaved == _onSaved) progress.onSaved = null;
    super.dispose();
  }
}
