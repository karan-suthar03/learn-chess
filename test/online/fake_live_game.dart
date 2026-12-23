// A LiveGame whose state the test sets directly.

import 'package:learn_chess/chess/position.dart';
import 'package:learn_chess/online/live_game.dart';

class FakeLiveGame extends LiveGame {
  FakeLiveGame({
    this.id = 'fake1',
    this.mySide = Side.white,
    List<String> moves = const [],
    this.status = LiveStatus.active,
    this.clocks = const {Side.white: Duration(minutes: 10), Side.black: Duration(minutes: 10)},
  }) {
    setMoves(moves);
  }

  @override
  final String id;
  @override
  String serverName = 'Learn Chess';
  @override
  Side mySide;
  @override
  LivePlayer me = const LivePlayer(name: 'Karan', rating: 1500, provisional: true);
  @override
  LivePlayer opponent = const LivePlayer(name: 'Rival', rating: 1620);
  @override
  String timeControl = '10 + 5';
  @override
  bool rated = false;
  @override
  LiveStatus status;
  Map<Side, Duration>? clocks;
  @override
  Side? clockRunning;
  @override
  double? myScore;
  @override
  String? resultText;
  @override
  int? myRatingChange;
  @override
  bool opponentOffersDraw = false;
  @override
  bool iOfferDraw = false;
  @override
  bool opponentConnected = true;
  @override
  bool canClaimVictory = false;
  @override
  bool canRematch = false;
  @override
  bool opponentWantsRematch = false;
  @override
  bool daily = false;
  @override
  Duration? moveDeadline;
  @override
  bool reconnecting = false;
  @override
  List<ChatLine> chat = [];
  @override
  String? problem;

  List<Move> _moves = [];
  Position _position = Position.initial();

  @override
  List<Move> get moves => _moves;
  @override
  Position get position => _position;

  @override
  bool get canAbort => status == LiveStatus.active && _moves.length < 2;

  @override
  Duration? timeLeft(Side side) => clocks?[side];

  void setMoves(List<String> uci) {
    var pos = Position.initial();
    final list = <Move>[];
    for (final u in uci) {
      final m = Move.parseUci(u);
      list.add(m);
      pos = pos.play(m);
    }
    _moves = list;
    _position = pos;
  }

  void changed() => notifyListeners();

  // Actions: recorded.
  final calls = <String>[];
  LiveGame? rematchGame;

  @override
  Future<void> move(Move m) async {
    calls.add('move ${m.uci}');
    setMoves([..._moves.map((x) => x.uci), m.uci]);
    notifyListeners();
  }

  @override
  Future<void> resign() async => calls.add('resign');
  @override
  Future<void> offerDraw() async => calls.add('offerDraw');
  @override
  Future<void> answerDraw(bool accept) async => calls.add('answerDraw $accept');
  @override
  Future<void> abort() async => calls.add('abort');
  @override
  Future<void> claimVictory() async => calls.add('claim');
  @override
  Future<void> sendChat(String key) async => calls.add('chat $key');
  @override
  Future<LiveGame?> rematch() async {
    calls.add('rematch');
    return rematchGame;
  }

  bool closed = false;
  @override
  void close() => closed = true;
}
