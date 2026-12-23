// Records shaped like the Learn Chess server's answers (the records API's
// export, with expand), for the online tests.

Map<String, dynamic> playerJson(
  String id,
  String username, {
  String user = '',
  double rapid = 1500,
  double rd = 350,
  int n = 0,
  String seenAt = '2026-12-23 12:00:00.000Z',
  bool? online,
}) =>
    {
      'collectionId': 'pbc_players',
      'collectionName': 'players',
      'id': id,
      'user': user.isEmpty ? 'u_$id' : user,
      'username': username,
      'uname': username.toLowerCase(),
      'ratings': {
        for (final s in ['bullet', 'blitz', 'classical', 'correspondence']) s: {'r': 1500, 'rd': 350, 'v': 0.06, 'n': 0},
        'rapid': {'r': rapid, 'rd': rd, 'v': 0.06, 'n': n},
      },
      'seenAt': seenAt,
      'created': '2026-12-20 10:00:00.000Z',
      'updated': seenAt,
      'online': ?online,
    };

/// A game between "me" (account u_me, player p_me) and "Rival" (u_rival).
Map<String, dynamic> gameJson({
  String id = 'g1',
  bool meWhite = true,
  List<String> moves = const [],
  String status = 'active',
  String result = '',
  String termination = '',
  int initialMs = 600000,
  int incrementMs = 5000,
  int daysPerMove = 0,
  int whiteMs = 600000,
  int blackMs = 600000,
  int turnStartedAt = 1000000,
  int deadlineAt = 0,
  String drawOffer = '',
  Map<String, dynamic>? ratingChange,
  List<Map<String, dynamic>> chat = const [],
  String rematch = '',
  bool rated = false,
  String updated = '2026-12-23 12:00:00.000Z',
  String rivalSeen = '2026-12-23 12:00:00.000Z',
  bool expand = true,
  bool? myTurn,
}) {
  final me = playerJson('p_me', 'Karan', user: 'u_me');
  final rival = playerJson('p_rival', 'Rival', user: 'u_rival', rapid: 1620, rd: 80, seenAt: rivalSeen);
  return {
    'collectionId': 'pbc_games',
    'collectionName': 'games',
    'id': id,
    'white': meWhite ? 'p_me' : 'p_rival',
    'black': meWhite ? 'p_rival' : 'p_me',
    'whiteUser': meWhite ? 'u_me' : 'u_rival',
    'blackUser': meWhite ? 'u_rival' : 'u_me',
    'initialMs': initialMs,
    'incrementMs': incrementMs,
    'daysPerMove': daysPerMove,
    'speed': daysPerMove > 0 ? 'correspondence' : 'rapid',
    'rated': rated,
    'status': status,
    'result': result,
    'termination': termination,
    'moves': moves,
    'fen': 'rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1',
    'whiteMs': whiteMs,
    'blackMs': blackMs,
    'turnStartedAt': turnStartedAt,
    'startedAt': 900000,
    'deadlineAt': deadlineAt,
    'drawOffer': drawOffer,
    'ratingChange': ratingChange,
    'chat': chat,
    'rematch': rematch,
    'created': '2026-12-23 11:59:00.000Z',
    'updated': updated,
    'myTurn': ?myTurn,
    if (expand)
      'expand': {
        'white': meWhite ? me : rival,
        'black': meWhite ? rival : me,
      },
  };
}

Map<String, dynamic> challengeJson({
  String id = 'c1',
  String from = 'p_rival',
  String fromUser = 'u_rival',
  String to = 'p_me',
  String toUser = 'u_me',
  int initialMs = 600000,
  int incrementMs = 5000,
  int daysPerMove = 0,
  String color = 'white',
  String status = 'open',
  String game = '',
  int expiresAt = 1 << 50,
  bool rated = false,
}) =>
    {
      'collectionId': 'pbc_challenges',
      'collectionName': 'challenges',
      'id': id,
      'from': from,
      'to': to,
      'fromUser': fromUser,
      'toUser': toUser,
      'initialMs': initialMs,
      'incrementMs': incrementMs,
      'daysPerMove': daysPerMove,
      'rated': rated,
      'color': color,
      'status': status,
      'game': game,
      'rematchOf': '',
      'expiresAt': expiresAt,
      'created': '2026-12-23 11:59:00.000Z',
      'updated': '2026-12-23 11:59:00.000Z',
      'expand': {
        if (from == 'p_rival') 'from': playerJson('p_rival', 'Rival', user: 'u_rival'),
        if (from == 'p_me') 'from': playerJson('p_me', 'Karan', user: 'u_me'),
        if (to == 'p_me') 'to': playerJson('p_me', 'Karan', user: 'u_me'),
        if (to == 'p_rival') 'to': playerJson('p_rival', 'Rival', user: 'u_rival'),
      },
    };

Map<String, dynamic> friendJson({
  String id = 'f1',
  String status = 'accepted',
  String requestedBy = 'u_me',
  String rivalSeen = '2026-12-23 12:00:00.000Z',
}) =>
    {
      'collectionId': 'pbc_friends',
      'collectionName': 'friends',
      'id': id,
      'a': 'p_me',
      'b': 'p_rival',
      'aUser': 'u_me',
      'bUser': 'u_rival',
      'requestedBy': requestedBy,
      'status': status,
      'expand': {
        'a': playerJson('p_me', 'Karan', user: 'u_me'),
        'b': playerJson('p_rival', 'Rival', user: 'u_rival', seenAt: rivalSeen),
      },
    };
