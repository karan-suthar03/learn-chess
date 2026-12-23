// One live game against a person, whatever server it is played on.
//
// The game screen (game_screen.dart) only talks to this interface. The
// Learn Chess server (server_game.dart) and Lichess (lib/lichess) each
// implement it.

import 'package:flutter/foundation.dart';

import '../chess/position.dart';

/// Where a live game stands.
enum LiveStatus {
  /// Waiting for the first state from the server.
  connecting,

  /// Being played.
  active,

  /// Over with a result.
  finished,

  /// Called off before it really started (no result, no rating change).
  aborted,
}

/// A short chat line. Only preset lines are sent ([chatPresets]), so nothing
/// a beginner reads or writes can be unkind.
class ChatLine {
  const ChatLine({required this.side, required this.text, required this.at});

  /// Who said it, or null for a note from the server.
  final Side? side;
  final String text;
  final DateTime at;
}

/// The lines a player can send, by key.
const chatPresets = <String, String>{
  'hi': 'Hello!',
  'gl': 'Good luck!',
  'gg': 'Good game!',
  'wp': 'Well played!',
  'thanks': 'Thank you!',
  'oops': 'Oops!',
};

/// One side's player as shown above or below the board.
class LivePlayer {
  const LivePlayer({required this.name, this.rating, this.provisional = false, this.title});

  final String name;

  /// Rating on the server the game is played on, if it has one.
  final int? rating;

  /// The rating is still settling (shown with a "?").
  final bool provisional;

  /// A chess title from Lichess (like "GM"), if any.
  final String? title;

  String get ratingText => rating == null ? '' : '$rating${provisional ? '?' : ''}';
}

abstract class LiveGame extends ChangeNotifier {
  /// The game's id on its server.
  String get id;

  /// Which server: shown as a small label ("Learn Chess" or "Lichess").
  String get serverName;

  /// The side this device plays.
  Side get mySide;

  LivePlayer get me;
  LivePlayer get opponent;

  /// Time control in words, like "10 + 5".
  String get timeControl;

  bool get rated;

  /// Games always start from the normal position.
  String get startFen => Position.initial().fen;

  /// The moves so far, in order.
  List<Move> get moves;

  /// The position after [moves].
  Position get position;

  LiveStatus get status;

  /// Time left for [side] right now (counting down while it is that side's
  /// turn), or null for a game without a clock.
  Duration? timeLeft(Side side);

  /// The side whose clock is running, or null when no clock runs (before
  /// both first moves, or after the end).
  Side? get clockRunning;

  /// 1 for a win, 0.5 for a draw, 0 for a loss, from [mySide]'s view; null
  /// while playing or after an abort.
  double? get myScore;

  /// How it ended, in a short sentence ("Checkmate. White wins.").
  String? get resultText;

  /// Rating change for this device's player after a rated game, like +12.
  int? get myRatingChange;

  bool get opponentOffersDraw;
  bool get iOfferDraw;
  bool get canAbort;

  /// Whether the opponent seems to be connected. When false for a while on
  /// their move, [canClaimVictory] may turn true.
  bool get opponentConnected;
  bool get canClaimVictory;

  /// Whether a rematch can be asked for, and whether the opponent asked.
  bool get canRematch;
  bool get opponentWantsRematch;

  /// Whether this device asked for a rematch and waits for an answer.
  bool get iWantRematch => false;

  /// A daily game: days a move instead of a clock.
  bool get daily => false;

  /// Time left for the side to move to make its move, where the clock
  /// doesn't show it: in a daily game, and before each side's first move in
  /// a live one (the game is called off if it doesn't come). Null otherwise.
  Duration? get moveDeadline => null;

  /// The connection is down and the game is trying to get it back. Moves
  /// may not reach the server until it does.
  bool get reconnecting => false;

  List<ChatLine> get chat;

  /// A problem to show the player (a move the server refused, a lost
  /// connection), cleared on the next change.
  String? get problem;

  /// Sends a move. The game shows it at once and takes it back if the server
  /// refuses it.
  Future<void> move(Move m);
  Future<void> resign();
  Future<void> offerDraw();
  Future<void> answerDraw(bool accept);
  Future<void> abort();
  Future<void> claimVictory();
  Future<void> sendChat(String key);

  /// Asks for (or accepts) a rematch. Completes with the new game once both
  /// players agree, or null if it isn't possible.
  Future<LiveGame?> rematch();

  /// Stops listening to the server. Safe to call more than once.
  void close();
}
