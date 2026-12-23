// A small client for the parts of the Lichess API the app uses: the account,
// the Board API (finding, playing and answering games), challenges, and the
// games export. See https://lichess.org/api.
//
// Long-lived answers (the event stream, a game's stream, a seek, a kept-alive
// challenge) come as ndjson: one JSON object per line, with empty lines sent
// now and then to keep the connection open. They are returned as Dart
// streams; cancelling the subscription closes the request, which is also how
// Lichess is told to stop a seek or a challenge.

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../chess/position.dart';

/// Why a call to Lichess failed.
enum LichessError {
  /// No connection, or Lichess didn't answer in time.
  offline,

  /// The sign-in ended or was taken back; sign in again.
  unauthorized,

  /// The game, user or challenge doesn't exist (or is no longer open).
  notFound,

  /// Lichess refused the request ([LichessException.message] says why).
  invalid,

  /// Too many requests in a short time.
  tooMany,

  /// Lichess had a problem of its own.
  server,
}

/// A failed call, with a message a learner can read.
class LichessException implements Exception {
  LichessException(this.kind, this.message, {this.status});

  final LichessError kind;
  final String message;
  final int? status;

  @override
  String toString() => 'LichessException($kind, $status): $message';
}

/// Turns a stream of bytes into the JSON objects of an ndjson answer.
///
/// Lines may be split across chunks (and a character across two chunks);
/// empty keep-alive lines and lines that aren't JSON objects are skipped.
Stream<Map<String, dynamic>> ndjson(Stream<List<int>> bytes) => bytes
    .transform(utf8.decoder)
    .transform(const LineSplitter())
    .map(_readLine)
    .where((j) => j != null)
    .cast<Map<String, dynamic>>();

Map<String, dynamic>? _readLine(String line) {
  final text = line.trim();
  if (text.isEmpty) return null;
  try {
    final value = jsonDecode(text);
    return value is Map<String, dynamic> ? value : null;
  } on FormatException {
    return null;
  }
}

/// Passes [bytes] on, ending with a [TimeoutException] when nothing arrives
/// for [idle].
Stream<List<int>> watchIdle(Stream<List<int>> bytes, Duration idle) {
  late final StreamController<List<int>> out;
  StreamSubscription<List<int>>? sub;
  Timer? timer;
  void arm() {
    timer?.cancel();
    timer = Timer(idle, () {
      sub?.cancel();
      if (out.isClosed) return;
      out.addError(TimeoutException('No data from Lichess', idle));
      out.close();
    });
  }

  out = StreamController<List<int>>(
    onListen: () {
      arm();
      sub = bytes.listen(
        (d) {
          arm();
          out.add(d);
        },
        onError: (Object e, StackTrace st) {
          timer?.cancel();
          if (!out.isClosed) out.addError(e, st);
        },
        onDone: () {
          timer?.cancel();
          if (!out.isClosed) out.close();
        },
      );
    },
    onPause: () {
      timer?.cancel();
      sub?.pause();
    },
    onResume: () {
      arm();
      sub?.resume();
    },
    onCancel: () {
      timer?.cancel();
      return sub?.cancel();
    },
  );
  return out.stream;
}

/// The signed-in Lichess account.
class LichessAccount {
  const LichessAccount({required this.id, required this.username, this.title, this.ratings = const {}});

  /// Lower-case user id.
  final String id;

  /// The name as the player writes it.
  final String username;
  final String? title;

  /// Rating per speed ("rapid", "classical", ...).
  final Map<String, int> ratings;

  factory LichessAccount.fromJson(Map<String, dynamic> j) {
    final ratings = <String, int>{};
    final perfs = j['perfs'];
    if (perfs is Map) {
      for (final e in perfs.entries) {
        final v = e.value;
        if (v is Map && v['rating'] is num) ratings['${e.key}'] = (v['rating'] as num).round();
      }
    }
    final username = (j['username'] ?? j['id'] ?? '').toString();
    return LichessAccount(
      id: (j['id'] ?? username.toLowerCase()).toString(),
      username: username,
      title: j['title'] as String?,
      ratings: ratings,
    );
  }
}

/// A game the account is playing right now (GET /api/account/playing, or an
/// event stream gameStart).
class LichessOngoing {
  const LichessOngoing({
    required this.gameId,
    required this.color,
    required this.opponentName,
    this.opponentRating,
    this.isMyTurn = false,
    this.speed,
    this.rated = false,
    this.standard = true,
    this.realTime = true,
  });

  final String gameId;
  final Side color;
  final String opponentName;
  final int? opponentRating;
  final bool isMyTurn;
  final String? speed;
  final bool rated;

  /// Normal chess (not a variant like Chess960).
  final bool standard;

  /// Played with a clock (not correspondence).
  final bool realTime;

  factory LichessOngoing.fromJson(Map<String, dynamic> j) {
    final opp = j['opponent'];
    String name = 'Opponent';
    int? rating;
    if (opp is Map) {
      final ai = opp['ai'] ?? opp['aiLevel'];
      if (ai != null) {
        name = 'Lichess computer, level $ai';
      } else {
        name = (opp['username'] ?? opp['id'] ?? 'Opponent').toString();
      }
      if (opp['rating'] is num) rating = (opp['rating'] as num).round();
    }
    final variant = j['variant'];
    final variantKey = variant is Map ? variant['key'] : variant;
    final speed = j['speed'] as String?;
    return LichessOngoing(
      gameId: (j['gameId'] ?? j['id'] ?? '').toString(),
      color: j['color'] == 'black' ? Side.black : Side.white,
      opponentName: name,
      opponentRating: rating,
      isMyTurn: j['isMyTurn'] == true,
      speed: speed,
      rated: j['rated'] == true,
      standard: variantKey == null || variantKey == 'standard',
      realTime: speed != 'correspondence',
    );
  }
}

/// A challenge from the event stream (or the answer to creating one).
class LichessChallenge {
  const LichessChallenge({
    required this.id,
    required this.challengerId,
    required this.challengerName,
    this.challengerRating,
    this.challengerTitle,
    this.destId,
    this.destName,
    required this.rated,
    this.limitSeconds,
    this.incrementSeconds,
    this.challengerColor = 'random',
    this.variant = 'standard',
    this.speed,
    this.status,
  });

  final String id;
  final String challengerId;
  final String challengerName;
  final int? challengerRating;
  final String? challengerTitle;

  /// Who it was sent to (null for an open challenge).
  final String? destId;
  final String? destName;
  final bool rated;

  /// Clock, or null for correspondence and unlimited games.
  final int? limitSeconds;
  final int? incrementSeconds;

  /// The colour the challenger asked for: "white", "black" or "random".
  final String challengerColor;
  final String variant;
  final String? speed;
  final String? status;

  bool get standard => variant == 'standard';
  bool get realTime => limitSeconds != null;

  /// Like "10 + 5".
  String get timeControl => limitSeconds == null ? 'No clock' : timeControlText(limitSeconds! * 1000, (incrementSeconds ?? 0) * 1000);

  /// The colour this account would play if it accepts.
  String get myColorIfAccepted => switch (challengerColor) {
        'white' => 'black',
        'black' => 'white',
        _ => 'random',
      };

  factory LichessChallenge.fromJson(Map<String, dynamic> j) {
    final from = j['challenger'] is Map ? j['challenger'] as Map : const {};
    final dest = j['destUser'] is Map ? j['destUser'] as Map : null;
    final tc = j['timeControl'] is Map ? j['timeControl'] as Map : const {};
    final variant = j['variant'];
    final clock = tc['type'] == 'clock';
    return LichessChallenge(
      id: (j['id'] ?? '').toString(),
      challengerId: (from['id'] ?? '').toString(),
      challengerName: (from['name'] ?? from['id'] ?? 'Someone').toString(),
      challengerRating: from['rating'] is num ? (from['rating'] as num).round() : null,
      challengerTitle: from['title'] as String?,
      destId: dest?['id']?.toString(),
      destName: dest?['name']?.toString(),
      rated: j['rated'] == true,
      limitSeconds: clock && tc['limit'] is num ? (tc['limit'] as num).round() : null,
      incrementSeconds: clock && tc['increment'] is num ? (tc['increment'] as num).round() : null,
      challengerColor: (j['color'] ?? 'random').toString(),
      variant: ((variant is Map ? variant['key'] : variant) ?? 'standard').toString(),
      speed: j['speed'] as String?,
      status: j['status'] as String?,
    );
  }
}

/// A finished game from the account's history, ready for review.
class LichessPastGame {
  const LichessPastGame({
    required this.id,
    required this.mySide,
    required this.opponentName,
    this.opponentRating,
    required this.moves,
    required this.myScore,
    required this.rated,
    this.speed,
    this.opening,
    this.playedAt,
    this.status,
  });

  final String id;
  final Side mySide;
  final String opponentName;
  final int? opponentRating;
  final List<Move> moves;

  /// 1 win, 0.5 draw, 0 loss for this account.
  final double myScore;
  final bool rated;
  final String? speed;
  final String? opening;
  final DateTime? playedAt;
  final String? status;

  String get resultWord => myScore == 1 ? 'Won' : (myScore == 0 ? 'Lost' : 'Draw');

  /// Parses one line of the games export, from [username]'s side. Returns
  /// null for games the review screen can't show: variants, games from a set
  /// position, games without moves, or moves that don't parse.
  static LichessPastGame? fromJson(Map<String, dynamic> j, String username) {
    final variant = j['variant'];
    final variantKey = variant is Map ? variant['key'] : variant;
    if (variantKey != null && variantKey != 'standard') return null;
    if (j['initialFen'] != null && j['initialFen'] != startFen) return null;
    final players = j['players'];
    if (players is! Map) return null;
    final white = players['white'], black = players['black'];
    if (white is! Map || black is! Map) return null;
    String? idOf(Map p) {
      final u = p['user'];
      return u is Map ? (u['id'] ?? u['name'])?.toString().toLowerCase() : null;
    }

    final me = username.toLowerCase();
    final Side side;
    if (idOf(white) == me) {
      side = Side.white;
    } else if (idOf(black) == me) {
      side = Side.black;
    } else {
      return null;
    }
    final opp = side == Side.white ? black : white;
    final oppUser = opp['user'];
    final oppName = oppUser is Map
        ? (oppUser['name'] ?? oppUser['id'] ?? 'Opponent').toString()
        : (opp['aiLevel'] != null ? 'Lichess computer, level ${opp['aiLevel']}' : 'Opponent');

    final sans = (j['moves'] ?? '').toString().trim();
    if (sans.isEmpty) return null;
    final moves = <Move>[];
    var pos = Position.initial();
    for (final san in sans.split(RegExp(r'\s+'))) {
      final m = pos.parseSan(san);
      if (m == null) return null;
      moves.add(m);
      pos = pos.play(m);
    }

    final winner = j['winner'];
    final double score;
    if (winner == null) {
      score = 0.5;
    } else {
      score = winner == side.name.toLowerCase() ? 1 : 0;
    }
    final opening = j['opening'];
    final at = j['lastMoveAt'] ?? j['createdAt'];
    return LichessPastGame(
      id: (j['id'] ?? '').toString(),
      mySide: side,
      opponentName: oppName,
      opponentRating: opp['rating'] is num ? (opp['rating'] as num).round() : null,
      moves: moves,
      myScore: score,
      rated: j['rated'] == true,
      speed: j['speed'] as String?,
      opening: opening is Map ? opening['name'] as String? : null,
      playedAt: at is num ? DateTime.fromMillisecondsSinceEpoch(at.round()) : null,
      status: j['status'] as String?,
    );
  }
}

/// "10 + 5" from milliseconds.
String timeControlText(int initialMs, int incrementMs) {
  final s = initialMs ~/ 1000;
  final String base;
  if (s % 60 == 0) {
    base = '${s ~/ 60}';
  } else if (s == 30) {
    base = '½';
  } else if (s == 15) {
    base = '¼';
  } else if (s == 45) {
    base = '¾';
  } else {
    base = (s / 60).toStringAsFixed(1);
  }
  return '$base + ${incrementMs ~/ 1000}';
}

class LichessApi {
  LichessApi({
    http.Client? client,
    this.token,
    Uri? baseUrl,
    this.timeout = const Duration(seconds: 20),
  })  : _client = client ?? http.Client(),
        baseUrl = baseUrl ?? Uri.parse('https://lichess.org');

  final http.Client _client;
  final Uri baseUrl;
  final Duration timeout;

  /// The OAuth access token (sent as `Authorization: Bearer ...`).
  String? token;

  Uri _uri(String path, [Map<String, String>? query]) =>
      baseUrl.replace(path: path, queryParameters: query == null || query.isEmpty ? null : query);

  Map<String, String> _headers({String accept = 'application/json'}) => {
        'Accept': accept,
        if (token != null) 'Authorization': 'Bearer $token',
      };

  // ---- Plain calls -------------------------------------------------------

  Future<Object?> _call(String method, String path,
      {Map<String, String>? form, Map<String, String>? query}) async {
    final req = http.Request(method, _uri(path, query))..headers.addAll(_headers());
    if (form != null) req.bodyFields = form;
    final http.Response res;
    try {
      res = await http.Response.fromStream(await _client.send(req).timeout(timeout)).timeout(timeout);
    } on TimeoutException {
      throw LichessException(LichessError.offline, 'Lichess didn\'t answer. Check your connection and try again.');
    } on http.ClientException {
      throw LichessException(LichessError.offline, 'Couldn\'t reach Lichess. Check your connection and try again.');
    }
    if (res.statusCode >= 200 && res.statusCode < 300) {
      if (res.body.trim().isEmpty) return null;
      try {
        return jsonDecode(res.body);
      } on FormatException {
        return null;
      }
    }
    throw errorFor(res.statusCode, res.body);
  }

  /// Maps an error answer to a readable message.
  static LichessException errorFor(int status, String body) {
    String? said;
    try {
      final j = jsonDecode(body);
      if (j is Map) {
        final e = j['error'] ?? j['error_description'] ?? j['message'];
        if (e is String) {
          said = e;
        } else if (e is Map) {
          // Form errors: {"error": {"field": ["message"]}}.
          final first = e.values.whereType<List>().expand((l) => l).whereType<String>();
          if (first.isNotEmpty) said = first.first;
        }
      }
    } on FormatException {
      // Not JSON.
    }
    switch (status) {
      case 401:
      case 403 when said == null:
        return LichessException(LichessError.unauthorized,
            'Your Lichess sign-in has ended. Please sign in again.',
            status: status);
      case 404:
        return LichessException(LichessError.notFound,
            said == null || said.toLowerCase() == 'not found' ? 'Lichess couldn\'t find that.' : _sentence(said),
            status: status);
      case 429:
        return LichessException(LichessError.tooMany,
            'Lichess asks us to slow down. Please wait a minute and try again.',
            status: status);
    }
    if (status >= 500) {
      return LichessException(LichessError.server,
          'Lichess is having trouble right now. Please try again in a little while.',
          status: status);
    }
    return LichessException(LichessError.invalid,
        said == null ? 'Lichess said no to that.' : 'Lichess said: ${_sentence(said)}',
        status: status);
  }

  static String _sentence(String s) {
    final t = s.trim();
    if (t.isEmpty) return t;
    final first = t[0].toUpperCase() + t.substring(1);
    return RegExp(r'[.!?]$').hasMatch(first) ? first : '$first.';
  }

  // ---- Streams -----------------------------------------------------------

  /// Opens an ndjson answer. Cancelling the subscription closes the request.
  /// HTTP errors arrive as a [LichessException] on the stream.
  ///
  /// When nothing at all (not even a keep-alive line) arrives for
  /// [idleTimeout], the connection counts as lost.
  Stream<Map<String, dynamic>> openStream(String method, String path,
      {Map<String, String>? form, Map<String, String>? query, Duration? idleTimeout = const Duration(seconds: 45)}) {
    final abort = Completer<void>();
    StreamSubscription<Map<String, dynamic>>? sub;
    late final StreamController<Map<String, dynamic>> out;

    Future<void> start() async {
      final req = http.AbortableRequest(method, _uri(path, query), abortTrigger: abort.future)
        ..headers.addAll(_headers(accept: 'application/x-ndjson'));
      if (form != null) req.bodyFields = form;
      final http.StreamedResponse res;
      try {
        res = await _client.send(req).timeout(timeout);
      } on TimeoutException {
        if (!out.isClosed) {
          out.addError(LichessException(LichessError.offline, 'Lichess didn\'t answer. Check your connection and try again.'));
          await out.close();
        }
        return;
      } on http.ClientException {
        if (!out.isClosed && !abort.isCompleted) {
          out.addError(LichessException(LichessError.offline, 'Couldn\'t reach Lichess. Check your connection and try again.'));
        }
        if (!out.isClosed) await out.close();
        return;
      }
      if (abort.isCompleted) return;
      if (res.statusCode < 200 || res.statusCode >= 300) {
        final body = await res.stream.bytesToString().catchError((_) => '');
        if (!out.isClosed) {
          out.addError(errorFor(res.statusCode, body));
          await out.close();
        }
        return;
      }
      final Stream<List<int>> body = idleTimeout == null ? res.stream : watchIdle(res.stream, idleTimeout);
      sub = ndjson(body).listen(
        (e) {
          if (!out.isClosed) out.add(e);
        },
        onError: (Object e) {
          if (out.isClosed || abort.isCompleted) return;
          out.addError(LichessException(LichessError.offline, 'The connection to Lichess was lost.'));
        },
        onDone: () {
          if (!out.isClosed) out.close();
        },
        cancelOnError: true,
      );
    }

    out = StreamController<Map<String, dynamic>>(
      onListen: start,
      onCancel: () async {
        if (!abort.isCompleted) abort.complete();
        await sub?.cancel();
      },
    );
    return out.stream;
  }

  // ---- Account -----------------------------------------------------------

  Future<LichessAccount> account() async {
    final j = await _call('GET', '/api/account');
    if (j is! Map<String, dynamic>) {
      throw LichessException(LichessError.server, 'Lichess sent an answer the app didn\'t understand.');
    }
    return LichessAccount.fromJson(j);
  }

  /// Games in progress, most urgent first.
  Future<List<LichessOngoing>> playing() async {
    final j = await _call('GET', '/api/account/playing', query: {'nb': '20'});
    final list = j is Map ? j['nowPlaying'] : null;
    if (list is! List) return const [];
    return [
      for (final g in list)
        if (g is Map<String, dynamic>) LichessOngoing.fromJson(g),
    ];
  }

  /// The account's event stream: gameStart, gameFinish, challenge,
  /// challengeCanceled, challengeDeclined.
  Stream<Map<String, dynamic>> events() => openStream('GET', '/api/stream/event');

  // ---- Board API ---------------------------------------------------------

  /// Looks for an opponent in the Lichess pool. The stream stays open while
  /// the seek is alive and ends when a game starts (its gameStart comes on
  /// [events]); cancel the subscription to stop looking.
  Stream<Map<String, dynamic>> seek({required int minutes, required int increment, bool rated = false}) =>
      openStream('POST', '/api/board/seek', form: {
        'rated': '$rated',
        'time': '$minutes',
        'increment': '$increment',
        'variant': 'standard',
      });

  /// A game's stream: gameFull first, then gameState, chatLine and
  /// opponentGone lines.
  Stream<Map<String, dynamic>> gameStream(String gameId) =>
      openStream('GET', '/api/board/game/stream/$gameId');

  Future<void> move(String gameId, String uci) => _call('POST', '/api/board/game/$gameId/move/$uci');
  Future<void> resign(String gameId) => _call('POST', '/api/board/game/$gameId/resign');
  Future<void> abort(String gameId) => _call('POST', '/api/board/game/$gameId/abort');

  /// Offers or accepts a draw (true), or declines one (false).
  Future<void> draw(String gameId, bool yes) => _call('POST', '/api/board/game/$gameId/draw/${yes ? 'yes' : 'no'}');
  Future<void> claimVictory(String gameId) => _call('POST', '/api/board/game/$gameId/claim-victory');
  Future<void> chat(String gameId, String text) =>
      _call('POST', '/api/board/game/$gameId/chat', form: {'room': 'player', 'text': text});

  // ---- Challenges --------------------------------------------------------

  /// Challenges [username]. With [keepAlive] the answer is a stream whose
  /// first line is the challenge and whose last is `{"done": "accepted"}`
  /// (or declined, canceled); the challenge stays open while the stream does.
  Stream<Map<String, dynamic>> challenge(
    String username, {
    required int limitSeconds,
    required int incrementSeconds,
    bool rated = false,
    String color = 'random',
    bool keepAlive = true,
  }) =>
      openStream('POST', '/api/challenge/${Uri.encodeComponent(username.trim())}', form: {
        'rated': '$rated',
        'clock.limit': '$limitSeconds',
        'clock.increment': '$incrementSeconds',
        'color': color,
        'variant': 'standard',
        if (keepAlive) 'keepAliveStream': 'true',
      });

  Future<void> acceptChallenge(String id) => _call('POST', '/api/challenge/$id/accept');
  Future<void> declineChallenge(String id, {String? reason}) =>
      _call('POST', '/api/challenge/$id/decline', form: reason == null ? null : {'reason': reason});
  Future<void> cancelChallenge(String id) => _call('POST', '/api/challenge/$id/cancel');

  // ---- Games export ------------------------------------------------------

  /// [username]'s latest finished games, skipping ones the review screen
  /// can't show.
  Future<List<LichessPastGame>> recentGames(String username, {int max = 20}) async {
    final req = http.Request(
        'GET',
        _uri('/api/games/user/${Uri.encodeComponent(username)}', {
          'max': '$max',
          'moves': 'true',
          'clocks': 'false',
          'evals': 'false',
          'opening': 'true',
        }))
      ..headers.addAll(_headers(accept: 'application/x-ndjson'));
    final http.StreamedResponse res;
    try {
      res = await _client.send(req).timeout(timeout);
    } on TimeoutException {
      throw LichessException(LichessError.offline, 'Lichess didn\'t answer. Check your connection and try again.');
    } on http.ClientException {
      throw LichessException(LichessError.offline, 'Couldn\'t reach Lichess. Check your connection and try again.');
    }
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw errorFor(res.statusCode, await res.stream.bytesToString());
    }
    final out = <LichessPastGame>[];
    try {
      await for (final j in ndjson(watchIdle(res.stream, const Duration(seconds: 60)))) {
        final g = LichessPastGame.fromJson(j, username);
        if (g != null) out.add(g);
      }
    } on TimeoutException {
      // Keep what arrived.
    } on http.ClientException {
      if (out.isEmpty) {
        throw LichessException(LichessError.offline, 'The connection to Lichess was lost.');
      }
    }
    return out;
  }

  /// One finished game as JSON (for its rating changes), or null.
  Future<Map<String, dynamic>?> exportGame(String gameId) async {
    final j = await _call('GET', '/game/export/$gameId', query: {'moves': 'false', 'clocks': 'false', 'evals': 'false'});
    return j is Map<String, dynamic> ? j : null;
  }

  void close() => _client.close();
}
