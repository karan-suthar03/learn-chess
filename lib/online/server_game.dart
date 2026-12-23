// One game on the Learn Chess server, behind the LiveGame interface the game
// screen uses.
//
// The server is the referee. This class shows a move at once and takes it
// back if the server refuses it, runs the clocks locally from the server's
// numbers (lined up with the server's clock), and listens for changes over
// realtime, with polling when realtime is down.

import 'dart:async';

import '../chess/position.dart';
import 'live_game.dart';
import 'online_api.dart';
import 'realtime.dart';

/// Gone this long on their move, once both sides have moved, and the win can
/// be claimed (server rule).
const claimAfter = Duration(seconds: 30);

/// The first move of each side must come within this (live games).
const firstMoveTime = Duration(seconds: 30);

const _day = Duration(days: 1);

String _word(Side s) => s == Side.white ? 'white' : 'black';
Side _side(String w) => w == 'black' ? Side.black : Side.white;

/// A time control in words: "10 + 5", or "2 days a move".
String onlineTimeControl({required int initialMs, required int incrementMs, int daysPerMove = 0}) {
  if (daysPerMove > 0) return daysPerMove == 1 ? '1 day a move' : '$daysPerMove days a move';
  final minutes = initialMs / 60000;
  final m = minutes == minutes.roundToDouble() ? '${minutes.round()}' : minutes.toStringAsFixed(1);
  return '$m + ${(incrementMs / 1000).round()}';
}

/// How a game on the server ended, in plain words.
String describeServerResult(String status, String result, String termination, {bool daily = false}) {
  if (status == 'aborted') {
    return 'The game was called off before it really started. No result, no rating change.';
  }
  final w = result == '1-0' ? 'White' : (result == '0-1' ? 'Black' : null);
  final l = result == '1-0' ? 'Black' : (result == '0-1' ? 'White' : null);
  switch (termination) {
    case 'checkmate':
      return w == null ? 'Checkmate.' : 'Checkmate. $w wins.';
    case 'resign':
      return w == null ? 'A player resigned.' : '$l resigned. $w wins.';
    case 'timeout':
      if (w == null) return 'Time ran out, but the other side had only a king left. It\'s a draw.';
      return daily ? '$l didn\'t move in time. $w wins.' : '$l ran out of time. $w wins.';
    case 'stalemate':
      return 'Stalemate: no legal moves, but no check. It\'s a draw.';
    case 'agreement':
      return 'Both players agreed to a draw.';
    case 'repetition':
      return 'The same position came up three times. It\'s a draw.';
    case 'fifty':
      return 'Fifty moves without a capture or a pawn move. It\'s a draw.';
    case 'insufficient':
      return 'Not enough pieces left to checkmate. It\'s a draw.';
    case 'abandoned':
      return w == null ? 'A player left the game.' : '$l left the game. $w wins.';
  }
  if (w == null) return result == '1/2-1/2' ? 'It\'s a draw.' : 'The game is over.';
  return 'The game is over. $w wins.';
}

class ServerGame extends LiveGame {
  ServerGame({
    required this.api,
    this.realtime,
    required this.id,
    required this.myUserId,
    OnlineGameData? initial,
    this.pingEvery = const Duration(seconds: 20),
    this.pollEvery = const Duration(milliseconds: 1500),
    bool connect = true,
  }) {
    if (initial != null) _apply(initial);
    if (connect) _connect();
  }

  final OnlineApi api;
  final Realtime? realtime;

  @override
  final String id;

  /// This device's account.
  final String myUserId;
  final Duration pingEvery;

  /// How often the game is read again while realtime is down.
  final Duration pollEvery;

  OnlineGameData? _data;
  List<Move> _serverMoves = const [];
  List<Move> _moves = const [];
  Position _position = Position.initial();

  // A move sent but not answered yet, and our clock as it stood.
  Move? _pending;
  int _pendingMyMs = 0;
  int _pendingAt = 0;

  bool _offering = false;
  final List<ChatLine> _unsentChat = [];

  DateTime? _oppSeen;
  String? _oppId;

  String? _problem;
  bool _offline = false;
  bool _closed = false;

  // Rematch.
  String _rematchSeen = '';
  bool _iAskedRematch = false;
  bool _opponentAskedRematch = false;
  bool _rematchOver = false;
  Completer<LiveGame?>? _rematchDone;
  RealtimeWatch? _rematchWatch;

  RealtimeWatch? _gameWatch;
  RealtimeWatch? _playerWatch;
  Timer? _ping;

  /// The latest record from the server.
  OnlineGameData? get data => _data;

  // ---- LiveGame ----------------------------------------------------------

  @override
  String get serverName => 'Learn Chess';

  @override
  Side get mySide => _side(_data?.sideOf(myUserId) ?? 'white');
  Side get _oppSide => mySide.opposite;

  LivePlayer _player(Side s) {
    final d = _data;
    final p = d?.player(_word(s));
    if (p == null) return LivePlayer(name: s == mySide ? 'You' : 'Opponent');
    final change = d!.ratingChange;
    final rating = p.rating(d.speed);
    // Once a rated game is over, show the ratings it was played at.
    final before = change == null ? null : (s == Side.white ? change.whiteBefore : change.blackBefore);
    return LivePlayer(
      name: p.username,
      rating: before ?? rating.value,
      provisional: rating.provisional,
    );
  }

  @override
  LivePlayer get me => _player(mySide);

  @override
  LivePlayer get opponent => _player(_oppSide);

  @override
  String get timeControl {
    final d = _data;
    if (d == null) return '';
    return onlineTimeControl(initialMs: d.initialMs, incrementMs: d.incrementMs, daysPerMove: d.daysPerMove);
  }

  @override
  bool get rated => _data?.rated ?? false;

  @override
  bool get daily => _data?.daily ?? false;

  @override
  List<Move> get moves => List.unmodifiable(_moves);

  @override
  Position get position => _position;

  @override
  LiveStatus get status => switch (_data?.status) {
        null => LiveStatus.connecting,
        'active' => LiveStatus.active,
        'aborted' => LiveStatus.aborted,
        _ => LiveStatus.finished,
      };

  bool get _active => status == LiveStatus.active;

  int get _now => api.serverNowMs;

  /// When the current turn started (server ms), counting our sent move.
  int get _turnStart => _pending != null ? _pendingAt : (_data?.turnStartedAt ?? _now);

  @override
  Side? get clockRunning {
    if (!_active || daily || _moves.length < 2) return null;
    return _position.turn;
  }

  @override
  Duration? timeLeft(Side side) {
    final d = _data;
    if (d == null || d.daily) return null;
    var ms = _pending != null && side == mySide ? _pendingMyMs : (side == Side.white ? d.whiteMs : d.blackMs);
    if (clockRunning == side) ms -= _now - _turnStart;
    return Duration(milliseconds: ms < 0 ? 0 : ms);
  }

  @override
  Duration? get moveDeadline {
    final d = _data;
    if (d == null || !_active) return null;
    int? at;
    if (d.daily) {
      at = _pending != null ? _pendingAt + d.daysPerMove * _day.inMilliseconds : d.deadlineAt;
    } else if (_moves.length < 2) {
      at = _pending != null ? _pendingAt + firstMoveTime.inMilliseconds : d.deadlineAt;
    }
    if (at == null || at <= 0) return null;
    final left = at - _now;
    return Duration(milliseconds: left < 0 ? 0 : left);
  }

  @override
  double? get myScore {
    final d = _data;
    if (d == null || d.status != 'finished') return null;
    if (d.result == '1/2-1/2') return 0.5;
    if (d.result == '1-0') return mySide == Side.white ? 1 : 0;
    if (d.result == '0-1') return mySide == Side.black ? 1 : 0;
    return null;
  }

  @override
  String? get resultText {
    final d = _data;
    if (d == null || d.active) return null;
    return describeServerResult(d.status, d.result, d.termination, daily: d.daily);
  }

  @override
  int? get myRatingChange {
    final c = _data?.ratingChange;
    if (c == null) return null;
    return mySide == Side.white ? c.white : c.black;
  }

  @override
  bool get opponentOffersDraw => _active && _data?.drawOffer == _word(_oppSide);

  @override
  bool get iOfferDraw => _active && (_offering || _data?.drawOffer == _word(mySide));

  @override
  bool get canAbort => _active && _moves.length < 2;

  Duration? get _oppAway {
    final s = _oppSeen;
    if (s == null) return null;
    return Duration(milliseconds: _now - s.millisecondsSinceEpoch);
  }

  @override
  bool get opponentConnected {
    final away = _oppAway;
    return away == null || away < claimAfter;
  }

  @override
  bool get canClaimVictory {
    if (!_active || daily || _pending != null || _serverMoves.length < 2) return false;
    if (_position.turn != _oppSide) return false;
    final away = _oppAway;
    // A second to spare, so the server agrees.
    return away != null && away >= claimAfter + const Duration(seconds: 1);
  }

  @override
  bool get canRematch => !_active && _data != null && !_closed && !_rematchOver;

  @override
  bool get opponentWantsRematch => canRematch && _opponentAskedRematch;

  @override
  bool get iWantRematch => canRematch && _iAskedRematch;

  @override
  bool get reconnecting => _offline;

  @override
  List<ChatLine> get chat {
    final d = _data;
    final lines = <ChatLine>[
      if (d != null)
        for (final c in d.chat)
          if (chatPresets[c.key] case final text?)
            ChatLine(side: _side(c.side), text: text, at: DateTime.fromMillisecondsSinceEpoch(c.at)),
      ..._unsentChat,
    ];
    return List.unmodifiable(lines);
  }

  @override
  String? get problem => _problem;

  void _changed([String? problem]) {
    _problem = problem;
    if (!_closed) notifyListeners();
  }

  // ---- The server's state --------------------------------------------------

  /// Applies a game record from the server (an answer, an event or a read).
  void applyServer(OnlineGameData g) {
    if (_closed || g.id != id) return;
    final plies = _serverMoves.length, was = _data?.status;
    if (!_apply(g)) return;
    // A problem stays up until the game moves on.
    final movedOn = _serverMoves.length != plies || _data?.status != was;
    _changed(movedOn ? null : _problem);
  }

  /// Returns false when [g] is older than what we have.
  bool _apply(OnlineGameData g) {
    final old = _data;
    if (old != null) {
      if (g.updated.isNotEmpty && old.updated.isNotEmpty && g.updated.compareTo(old.updated) < 0) return false;
      if (old.status != 'active' && g.status == 'active') return false;
      if (g.status == old.status && g.moves.length < old.moves.length) return false;
    }
    final merged = g.withPlayersFrom(old);
    _data = merged;

    // Moves (the server checked them; read defensively anyway).
    final server = <Move>[];
    var pos = Position.initial();
    for (final u in merged.moves) {
      Move m;
      try {
        m = Move.parseUci(u);
      } catch (_) {
        break;
      }
      if (!pos.isLegal(m)) break;
      server.add(m);
      pos = pos.play(m);
    }
    _serverMoves = server;
    final pending = _pending;
    if (pending != null &&
        merged.active &&
        server.length == _moves.length - 1 &&
        _samePrefix(server, _moves)) {
      // Our move hasn't come back yet: keep showing it.
      _moves = [...server, pending];
      _position = pos.play(pending);
    } else {
      _pending = null;
      _moves = server;
      _position = pos;
    }

    // Presence of the opponent.
    final opp = merged.player(_word(_oppSide));
    if (opp != null) {
      _oppId = opp.id;
      _takeSeen(opp.seenAt);
    } else {
      _oppId ??= _oppSide == Side.white ? merged.whiteId : merged.blackId;
    }
    if (_oppId != null && _playerWatch == null && _gameWatch != null) _watchOpponent();

    // A rematch someone asked for.
    if (merged.rematch.isNotEmpty && merged.rematch != _rematchSeen) {
      _rematchSeen = merged.rematch;
      unawaited(_readRematch(merged.rematch));
    }
    if (!merged.active) _offering = false;
    return true;
  }

  void _takeSeen(DateTime? seen) {
    if (seen == null) return;
    if (_oppSeen == null || seen.isAfter(_oppSeen!)) _oppSeen = seen;
  }

  static bool _samePrefix(List<Move> a, List<Move> b) {
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  void _connect() {
    final rt = realtime;
    if (rt != null) {
      _gameWatch = rt.watch(
        topicWithExpand('games/$id', 'white,black'),
        onEvent: (e) {
          if (e.action == 'delete') {
            _changed('This game is no longer on the server.');
            return;
          }
          _contact();
          applyServer(OnlineGameData.fromJson(e.record));
        },
        poll: refresh,
        pollEvery: pollEvery,
        livePollEvery: const Duration(seconds: 15),
      );
      if (_oppId != null) _watchOpponent();
    }
    if (_data == null || rt == null) unawaited(refresh());
    if (rt == null) {
      // No realtime at all: poll.
      _pollTimer = Timer.periodic(pollEvery, (_) => refresh());
    }
    unawaited(_sendPing());
    _ping = Timer.periodic(pingEvery, (_) => _sendPing());
  }

  Timer? _pollTimer;

  void _watchOpponent() {
    final rt = realtime, opp = _oppId;
    if (rt == null || opp == null || opp.isEmpty || _closed) return;
    _playerWatch = rt.watch(
      'players/$opp',
      onEvent: (e) {
        _takeSeen(parseServerDate(e.record['seenAt']));
        _changed(_problem);
      },
      poll: () async {
        final p = await api.player(opp);
        _takeSeen(p.seenAt);
        if (!_closed) notifyListeners();
      },
      pollEvery: const Duration(seconds: 10),
      livePollEvery: const Duration(seconds: 30),
    );
  }

  Future<void> _sendPing() async {
    if (_closed) return;
    try {
      await api.ping();
      _contact();
    } on ApiException catch (e) {
      if (e.kind == ApiError.offline) _lostContact();
    }
  }

  void _contact() {
    if (_offline) {
      _offline = false;
      _changed(_problem);
    }
  }

  void _lostContact() {
    if (!_offline) {
      _offline = true;
      _changed(_problem);
    }
  }

  /// Reads the game again.
  Future<void> refresh() async {
    if (_closed) return;
    try {
      final g = await api.game(id);
      _contact();
      applyServer(g);
    } on ApiException catch (e) {
      if (e.kind == ApiError.offline) {
        _lostContact();
      } else if (_data == null) {
        _changed(e.message);
      }
    }
  }

  // ---- Actions -----------------------------------------------------------

  @override
  Future<void> move(Move m) async {
    final d = _data;
    if (d == null || !_active || _pending != null) return;
    if (_position.turn != mySide || !_position.isLegal(m)) return;
    final ply = _serverMoves.length;
    // Stop our clock where it is (with the increment the server will add).
    final left = timeLeft(mySide)?.inMilliseconds ?? 0;
    _pendingMyMs = left + (ply >= 2 && !d.daily ? d.incrementMs : 0);
    _pendingAt = _now;
    _pending = m;
    _moves = [..._moves, m];
    _position = _position.play(m);
    _changed();
    try {
      final g = await api.move(id, m.uci, ply);
      _contact();
      applyServer(g);
    } on ApiException catch (e) {
      if (_pending != m) return;
      _takeBack();
      if (e.kind == ApiError.conflict) {
        await refresh();
        _changed('The game moved on before your move arrived. Here is the position now.');
      } else if (e.kind == ApiError.offline) {
        _lostContact();
        _changed('That move didn\'t reach the server. Please try it again.');
      } else {
        _changed(e.message);
      }
    }
  }

  void _takeBack() {
    _pending = null;
    _moves = _serverMoves;
    var pos = Position.initial();
    for (final x in _moves) {
      pos = pos.play(x);
    }
    _position = pos;
  }

  Future<void> _act(Future<OnlineGameData> Function() call) async {
    if (_closed) return;
    try {
      final g = await call();
      _contact();
      applyServer(g);
    } on ApiException catch (e) {
      if (e.kind == ApiError.offline) _lostContact();
      _changed(e.kind == ApiError.offline ? 'Couldn\'t reach the server. Please try again.' : e.message);
    }
  }

  @override
  Future<void> resign() => _act(() => api.resign(id));

  @override
  Future<void> offerDraw() async {
    if (!_active || iOfferDraw) return;
    _offering = true;
    _changed();
    await _act(() => api.draw(id, true));
    _offering = false;
    if (!_closed) notifyListeners();
  }

  @override
  Future<void> answerDraw(bool accept) => _act(() => api.draw(id, accept));

  @override
  Future<void> abort() => _act(() => api.abort(id));

  @override
  Future<void> claimVictory() => _act(() => api.claim(id));

  @override
  Future<void> sendChat(String key) async {
    final text = chatPresets[key];
    if (text == null || _closed) return;
    final line = ChatLine(side: mySide, text: text, at: DateTime.fromMillisecondsSinceEpoch(_now));
    _unsentChat.add(line);
    _changed();
    try {
      final g = await api.chat(id, key);
      _unsentChat.remove(line);
      applyServer(g);
      _changed();
    } on ApiException catch (e) {
      _unsentChat.remove(line);
      _changed(e.kind == ApiError.offline ? 'That message didn\'t send.' : e.message);
    }
  }

  // ---- Rematch -------------------------------------------------------------

  Future<void> _readRematch(String challengeId) async {
    try {
      final c = await api.getChallenge(challengeId);
      if (_closed || _rematchSeen != challengeId) return;
      if (c.fromUser == myUserId) {
        _iAskedRematch = c.open;
      } else {
        _opponentAskedRematch = c.open;
      }
      _changed(_problem);
    } on ApiException {
      // Not shown; asking for a rematch still works.
    }
  }

  @override
  Future<LiveGame?> rematch() async {
    if (!canRematch) return null;
    final waiting = _rematchDone;
    if (waiting != null) return waiting.future;
    RematchResult r;
    try {
      r = await api.rematch(id);
    } on ApiException catch (e) {
      _changed(e.message);
      return null;
    }
    if (_closed) return null;
    if (r.game != null) {
      _rematchOver = true;
      _changed();
      return _spawn(r.game!);
    }
    final c = r.challenge;
    if (c == null) return null;
    _iAskedRematch = true;
    _rematchSeen = c.id;
    final done = _rematchDone = Completer<LiveGame?>();
    _changed();
    _watchRematch(c.id);
    return done.future;
  }

  void _watchRematch(String cid) {
    Future<void> check(OnlineChallenge c) async {
      final done = _rematchDone;
      if (done == null || done.isCompleted) return;
      if (c.status == 'accepted' && c.game.isNotEmpty) {
        _rematchWatch?.cancel();
        try {
          final g = await api.game(c.game);
          _rematchOver = true;
          if (!done.isCompleted) done.complete(_spawn(g));
        } on ApiException catch (e) {
          if (!done.isCompleted) done.complete(null);
          _changed(e.message);
        }
        return;
      }
      if (!c.open) {
        _rematchWatch?.cancel();
        _iAskedRematch = false;
        _rematchOver = true;
        _rematchDone = null;
        if (!done.isCompleted) done.complete(null);
        _changed(c.status == 'declined'
            ? '${opponent.name} said no to a rematch this time.'
            : 'The rematch didn\'t happen this time.');
      }
    }

    final rt = realtime;
    Future<void> poll() async => check(await api.getChallenge(cid));
    if (rt != null) {
      _rematchWatch = rt.watch('challenges/$cid',
          onEvent: (e) => check(OnlineChallenge.fromJson(e.record)),
          poll: poll,
          pollEvery: const Duration(seconds: 3),
          livePollEvery: const Duration(seconds: 10));
    } else {
      Timer.periodic(const Duration(seconds: 3), (t) async {
        if (_closed || _rematchDone == null || _rematchDone!.isCompleted) {
          t.cancel();
          return;
        }
        try {
          await poll();
        } on ApiException {
          // Try again on the next tick.
        }
      });
    }
  }

  ServerGame _spawn(OnlineGameData g) =>
      ServerGame(api: api, realtime: realtime, id: g.id, myUserId: myUserId, initial: g,
          pingEvery: pingEvery, pollEvery: pollEvery);

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    _gameWatch?.cancel();
    _playerWatch?.cancel();
    _rematchWatch?.cancel();
    _ping?.cancel();
    _pollTimer?.cancel();
    final done = _rematchDone;
    if (done != null && !done.isCompleted) done.complete(null);
  }

  @override
  void dispose() {
    close();
    super.dispose();
  }
}
