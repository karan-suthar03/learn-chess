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

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

  Session? get session => _session;
  String? get email => _session?.email;
  bool get signedIn => _session != null;
  SyncState get state => _state;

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
    if (_session == null) return;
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
    if (_session == null) return Future.value();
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
          await _exchange(s);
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

  Future<void> _exchange(Session s) async {
    final local = progress.toJson();
    final remote = await api.fetchProgress(s);
    if (remote == null) {
      await api.createProgress(s, local);
      return;
    }
    var theirs = remote.data;
    if (_adopt) {
      // A first sync after logging in: add whatever this device has to the
      // account, even if the account was started over since.
      final ours = {...local, 'ep': theirs['ep'] ?? 0};
      final merged = _isEmpty(local) ? theirs : mergeProgress(ours, theirs);
      await _keepAndSend(s, remote, local, merged);
      return;
    }
    await _keepAndSend(s, remote, local, mergeProgress(local, theirs));
  }

  Future<void> _keepAndSend(Session s, RemoteProgress remote, Map<String, dynamic> local,
      Map<String, dynamic> merged) async {
    if (!sameProgress(merged, local)) {
      // Only overwrite this device if nothing changed while we were away.
      if (!sameProgress(progress.toJson(), local)) {
        _again = true;
        throw ApiException(ApiError.conflict, 'Changed while syncing.');
      }
      await progress.applySynced(merged);
    }
    if (!sameProgress(merged, remote.data)) {
      await api.updateProgress(s, remote, merged);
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
