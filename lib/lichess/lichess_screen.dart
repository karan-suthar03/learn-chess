// Playing people on Lichess: sign in, find a game, challenge someone, answer
// challenges, carry on a game in progress, and bring recent Lichess games
// into the app's review.

import 'dart:async';
import 'dart:math' as math;

import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app/theme.dart';
import '../chess/position.dart';
import '../online/game_screen.dart';
import '../online/live_game.dart';
import '../screens/review_screen.dart';
import '../ui/widgets.dart';
import 'lichess_api.dart';
import 'lichess_auth.dart';
import 'lichess_game.dart';

/// A time control on offer. Lichess lets Board API apps seek rapid and
/// classical games, which also give a beginner time to think.
class LichessPreset {
  const LichessPreset(this.minutes, this.increment, this.words);
  final int minutes;
  final int increment;
  final String words;

  String get label => '$minutes + $increment';
}

const lichessPresets = [
  LichessPreset(10, 0, '10 minutes each'),
  LichessPreset(10, 5, '10 minutes, plus 5 seconds a move'),
  LichessPreset(15, 10, '15 minutes, plus 10 seconds a move'),
  LichessPreset(30, 0, '30 minutes each'),
];

class LichessScreen extends StatefulWidget {
  const LichessScreen({super.key, this.auth, this.client, this.gameScreen});

  /// Sign-in; made here when not given.
  final LichessAuth? auth;

  /// HTTP client for Lichess; made here when not given.
  final http.Client? client;

  /// Builds the screen for a game (the shared online game screen by default).
  final Widget Function(LiveGame game)? gameScreen;

  @override
  State<LichessScreen> createState() => _LichessScreenState();
}

class _LichessScreenState extends State<LichessScreen> {
  late final http.Client _client = widget.client ?? widget.auth?.client ?? http.Client();
  late final LichessAuth _auth = widget.auth ?? LichessAuth(client: _client);

  bool _loading = true;
  bool _signingIn = false;
  LichessSession? _session;
  LichessApi? _api;
  LichessAccount? _account;
  String? _notice;

  StreamSubscription<Map<String, dynamic>>? _events;
  Timer? _eventsRetry;
  int _eventFailures = 0;

  final List<LichessOngoing> _ongoing = [];
  final List<LichessChallenge> _incoming = [];

  // Finding a game.
  LichessPreset _seekPreset = lichessPresets[1];
  bool _seekRated = false;
  StreamSubscription<Map<String, dynamic>>? _seek;

  /// Shows "Looking for an opponent" (also for a moment after Lichess ends
  /// the seek, until the game's start arrives).
  bool _seeking = false;
  bool _expectingGame = false;
  Timer? _expectTimer;

  // Challenging someone.
  bool _challengeOpen = false;
  final _challengeName = TextEditingController();
  LichessPreset _challengePreset = lichessPresets[1];
  String _challengeColor = 'random';
  bool _challengeRated = false;
  StreamSubscription<Map<String, dynamic>>? _outgoing;
  String? _outgoingId;
  String? _outgoingTo;

  // Recent games.
  List<LichessPastGame>? _recent;
  bool _recentLoading = false;
  String? _recentError;
  bool _recentAll = false;

  String? _openGameId;
  bool _disposed = false;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void dispose() {
    _disposed = true;
    _stopStreams();
    _challengeName.dispose();
    if (widget.client == null && widget.auth == null) _client.close();
    super.dispose();
  }

  void _stopStreams() {
    _events?.cancel();
    _events = null;
    _eventsRetry?.cancel();
    _seek?.cancel();
    _seek = null;
    _outgoing?.cancel();
    _outgoing = null;
    _expectTimer?.cancel();
  }

  void _set(VoidCallback f) {
    if (!_disposed && mounted) setState(f);
  }

  Future<void> _start() async {
    final s = await _auth.load();
    if (s == null) {
      _set(() => _loading = false);
      return;
    }
    _signedIn(s);
  }

  void _signedIn(LichessSession s) {
    final api = LichessApi(client: _client, token: s.token, baseUrl: _auth.baseUrl);
    _set(() {
      _session = s;
      _api = api;
      _loading = false;
    });
    _listenEvents();
    _loadAccount();
    _loadPlaying();
    _loadRecent();
  }

  // ---- Signing in and out -------------------------------------------------

  Future<void> _signIn() async {
    _set(() {
      _signingIn = true;
      _notice = null;
    });
    try {
      final s = await _auth.signIn();
      _signedIn(s);
    } on LichessSignInCancelled {
      // They closed the page; nothing to say.
    } on LichessException catch (e) {
      _set(() => _notice = e.message);
    } finally {
      _set(() => _signingIn = false);
    }
  }

  Future<void> _signOut() async {
    _stopStreams();
    _set(() {
      _session = null;
      _api = null;
      _account = null;
      _ongoing.clear();
      _incoming.clear();
      _recent = null;
      _recentError = null;
      _outgoingId = null;
      _outgoingTo = null;
      _expectingGame = false;
      _seeking = false;
      _notice = null;
    });
    await _auth.signOut();
  }

  void _lostSignIn() {
    _signOut();
    _set(() => _notice = 'Your Lichess sign-in has ended. Please sign in again.');
  }

  // ---- Loading -----------------------------------------------------------

  Future<void> _loadAccount() async {
    try {
      final a = await _api!.account();
      _set(() => _account = a);
    } on LichessException catch (e) {
      if (e.kind == LichessError.unauthorized) _lostSignIn();
    } on StateError {
      // Signed out meanwhile.
    }
  }

  Future<void> _loadPlaying() async {
    final api = _api;
    if (api == null) return;
    try {
      final games = await api.playing();
      _set(() {
        _ongoing
          ..clear()
          ..addAll(games.where((g) => g.standard && g.realTime && g.gameId != _openGameId));
      });
    } on LichessException {
      // The event stream also tells us about games in progress.
    }
  }

  Future<void> _loadRecent() async {
    final api = _api, s = _session;
    if (api == null || s == null) return;
    _set(() {
      _recentLoading = true;
      _recentError = null;
    });
    try {
      final games = await api.recentGames(s.username, max: 20);
      _set(() => _recent = games);
    } on LichessException catch (e) {
      _set(() => _recentError = e.message);
    } finally {
      _set(() => _recentLoading = false);
    }
  }

  // ---- The event stream --------------------------------------------------

  void _listenEvents() {
    final api = _api;
    if (api == null || _disposed) return;
    _events?.cancel();
    _events = api.events().listen(
      (e) {
        _eventFailures = 0;
        _onEvent(e);
      },
      onError: (Object e) {
        if (e is LichessException && e.kind == LichessError.unauthorized) {
          _lostSignIn();
          return;
        }
        _eventsDropped();
      },
      onDone: _eventsDropped,
      cancelOnError: true,
    );
  }

  void _eventsDropped() {
    _events = null;
    if (_disposed || _api == null) return;
    _eventFailures++;
    final seconds = math.min(30, 1 << math.min(_eventFailures - 1, 5));
    _eventsRetry?.cancel();
    _eventsRetry = Timer(Duration(seconds: seconds), _listenEvents);
  }

  void _onEvent(Map<String, dynamic> e) {
    switch (e['type']) {
      case 'gameStart':
        final g = e['game'];
        if (g is! Map<String, dynamic>) return;
        final game = LichessOngoing.fromJson(g);
        if (!game.standard || !game.realTime || game.gameId.isEmpty) return;
        if (_expectingGame) {
          _openGame(game);
        } else if (game.gameId != _openGameId && !_ongoing.any((x) => x.gameId == game.gameId)) {
          _set(() => _ongoing.add(game));
        }
      case 'gameFinish':
        final g = e['game'];
        if (g is! Map<String, dynamic>) return;
        final id = (g['gameId'] ?? g['id'] ?? '').toString();
        _set(() => _ongoing.removeWhere((x) => x.gameId == id));
        final open = _liveGame;
        if (open != null && open.id == id) open.applyFinishEvent(g);
      case 'challenge':
        final c = e['challenge'];
        if (c is! Map<String, dynamic>) return;
        final ch = LichessChallenge.fromJson(c);
        final me = _session?.username.toLowerCase();
        if (ch.challengerId == me) {
          if (_outgoing != null) _outgoingId ??= ch.id;
          return;
        }
        if (ch.destId != me || !ch.standard || !ch.realTime) return;
        if (ch.status != null && ch.status != 'created') return;
        if (_incoming.any((x) => x.id == ch.id)) return;
        _set(() => _incoming.add(ch));
      case 'challengeCanceled':
      case 'challengeDeclined':
        final c = e['challenge'];
        if (c is! Map) return;
        final id = (c['id'] ?? '').toString();
        _set(() => _incoming.removeWhere((x) => x.id == id));
        if (id == _outgoingId) {
          final who = _outgoingTo;
          _endOutgoing();
          if (e['type'] == 'challengeDeclined') {
            _set(() => _notice = '${who ?? 'They'} said no this time. You can ask someone else, or find a game.');
          }
        }
    }
  }

  // ---- Games -------------------------------------------------------------

  LichessGame? _liveGame;

  Future<void> _openGame(LichessOngoing g) async {
    final api = _api, s = _session;
    if (api == null || s == null || _openGameId != null || !mounted) return;
    _expectTimer?.cancel();
    _seek?.cancel();
    _seek = null;
    _endOutgoing(cancel: false);
    _set(() {
      _openGameId = g.gameId;
      _seeking = false;
      _expectingGame = false;
      _notice = null;
      _ongoing.removeWhere((x) => x.gameId == g.gameId);
    });
    final game = LichessGame(
      api: api,
      id: g.gameId,
      myUsername: s.username,
      side: g.color,
      opponentName: g.opponentName,
    );
    _liveGame = game;
    final builder = widget.gameScreen ?? (LiveGame x) => OnlineGameScreen(game: x);
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => builder(game)));
    game.close();
    _liveGame = null;
    _set(() => _openGameId = null);
    if (_disposed) return;
    _loadPlaying();
    // Give Lichess a moment to file the game before reading the history.
    Timer(const Duration(seconds: 2), () {
      if (!_disposed) _loadRecent();
    });
  }

  void _expectGame() {
    _expectTimer?.cancel();
    _expectingGame = true;
  }

  // Finding a game.

  void _startSeek() {
    final api = _api;
    if (api == null || _seek != null) return;
    _expectGame();
    _set(() {
      _notice = null;
      _seeking = true;
    });
    _seek = api
        .seek(minutes: _seekPreset.minutes, increment: _seekPreset.increment, rated: _seekRated)
        .listen(
      (_) {},
      onError: (Object e) {
        _set(() {
          _seek = null;
          _seeking = false;
        });
        _expectingGame = _outgoing != null;
        if (e is LichessException && e.kind == LichessError.unauthorized) {
          _lostSignIn();
          return;
        }
        _set(() => _notice = e is LichessException
            ? e.message
            : 'Looking for a game didn\'t work this time. Please try again.');
      },
      onDone: () {
        // The seek ends when a game starts; its gameStart arrives on the
        // event stream. If none comes soon, Lichess stopped looking.
        _set(() => _seek = null);
        _expectTimer?.cancel();
        _expectTimer = Timer(const Duration(seconds: 15), () {
          if (_openGameId != null || _disposed) return;
          _expectingGame = _outgoing != null;
          _set(() {
            _seeking = false;
            _notice = 'Lichess stopped looking without finding a game. You can look again.';
          });
        });
      },
      cancelOnError: true,
    );
    setState(() {});
  }

  void _stopSeek() {
    _seek?.cancel();
    _expectTimer?.cancel();
    _set(() {
      _seek = null;
      _seeking = false;
      _expectingGame = _outgoing != null;
    });
  }

  // Challenging someone.

  void _sendChallenge() {
    final api = _api, s = _session;
    if (api == null || s == null || _outgoing != null) return;
    final name = _challengeName.text.trim();
    if (!RegExp(r'^[A-Za-z0-9_-]{2,30}$').hasMatch(name)) {
      _set(() => _notice = 'Type the Lichess username of the person you want to play.');
      return;
    }
    if (name.toLowerCase() == s.username.toLowerCase()) {
      _set(() => _notice = 'That\'s you! Type the username of someone else.');
      return;
    }
    FocusScope.of(context).unfocus();
    _expectGame();
    _set(() {
      _notice = null;
      _outgoingTo = name;
      _outgoingId = null;
    });
    _outgoing = api
        .challenge(name,
            limitSeconds: _challengePreset.minutes * 60,
            incrementSeconds: _challengePreset.increment,
            rated: _challengeRated,
            color: _challengeColor)
        .listen(
      (line) {
        final done = line['done'];
        if (done is String) {
          final who = _outgoingTo;
          if (done == 'accepted') {
            // The gameStart event opens the game.
            _set(() {
              _outgoing = null;
              _outgoingId = null;
              _outgoingTo = null;
            });
            return;
          }
          _endOutgoing(cancel: false);
          if (done == 'declined') {
            _set(() => _notice = '${who ?? 'They'} said no this time. You can ask someone else, or find a game.');
          }
          return;
        }
        final c = line['challenge'] is Map<String, dynamic> ? line['challenge'] as Map<String, dynamic> : line;
        if (c['id'] is String) _set(() => _outgoingId = c['id'] as String);
      },
      onError: (Object e) {
        final who = _outgoingTo;
        _endOutgoing(cancel: false);
        if (e is LichessException && e.kind == LichessError.unauthorized) {
          _lostSignIn();
          return;
        }
        _set(() => _notice = e is LichessException && e.kind == LichessError.notFound
            ? 'There\'s no Lichess player called "$who". Check the spelling?'
            : (e is LichessException ? e.message : 'The challenge didn\'t go through. Please try again.'));
      },
      onDone: () {
        if (_outgoing != null && _outgoingId == null) _endOutgoing(cancel: false);
      },
      cancelOnError: true,
    );
    setState(() {});
  }

  void _endOutgoing({bool cancel = true}) {
    final id = _outgoingId;
    _outgoing?.cancel();
    if (cancel && id != null) {
      _api?.cancelChallenge(id).catchError((_) {});
    }
    _set(() {
      _outgoing = null;
      _outgoingId = null;
      _outgoingTo = null;
      _expectingGame = _seek != null;
    });
  }

  // Answering challenges.

  Future<void> _accept(LichessChallenge c) async {
    final api = _api;
    if (api == null) return;
    _expectGame();
    _set(() => _incoming.remove(c));
    try {
      await api.acceptChallenge(c.id);
      _expectTimer = Timer(const Duration(seconds: 20), () {
        if (_openGameId == null) _expectingGame = _seek != null || _outgoing != null;
      });
    } on LichessException catch (e) {
      _expectingGame = _seek != null || _outgoing != null;
      _set(() => _notice = e.kind == LichessError.notFound
          ? 'That challenge isn\'t open any more.'
          : e.message);
    }
  }

  Future<void> _decline(LichessChallenge c) async {
    _set(() => _incoming.remove(c));
    try {
      await _api?.declineChallenge(c.id);
    } on LichessException {
      // It may have ended already; nothing to do.
    }
  }

  /// Lichess games already reviewed on this device. The first review of a
  /// game turns its mistakes into practice positions, like a game against a
  /// computer player; later reviews of the same game don't add them again.
  static const _reviewedKey = 'lichess.reviewed';

  Future<void> _review(LichessPastGame g) async {
    var first = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final seen = prefs.getStringList(_reviewedKey) ?? <String>[];
      first = !seen.contains(g.id);
      if (first) {
        seen.add(g.id);
        await prefs.setStringList(
            _reviewedKey, seen.length > 300 ? seen.sublist(seen.length - 300) : seen);
      }
    } catch (_) {
      first = false;
    }
    if (!mounted) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => ReviewScreen(
        startFen: startFen,
        moves: g.moves,
        learner: g.mySide,
        opponentName: g.opponentName,
        result: g.myScore,
        savePuzzles: first,
      ),
    ));
  }

  // ---- Building ----------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Scaffold(
      backgroundColor: p.paper,
      appBar: AppBar(title: Text('Play on Lichess', style: context.text.titleLarge)),
      body: SafeArea(
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: const EdgeInsets.all(Gap.xl),
                children: [
                  Readable(
                    maxWidth: 600,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: _session == null ? _signedOut(context) : _signedInView(context),
                    ),
                  ),
                ],
              ),
      ),
    );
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
                    Expanded(
                      child: Text(_notice!, key: const Key('lichess-notice'), style: context.text.bodyMedium),
                    ),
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

  List<Widget> _signedOut(BuildContext context) {
    final p = context.palette;
    return [
      const CoachSays(
        'Play real people on Lichess.',
        secondary: 'Lichess is a free chess site where millions of people play. '
            'When you feel ready, you can play someone there and still review the game here with me.',
      ),
      const SizedBox(height: Gap.xl),
      _noticeBox(context),
      Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('What you need', style: context.text.titleMedium),
            const SizedBox(height: Gap.s),
            Text(
              'A Lichess account. If you don\'t have one yet, you can sign up for free at lichess.org, then come back here.',
              style: context.text.bodyMedium,
            ),
            const SizedBox(height: Gap.m),
            Text(
              'Your Lichess sign-in stays on this device. The app can play games and send challenges for you, nothing else.',
              style: context.text.bodySmall!.copyWith(color: p.inkSoft),
            ),
          ],
        ),
      ),
      const SizedBox(height: Gap.xl),
      BigButton(
        key: const Key('lichess-sign-in'),
        label: _signingIn ? 'Opening Lichess' : 'Sign in with Lichess',
        icon: Icons.login_rounded,
        onPressed: _signingIn ? null : _signIn,
      ),
    ];
  }

  List<Widget> _signedInView(BuildContext context) {
    final p = context.palette;
    final s = _session!;
    final ratings = _account?.ratings ?? const {};
    final ratingWords = [
      if (ratings['rapid'] != null) 'Rapid ${ratings['rapid']}',
      if (ratings['classical'] != null) 'Classical ${ratings['classical']}',
    ].join(' · ');
    return [
      Panel(
        child: Row(
          children: [
            CircleAvatar(
              backgroundColor: p.mossSoft,
              child: Icon(Icons.person_rounded, color: p.moss),
            ),
            const SizedBox(width: Gap.m),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(s.username, key: const Key('lichess-username'), style: context.text.titleMedium),
                  Text(
                    ratingWords.isEmpty ? 'Signed in to Lichess' : 'Signed in to Lichess · $ratingWords',
                    style: context.text.bodySmall,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: Gap.xl),
      _noticeBox(context),
      if (_ongoing.isNotEmpty) ...[
        Text('Game in progress', style: context.text.titleMedium),
        const SizedBox(height: Gap.m),
        for (final g in _ongoing)
          Padding(
            padding: const EdgeInsets.only(bottom: Gap.m),
            child: Panel(
              borderColor: p.moss,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('Against ${g.opponentName}${g.opponentRating == null ? '' : ' (${g.opponentRating})'}',
                      style: context.text.titleMedium),
                  const SizedBox(height: Gap.xs),
                  Text(g.isMyTurn ? 'It\'s your move.' : 'Waiting for their move.', style: context.text.bodySmall),
                  const SizedBox(height: Gap.m),
                  BigButton(
                    key: Key('lichess-resume-${g.gameId}'),
                    label: 'Go back to the game',
                    onPressed: _openGameId == null ? () => _openGame(g) : null,
                  ),
                ],
              ),
            ),
          ),
        const SizedBox(height: Gap.l),
      ],
      if (_incoming.isNotEmpty) ...[
        Text('Someone wants to play', style: context.text.titleMedium),
        const SizedBox(height: Gap.m),
        for (final c in _incoming) Padding(padding: const EdgeInsets.only(bottom: Gap.m), child: _challengeCard(context, c)),
        const SizedBox(height: Gap.l),
      ],
      _findGame(context),
      const SizedBox(height: Gap.xl),
      _challengeSomeone(context),
      const SizedBox(height: Gap.xxl),
      _recentGames(context),
      const SizedBox(height: Gap.xxl),
      Center(
        child: TextButton(
          key: const Key('lichess-sign-out'),
          onPressed: _signOut,
          child: const Text('Sign out of Lichess'),
        ),
      ),
    ];
  }

  Widget _challengeCard(BuildContext context, LichessChallenge c) {
    final colour = switch (c.myColorIfAccepted) {
      'white' => 'you play White',
      'black' => 'you play Black',
      _ => 'colours picked at random',
    };
    final who = '${c.challengerTitle == null ? '' : '${c.challengerTitle} '}${c.challengerName}'
        '${c.challengerRating == null ? '' : ' (${c.challengerRating})'}';
    return Panel(
      key: Key('lichess-challenge-${c.id}'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('$who asks for a game.', style: context.text.titleMedium),
          const SizedBox(height: Gap.xs),
          Text('${c.timeControl} · ${c.rated ? 'rated' : 'casual'} · $colour', style: context.text.bodySmall),
          const SizedBox(height: Gap.m),
          Row(
            children: [
              Expanded(child: BigButton(label: 'Accept', onPressed: () => _accept(c))),
              const SizedBox(width: Gap.m),
              Expanded(child: BigButton(label: 'Not now', outlined: true, onPressed: () => _decline(c))),
            ],
          ),
        ],
      ),
    );
  }

  Widget _presetChips(LichessPreset selected, ValueChanged<LichessPreset> onPick, {bool enabled = true}) {
    return Wrap(
      spacing: Gap.s,
      runSpacing: Gap.s,
      children: [
        for (final t in lichessPresets)
          ChoiceChip(
            label: Text(t.label),
            selected: t == selected,
            onSelected: enabled ? (_) => onPick(t) : null,
          ),
      ],
    );
  }

  Widget _ratedSwitch(bool value, ValueChanged<bool> onChanged, {bool enabled = true}) {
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
                      ? 'The result changes your Lichess rating.'
                      : 'Casual: the result doesn\'t change your Lichess rating. A relaxed way to start.',
                  style: context.text.bodySmall,
                ),
              ],
            ),
          ),
          const SizedBox(width: Gap.m),
          Switch(value: value, onChanged: enabled ? onChanged : null),
        ],
      ),
    );
  }

  Widget _findGame(BuildContext context) {
    final p = context.palette;
    final seeking = _seeking;
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Find a game', style: context.text.titleMedium),
          const SizedBox(height: Gap.xs),
          Text('Lichess finds someone near your level. These are slower games, so there\'s time to think.',
              style: context.text.bodySmall),
          const SizedBox(height: Gap.l),
          if (seeking) ...[
            Row(
              children: [
                SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2.5, color: p.moss),
                ),
                const SizedBox(width: Gap.m),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Looking for an opponent…', key: const Key('lichess-seeking'), style: context.text.bodyLarge),
                      Text('${_seekPreset.words}. This can take a minute or two.', style: context.text.bodySmall),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: Gap.l),
            BigButton(
              key: const Key('lichess-stop-seek'),
              label: 'Stop looking',
              outlined: true,
              onPressed: _stopSeek,
            ),
          ] else ...[
            _presetChips(_seekPreset, (t) => setState(() => _seekPreset = t)),
            const SizedBox(height: Gap.xs),
            Text(_seekPreset.words, style: context.text.bodySmall),
            _ratedSwitch(_seekRated, (v) => setState(() => _seekRated = v)),
            const SizedBox(height: Gap.s),
            BigButton(
              key: const Key('lichess-seek'),
              label: 'Find a game',
              onPressed: _openGameId == null ? _startSeek : null,
            ),
          ],
        ],
      ),
    );
  }

  Widget _challengeSomeone(BuildContext context) {
    final p = context.palette;
    if (_outgoing != null) {
      return Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: p.moss)),
                const SizedBox(width: Gap.m),
                Expanded(
                  child: Text('Waiting for $_outgoingTo to answer…',
                      key: const Key('lichess-challenge-waiting'), style: context.text.bodyLarge),
                ),
              ],
            ),
            const SizedBox(height: Gap.l),
            BigButton(label: 'Cancel the challenge', outlined: true, onPressed: _endOutgoing),
          ],
        ),
      );
    }
    if (!_challengeOpen) {
      return BigButton(
        key: const Key('lichess-challenge-open'),
        label: 'Challenge someone',
        icon: Icons.person_add_alt_1_rounded,
        outlined: true,
        onPressed: () => setState(() => _challengeOpen = true),
      );
    }
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text('Challenge someone', style: context.text.titleMedium)),
              IconButton(
                tooltip: 'Close',
                icon: Icon(Icons.close_rounded, color: p.inkSoft),
                onPressed: () => setState(() => _challengeOpen = false),
              ),
            ],
          ),
          Text('Ask a friend who plays on Lichess. They get the challenge there.', style: context.text.bodySmall),
          const SizedBox(height: Gap.l),
          TextField(
            key: const Key('lichess-challenge-name'),
            controller: _challengeName,
            autocorrect: false,
            enableSuggestions: false,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _sendChallenge(),
            decoration: const InputDecoration(labelText: 'Their Lichess username'),
          ),
          const SizedBox(height: Gap.l),
          _presetChips(_challengePreset, (t) => setState(() => _challengePreset = t)),
          const SizedBox(height: Gap.xs),
          Text(_challengePreset.words, style: context.text.bodySmall),
          const SizedBox(height: Gap.l),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'random', label: Text('Any colour')),
              ButtonSegment(value: 'white', label: Text('White')),
              ButtonSegment(value: 'black', label: Text('Black')),
            ],
            selected: {_challengeColor},
            showSelectedIcon: false,
            onSelectionChanged: (v) => setState(() => _challengeColor = v.first),
          ),
          _ratedSwitch(_challengeRated, (v) => setState(() => _challengeRated = v)),
          const SizedBox(height: Gap.s),
          BigButton(
            key: const Key('lichess-challenge-send'),
            label: 'Send challenge',
            onPressed: _openGameId == null ? _sendChallenge : null,
          ),
        ],
      ),
    );
  }

  Widget _recentGames(BuildContext context) {
    final p = context.palette;
    final games = _recent;
    final shown = games == null ? const <LichessPastGame>[] : (_recentAll ? games : games.take(5).toList());
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Your recent Lichess games', style: context.text.titleMedium),
        const SizedBox(height: Gap.xs),
        Text('Tap one to look back at the moments that mattered.', style: context.text.bodySmall),
        const SizedBox(height: Gap.m),
        if (_recentLoading && games == null)
          const Padding(
            padding: EdgeInsets.all(Gap.l),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (_recentError != null && games == null)
          Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(_recentError!, style: context.text.bodyMedium),
                const SizedBox(height: Gap.m),
                BigButton(label: 'Try again', outlined: true, onPressed: _loadRecent),
              ],
            ),
          )
        else if (games != null && games.isEmpty)
          Text('No finished games yet. After your first game on Lichess, it shows up here.',
              style: context.text.bodyMedium!.copyWith(color: p.inkSoft))
        else ...[
          for (final g in shown)
            Padding(
              padding: const EdgeInsets.only(bottom: Gap.s),
              child: Panel(
                key: Key('lichess-recent-${g.id}'),
                padding: const EdgeInsets.symmetric(horizontal: Gap.l, vertical: Gap.m),
                onTap: () => _review(g),
                child: Row(
                  children: [
                    Pill(g.resultWord,
                        color: g.myScore == 1 ? p.moss : (g.myScore == 0 ? p.clay : p.sky)),
                    const SizedBox(width: Gap.m),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                              'Against ${g.opponentName}${g.opponentRating == null ? '' : ' (${g.opponentRating})'}',
                              style: context.text.titleSmall!.copyWith(color: p.ink)),
                          Text(
                            [
                              g.mySide == Side.white ? 'You played White' : 'You played Black',
                              if (g.opening != null) g.opening!,
                            ].join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: context.text.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    Icon(Icons.chevron_right_rounded, color: p.inkFaint),
                  ],
                ),
              ),
            ),
          if (games != null && games.length > 5 && !_recentAll)
            TextButton(
              onPressed: () => setState(() => _recentAll = true),
              child: Text('Show all ${games.length}'),
            ),
        ],
      ],
    );
  }
}
