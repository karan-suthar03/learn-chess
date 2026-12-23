// Playing people on Learn Chess: quick games, challenges to friends (by
// username or link, live or daily), friends, games in progress and finished,
// ratings and a leaderboard. Lichess is one more door from here.
//
// Needs the app's server (SYNC_URL) and a Learn Chess account. Without them
// the page says why and still offers Lichess.

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/app_scope.dart';
import '../app/theme.dart';
import '../board/chess_board.dart';
import '../chess/position.dart';
import '../lichess/lichess_screen.dart';
import '../screens/account_screen.dart';
import '../screens/review_screen.dart';
import '../sync/api.dart' show syncUrl;
import '../sync/sync_service.dart';
import '../ui/widgets.dart';
import 'game_screen.dart';
import 'leaderboard_screen.dart';
import 'live_game.dart';
import 'online_api.dart';
import 'online_local.dart';
import 'realtime.dart';
import 'server_game.dart';

/// A live time control on offer.
class OnlinePreset {
  const OnlinePreset(this.minutes, this.increment, this.words);
  final int minutes;
  final int increment;
  final String words;

  int get initialMs => minutes * 60000;
  int get incrementMs => increment * 1000;
  String get label => '$minutes + $increment';
}

const onlinePresets = [
  OnlinePreset(5, 3, '5 minutes, plus 3 seconds a move'),
  OnlinePreset(10, 0, '10 minutes each'),
  OnlinePreset(10, 5, '10 minutes, plus 5 seconds a move'),
  OnlinePreset(15, 10, '15 minutes, plus 10 seconds a move'),
];

/// 10 + 5: time to think, and not too long.
const defaultPreset = OnlinePreset(10, 5, '10 minutes, plus 5 seconds a move');

/// What a challenge form sends.
class ChallengeSpec {
  const ChallengeSpec({this.to, this.preset = defaultPreset, this.days = 0, this.color = 'random', this.rated = false});
  final String? to;
  final OnlinePreset preset;

  /// Days a move, or 0 for a live game.
  final int days;
  final String color;
  final bool rated;
}

String _ago(DateTime t, DateTime now) {
  final d = now.difference(t);
  if (d.inMinutes < 2) return 'just now';
  if (d.inHours < 1) return '${d.inMinutes} min ago';
  if (d.inDays < 1) return '${d.inHours} h ago';
  return '${d.inDays} d ago';
}

class OnlineScreen extends StatefulWidget {
  const OnlineScreen({
    super.key,
    this.api,
    this.realtime,
    this.userId,
    this.openChallenge,
    this.gameScreen,
    this.lichessScreen,
    this.seekEvery = const Duration(seconds: 10),
    this.seekPatience = const Duration(seconds: 45),
  });

  /// The server client; made from the account (and SYNC_URL) when not given.
  final OnlineApi? api;
  final Realtime? realtime;

  /// The account, when [api] is given (tests).
  final String? userId;

  /// A challenge to show (from a link).
  final String? openChallenge;

  /// Builds the screen for a game (the shared online game screen by default).
  final Widget Function(LiveGame game)? gameScreen;
  final Widget Function()? lichessScreen;

  /// How often a seek is sent again to keep it alive.
  final Duration seekEvery;

  /// After this long with no match, a gentle note offers other things to do.
  final Duration seekPatience;

  @override
  State<OnlineScreen> createState() => _OnlineScreenState();
}

enum _Phase { loading, error, pickName, ready }

class _OnlineScreenState extends State<OnlineScreen> {
  SyncService? _sync;
  OnlineApi? _api;
  Realtime? _rt;
  bool _ownApi = false;
  String? _userId;

  _Phase _phase = _Phase.loading;
  String? _loadError;
  OnlinePlayer? _me;
  String? _notice;

  List<OnlineGameData> _active = [];
  List<OnlineGameData> _finished = [];
  bool _finishedMore = false;
  bool _finishedLoading = false;
  List<OnlineChallenge> _challenges = [];
  List<OnlineFriend> _friends = [];
  OnlineChallenge? _linked;

  // Quick game.
  OnlinePreset _seekPreset = defaultPreset;
  bool _seekRated = false;
  bool _seeking = false;
  bool _seekNote = false;
  Timer? _seekTimer;
  Timer? _patience;

  // Username.
  final _name = TextEditingController();
  String? _nameError;
  bool _busy = false;

  final _code = TextEditingController();
  final _friendName = TextEditingController();

  final List<RealtimeWatch> _watches = [];
  Timer? _ping;
  String? _openGameId;
  bool _disposed = false;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (widget.api != null) {
      _api = widget.api;
      _userId = widget.userId;
      _rt = widget.realtime;
      _begin();
      return;
    }
    final sync = AppScope.read(context).sync;
    _sync = sync;
    sync?.addListener(_syncChanged);
    _syncChanged();
  }

  /// The account changed (logged in or out).
  void _syncChanged() {
    final sync = _sync;
    if (sync == null) return;
    final s = sync.session;
    if (s == null) {
      if (_api != null) _stop();
      _set(() {});
      return;
    }
    if (_api != null && _userId == s.userId) return;
    _stop();
    _api = OnlineApi(syncUrl, token: () => _sync?.session?.token);
    _rt = Realtime.http(syncUrl, token: () => _sync?.session?.token);
    _ownApi = true;
    _userId = s.userId;
    _begin();
  }

  @override
  void dispose() {
    _disposed = true;
    _sync?.removeListener(_syncChanged);
    _stop();
    _name.dispose();
    _code.dispose();
    _friendName.dispose();
    super.dispose();
  }

  void _stop() {
    if (_seeking) unawaited(_api?.cancelSeek().catchError((_) {}));
    _seekTimer?.cancel();
    _patience?.cancel();
    _seeking = false;
    for (final w in _watches) {
      w.cancel();
    }
    _watches.clear();
    _ping?.cancel();
    if (_ownApi) {
      _rt?.dispose();
      _api?.close();
    }
    _api = null;
    _rt = null;
    _ownApi = false;
    _userId = null;
    _me = null;
    _phase = _Phase.loading;
  }

  void _set(VoidCallback f) {
    if (!_disposed && mounted) setState(f);
  }

  bool get _serverKnown => widget.api != null || _sync != null;
  bool get _loggedIn => widget.api != null ? widget.userId != null : (_sync?.signedIn ?? false);

  // ---- Loading -------------------------------------------------------------

  Future<void> _begin() async {
    final api = _api;
    if (api == null) return;
    _set(() {
      _phase = _Phase.loading;
      _loadError = null;
    });
    try {
      final me = await api.me();
      if (api != _api) return;
      if (me == null) {
        _set(() => _phase = _Phase.pickName);
        return;
      }
      _ready(me);
    } on ApiException catch (e) {
      if (api != _api) return;
      _set(() {
        _phase = _Phase.error;
        _loadError = e.message;
      });
    }
  }

  void _ready(OnlinePlayer me) {
    _set(() {
      _me = me;
      _phase = _Phase.ready;
    });
    _listen();
    _ping?.cancel();
    _ping = Timer.periodic(const Duration(seconds: 20), (_) => _api?.ping().catchError((_) {}));
    unawaited(_loadActive());
    unawaited(_loadFinished());
    unawaited(_loadChallenges());
    unawaited(_loadFriends());
    final c = widget.openChallenge;
    if (c != null) unawaited(_openLinked(c, fromLink: true));
  }

  void _listen() {
    final rt = _rt;
    if (rt == null) return;
    _watches.add(rt.watch(topicWithExpand('games', 'white,black'),
        onEvent: _onGameEvent, poll: _loadActive, livePollEvery: const Duration(minutes: 1)));
    _watches.add(rt.watch(topicWithExpand('challenges', 'from,to'),
        onEvent: _onChallengeEvent, poll: _loadChallenges, livePollEvery: const Duration(minutes: 1)));
    _watches.add(rt.watch(topicWithExpand('friends', 'a,b'),
        onEvent: (_) => _loadFriends(), poll: _loadFriends, livePollEvery: const Duration(minutes: 2)));
  }

  Future<void> _loadActive() async {
    final api = _api;
    if (api == null || _me == null) return;
    try {
      final list = await api.games(status: 'active');
      _set(() => _active = list);
    } on ApiException {
      // Shown as it was; the next read may work.
    }
  }

  Future<void> _loadFinished({bool more = false}) async {
    final api = _api;
    if (api == null || _me == null || _finishedLoading) return;
    _set(() => _finishedLoading = true);
    try {
      final before = more && _finished.isNotEmpty ? _finished.last.startedAt : null;
      final list = await api.games(status: 'finished', before: before);
      _set(() {
        _finished = more ? [..._finished, ...list] : list;
        _finishedMore = list.length >= 30;
      });
    } on ApiException catch (e) {
      if (more) _set(() => _notice = e.message);
    } finally {
      _set(() => _finishedLoading = false);
    }
  }

  Future<void> _loadChallenges() async {
    final api = _api;
    if (api == null || _me == null) return;
    try {
      final list = await api.openChallenges();
      _set(() => _challenges = list.where((c) => c.expiresAt == 0 || c.expiresAt > api.serverNowMs).toList());
    } on ApiException {
      // Kept as they were.
    }
  }

  Future<void> _loadFriends() async {
    final api = _api;
    if (api == null || _me == null) return;
    try {
      final list = await api.friends();
      _set(() => _friends = list);
    } on ApiException {
      // Kept as they were.
    }
  }

  // ---- Realtime --------------------------------------------------------------

  void _onGameEvent(RealtimeEvent e) {
    if (e.action == 'delete') {
      _set(() {
        _active.removeWhere((g) => g.id == e.record['id']);
        _finished.removeWhere((g) => g.id == e.record['id']);
      });
      return;
    }
    final g = OnlineGameData.fromJson(e.record);
    final mine = g.sideOf(_userId ?? '');
    if (mine == null) return;
    final withTurn = OnlineGameData.fromJson({...e.record, 'myTurn': g.active && g.toMove == mine});
    _set(() {
      _active.removeWhere((x) => x.id == g.id);
      if (g.active) {
        _active.insert(0, withTurn);
      } else if (!_finished.any((x) => x.id == g.id)) {
        _finished.insert(0, withTurn);
      } else {
        _finished = [for (final x in _finished) x.id == g.id ? withTurn : x];
      }
    });
    // A new live game for us: someone took our seek or our challenge.
    if (e.action == 'create' && g.active && !g.daily && _openGameId == null) {
      unawaited(_openGame(withTurn));
    }
  }

  void _onChallengeEvent(RealtimeEvent e) {
    final c = OnlineChallenge.fromJson(e.record);
    final old = _challenges.where((x) => x.id == c.id).firstOrNull;
    _set(() {
      _challenges.removeWhere((x) => x.id == c.id);
      if (c.open && e.action != 'delete') {
        _challenges.insert(0, _withPlayers(c, old));
      }
    });
    if (c.fromUser != _userId || old == null) return;
    final who = old.to?.username ?? 'They';
    switch (c.status) {
      case 'declined':
        _set(() => _notice = '$who said no this time. You can ask someone else, or find a game.');
      case 'accepted':
        if (c.daily) {
          _set(() => _notice = '${c.to?.username ?? old.to?.username ?? 'Someone'} took your daily game. It\'s in your games.');
          unawaited(_loadActive());
        } else if (c.game.isNotEmpty && _openGameId == null) {
          unawaited(_openGameById(c.game));
        }
    }
  }

  OnlineChallenge _withPlayers(OnlineChallenge c, OnlineChallenge? old) {
    if (old == null || (c.from != null && (c.to != null || c.toId.isEmpty))) return c;
    return OnlineChallenge(
      id: c.id,
      fromId: c.fromId,
      toId: c.toId,
      fromUser: c.fromUser,
      toUser: c.toUser,
      from: c.from ?? old.from,
      to: c.to ?? old.to,
      initialMs: c.initialMs,
      incrementMs: c.incrementMs,
      daysPerMove: c.daysPerMove,
      rated: c.rated,
      color: c.color,
      status: c.status,
      game: c.game,
      rematchOf: c.rematchOf,
      expiresAt: c.expiresAt,
    );
  }

  // ---- Games -----------------------------------------------------------------

  Future<void> _openGameById(String id) async {
    final api = _api;
    if (api == null) return;
    try {
      await _openGame(await api.game(id));
    } on ApiException catch (e) {
      _set(() => _notice = e.message);
    }
  }

  Future<void> _openGame(OnlineGameData g) async {
    final api = _api, user = _userId;
    if (api == null || user == null || _openGameId != null || !mounted) return;
    if (_seeking) _stopSeek(tellServer: false);
    _set(() {
      _openGameId = g.id;
      _notice = null;
    });
    final game = ServerGame(api: api, realtime: _rt, id: g.id, myUserId: user, initial: g);
    final builder = widget.gameScreen ?? (LiveGame x) => OnlineGameScreen(game: x);
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => builder(game)));
    game.close();
    _set(() => _openGameId = null);
    if (_disposed) return;
    unawaited(_loadActive());
    unawaited(_loadFinished());
    unawaited(_loadChallenges());
    unawaited(_refreshMe());
  }

  Future<void> _refreshMe() async {
    try {
      final me = await _api?.me();
      if (me != null) _set(() => _me = me);
    } on ApiException {
      // Kept as it was.
    }
  }

  void _review(OnlineGameData g) {
    final user = _userId;
    final side = g.sideOf(user ?? '');
    if (side == null) return;
    final moves = <Move>[];
    var pos = Position.initial();
    for (final u in g.moves) {
      try {
        final m = Move.parseUci(u);
        if (!pos.isLegal(m)) break;
        moves.add(m);
        pos = pos.play(m);
      } catch (_) {
        break;
      }
    }
    final opp = g.player(side == 'white' ? 'black' : 'white')?.username ?? 'Opponent';
    final score = g.result == '1/2-1/2' ? 0.5 : (g.result == (side == 'white' ? '1-0' : '0-1') ? 1.0 : 0.0);
    final key = 'Learn Chess:${g.id}';
    final save = !OnlineLocal.instance.wasReviewed(key);
    unawaited(OnlineLocal.instance.markReviewed(key));
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => ReviewScreen(
        startFen: startFen,
        moves: moves,
        learner: side == 'white' ? Side.white : Side.black,
        opponentName: opp,
        result: score,
        savePuzzles: save,
      ),
    ));
  }

  // ---- Quick game --------------------------------------------------------------

  Future<void> _startSeek() async {
    final api = _api;
    if (api == null || _seeking) return;
    _set(() {
      _seeking = true;
      _seekNote = false;
      _notice = null;
    });
    _patience?.cancel();
    _patience = Timer(widget.seekPatience, () => _set(() => _seekNote = true));
    _seekTimer?.cancel();
    _seekTimer = Timer.periodic(widget.seekEvery, (_) => _sendSeek());
    await _sendSeek();
  }

  Future<void> _sendSeek() async {
    final api = _api;
    if (api == null || !_seeking) return;
    try {
      final r = await api.seek(
          initialMs: _seekPreset.initialMs, incrementMs: _seekPreset.incrementMs, rated: _seekRated);
      if (!_seeking) return;
      if (r.status == 'matched' && r.game != null) {
        await _openGame(r.game!);
      }
    } on ApiException catch (e) {
      if (e.kind == ApiError.offline) return; // keep trying
      _stopSeek(tellServer: false);
      _set(() => _notice = e.message);
    }
  }

  void _stopSeek({bool tellServer = true}) {
    _seekTimer?.cancel();
    _patience?.cancel();
    if (tellServer) unawaited(_api?.cancelSeek().catchError((_) {}));
    _set(() {
      _seeking = false;
      _seekNote = false;
    });
  }

  // ---- Challenges ----------------------------------------------------------------

  Future<OnlineChallenge?> _sendChallenge(ChallengeSpec s) async {
    final api = _api;
    if (api == null) return null;
    final to = s.to?.trim();
    if (to != null && to.isNotEmpty && to.toLowerCase() == _me?.username.toLowerCase()) {
      _set(() => _notice = 'That\'s you! Type the username of someone else.');
      return null;
    }
    try {
      final c = await api.challenge(
        to: to,
        initialMs: s.days > 0 ? 0 : s.preset.initialMs,
        incrementMs: s.days > 0 ? 0 : s.preset.incrementMs,
        daysPerMove: s.days,
        rated: s.rated,
        color: s.color,
      );
      _set(() {
        _challenges.removeWhere((x) => x.id == c.id);
        _challenges.insert(0, c);
        _notice = null;
      });
      return c;
    } on ApiException catch (e) {
      _set(() => _notice = e.message);
      return null;
    }
  }

  Future<void> _accept(OnlineChallenge c) async {
    final api = _api;
    if (api == null) return;
    try {
      final g = await api.acceptChallenge(c.id);
      _set(() {
        _challenges.removeWhere((x) => x.id == c.id);
        if (_linked?.id == c.id) _linked = null;
      });
      if (g.daily) {
        _set(() => _notice = 'The daily game has started. It\'s in your games below.');
        unawaited(_loadActive());
        await _openGame(g);
      } else {
        await _openGame(g);
      }
    } on ApiException catch (e) {
      _set(() => _notice = e.message);
      unawaited(_loadChallenges());
    }
  }

  Future<void> _decline(OnlineChallenge c) async {
    _set(() => _challenges.removeWhere((x) => x.id == c.id));
    try {
      await _api?.declineChallenge(c.id);
    } on ApiException {
      // It may have ended already.
    }
  }

  Future<void> _cancel(OnlineChallenge c) async {
    _set(() => _challenges.removeWhere((x) => x.id == c.id));
    try {
      await _api?.cancelChallenge(c.id);
    } on ApiException {
      // It may have ended already.
    }
  }

  /// Shows a challenge from a code or a link.
  Future<void> _openLinked(String id, {bool fromLink = false}) async {
    final api = _api;
    if (api == null) return;
    try {
      final c = await api.getChallenge(id);
      if (fromLink) unawaited(OnlineLocal.instance.challengeHandled(id));
      if (c.fromUser == _userId) {
        _set(() => _notice = c.open
            ? 'That\'s your own challenge. Send the link to a friend and wait here for them.'
            : 'That challenge of yours isn\'t open any more.');
        return;
      }
      if (!c.open || (c.expiresAt > 0 && c.expiresAt <= api.serverNowMs)) {
        _set(() => _notice = 'That challenge isn\'t open any more. You can send one back from here.');
        return;
      }
      if (c.toId.isNotEmpty && c.toUser != _userId) {
        _set(() => _notice = 'That challenge was sent to someone else.');
        return;
      }
      _set(() {
        _linked = c;
        _notice = null;
        _code.clear();
      });
    } on ApiException catch (e) {
      if (fromLink && e.status == 404) unawaited(OnlineLocal.instance.challengeHandled(id));
      _set(() => _notice = e.status == 404 ? 'There\'s no challenge with that code. Check it and try again.' : e.message);
    }
  }

  void _enterCode() {
    final code = readChallengeCode(_code.text);
    if (code == null) {
      _set(() => _notice = 'Paste the link your friend sent, or type its code.');
      return;
    }
    FocusScope.of(context).unfocus();
    unawaited(_openLinked(code));
  }

  // ---- Friends -----------------------------------------------------------------------

  Future<void> _addFriend() async {
    final api = _api;
    final name = _friendName.text.trim();
    if (api == null) return;
    if (!usernamePattern.hasMatch(name)) {
      _set(() => _notice = 'Type your friend\'s Learn Chess username.');
      return;
    }
    if (name.toLowerCase() == _me?.username.toLowerCase()) {
      _set(() => _notice = 'That\'s you! Type a friend\'s username.');
      return;
    }
    try {
      final f = await api.addFriend(name);
      _set(() {
        _friends.removeWhere((x) => x.id == f.id);
        _friends.add(f);
        _friendName.clear();
        _notice = f.accepted ? 'You and $name are friends now.' : 'Asked $name. Once they say yes, they show up here.';
      });
    } on ApiException catch (e) {
      _set(() => _notice = e.message);
    }
  }

  Future<void> _acceptFriend(OnlineFriend f) async {
    try {
      final n = await _api!.acceptFriend(f.id);
      _set(() => _friends = [for (final x in _friends) x.id == f.id ? n : x]);
    } on ApiException catch (e) {
      _set(() => _notice = e.message);
    }
  }

  Future<void> _removeFriend(OnlineFriend f) async {
    _set(() => _friends.removeWhere((x) => x.id == f.id));
    try {
      await _api?.removeFriend(f.id);
    } on ApiException {
      unawaited(_loadFriends());
    }
  }

  Future<void> _challengeFriend(String username) async {
    final spec = await showModalBottomSheet<ChallengeSpec>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: context.palette.surface,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.xl + MediaQuery.viewInsetsOf(ctx).bottom),
          child: Readable(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('Challenge $username', style: ctx.text.headlineSmall),
                  const SizedBox(height: Gap.l),
                  ChallengeForm(
                    fixedName: username,
                    onSend: (s) async => Navigator.pop(ctx, s),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    if (spec != null) await _sendChallenge(spec);
  }

  // ---- Username ----------------------------------------------------------------------

  Future<void> _saveName() async {
    final api = _api;
    final name = _name.text.trim();
    if (api == null) return;
    if (!usernamePattern.hasMatch(name)) {
      _set(() => _nameError = 'A username has 3 to 20 letters, digits, _ or -.');
      return;
    }
    _set(() {
      _busy = true;
      _nameError = null;
    });
    try {
      final me = await api.setUsername(name);
      _ready(me);
    } on ApiException catch (e) {
      _set(() => _nameError = e.message);
    } finally {
      _set(() => _busy = false);
    }
  }

  Future<void> _rename() async {
    final c = TextEditingController(text: _me?.username);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: ctx.palette.surface,
        title: Text('Change your username', style: ctx.text.headlineSmall),
        content: TextField(
          controller: c,
          autofocus: true,
          autocorrect: false,
          decoration: const InputDecoration(labelText: 'Username', helperText: '3 to 20 letters, digits, _ or -'),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, c.text), child: const Text('Save')),
        ],
      ),
    );
    c.dispose();
    if (name == null || name.trim() == _me?.username) return;
    if (!usernamePattern.hasMatch(name.trim())) {
      _set(() => _notice = 'A username has 3 to 20 letters, digits, _ or -.');
      return;
    }
    try {
      final me = await _api!.setUsername(name);
      _set(() {
        _me = me;
        _notice = 'Your username is now ${me.username}.';
      });
    } on ApiException catch (e) {
      _set(() => _notice = e.message);
    }
  }

  // ---- Building ------------------------------------------------------------------------

  void _openLichess() {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => widget.lichessScreen?.call() ?? const LichessScreen(),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Scaffold(
      backgroundColor: p.paper,
      appBar: AppBar(title: Text('Play people', style: context.text.titleLarge)),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(Gap.xl),
          children: [
            Readable(
              maxWidth: 640,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: _body(context),
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _body(BuildContext context) {
    if (!_serverKnown) return _noServer(context);
    if (!_loggedIn) return _loggedOut(context);
    switch (_phase) {
      case _Phase.loading:
        return const [Padding(padding: EdgeInsets.all(Gap.huge), child: Center(child: CircularProgressIndicator()))];
      case _Phase.error:
        return [
          CoachSays('We couldn\'t reach the server.', secondary: _loadError),
          const SizedBox(height: Gap.xl),
          BigButton(key: const Key('online-retry'), label: 'Try again', onPressed: _begin),
          const SizedBox(height: Gap.xxl),
          _lichessCard(context),
        ];
      case _Phase.pickName:
        return _pickName(context);
      case _Phase.ready:
        return _main(context);
    }
  }

  List<Widget> _noServer(BuildContext context) => [
        const CoachSays(
          'Playing people on Learn Chess needs the app\'s server.',
          secondary: 'This copy of the app runs on its own, without an account server, so games against '
              'other Learn Chess players aren\'t here. You can still play people on Lichess.',
        ),
        const SizedBox(height: Gap.xl),
        _lichessCard(context),
      ];

  List<Widget> _loggedOut(BuildContext context) => [
        const CoachSays(
          'Log in to play people on Learn Chess.',
          secondary: 'Games, friends and ratings belong to your account, so you can play on the web and '
              'on your phone. Your lessons and progress come with you too.',
        ),
        const SizedBox(height: Gap.xl),
        BigButton(
          key: const Key('online-log-in'),
          label: 'Log in or create an account',
          icon: Icons.person_rounded,
          onPressed: () async {
            await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => const AccountScreen()));
            _set(() {});
          },
        ),
        const SizedBox(height: Gap.xxl),
        _lichessCard(context),
      ];

  List<Widget> _pickName(BuildContext context) {
    final p = context.palette;
    return [
      const CoachSays(
        'Pick a name for online games.',
        secondary: 'Other players see this name. Friends can find you by it, so keep it friendly. '
            'You can change it later.',
      ),
      const SizedBox(height: Gap.xl),
      TextField(
        key: const Key('online-username'),
        controller: _name,
        enabled: !_busy,
        autocorrect: false,
        enableSuggestions: false,
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => _saveName(),
        decoration: const InputDecoration(labelText: 'Username', helperText: '3 to 20 letters, digits, _ or -'),
      ),
      AnimatedSize(
        duration: Motion.fast,
        child: _nameError == null
            ? const SizedBox(height: Gap.l, width: double.infinity)
            : Padding(
                padding: const EdgeInsets.symmetric(vertical: Gap.m),
                child: Text(_nameError!,
                    key: const Key('online-username-error'), style: context.text.bodyMedium!.copyWith(color: p.clay)),
              ),
      ),
      BigButton(
        key: const Key('online-username-save'),
        label: _busy ? 'Saving' : 'Save username',
        onPressed: _busy ? null : _saveName,
      ),
    ];
  }

  Widget _noticeBox(BuildContext context) {
    final p = context.palette;
    return AnimatedSize(
      duration: Motion.fast,
      child: _notice == null
          ? const SizedBox(width: double.infinity)
          : Padding(
              padding: const EdgeInsets.only(bottom: Gap.l),
              child: Panel(
                color: p.amberSoft,
                borderColor: p.amberSoft,
                padding: const EdgeInsets.fromLTRB(Gap.l, Gap.m, Gap.s, Gap.m),
                child: Row(
                  children: [
                    Expanded(child: Text(_notice!, key: const Key('online-notice'), style: context.text.bodyMedium)),
                    IconButton(
                      tooltip: 'Close',
                      icon: Icon(Icons.close_rounded, color: p.inkSoft),
                      onPressed: () => _set(() => _notice = null),
                    ),
                  ],
                ),
              ),
            ),
    );
  }

  List<Widget> _main(BuildContext context) {
    final me = _me!;
    final user = _userId ?? '';
    final yourTurn = _active.where((g) => g.daily && (g.myTurn ?? false)).toList();
    final playing = _active.where((g) => !yourTurn.contains(g)).toList();
    final incoming = _challenges.where((c) => c.fromUser != user && c.open).toList();
    final outgoing = _challenges.where((c) => c.fromUser == user && c.open).toList();
    return [
      _header(context, me),
      const SizedBox(height: Gap.xl),
      _noticeBox(context),
      if (_linked != null) ...[
        _sectionTitle(context, 'A friend sent you a game'),
        _incomingCard(context, _linked!, linked: true),
        const SizedBox(height: Gap.xl),
      ],
      if (yourTurn.isNotEmpty) ...[
        _sectionTitle(context, 'Your turn'),
        for (final g in yourTurn) _gameCard(context, g, yourTurn: true),
        const SizedBox(height: Gap.l),
      ],
      if (playing.isNotEmpty) ...[
        _sectionTitle(context, 'Games in progress'),
        for (final g in playing) _gameCard(context, g),
        const SizedBox(height: Gap.l),
      ],
      if (incoming.isNotEmpty) ...[
        _sectionTitle(context, 'Someone wants to play'),
        for (final c in incoming)
          Padding(padding: const EdgeInsets.only(bottom: Gap.m), child: _incomingCard(context, c)),
        const SizedBox(height: Gap.l),
      ],
      if (outgoing.isNotEmpty) ...[
        _sectionTitle(context, 'Your challenges'),
        for (final c in outgoing)
          Padding(padding: const EdgeInsets.only(bottom: Gap.m), child: _outgoingCard(context, c)),
        const SizedBox(height: Gap.l),
      ],
      _quickGame(context),
      const SizedBox(height: Gap.xl),
      _playFriend(context),
      const SizedBox(height: Gap.xl),
      _friendsPanel(context),
      const SizedBox(height: Gap.xl),
      _ratings(context, me),
      const SizedBox(height: Gap.xxl),
      _history(context),
      const SizedBox(height: Gap.xxl),
      _lichessCard(context),
    ];
  }

  Widget _sectionTitle(BuildContext context, String text) => Padding(
        padding: const EdgeInsets.only(bottom: Gap.m),
        child: Text(text, style: context.text.titleMedium),
      );

  Widget _header(BuildContext context, OnlinePlayer me) {
    final p = context.palette;
    return Panel(
      child: Row(
        children: [
          CircleAvatar(backgroundColor: p.mossSoft, child: Icon(Icons.person_rounded, color: p.moss)),
          const SizedBox(width: Gap.m),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(me.username, key: const Key('online-me'), style: context.text.titleMedium),
                Text('Playing on Learn Chess', style: context.text.bodySmall),
              ],
            ),
          ),
          TextButton(onPressed: _rename, child: const Text('Change')),
        ],
      ),
    );
  }

  String _opponentOf(OnlineGameData g) {
    final side = g.sideOf(_userId ?? '');
    return g.player(side == 'white' ? 'black' : 'white')?.username ?? 'Opponent';
  }

  Widget _gameCard(BuildContext context, OnlineGameData g, {bool yourTurn = false}) {
    final p = context.palette;
    final api = _api!;
    final tc = onlineTimeControl(initialMs: g.initialMs, incrementMs: g.incrementMs, daysPerMove: g.daysPerMove);
    String line;
    if (g.daily) {
      final left = Duration(milliseconds: (g.deadlineAt - api.serverNowMs).clamp(0, 1 << 52));
      line = (g.myTurn ?? false) ? 'Your move · ${deadlineText(left)}' : 'Waiting for their move · $tc';
    } else {
      line = (g.myTurn ?? false) ? 'It\'s your move · $tc' : 'Their move · $tc';
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: Gap.m),
      child: Panel(
        key: Key('online-game-${g.id}'),
        borderColor: yourTurn || (g.myTurn ?? false) ? p.moss : null,
        onTap: _openGameId == null ? () => _openGame(g) : null,
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Against ${_opponentOf(g)}', style: context.text.titleMedium),
                  const SizedBox(height: 2),
                  Text(line, style: context.text.bodySmall),
                ],
              ),
            ),
            Text(yourTurn || (g.myTurn ?? false) ? 'Play' : 'Open',
                style: context.text.labelLarge!.copyWith(color: p.moss)),
            Icon(Icons.chevron_right_rounded, color: p.inkFaint),
          ],
        ),
      ),
    );
  }

  String _challengeWords(OnlineChallenge c, {required bool mine}) {
    final tc = onlineTimeControl(initialMs: c.initialMs, incrementMs: c.incrementMs, daysPerMove: c.daysPerMove);
    final my = c.color == 'random' ? null : (mine ? c.color : (c.color == 'white' ? 'black' : 'white'));
    final colour = my == null ? 'colours picked at random' : 'you play ${my == 'white' ? 'White' : 'Black'}';
    return '$tc · ${c.rated ? 'rated' : 'casual'} · $colour';
  }

  Widget _incomingCard(BuildContext context, OnlineChallenge c, {bool linked = false}) {
    final who = c.from?.username ?? 'Someone';
    final rating = c.from?.rating(c.daily ? 'correspondence' : speedOf(c.initialMs, c.incrementMs));
    return Panel(
      key: Key('online-incoming-${c.id}'),
      borderColor: context.palette.moss.withValues(alpha: 0.5),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('$who${rating == null ? '' : ' (${rating.text})'} asks for a game.', style: context.text.titleMedium),
          const SizedBox(height: Gap.xs),
          Text(_challengeWords(c, mine: false), style: context.text.bodySmall),
          const SizedBox(height: Gap.m),
          Row(
            children: [
              Expanded(
                child: BigButton(
                  key: Key('online-accept-${c.id}'),
                  label: 'Accept',
                  onPressed: _openGameId == null ? () => _accept(c) : null,
                ),
              ),
              const SizedBox(width: Gap.m),
              Expanded(
                child: BigButton(
                  key: Key('online-decline-${c.id}'),
                  label: 'Not now',
                  outlined: true,
                  onPressed: linked && c.toId.isEmpty
                      ? () => _set(() => _linked = null)
                      : () {
                          if (linked) _set(() => _linked = null);
                          _decline(c);
                        },
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _outgoingCard(BuildContext context, OnlineChallenge c) {
    final p = context.palette;
    final link = challengeLink(c.id);
    return Panel(
      key: Key('online-outgoing-${c.id}'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.5, color: p.moss)),
              const SizedBox(width: Gap.m),
              Expanded(
                child: Text(
                  c.isLink ? 'Waiting for a friend to open your link…' : 'Waiting for ${c.to?.username ?? 'them'} to answer…',
                  style: context.text.bodyLarge,
                ),
              ),
            ],
          ),
          const SizedBox(height: Gap.xs),
          Text(_challengeWords(c, mine: true), style: context.text.bodySmall),
          if (c.isLink) ...[
            const SizedBox(height: Gap.m),
            Text('Send your friend this link, or tell them the code.', style: context.text.bodySmall),
            const SizedBox(height: Gap.s),
            Panel(
              color: p.paper,
              padding: const EdgeInsets.symmetric(horizontal: Gap.m, vertical: Gap.s),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SelectableText('Code: ${c.id}', key: Key('online-code-${c.id}'), style: context.text.titleMedium),
                  SelectableText(link, style: context.text.bodySmall),
                ],
              ),
            ),
            const SizedBox(height: Gap.s),
            BigButton(
              key: Key('online-copy-${c.id}'),
              label: 'Copy the link',
              icon: Icons.copy_rounded,
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: link));
                _set(() => _notice = 'Link copied. Send it to your friend.');
              },
            ),
          ],
          const SizedBox(height: Gap.s),
          TextButton(
            key: Key('online-cancel-${c.id}'),
            onPressed: () => _cancel(c),
            child: const Text('Cancel the challenge'),
          ),
        ],
      ),
    );
  }

  Widget _ratedSwitch(BuildContext context, bool value, ValueChanged<bool> onChanged, {bool enabled = true}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Gap.m),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Rated game', style: context.text.titleSmall!.copyWith(color: context.palette.ink)),
                Text(
                  value
                      ? 'The result changes your online rating.'
                      : 'Casual: the result doesn\'t change your rating. A relaxed way to start.',
                  style: context.text.bodySmall,
                ),
              ],
            ),
          ),
          const SizedBox(width: Gap.m),
          Switch(key: const Key('online-seek-rated'), value: value, onChanged: enabled ? onChanged : null),
        ],
      ),
    );
  }

  Widget _quickGame(BuildContext context) {
    final p = context.palette;
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Quick game', style: context.text.titleMedium),
          const SizedBox(height: Gap.xs),
          Text('We find someone near your level. Your coach can review the game with you afterwards.',
              style: context.text.bodySmall),
          const SizedBox(height: Gap.l),
          if (_seeking) ...[
            Row(
              children: [
                SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: p.moss)),
                const SizedBox(width: Gap.m),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Looking for an opponent…', key: const Key('online-seeking'), style: context.text.bodyLarge),
                      Text('${_seekPreset.words}, ${_seekRated ? 'rated' : 'casual'}.', style: context.text.bodySmall),
                    ],
                  ),
                ),
              ],
            ),
            if (_seekNote) ...[
              const SizedBox(height: Gap.l),
              Panel(
                key: const Key('online-seek-note'),
                color: p.mossSoft,
                borderColor: p.mossSoft,
                padding: const EdgeInsets.all(Gap.m),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Nobody is free at your level just now. You can keep waiting, or play one of the computer players instead.',
                      style: context.text.bodyMedium,
                    ),
                    const SizedBox(height: Gap.m),
                    Row(children: [
                      Expanded(
                        child: BigButton(
                          key: const Key('online-keep-waiting'),
                          label: 'Keep waiting',
                          outlined: true,
                          onPressed: () => _set(() => _seekNote = false),
                        ),
                      ),
                      const SizedBox(width: Gap.m),
                      Expanded(
                        child: BigButton(
                          key: const Key('online-play-computer'),
                          label: 'Play a computer',
                          onPressed: () {
                            _stopSeek();
                            Navigator.of(context).maybePop();
                          },
                        ),
                      ),
                    ]),
                  ],
                ),
              ),
            ],
            const SizedBox(height: Gap.l),
            BigButton(key: const Key('online-stop-seek'), label: 'Stop looking', outlined: true, onPressed: _stopSeek),
          ] else ...[
            Wrap(
              spacing: Gap.s,
              runSpacing: Gap.s,
              children: [
                for (final t in onlinePresets)
                  ChoiceChip(
                    key: Key('online-preset-${t.label}'),
                    label: Text(t.label),
                    selected: t.minutes == _seekPreset.minutes && t.increment == _seekPreset.increment,
                    onSelected: (_) => _set(() => _seekPreset = t),
                  ),
              ],
            ),
            const SizedBox(height: Gap.xs),
            Text(_seekPreset.words, style: context.text.bodySmall),
            _ratedSwitch(context, _seekRated, (v) => _set(() => _seekRated = v)),
            const SizedBox(height: Gap.s),
            BigButton(
              key: const Key('online-seek'),
              label: 'Find a game',
              onPressed: _openGameId == null ? _startSeek : null,
            ),
          ],
        ],
      ),
    );
  }

  Widget _playFriend(BuildContext context) {
    final p = context.palette;
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Play a friend', style: context.text.titleMedium),
          const SizedBox(height: Gap.xs),
          Text('Challenge someone by username, or leave the name empty to get a link to send.',
              style: context.text.bodySmall),
          const SizedBox(height: Gap.l),
          ChallengeForm(onSend: (s) async {
            await _sendChallenge(s);
          }),
          const SizedBox(height: Gap.l),
          Divider(color: p.line),
          const SizedBox(height: Gap.l),
          Text('Got a link or a code?', style: context.text.titleSmall!.copyWith(color: p.ink)),
          const SizedBox(height: Gap.s),
          Row(
            children: [
              Expanded(
                child: TextField(
                  key: const Key('online-code'),
                  controller: _code,
                  autocorrect: false,
                  enableSuggestions: false,
                  textInputAction: TextInputAction.go,
                  onSubmitted: (_) => _enterCode(),
                  decoration: const InputDecoration(labelText: 'Enter a code'),
                ),
              ),
              const SizedBox(width: Gap.m),
              BigButton(key: const Key('online-code-open'), label: 'Open', expand: false, onPressed: _enterCode),
            ],
          ),
        ],
      ),
    );
  }

  Widget _friendsPanel(BuildContext context) {
    final p = context.palette;
    final user = _userId ?? '';
    final now = _api!.serverNow;
    final friends = _friends.where((f) => f.accepted).toList()
      ..sort((a, b) {
        final ao = a.other(user)?.isOnline(now) ?? false, bo = b.other(user)?.isOnline(now) ?? false;
        if (ao != bo) return ao ? -1 : 1;
        return (a.other(user)?.username ?? '').toLowerCase().compareTo((b.other(user)?.username ?? '').toLowerCase());
      });
    final asking = _friends.where((f) => !f.accepted && f.requestedBy != user).toList();
    final asked = _friends.where((f) => !f.accepted && f.requestedBy == user).toList();
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Friends', style: context.text.titleMedium),
          const SizedBox(height: Gap.s),
          if (friends.isEmpty && asking.isEmpty && asked.isEmpty)
            Text('Add friends by their username to see when they\'re online and challenge them.',
                style: context.text.bodySmall),
          for (final f in asking)
            _friendRow(
              context,
              f,
              subtitle: 'Wants to be friends',
              actions: [
                TextButton(key: Key('online-friend-accept-${f.id}'), onPressed: () => _acceptFriend(f), child: const Text('Accept')),
                TextButton(onPressed: () => _removeFriend(f), child: const Text('Not now')),
              ],
            ),
          for (final f in friends)
            _friendRow(
              context,
              f,
              online: f.other(user)?.isOnline(now) ?? false,
              actions: [
                TextButton(
                  key: Key('online-friend-challenge-${f.id}'),
                  onPressed: () => _challengeFriend(f.other(user)?.username ?? ''),
                  child: const Text('Challenge'),
                ),
                IconButton(
                  tooltip: 'Remove friend',
                  icon: Icon(Icons.person_remove_outlined, color: p.inkFaint),
                  onPressed: () => _removeFriend(f),
                ),
              ],
            ),
          for (final f in asked)
            _friendRow(
              context,
              f,
              subtitle: 'Asked, waiting for a yes',
              actions: [TextButton(onPressed: () => _removeFriend(f), child: const Text('Cancel'))],
            ),
          const SizedBox(height: Gap.m),
          Row(
            children: [
              Expanded(
                child: TextField(
                  key: const Key('online-friend-name'),
                  controller: _friendName,
                  autocorrect: false,
                  enableSuggestions: false,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _addFriend(),
                  decoration: const InputDecoration(labelText: 'Add a friend by username'),
                ),
              ),
              const SizedBox(width: Gap.m),
              BigButton(key: const Key('online-friend-add'), label: 'Add', expand: false, onPressed: _addFriend),
            ],
          ),
        ],
      ),
    );
  }

  Widget _friendRow(BuildContext context, OnlineFriend f,
      {bool? online, String? subtitle, required List<Widget> actions}) {
    final p = context.palette;
    final them = f.other(_userId ?? '');
    return Padding(
      key: Key('online-friend-${f.id}'),
      padding: const EdgeInsets.symmetric(vertical: Gap.xs),
      child: Row(
        children: [
          Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(
              color: online == true ? p.moss : p.line,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: Gap.m),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(them?.username ?? 'A player', style: context.text.titleSmall!.copyWith(color: p.ink)),
                Text(subtitle ?? (online == true ? 'Online now' : 'Not online'), style: context.text.bodySmall),
              ],
            ),
          ),
          ...actions,
        ],
      ),
    );
  }

  Widget _ratings(BuildContext context, OnlinePlayer me) {
    final p = context.palette;
    return Panel(
      key: const Key('online-ratings'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Your online ratings', style: context.text.titleMedium),
          const SizedBox(height: Gap.xs),
          Text(
            'Separate from your learning progress. A "?" means the rating is still settling after only a few rated games.',
            style: context.text.bodySmall,
          ),
          const SizedBox(height: Gap.m),
          Wrap(
            spacing: Gap.l,
            runSpacing: Gap.m,
            children: [
              for (final s in onlineSpeeds)
                SizedBox(
                  width: 100,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(speedWord(s).toUpperCase(), style: context.text.labelSmall),
                      Text(me.rating(s).text, key: Key('online-rating-$s'), style: context.text.titleLarge),
                      Text('${me.rating(s).games} rated', style: context.text.bodySmall!.copyWith(color: p.inkFaint)),
                    ],
                  ),
                ),
            ],
          ),
          const SizedBox(height: Gap.m),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const Key('online-leaderboard'),
              onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => LeaderboardScreen(api: _api!, myId: _me?.id),
              )),
              icon: const Icon(Icons.leaderboard_outlined),
              label: const Text('See the leaderboard'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _history(BuildContext context) {
    final p = context.palette;
    final user = _userId ?? '';
    final now = _api!.serverNow;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Finished games', style: context.text.titleMedium),
        const SizedBox(height: Gap.xs),
        Text('Tap one to look back at it with your coach.', style: context.text.bodySmall),
        const SizedBox(height: Gap.m),
        if (_finished.isEmpty && _finishedLoading)
          const Padding(padding: EdgeInsets.all(Gap.l), child: Center(child: CircularProgressIndicator()))
        else if (_finished.isEmpty)
          Text('No finished games yet. Your first one will show up here.',
              style: context.text.bodyMedium!.copyWith(color: p.inkSoft))
        else ...[
          for (final g in _finished)
            Padding(
              padding: const EdgeInsets.only(bottom: Gap.s),
              child: Panel(
                key: Key('online-finished-${g.id}'),
                padding: const EdgeInsets.symmetric(horizontal: Gap.l, vertical: Gap.m),
                onTap: g.status == 'finished' && g.moves.length >= 2 ? () => _review(g) : null,
                child: Row(
                  children: [
                    _resultPill(context, g, user),
                    const SizedBox(width: Gap.m),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Against ${_opponentOf(g)}', style: context.text.titleSmall!.copyWith(color: p.ink)),
                          Text(
                            [
                              onlineTimeControl(
                                  initialMs: g.initialMs, incrementMs: g.incrementMs, daysPerMove: g.daysPerMove),
                              g.rated ? 'rated' : 'casual',
                              if (g.startedAt > 0) _ago(DateTime.fromMillisecondsSinceEpoch(g.startedAt), now),
                            ].join(' · '),
                            style: context.text.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    if (g.status == 'finished' && g.moves.length >= 2)
                      Icon(Icons.chevron_right_rounded, color: p.inkFaint),
                  ],
                ),
              ),
            ),
          if (_finishedMore)
            TextButton(
              key: const Key('online-more-games'),
              onPressed: _finishedLoading ? null : () => _loadFinished(more: true),
              child: Text(_finishedLoading ? 'Loading…' : 'Show older games'),
            ),
        ],
      ],
    );
  }

  Widget _resultPill(BuildContext context, OnlineGameData g, String user) {
    final p = context.palette;
    if (g.status == 'aborted') return Pill('Called off', color: p.inkSoft);
    final side = g.sideOf(user);
    if (g.result == '1/2-1/2') return Pill('Draw', color: p.sky);
    final won = g.result == (side == 'white' ? '1-0' : '0-1');
    return Pill(won ? 'Won' : 'Lost', color: won ? p.moss : p.clay);
  }

  Widget _lichessCard(BuildContext context) {
    final p = context.palette;
    return Panel(
      key: const Key('online-lichess'),
      onTap: _openLichess,
      child: Row(
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(color: p.paper, borderRadius: BorderRadius.circular(16)),
            padding: const EdgeInsets.all(6),
            child: const PieceIcon(Piece(Side.white, PieceType.knight), size: 36),
          ),
          const SizedBox(width: Gap.l),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Play on Lichess', style: context.text.titleMedium),
                Text('A free chess site with millions of players. Sign in with your Lichess account.',
                    style: context.text.bodySmall),
              ],
            ),
          ),
          Icon(Icons.chevron_right_rounded, color: p.inkFaint),
        ],
      ),
    );
  }
}

/// Time control, colour and rated choice for a challenge, live or daily.
class ChallengeForm extends StatefulWidget {
  const ChallengeForm({super.key, this.fixedName, required this.onSend});

  /// Challenges this person (no name field).
  final String? fixedName;
  final Future<void> Function(ChallengeSpec spec) onSend;

  @override
  State<ChallengeForm> createState() => _ChallengeFormState();
}

class _ChallengeFormState extends State<ChallengeForm> {
  final _name = TextEditingController();
  bool _daily = false;
  OnlinePreset _preset = defaultPreset;
  int _days = 3;
  String _color = 'random';
  bool _rated = false;
  bool _sending = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_sending) return;
    setState(() => _sending = true);
    FocusScope.of(context).unfocus();
    try {
      await widget.onSend(ChallengeSpec(
        to: widget.fixedName ?? _name.text.trim(),
        preset: _preset,
        days: _daily ? _days : 0,
        color: _color,
        rated: _rated,
      ));
      if (mounted) _name.clear();
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final keyPart = widget.fixedName == null ? 'form' : 'sheet';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.fixedName == null) ...[
          TextField(
            key: const Key('online-challenge-name'),
            controller: _name,
            autocorrect: false,
            enableSuggestions: false,
            textInputAction: TextInputAction.done,
            decoration: const InputDecoration(labelText: 'Their username (or leave empty for a link)'),
          ),
          const SizedBox(height: Gap.l),
        ],
        SegmentedButton<bool>(
          key: Key('online-$keyPart-kind'),
          segments: const [
            ButtonSegment(value: false, label: Text('Live game')),
            ButtonSegment(value: true, label: Text('Daily game')),
          ],
          selected: {_daily},
          showSelectedIcon: false,
          onSelectionChanged: (v) => setState(() => _daily = v.first),
        ),
        const SizedBox(height: Gap.m),
        Wrap(
          spacing: Gap.s,
          runSpacing: Gap.s,
          children: _daily
              ? [
                  for (final d in dailyDayChoices)
                    ChoiceChip(
                      key: Key('online-$keyPart-days-$d'),
                      label: Text(d == 1 ? '1 day' : '$d days'),
                      selected: d == _days,
                      onSelected: (_) => setState(() => _days = d),
                    ),
                ]
              : [
                  for (final t in onlinePresets)
                    ChoiceChip(
                      key: Key('online-$keyPart-preset-${t.label}'),
                      label: Text(t.label),
                      selected: t.minutes == _preset.minutes && t.increment == _preset.increment,
                      onSelected: (_) => setState(() => _preset = t),
                    ),
                ],
        ),
        const SizedBox(height: Gap.xs),
        Text(
          _daily
              ? '${_days == 1 ? '1 day' : '$_days days'} for each move. Play a move whenever you have a moment.'
              : _preset.words,
          style: context.text.bodySmall,
        ),
        const SizedBox(height: Gap.l),
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'random', label: Text('Any colour')),
            ButtonSegment(value: 'white', label: Text('White')),
            ButtonSegment(value: 'black', label: Text('Black')),
          ],
          selected: {_color},
          showSelectedIcon: false,
          onSelectionChanged: (v) => setState(() => _color = v.first),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: Gap.m),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Rated game', style: context.text.titleSmall!.copyWith(color: p.ink)),
                    Text(_rated ? 'The result changes both ratings.' : 'Casual: ratings stay the same.',
                        style: context.text.bodySmall),
                  ],
                ),
              ),
              Switch(value: _rated, onChanged: (v) => setState(() => _rated = v)),
            ],
          ),
        ),
        BigButton(
          key: Key('online-$keyPart-send'),
          label: _sending ? 'Sending' : 'Send challenge',
          onPressed: _sending ? null : _send,
        ),
      ],
    );
  }
}
