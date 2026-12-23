// One live Lichess game, played through the Board API, behind the app's
// LiveGame interface so the shared game screen can show it.
//
// Lichess is the referee: every state comes from the game's stream
// (GET /api/board/game/stream/{id}). Moves are shown at once and taken back
// if Lichess refuses them.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../chess/position.dart';
import '../online/live_game.dart';
import 'lichess_api.dart';

class LichessGame extends LiveGame {
  LichessGame({
    required this.api,
    required this.id,
    required String myUsername,
    Side? side,
    String? opponentName,
    this.showOpponentChat = false,
    DateTime Function()? now,
    bool connect = true,
  })  : _myId = myUsername.toLowerCase(),
        _myName = myUsername,
        _side = side ?? Side.white,
        _opponentHint = opponentName,
        _now = now ?? DateTime.now {
    if (connect) _connect();
  }

  final LichessApi api;

  @override
  final String id;

  /// Show what Lichess opponents type in the chat. Off by default: only the
  /// app's preset lines and notes from Lichess itself are shown.
  bool showOpponentChat;

  final String _myId;
  final String _myName;
  final String? _opponentHint;
  final DateTime Function() _now;

  Side _side;
  LivePlayer? _white;
  LivePlayer? _black;
  String _timeControl = '';
  bool _rated = false;
  String _startFen = Position.initial().fen;
  Position _startPos = Position.initial();

  List<Move> _moves = const [];
  Position _position = Position.initial();
  Move? _pending;

  LiveStatus _status = LiveStatus.connecting;
  String? _winner;
  String? _resultText;
  int? _ratingChange;

  int? _whiteMs;
  int? _blackMs;
  DateTime _clockAt = DateTime.now();
  bool _hasClock = false;

  bool _wDraw = false;
  bool _bDraw = false;
  bool _iOfferedDraw = false;
  bool _drawOfferSending = false;

  bool _opponentConnected = true;
  bool _canClaim = false;
  Timer? _claimTimer;

  final List<ChatLine> _chat = [];
  final List<String> _myUnconfirmedChat = [];

  String? _problem;

  StreamSubscription<Map<String, dynamic>>? _sub;
  Timer? _retry;
  int _failures = 0;
  bool _closed = false;

  // ---- LiveGame ----------------------------------------------------------

  @override
  String get serverName => 'Lichess';

  @override
  Side get mySide => _side;

  @override
  LivePlayer get me => (_side == Side.white ? _white : _black) ?? LivePlayer(name: _myName);

  @override
  LivePlayer get opponent =>
      (_side == Side.white ? _black : _white) ?? LivePlayer(name: _opponentHint ?? 'Opponent');

  @override
  String get timeControl => _timeControl;

  @override
  bool get rated => _rated;

  @override
  String get startFen => _startFen;

  @override
  List<Move> get moves => List.unmodifiable(_moves);

  @override
  Position get position => _position;

  @override
  LiveStatus get status => _status;

  @override
  Side? get clockRunning {
    if (!_hasClock || _status != LiveStatus.active) return null;
    // Lichess starts the clocks once both sides have made a move.
    if (_moves.length < 2) return null;
    return _position.turn;
  }

  @override
  Duration? timeLeft(Side side) {
    if (!_hasClock) return null;
    final base = side == Side.white ? _whiteMs : _blackMs;
    if (base == null) return null;
    var ms = base;
    if (clockRunning == side) {
      ms -= _now().difference(_clockAt).inMilliseconds;
    }
    return Duration(milliseconds: math.max(0, ms));
  }

  @override
  double? get myScore {
    if (_status != LiveStatus.finished) return null;
    if (_winner == null) return 0.5;
    return _winner == _sideWord(_side) ? 1 : 0;
  }

  @override
  String? get resultText => _resultText;

  @override
  int? get myRatingChange => _ratingChange;

  @override
  bool get opponentOffersDraw =>
      _status == LiveStatus.active && (_side == Side.white ? _bDraw : _wDraw);

  @override
  bool get iOfferDraw =>
      _status == LiveStatus.active && (_iOfferedDraw || (_side == Side.white ? _wDraw : _bDraw));

  @override
  bool get canAbort => _status == LiveStatus.active && _moves.length < 2;

  @override
  bool get opponentConnected => _opponentConnected;

  @override
  bool get canClaimVictory => _status == LiveStatus.active && !_opponentConnected && _canClaim;

  @override
  bool get canRematch => false;

  @override
  bool get opponentWantsRematch => false;

  @override
  List<ChatLine> get chat => List.unmodifiable(_chat);

  @override
  String? get problem => _problem;

  void _changed([String? problem]) {
    _problem = problem;
    if (!_closed) notifyListeners();
  }

  // ---- The stream --------------------------------------------------------

  void _connect() {
    if (_closed) return;
    _sub?.cancel();
    _sub = api.gameStream(id).listen(
      (line) {
        _failures = 0;
        handleLine(line);
      },
      onError: (Object e) {
        if (e is LichessException &&
            (e.kind == LichessError.notFound || e.kind == LichessError.unauthorized)) {
          _sub?.cancel();
          _sub = null;
          if (_status == LiveStatus.connecting) _status = LiveStatus.aborted;
          _changed(e.kind == LichessError.notFound
              ? 'Lichess couldn\'t find this game.'
              : e.message);
          return;
        }
        _dropped();
      },
      onDone: _dropped,
      cancelOnError: true,
    );
  }

  void _dropped() {
    _sub = null;
    if (_closed) return;
    if (_status == LiveStatus.finished || _status == LiveStatus.aborted) return;
    _failures++;
    final seconds = math.min(30, 1 << math.min(_failures - 1, 5));
    _retry?.cancel();
    _retry = Timer(Duration(seconds: seconds), _connect);
    _changed('The connection to Lichess dropped. Trying again…');
  }

  /// Applies one line of the game's stream.
  @visibleForTesting
  void handleLine(Map<String, dynamic> line) {
    if (_closed) return;
    switch (line['type']) {
      case 'gameFull':
        _applyFull(line);
      case 'gameState':
        _applyState(line);
        _changed();
      case 'chatLine':
        _applyChat(line);
      case 'opponentGone':
        _applyGone(line);
    }
  }

  void _applyFull(Map<String, dynamic> j) {
    LivePlayer? player(Object? p) {
      if (p is! Map) return null;
      if (p['aiLevel'] != null) return LivePlayer(name: 'Lichess computer, level ${p['aiLevel']}');
      final name = (p['name'] ?? p['id'] ?? 'Player').toString();
      return LivePlayer(
        name: name,
        rating: p['rating'] is num ? (p['rating'] as num).round() : null,
        provisional: p['provisional'] == true,
        title: p['title'] is String ? p['title'] as String : null,
      );
    }

    final w = j['white'], b = j['black'];
    String? idOf(Object? p) => p is Map ? (p['id'] ?? p['name'])?.toString().toLowerCase() : null;
    if (idOf(w) == _myId) {
      _side = Side.white;
    } else if (idOf(b) == _myId) {
      _side = Side.black;
    }
    _white = player(w);
    _black = player(b);
    _rated = j['rated'] == true;
    final clock = j['clock'];
    if (clock is Map && clock['initial'] is num) {
      _hasClock = true;
      _timeControl = timeControlText((clock['initial'] as num).round(), ((clock['increment'] ?? 0) as num).round());
    } else {
      _hasClock = false;
      _timeControl = j['speed'] == 'correspondence' ? 'Correspondence' : 'No clock';
    }
    final fen = j['initialFen'];
    if (fen is String && fen != 'startpos' && fen.isNotEmpty) {
      try {
        _startPos = Position.fromFen(fen);
        _startFen = fen;
      } on FormatException {
        // Keep the normal start.
      }
    }
    final state = j['state'];
    if (state is Map<String, dynamic>) _applyState(state);
    _changed();
  }

  void _applyState(Map<String, dynamic> s) {
    // Moves.
    final uci = (s['moves'] ?? '').toString().trim();
    final server = <Move>[];
    var pos = _startPos;
    if (uci.isNotEmpty) {
      for (final u in uci.split(RegExp(r'\s+'))) {
        final m = _readUci(pos, u);
        if (m == null) break;
        server.add(m);
        pos = pos.play(m);
      }
    }
    final pending = _pending;
    if (pending != null && server.length == _moves.length - 1 && _samePrefix(server, _moves)) {
      // Our move hasn't come back yet: keep showing it.
      _moves = [...server, pending];
      _position = pos.play(pending);
    } else {
      if (pending != null && server.length >= _moves.length) _pending = null;
      _moves = server;
      _position = pos;
    }

    // Clocks (milliseconds left when this state was sent).
    if (s['wtime'] is num) _whiteMs = (s['wtime'] as num).round();
    if (s['btime'] is num) _blackMs = (s['btime'] as num).round();
    _clockAt = _now();

    // Draw offers.
    _wDraw = s['wdraw'] == true;
    _bDraw = s['bdraw'] == true;
    // Once the offer has reached Lichess, its flags are the truth.
    if (!_drawOfferSending) _iOfferedDraw = false;

    // Status.
    final status = (s['status'] ?? 'started').toString();
    final winner = s['winner'];
    _winner = winner is String ? winner : null;
    switch (status) {
      case 'created':
      case 'started':
        _status = LiveStatus.active;
        _resultText = null;
      case 'aborted':
      case 'noStart':
        _status = LiveStatus.aborted;
        _winner = null;
        _resultText = status == 'noStart'
            ? 'The game was called off: a first move didn\'t come in time.'
            : 'The game was called off before it really started.';
      default:
        _status = LiveStatus.finished;
        _resultText = describeResult(status, _winner);
    }
    if (_status != LiveStatus.active) {
      _claimTimer?.cancel();
      _canClaim = false;
      _pending = null;
      if (_status == LiveStatus.finished && _rated && _ratingChange == null) _fetchRatingChange();
    }
  }

  static bool _samePrefix(List<Move> a, List<Move> b) {
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// Reads a UCI move, also taking castling written as king-takes-rook.
  static Move? _readUci(Position pos, String u) {
    if (u.length < 4) return null;
    Move m;
    try {
      m = Move.parseUci(u);
    } on FormatException {
      return null;
    } on ArgumentError {
      return null;
    }
    final legal = pos.legalMoves();
    if (legal.contains(m)) return m;
    final piece = pos.pieceAt(m.from);
    final target = pos.pieceAt(m.to);
    if (piece?.type == PieceType.king && target?.type == PieceType.rook && target?.side == piece?.side) {
      final kingside = fileOf(m.to) > fileOf(m.from);
      final castle = Move(m.from, m.from + (kingside ? 2 : -2));
      if (legal.contains(castle)) return castle;
    }
    return null;
  }

  static String _sideWord(Side s) => s == Side.white ? 'white' : 'black';

  /// How a game ended, in plain words.
  static String describeResult(String status, String? winner) {
    final w = winner == 'white' ? 'White' : (winner == 'black' ? 'Black' : null);
    final l = winner == 'white' ? 'Black' : (winner == 'black' ? 'White' : null);
    switch (status) {
      case 'mate':
        return w == null ? 'Checkmate.' : 'Checkmate. $w wins.';
      case 'resign':
        return w == null ? 'A player resigned.' : '$l resigned. $w wins.';
      case 'stalemate':
        return 'Stalemate: no legal moves, but no check. It\'s a draw.';
      case 'timeout':
        return w == null ? 'A player left the game. It\'s a draw.' : '$l left the game. $w wins.';
      case 'outoftime':
        return w == null
            ? 'Time ran out, but the other side couldn\'t checkmate. It\'s a draw.'
            : '$l ran out of time. $w wins.';
      case 'draw':
        return 'It\'s a draw.';
      case 'insufficientMaterialClaim':
        return 'Not enough pieces left to checkmate. It\'s a draw.';
      case 'cheat':
        return w == null ? 'Lichess stopped the game.' : 'Lichess stopped the game. $w wins.';
      default:
        return w == null ? 'The game is over.' : 'The game is over. $w wins.';
    }
  }

  void _applyChat(Map<String, dynamic> j) {
    if (j['room'] != null && j['room'] != 'player') return;
    final user = (j['username'] ?? '').toString();
    final text = (j['text'] ?? '').toString();
    if (text.isEmpty) return;
    final at = _now();
    if (user.toLowerCase() == 'lichess') {
      _chat.add(ChatLine(side: null, text: text, at: at));
    } else if (user.toLowerCase() == _myId) {
      // Our own line coming back: it is already shown.
      if (_myUnconfirmedChat.remove(text)) return;
      _chat.add(ChatLine(side: _side, text: text, at: at));
    } else {
      if (!showOpponentChat) return;
      _chat.add(ChatLine(side: _side.opposite, text: text, at: at));
    }
    _changed();
  }

  void _applyGone(Map<String, dynamic> j) {
    final gone = j['gone'] == true;
    _claimTimer?.cancel();
    _opponentConnected = !gone;
    _canClaim = false;
    if (gone) {
      final secs = j['claimWinInSeconds'];
      if (secs is num && secs > 0) {
        _claimTimer = Timer(Duration(milliseconds: (secs * 1000).round()), () {
          _canClaim = true;
          _changed();
        });
      } else if (secs is num) {
        _canClaim = true;
      }
    }
    _changed();
  }

  /// Takes the rating change from the event stream's gameFinish, when it
  /// carries one.
  void applyFinishEvent(Map<String, dynamic> game) {
    final diff = game['ratingDiff'];
    if (diff is num) {
      _ratingChange = diff.round();
      _changed();
    }
  }

  Timer? _ratingTimer;
  void _fetchRatingChange() {
    if (_ratingTimer != null) return;
    // Lichess needs a moment to settle ratings after the last move.
    _ratingTimer = Timer(const Duration(seconds: 2), _readRatingChange);
  }

  Future<void> _readRatingChange() async {
    if (_closed || _ratingChange != null) return;
    try {
      final j = await api.exportGame(id);
      final players = j?['players'];
      final mine = players is Map ? players[_sideWord(_side)] : null;
      final diff = mine is Map ? mine['ratingDiff'] : null;
      if (diff is num && _ratingChange == null) {
        _ratingChange = diff.round();
        _changed();
      }
    } catch (_) {
      // No rating change to show; that's fine.
    }
  }

  // ---- Actions -----------------------------------------------------------

  @override
  Future<void> move(Move m) async {
    if (_status != LiveStatus.active || _pending != null) return;
    if (_position.turn != _side || !_position.isLegal(m)) return;
    // Stop our clock where it is and start theirs from now.
    if (clockRunning == _side) {
      final left = timeLeft(_side)!.inMilliseconds;
      if (_side == Side.white) {
        _whiteMs = left;
      } else {
        _blackMs = left;
      }
    }
    _clockAt = _now();
    _pending = m;
    _moves = [..._moves, m];
    _position = _position.play(m);
    _iOfferedDraw = false;
    _changed();
    try {
      await api.move(id, m.uci);
    } on LichessException catch (e) {
      if (_pending == m && _moves.isNotEmpty && _moves.last == m) {
        _pending = null;
        _moves = _moves.sublist(0, _moves.length - 1);
        var pos = _startPos;
        for (final x in _moves) {
          pos = pos.play(x);
        }
        _position = pos;
        _changed(e.kind == LichessError.offline
            ? 'That move didn\'t reach Lichess. Please try it again.'
            : 'Lichess didn\'t take that move. Please try again.');
      }
    }
  }

  Future<void> _act(Future<void> Function() call, String failed) async {
    try {
      await call();
    } on LichessException catch (e) {
      _changed(e.kind == LichessError.offline ? 'Couldn\'t reach Lichess. Please try again.' : failed);
    }
  }

  @override
  Future<void> resign() => _act(() => api.resign(id), 'Lichess didn\'t take the resignation. Please try again.');

  @override
  Future<void> offerDraw() async {
    if (_status != LiveStatus.active) return;
    _iOfferedDraw = true;
    _drawOfferSending = true;
    _changed();
    try {
      await api.draw(id, true);
    } on LichessException {
      _iOfferedDraw = false;
      _changed('The draw offer didn\'t go through. Please try again.');
    } finally {
      _drawOfferSending = false;
    }
  }

  @override
  Future<void> answerDraw(bool accept) =>
      _act(() => api.draw(id, accept), 'That didn\'t reach Lichess. Please try again.');

  @override
  Future<void> abort() => _act(() => api.abort(id), 'The game can\'t be called off now.');

  @override
  Future<void> claimVictory() => _act(() => api.claimVictory(id), 'The win can\'t be claimed yet.');

  @override
  Future<void> sendChat(String key) async {
    final text = chatPresets[key];
    if (text == null) return;
    _myUnconfirmedChat.add(text);
    _chat.add(ChatLine(side: _side, text: text, at: _now()));
    _changed();
    try {
      await api.chat(id, text);
    } on LichessException {
      _myUnconfirmedChat.remove(text);
      _changed('That message didn\'t send.');
    }
  }

  /// The Board API has no rematch call the app can rely on.
  @override
  Future<LiveGame?> rematch() async => null;

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    _retry?.cancel();
    _claimTimer?.cancel();
    _ratingTimer?.cancel();
    _sub?.cancel();
    _sub = null;
  }

  @override
  void dispose() {
    close();
    super.dispose();
  }
}
