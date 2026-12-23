// A client for online play on the Learn Chess server (see docs/ONLINE.md):
// the /api/online routes, which change things, and the records API, which
// reads games, challenges and friends.
//
// It uses the account's session token (from the sync service) and the same
// errors as the account client (lib/sync/api.dart), with the server's own
// message when it sends one a learner can read.

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../sync/api.dart';

export '../sync/api.dart' show ApiError, ApiException;

/// A rating settles once its deviation is at or below this (shown without "?").
const settledDeviation = 110.0;

/// The rating speeds, in the order the app shows them.
const onlineSpeeds = ['bullet', 'blitz', 'rapid', 'classical', 'correspondence'];

/// A speed in words.
String speedWord(String speed) => switch (speed) {
      'bullet' => 'Bullet',
      'blitz' => 'Blitz',
      'rapid' => 'Rapid',
      'classical' => 'Classical',
      'correspondence' => 'Daily',
      _ => speed,
    };

/// The speed of a live time control, as the server works it out.
String speedOf(int initialMs, int incrementMs) {
  final secs = (initialMs + 40 * incrementMs) ~/ 1000;
  if (secs < 180) return 'bullet';
  if (secs < 480) return 'blitz';
  if (secs < 1500) return 'rapid';
  return 'classical';
}

/// The days a move a daily game can have.
const dailyDayChoices = [1, 2, 3, 5, 7, 14];

/// A username has 3 to 20 letters, digits, _ or -.
final usernamePattern = RegExp(r'^[A-Za-z0-9_-]{3,20}$');

int _int(Object? v) => v is num ? v.toInt() : (v is String ? int.tryParse(v) ?? 0 : 0);
String _str(Object? v) => v is String ? v : (v == null ? '' : '$v');
bool _bool(Object? v) => v == true;

Map<String, dynamic>? _map(Object? v) => v is Map ? v.map((k, v) => MapEntry('$k', v)) : null;

/// Reads a date as the records API writes it ("2026-12-23 12:00:00.000Z").
DateTime? parseServerDate(Object? v) {
  if (v is! String || v.isEmpty) return null;
  return DateTime.tryParse(v.replaceFirst(' ', 'T'));
}

/// One speed's online rating (Glicko-2).
class OnlineRating {
  const OnlineRating({this.rating = 1500, this.deviation = 350, this.games = 0});

  final double rating;
  final double deviation;

  /// Rated games played at this speed.
  final int games;

  factory OnlineRating.fromJson(Object? j) {
    final m = _map(j) ?? const {};
    return OnlineRating(
      rating: (m['r'] as num?)?.toDouble() ?? 1500,
      deviation: (m['rd'] as num?)?.toDouble() ?? 350,
      games: _int(m['n']),
    );
  }

  int get value => rating.round();
  bool get provisional => deviation > settledDeviation;
  String get text => '$value${provisional ? '?' : ''}';
}

/// A player on the server.
class OnlinePlayer {
  const OnlinePlayer({
    required this.id,
    required this.username,
    this.ratings = const {},
    this.seenAt,
    this.online = false,
  });

  final String id;
  final String username;
  final Map<String, OnlineRating> ratings;

  /// When the player was last seen (server clock), if ever.
  final DateTime? seenAt;

  /// Seen in the last minute, as the server said when this was read. The
  /// records API doesn't say; [isOnline] works it out from [seenAt].
  final bool online;

  OnlineRating rating(String speed) => ratings[speed] ?? const OnlineRating();

  /// Seen within the last minute of [serverNow].
  bool isOnline(DateTime serverNow) {
    final s = seenAt;
    if (s == null) return online;
    return serverNow.difference(s) < const Duration(seconds: 60);
  }

  factory OnlinePlayer.fromJson(Map<String, dynamic> j) {
    final ratings = <String, OnlineRating>{};
    final r = _map(j['ratings']);
    if (r != null) {
      for (final e in r.entries) {
        ratings[e.key] = OnlineRating.fromJson(e.value);
      }
    }
    return OnlinePlayer(
      id: _str(j['id']),
      username: _str(j['username']),
      ratings: ratings,
      seenAt: parseServerDate(j['seenAt']),
      online: _bool(j['online']),
    );
  }
}

/// One preset chat line in a game.
class OnlineChat {
  const OnlineChat({required this.side, required this.key, required this.at});
  final String side; // white | black
  final String key;
  final int at; // ms, server clock
}

/// The rating change written when a rated game ends.
class OnlineRatingChange {
  const OnlineRatingChange({
    required this.white,
    required this.black,
    required this.whiteBefore,
    required this.blackBefore,
  });

  final int white;
  final int black;
  final int whiteBefore;
  final int blackBefore;

  static OnlineRatingChange? fromJson(Object? j) {
    final m = _map(j);
    if (m == null || m['white'] is! num) return null;
    return OnlineRatingChange(
      white: _int(m['white']),
      black: _int(m['black']),
      whiteBefore: _int(m['whiteBefore']),
      blackBefore: _int(m['blackBefore']),
    );
  }
}

/// A game record as the server sends it.
class OnlineGameData {
  const OnlineGameData({
    required this.id,
    required this.whiteId,
    required this.blackId,
    required this.whiteUser,
    required this.blackUser,
    this.white,
    this.black,
    this.initialMs = 0,
    this.incrementMs = 0,
    this.daysPerMove = 0,
    this.speed = '',
    this.rated = false,
    this.status = 'active',
    this.result = '',
    this.termination = '',
    this.moves = const [],
    this.fen = '',
    this.whiteMs = 0,
    this.blackMs = 0,
    this.turnStartedAt = 0,
    this.startedAt = 0,
    this.deadlineAt = 0,
    this.drawOffer = '',
    this.ratingChange,
    this.chat = const [],
    this.rematch = '',
    this.myTurn,
    this.updated = '',
  });

  final String id;

  /// Player ids.
  final String whiteId;
  final String blackId;

  /// Account ids.
  final String whiteUser;
  final String blackUser;

  /// The players, when the answer expanded them.
  final OnlinePlayer? white;
  final OnlinePlayer? black;

  final int initialMs;
  final int incrementMs;

  /// Days a move for a daily game, 0 for a live one.
  final int daysPerMove;
  final String speed;
  final bool rated;

  /// active | finished | aborted
  final String status;

  /// 1-0 | 0-1 | 1/2-1/2 | empty
  final String result;
  final String termination;

  /// UCI moves.
  final List<String> moves;
  final String fen;

  /// Time left when the current turn started.
  final int whiteMs;
  final int blackMs;

  /// Server clock, ms since epoch.
  final int turnStartedAt;
  final int startedAt;
  final int deadlineAt;

  /// white | black | empty
  final String drawOffer;
  final OnlineRatingChange? ratingChange;
  final List<OnlineChat> chat;

  /// The id of a rematch challenge, if someone asked.
  final String rematch;

  /// From the games list: whether it's this player's move.
  final bool? myTurn;

  /// When the record last changed (records API date), to spot stale copies.
  final String updated;

  bool get daily => daysPerMove > 0;
  bool get active => status == 'active';

  /// The side ("white" or "black") the account plays, or null.
  String? sideOf(String userId) => userId == whiteUser ? 'white' : (userId == blackUser ? 'black' : null);

  /// The side to move.
  String get toMove => moves.length.isEven ? 'white' : 'black';

  OnlinePlayer? player(String side) => side == 'white' ? white : black;

  factory OnlineGameData.fromJson(Map<String, dynamic> j) {
    final exp = _map(j['expand']) ?? const {};
    OnlinePlayer? p(String k) {
      final m = _map(exp[k]);
      return m == null ? null : OnlinePlayer.fromJson(m);
    }

    final moves = j['moves'];
    final chat = j['chat'];
    return OnlineGameData(
      id: _str(j['id']),
      whiteId: _str(j['white']),
      blackId: _str(j['black']),
      whiteUser: _str(j['whiteUser']),
      blackUser: _str(j['blackUser']),
      white: p('white'),
      black: p('black'),
      initialMs: _int(j['initialMs']),
      incrementMs: _int(j['incrementMs']),
      daysPerMove: _int(j['daysPerMove']),
      speed: _str(j['speed']),
      rated: _bool(j['rated']),
      status: _str(j['status']).isEmpty ? 'active' : _str(j['status']),
      result: _str(j['result']),
      termination: _str(j['termination']),
      moves: moves is List ? [for (final m in moves) _str(m)] : const [],
      fen: _str(j['fen']),
      whiteMs: _int(j['whiteMs']),
      blackMs: _int(j['blackMs']),
      turnStartedAt: _int(j['turnStartedAt']),
      startedAt: _int(j['startedAt']),
      deadlineAt: _int(j['deadlineAt']),
      drawOffer: _str(j['drawOffer']),
      ratingChange: OnlineRatingChange.fromJson(j['ratingChange']),
      chat: chat is List
          ? [
              for (final c in chat)
                if (_map(c) case final m?)
                  OnlineChat(side: _str(m['side']), key: _str(m['key']), at: _int(m['at'])),
            ]
          : const [],
      rematch: _str(j['rematch']),
      myTurn: j['myTurn'] is bool ? j['myTurn'] as bool : null,
      updated: _str(j['updated']),
    );
  }

  /// This record with the players of [other] when this one came without them
  /// (realtime updates carry no expand unless asked).
  OnlineGameData withPlayersFrom(OnlineGameData? other) {
    if (other == null || (white != null && black != null)) return this;
    return OnlineGameData(
      id: id,
      whiteId: whiteId,
      blackId: blackId,
      whiteUser: whiteUser,
      blackUser: blackUser,
      white: white ?? other.white,
      black: black ?? other.black,
      initialMs: initialMs,
      incrementMs: incrementMs,
      daysPerMove: daysPerMove,
      speed: speed,
      rated: rated,
      status: status,
      result: result,
      termination: termination,
      moves: moves,
      fen: fen,
      whiteMs: whiteMs,
      blackMs: blackMs,
      turnStartedAt: turnStartedAt,
      startedAt: startedAt,
      deadlineAt: deadlineAt,
      drawOffer: drawOffer,
      ratingChange: ratingChange,
      chat: chat,
      rematch: rematch,
      myTurn: myTurn,
      updated: updated,
    );
  }
}

/// A challenge to a game.
class OnlineChallenge {
  const OnlineChallenge({
    required this.id,
    required this.fromId,
    this.toId = '',
    required this.fromUser,
    this.toUser = '',
    this.from,
    this.to,
    this.initialMs = 0,
    this.incrementMs = 0,
    this.daysPerMove = 0,
    this.rated = false,
    this.color = 'random',
    this.status = 'open',
    this.game = '',
    this.rematchOf = '',
    this.expiresAt = 0,
  });

  final String id;
  final String fromId;

  /// Empty for an open link anyone can accept.
  final String toId;
  final String fromUser;
  final String toUser;
  final OnlinePlayer? from;
  final OnlinePlayer? to;
  final int initialMs;
  final int incrementMs;
  final int daysPerMove;
  final bool rated;

  /// The challenger's colour: white | black | random.
  final String color;

  /// open | accepted | declined | canceled | expired
  final String status;

  /// The game, once accepted.
  final String game;
  final String rematchOf;

  /// Server clock, ms.
  final int expiresAt;

  bool get daily => daysPerMove > 0;
  bool get open => status == 'open';
  bool get isLink => toId.isEmpty;

  factory OnlineChallenge.fromJson(Map<String, dynamic> j) {
    final exp = _map(j['expand']) ?? const {};
    OnlinePlayer? p(String k) {
      final m = _map(exp[k]);
      return m == null ? null : OnlinePlayer.fromJson(m);
    }

    return OnlineChallenge(
      id: _str(j['id']),
      fromId: _str(j['from']),
      toId: _str(j['to']),
      fromUser: _str(j['fromUser']),
      toUser: _str(j['toUser']),
      from: p('from'),
      to: p('to'),
      initialMs: _int(j['initialMs']),
      incrementMs: _int(j['incrementMs']),
      daysPerMove: _int(j['daysPerMove']),
      rated: _bool(j['rated']),
      color: _str(j['color']).isEmpty ? 'random' : _str(j['color']),
      status: _str(j['status']).isEmpty ? 'open' : _str(j['status']),
      game: _str(j['game']),
      rematchOf: _str(j['rematchOf']),
      expiresAt: _int(j['expiresAt']),
    );
  }
}

/// A friendship, or a request for one.
class OnlineFriend {
  const OnlineFriend({
    required this.id,
    required this.aId,
    required this.bId,
    required this.aUser,
    required this.bUser,
    this.a,
    this.b,
    required this.requestedBy,
    required this.status,
  });

  final String id;
  final String aId;
  final String bId;
  final String aUser;
  final String bUser;
  final OnlinePlayer? a;
  final OnlinePlayer? b;

  /// The account that asked.
  final String requestedBy;

  /// pending | accepted
  final String status;

  bool get accepted => status == 'accepted';

  /// The other person, seen from [userId]'s account.
  OnlinePlayer? other(String userId) => userId == aUser ? b : a;
  String otherId(String userId) => userId == aUser ? bId : aId;

  factory OnlineFriend.fromJson(Map<String, dynamic> j) {
    final exp = _map(j['expand']) ?? const {};
    OnlinePlayer? p(String k) {
      final m = _map(exp[k]);
      return m == null ? null : OnlinePlayer.fromJson(m);
    }

    return OnlineFriend(
      id: _str(j['id']),
      aId: _str(j['a']),
      bId: _str(j['b']),
      aUser: _str(j['aUser']),
      bUser: _str(j['bUser']),
      a: p('a'),
      b: p('b'),
      requestedBy: _str(j['requestedBy']),
      status: _str(j['status']),
    );
  }
}

/// What a seek answered.
class SeekResult {
  const SeekResult(this.status, [this.game]);

  /// waiting | matched | none
  final String status;
  final OnlineGameData? game;
}

/// What asking for a rematch answered: the new game when the opponent had
/// already asked, otherwise our challenge.
class RematchResult {
  const RematchResult({this.game, this.challenge});
  final OnlineGameData? game;
  final OnlineChallenge? challenge;
}

class OnlineApi {
  OnlineApi(
    String baseUrl, {
    http.Client? client,
    required this.token,
    this.timeout = const Duration(seconds: 20),
    DateTime Function()? now,
  })  : base = baseUrl.endsWith('/') ? baseUrl.substring(0, baseUrl.length - 1) : baseUrl,
        client = client ?? http.Client(),
        _now = now ?? DateTime.now;

  /// The server address, without a trailing slash.
  final String base;
  final http.Client client;

  /// The session token now (it changes when the sync service refreshes it).
  final String? Function() token;
  final Duration timeout;
  final DateTime Function() _now;

  static const _online = '/api/online';
  static const _records = '/api/collections';

  // Server clock ---------------------------------------------------------------

  Duration _offset = Duration.zero;
  int? _bestRtt;
  DateTime? _bestAt;

  /// How far the server's clock is ahead of this device's.
  Duration get serverOffset => _offset;

  /// The server's clock now.
  DateTime get serverNow => _now().add(_offset);
  int get serverNowMs => serverNow.millisecondsSinceEpoch;

  /// The time on this device.
  DateTime get localNow => _now();

  /// Lines the clock up with an answer's serverNow. The answer that came back
  /// fastest in the last minute wins, since its time is the most exact.
  void _learnClock(Object? serverNow, DateTime sent, DateTime received) {
    if (serverNow is! num) return;
    final rtt = received.difference(sent).inMilliseconds;
    final fresh = _bestAt == null || received.difference(_bestAt!) > const Duration(minutes: 1);
    if (!fresh && _bestRtt != null && rtt > _bestRtt!) return;
    final mid = sent.add(Duration(milliseconds: rtt ~/ 2));
    _offset = Duration(milliseconds: serverNow.toInt() - mid.millisecondsSinceEpoch);
    _bestRtt = rtt;
    _bestAt = received;
  }

  /// Sets the offset directly (tests).
  set serverOffset(Duration d) {
    _offset = d;
    _bestRtt = 0;
    _bestAt = _now();
  }

  // Profile and presence ---------------------------------------------------------

  /// This account's player, or null before a username is picked.
  Future<OnlinePlayer?> me() async {
    final j = await _send('GET', '$_online/me');
    final p = _map(j['player']);
    return p == null ? null : OnlinePlayer.fromJson(p);
  }

  /// Picks (or changes) the username.
  Future<OnlinePlayer> setUsername(String username) async {
    final j = await _send('POST', '$_online/profile', body: {'username': username.trim()});
    return OnlinePlayer.fromJson(_need(j['player']));
  }

  /// Marks this player as online.
  Future<void> ping() => _send('POST', '$_online/ping');

  Future<List<OnlinePlayer>> searchPlayers(String q) async {
    final j = await _send('GET', '$_online/players?q=${Uri.encodeQueryComponent(q.trim())}');
    return _list(j['players'], OnlinePlayer.fromJson);
  }

  Future<List<OnlinePlayer>> leaderboard(String speed) async {
    final j = await _send('GET', '$_online/leaderboard?speed=${Uri.encodeQueryComponent(speed)}');
    return _list(j['players'], OnlinePlayer.fromJson);
  }

  Future<OnlinePlayer> player(String id) async =>
      OnlinePlayer.fromJson(await _send('GET', '$_records/players/records/$id'));

  // Pairing ----------------------------------------------------------------------

  /// Asks for (or keeps alive) a seek.
  Future<SeekResult> seek({required int initialMs, required int incrementMs, required bool rated}) async =>
      _seek(await _send('POST', '$_online/seek',
          body: {'initialMs': initialMs, 'incrementMs': incrementMs, 'rated': rated}));

  Future<SeekResult> seekStatus() async => _seek(await _send('GET', '$_online/seek'));

  Future<void> cancelSeek() => _send('DELETE', '$_online/seek');

  SeekResult _seek(Map<String, dynamic> j) {
    final g = _map(j['game']);
    return SeekResult(_str(j['status']), g == null ? null : OnlineGameData.fromJson(g));
  }

  // Games --------------------------------------------------------------------------

  /// The player's own games, newest first, 30 at a time. [status] is
  /// "active", "finished" or null for both; [before] pages on.
  Future<List<OnlineGameData>> games({String? status, int? before}) async {
    final q = [
      if (status != null) 'status=$status',
      if (before != null) 'before=$before',
    ].join('&');
    final j = await _send('GET', '$_online/games${q.isEmpty ? '' : '?$q'}');
    return _list(j['games'], OnlineGameData.fromJson);
  }

  /// One game, with its players.
  Future<OnlineGameData> game(String id) async =>
      OnlineGameData.fromJson(await _send('GET', '$_records/games/records/$id?expand=white,black'));

  Future<OnlineGameData> move(String id, String uci, int ply) =>
      _game('$_online/games/$id/move', {'uci': uci, 'ply': ply});
  Future<OnlineGameData> resign(String id) => _game('$_online/games/$id/resign');
  Future<OnlineGameData> draw(String id, bool accept) => _game('$_online/games/$id/draw', {'accept': accept});
  Future<OnlineGameData> abort(String id) => _game('$_online/games/$id/abort');
  Future<OnlineGameData> claim(String id) => _game('$_online/games/$id/claim');
  Future<OnlineGameData> chat(String id, String key) => _game('$_online/games/$id/chat', {'key': key});

  Future<RematchResult> rematch(String id) async {
    final j = await _send('POST', '$_online/games/$id/rematch');
    final g = _map(j['game']), c = _map(j['challenge']);
    return RematchResult(
      game: g == null ? null : OnlineGameData.fromJson(g),
      challenge: c == null ? null : OnlineChallenge.fromJson(c),
    );
  }

  Future<OnlineGameData> _game(String path, [Map<String, dynamic>? body]) async {
    final j = await _send('POST', path, body: body ?? const {});
    return OnlineGameData.fromJson(_need(j['game']));
  }

  // Challenges -------------------------------------------------------------------

  /// Sends a challenge. With no [to] it is an open link anyone can accept.
  /// [daysPerMove] > 0 makes it a daily game.
  Future<OnlineChallenge> challenge({
    String? to,
    int initialMs = 0,
    int incrementMs = 0,
    int daysPerMove = 0,
    bool rated = false,
    String color = 'random',
  }) async {
    final j = await _send('POST', '$_online/challenges', body: {
      if (to != null && to.trim().isNotEmpty) 'to': to.trim(),
      'initialMs': initialMs,
      'incrementMs': incrementMs,
      'rated': rated,
      'color': color,
      if (daysPerMove > 0) 'daysPerMove': daysPerMove,
    });
    return OnlineChallenge.fromJson(_need(j['challenge']));
  }

  Future<OnlineGameData> acceptChallenge(String id) => _game('$_online/challenges/$id/accept');

  Future<OnlineChallenge> declineChallenge(String id) async =>
      OnlineChallenge.fromJson(_need((await _send('POST', '$_online/challenges/$id/decline'))['challenge']));

  Future<OnlineChallenge> cancelChallenge(String id) async =>
      OnlineChallenge.fromJson(_need((await _send('POST', '$_online/challenges/$id/cancel'))['challenge']));

  /// One challenge (any logged-in account can read one, so a link works).
  Future<OnlineChallenge> getChallenge(String id) async =>
      OnlineChallenge.fromJson(await _send('GET', '$_records/challenges/records/$id?expand=from,to'));

  /// Open challenges sent to or by this account, newest first.
  Future<List<OnlineChallenge>> openChallenges() async {
    final filter = Uri.encodeQueryComponent("status='open'");
    final j = await _send('GET', '$_records/challenges/records?filter=$filter&expand=from,to&sort=-created&perPage=50');
    return _list(j['items'], OnlineChallenge.fromJson);
  }

  // Friends ----------------------------------------------------------------------

  Future<List<OnlineFriend>> friends() async {
    final j = await _send('GET', '$_records/friends/records?expand=a,b&perPage=200');
    return _list(j['items'], OnlineFriend.fromJson);
  }

  /// Asks someone to be friends, or accepts when they already asked.
  Future<OnlineFriend> addFriend(String username) async =>
      OnlineFriend.fromJson(_need((await _send('POST', '$_online/friends', body: {'username': username.trim()}))['friend']));

  Future<OnlineFriend> acceptFriend(String id) async =>
      OnlineFriend.fromJson(_need((await _send('POST', '$_online/friends/$id/accept'))['friend']));

  Future<void> removeFriend(String id) => _send('DELETE', '$_online/friends/$id');

  void close() => client.close();

  // Plumbing -----------------------------------------------------------------------

  static List<T> _list<T>(Object? v, T Function(Map<String, dynamic>) f) =>
      v is List ? [for (final x in v) if (_map(x) case final m?) f(m)] : <T>[];

  static Map<String, dynamic> _need(Object? v) {
    final m = _map(v);
    if (m == null) {
      throw ApiException(ApiError.server, 'The server sent an answer the app doesn\'t understand.');
    }
    return m;
  }

  Future<Map<String, dynamic>> _send(String method, String path, {Map<String, dynamic>? body}) async {
    final t = token();
    if (t == null || t.isEmpty) throw ApiException(ApiError.loggedOut, 'Please log in again.');
    final req = http.Request(method, Uri.parse('$base$path'));
    req.headers['Accept'] = 'application/json';
    req.headers['Authorization'] = t;
    if (body != null) {
      req.headers['Content-Type'] = 'application/json';
      req.body = jsonEncode(body);
    }
    final sent = _now();
    http.Response res;
    try {
      res = await http.Response.fromStream(await client.send(req).timeout(timeout)).timeout(timeout);
    } on TimeoutException {
      throw ApiException(ApiError.offline, 'The server took too long to answer. Try again in a moment.');
    } catch (_) {
      throw ApiException(ApiError.offline, 'Can\'t reach the server. Check your connection and try again.');
    }
    final received = _now();
    Map<String, dynamic> j = {};
    if (res.body.isNotEmpty) {
      try {
        final d = jsonDecode(res.body);
        if (d is Map) j = d.map((k, v) => MapEntry('$k', v));
      } catch (_) {}
    }
    final code = res.statusCode;
    if (code >= 200 && code < 300) {
      _learnClock(j['serverNow'], sent, received);
      return j;
    }
    throw errorFor(code, j);
  }

  /// The error for an answer that isn't a success.
  static ApiException errorFor(int code, Map<String, dynamic> j) {
    final msg = j['message'];
    final message = msg is String && msg.trim().isNotEmpty ? msg.trim() : null;
    if (code == 401) return ApiException(ApiError.loggedOut, 'Please log in again.', status: code);
    if (code == 429) {
      return ApiException(ApiError.tooMany, 'Too many tries in a short time. Wait a moment and try again.',
          status: code);
    }
    if (code == 409) {
      return ApiException(ApiError.conflict, message ?? 'The game moved on. Try again.', status: code);
    }
    if (code == 404) {
      // The records API says "The requested resource wasn't found." for
      // anything missing or out of reach.
      return ApiException(
          ApiError.invalid,
          message != null && !message.startsWith('The requested resource')
              ? message
              : 'We couldn\'t find that. It may have ended or been removed.',
          status: code);
    }
    if (code == 400 || code == 403) {
      return ApiException(ApiError.invalid, message ?? 'That didn\'t work. Please try again.', status: code);
    }
    if (code >= 500) {
      return ApiException(ApiError.server, 'The server had a problem. Try again in a moment.', status: code);
    }
    return ApiException(ApiError.server, 'Something went wrong (error $code). Try again in a moment.', status: code);
  }
}
