import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../app/active_clock.dart';
import '../app/app_scope.dart';
import '../app/theme.dart';
import '../board/chess_board.dart';
import '../chess/position.dart';
import '../engine/bot.dart';
import '../engine/club_bot.dart';
import '../engine/coach.dart' as coach;
import '../progress/glicko2.dart';
import '../progress/progress.dart';
import '../ui/widgets.dart';
import 'puzzles_screen.dart';
import 'review_screen.dart';
import 'vision_screen.dart';

/// A computer opponent with a friendly name.
class Opponent {
  const Opponent(this.name, this.rating, this.label, this.blurb, this.piece);
  final String name;
  final int rating;
  final String label;
  final String blurb;
  final PieceType piece;
}

const opponents = [
  Opponent('Pebble', 150, 'Very gentle',
      'Still learning too. Leaves pieces lying around.', PieceType.pawn),
  Opponent('Sprout', 300, 'Gentle',
      'Knows the moves, often misses what you\'re up to.', PieceType.knight),
  Opponent('Willow', 450, 'Easy',
      'Takes free pieces when it sees them.', PieceType.bishop),
  Opponent('Juniper', 600, 'Steady',
      'Rarely gives pieces away. Spots simple mates.', PieceType.rook),
  Opponent('Cedar', 800, 'Tricky',
      'Plays solid moves and punishes loose pieces.', PieceType.queen),
  // From here on the opponents are ClubBot (see docs/BOTS.md).
  Opponent('Maple', 1000, 'Patient',
      'Develops calmly and waits for you to slip.', PieceType.knight),
  Opponent('Birch', 1200, 'Sharp',
      'Spots forks and pins. Keeps an eye on its king.', PieceType.bishop),
  Opponent('Oak', 1400, 'Solid',
      'Hard to knock over. Trades when it is ahead.', PieceType.rook),
  Opponent('Pine', 1600, 'Strong',
      'Plans a few moves ahead and finishes endgames.', PieceType.queen),
  Opponent('Redwood', 1800, 'Deep',
      'Rarely misses a tactic. Squeezes small edges.', PieceType.queen),
  Opponent('Summit', 2000, 'Expert',
      'Plays like a strong club player. A long-term goal.', PieceType.king),
];

/// Whether [o] is open to play now: everyone at or below the learner's
/// game rating, plus the next two above it. Higher ones show as "Later".
bool opponentOpen(Opponent o, Progress progress) {
  final me = progress.gameRating.rating;
  var above = 0;
  for (final x in opponents) {
    if (x.rating <= me) continue;
    above++;
    if (x == o) return above <= 2;
  }
  return true;
}

Opponent recommendedOpponent(Progress progress) {
  if (progress.games.isEmpty) return opponents.first;
  final me = progress.gameRating;
  // Aim for about a 55% expected score.
  Opponent best = opponents.first;
  var bestGap = double.infinity;
  for (final o in opponents) {
    final e = me.expected(Glicko(rating: o.rating.toDouble(), rd: 60));
    final gap = (e - 0.55).abs();
    if (gap < bestGap) {
      bestGap = gap;
      best = o;
    }
  }
  return best;
}

class PlayTab extends StatelessWidget {
  const PlayTab({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final progress = context.app.progress;
    final rec = recommendedOpponent(progress);
    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(Gap.l),
        children: [
          Readable(
            maxWidth: 640,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(Gap.s, Gap.s, Gap.s, Gap.l),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Play', style: context.text.displaySmall),
                      const SizedBox(height: Gap.xs),
                      Text(
                        'Games against friendly computer players. No clock, no pressure. Your coach watches with you.',
                        style: context.text.bodyMedium!.copyWith(color: p.inkSoft),
                      ),
                    ],
                  ),
                ),
                // Puzzle trainer entry.
                const PuzzlesCard(),
                const SizedBox(height: Gap.m),
                // Board vision drills.
                const VisionCard(),
                const SizedBox(height: Gap.xl),
                Text('Games', style: context.text.titleMedium),
                const SizedBox(height: Gap.m),
                _OpponentCard(opponent: rec, recommended: true),
                const SizedBox(height: Gap.xl),
                Text('Everyone', style: context.text.titleMedium),
                const SizedBox(height: Gap.m),
                for (final o in opponents)
                  if (o != rec)
                    Padding(
                      padding: const EdgeInsets.only(bottom: Gap.m),
                      child: _OpponentCard(
                        opponent: o,
                        later: !opponentOpen(o, progress),
                      ),
                    ),
                if (progress.games.isNotEmpty) ...[
                  const SizedBox(height: Gap.l),
                  Text('Your games', style: context.text.titleMedium),
                  const SizedBox(height: Gap.m),
                  for (final g in progress.games.take(15))
                    _GameTile(game: g),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _OpponentCard extends StatelessWidget {
  const _OpponentCard({
    required this.opponent,
    this.recommended = false,
    this.later = false,
  });
  final Opponent opponent;
  final bool recommended;

  /// Shown, but a bit further along the path than the learner is now.
  final bool later;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final o = opponent;
    final card = Panel(
      borderColor: recommended ? p.moss.withValues(alpha: 0.5) : null,
      onTap: () => later ? _showLater(context, o) : startGame(context, o),
      child: Row(
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              color: recommended ? p.mossSoft : p.paper,
              borderRadius: BorderRadius.circular(18),
            ),
            padding: const EdgeInsets.all(6),
            child: PieceIcon(Piece(Side.black, o.piece), size: 44),
          ),
          const SizedBox(width: Gap.l),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (recommended)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text('A GOOD MATCH FOR YOU',
                        style: context.text.labelSmall!.copyWith(color: p.moss)),
                  ),
                Wrap(
                  spacing: Gap.s,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(o.name, style: context.text.titleLarge),
                    Pill(o.label),
                  ],
                ),
                const SizedBox(height: 2),
                Text(o.blurb, style: context.text.bodySmall),
              ],
            ),
          ),
          if (later)
            Text('Later',
                style: context.text.labelMedium!.copyWith(color: p.inkFaint))
          else
            Icon(Icons.chevron_right_rounded, color: p.inkFaint),
        ],
      ),
    );
    return later ? Opacity(opacity: 0.6, child: card) : card;
  }
}

/// A calm note for an opponent that is further along the path.
Future<void> _showLater(BuildContext context, Opponent o) async {
  final me = context.app.progress.gameRating.rating.round();
  final play = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    backgroundColor: context.palette.surface,
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.xl),
        child: _SheetWidth(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${o.name} is for later', style: ctx.text.headlineMedium),
              const SizedBox(height: Gap.s),
              Text(
                '${o.name} plays at about ${o.rating}, and your games put you '
                'near $me for now. Wins against the players just above you '
                'will bring ${o.name} closer.',
                style: ctx.text.bodyMedium!.copyWith(color: ctx.palette.inkSoft),
              ),
              const SizedBox(height: Gap.xl),
              BigButton(
                label: 'Okay',
                onPressed: () => Navigator.pop(ctx, false),
              ),
              const SizedBox(height: Gap.m),
              Center(
                child: TextButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: const Text('Play anyway'),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
  if (play == true && context.mounted) await startGame(context, o);
}

class _GameTile extends StatelessWidget {
  const _GameTile({required this.game});
  final GameRecord game;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final result = game.result == 1
        ? 'Won'
        : game.result == 0
            ? 'Lost'
            : 'Draw';
    final color = game.result == 1
        ? p.moss
        : game.result == 0
            ? p.clay
            : p.inkSoft;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: Gap.s),
      leading: Icon(
          game.result == 1
              ? Icons.emoji_events_outlined
              : Icons.sports_esports_outlined,
          color: color),
      title: Text('$result vs ${game.botName}', style: context.text.titleMedium),
      subtitle: Text(
          '${(game.moves.length / 2).ceil()} moves · ${_ago(game.at)}',
          style: context.text.bodySmall),
      trailing: TextButton(
        onPressed: () => Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => ReviewScreen(
            startFen: game.startFen,
            moves: game.moves.map(Move.parseUci).toList(),
            learner: game.learnerSide == 'w' ? Side.white : Side.black,
            opponentName: game.botName,
            result: game.result,
            savePuzzles: false,
          ),
        )),
        child: const Text('Review'),
      ),
    );
  }

  String _ago(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 2) return 'just now';
    if (d.inHours < 1) return '${d.inMinutes} min ago';
    if (d.inDays < 1) return '${d.inHours} h ago';
    return '${d.inDays} d ago';
  }
}

Future<void> startGame(BuildContext context, Opponent o) async {
  final side = await showModalBottomSheet<Side>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    backgroundColor: context.palette.surface,
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.xl),
        child: _SheetWidth(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Play ${o.name}', style: ctx.text.headlineMedium),
              const SizedBox(height: Gap.s),
              Text('White moves first.',
                  style: ctx.text.bodyMedium!.copyWith(color: ctx.palette.inkSoft)),
              const SizedBox(height: Gap.xl),
              Row(
                children: [
                  Expanded(
                    child: BigButton(
                      label: 'White',
                      outlined: true,
                      onPressed: () => Navigator.pop(ctx, Side.white),
                    ),
                  ),
                  const SizedBox(width: Gap.m),
                  Expanded(
                    child: BigButton(
                      label: 'Black',
                      color: ctx.palette.ink,
                      onPressed: () => Navigator.pop(ctx, Side.black),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: Gap.m),
              TextButton(
                onPressed: () => Navigator.pop(
                    ctx, math.Random().nextBool() ? Side.white : Side.black),
                child: const Text('Surprise me'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
  if (side == null || !context.mounted) return;
  await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => GameScreen(opponent: o, learner: side)));
}

class GameScreen extends StatefulWidget {
  const GameScreen({
    super.key,
    required this.opponent,
    required this.learner,
    this.makeBot,
  });
  final Opponent opponent;
  final Side learner;

  /// The computer player; by default one that fits the opponent's rating.
  final Bot Function()? makeBot;

  @override
  State<GameScreen> createState() => _GameScreenState();
}

class _GameScreenState extends State<GameScreen> {
  final List<Position> _history = [Position.initial()];
  final List<Move> _moves = [];
  late Bot _bot = _newBot();
  Bot _newBot() =>
      widget.makeBot?.call() ?? botForRating(widget.opponent.rating);

  /// Changes when the computer's turn is called off, so its late answer is
  /// ignored.
  int _turnToken = 0;

  /// The learner's move, on the board but still being checked by the coach.
  Move? _trying;
  bool _animate = true;
  final ActiveClock _clock = ActiveClock()..start();
  bool _thinking = false;
  bool _over = false;
  double? _result;
  String _status = '';
  String _coachLine = 'Take your time. I\'ll speak up if a move looks risky.';
  CoachMood _mood = CoachMood.calm;
  Map<int, MarkKind> _marks = {};
  List<BoardArrow> _arrows = [];
  int _dropped = 0;
  int _takebacks = 0;

  Position get _pos => _history.last;
  Move? get _last => _moves.isEmpty ? null : _moves.last;

  @override
  void initState() {
    super.initState();
    if (widget.learner == Side.black) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _botMove());
    }
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  bool get _coachOn => context.app.progress.settings.coach;

  Future<void> _onMove(Move m) async {
    if (_over ||
        _thinking ||
        _trying != null ||
        _pos.turn != widget.learner) {
      return;
    }
    final before = _pos;
    final since = Stopwatch()..start();
    // Let the piece land first: the coach's check can take a moment.
    _moveSound(m);
    setState(() {
      _trying = m;
      _animate = true;
    });
    await Future<void>.delayed(Motion.medium);
    if (!mounted || _over) return;
    final warnings = coach.checkMove(before, m)
        .where((w) =>
            w.kind == coach.CoachWarningKind.allowsMate ||
            w.kind == coach.CoachWarningKind.hangsPiece ||
            w.kind == coach.CoachWarningKind.ignoresThreat)
        .toList();
    if (warnings.isNotEmpty && _coachOn) {
      final w = warnings.first;
      setState(() {
        _marks = {for (final s in w.squares) s: MarkKind.bad};
        _arrows = [
          for (final a in w.arrows) BoardArrow(a.from, a.to, kind: MarkKind.bad)
        ];
        _mood = CoachMood.concerned;
        _coachLine = w.message;
      });
      final play = await _askSure(w.message);
      if (!mounted) return;
      setState(() {
        _marks = {};
        _arrows = [];
      });
      if (!play) {
        setState(() {
          _trying = null;
          _animate = false; // The piece goes back; nothing else moves.
          _mood = CoachMood.calm;
          _coachLine = 'Good call. Look around: what is safe here?';
        });
        return;
      }
    }
    if (warnings.any((w) => w.kind != coach.CoachWarningKind.allowsMate)) {
      _dropped++;
    }
    _play(m, sound: false);
    final praise = coach.praise(before, m);
    setState(() {
      if (praise != null) {
        _mood = CoachMood.happy;
        _coachLine = praise;
      } else if (warnings.isEmpty) {
        _mood = CoachMood.calm;
      }
    });
    if (!_checkEnd()) await _botMove(since);
  }

  Future<bool> _askSure(String message) async {
    final p = context.palette;
    final r = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: p.surface,
      barrierColor: Colors.black.withValues(alpha: 0.15),
      isDismissible: false,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(Gap.xl),
          child: _SheetWidth(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CoachSays('Are you sure?', mood: CoachMood.concerned, secondary: message),
                const SizedBox(height: Gap.xl),
                Row(
                  children: [
                    Expanded(
                      child: BigButton(
                        label: 'Play it anyway',
                        outlined: true,
                        onPressed: () => Navigator.pop(ctx, true),
                      ),
                    ),
                    const SizedBox(width: Gap.m),
                    Expanded(
                      child: BigButton(
                        label: 'Take it back',
                        onPressed: () => Navigator.pop(ctx, false),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    return r ?? false;
  }

  void _moveSound(Move m) => context.app.sounds.playForMove(
      capture: _pos.isCapture(m),
      check: _pos.play(m).inCheck(),
      castle: _pos.isCastling(m));

  void _play(Move m, {bool sound = true}) {
    if (sound) _moveSound(m);
    final next = _pos.play(m);
    setState(() {
      _trying = null;
      _animate = true;
      _history.add(next);
      _moves.add(m);
    });
  }

  /// At least this long from the learner's move to the reply, so it doesn't
  /// feel instant. Long thinks get nothing added.
  static const _shortestTurn = Duration(milliseconds: 500);

  /// Calls off the computer's turn, if it is thinking.
  void _stopBot() {
    _turnToken++;
    if (!_thinking) return;
    _thinking = false;
    _bot = _newBot(); // The old one may still be busy with its search.
  }

  Future<void> _botMove([Stopwatch? since]) async {
    if (_over) return;
    final clock = since ?? (Stopwatch()..start());
    final token = ++_turnToken;
    bool calledOff() => !mounted || token != _turnToken;
    setState(() => _thinking = true);
    // Draw the learner's move and the thinking strip before any hard work.
    await WidgetsBinding.instance.endOfFrame;
    if (calledOff()) return;
    final bot = _bot;
    if (bot is ClubBot) {
      // Earlier positions, so the bot sees repetitions as draws.
      bot.history = _history.sublist(0, _history.length - 1);
    }
    final legal = _pos.legalMoves();
    Move? m;
    try {
      m = await bot.chooseMove(_pos);
    } catch (e) {
      debugPrint('Bot failed: $e');
    }
    if (calledOff()) return;
    if (m == null || !_pos.isLegal(m)) {
      // Never leave the game stuck: any legal move will do.
      m = legal[math.Random().nextInt(legal.length)];
    }
    final left = _shortestTurn - clock.elapsed;
    if (left > Duration.zero) await Future<void>.delayed(left);
    if (calledOff()) return;
    _play(m);
    setState(() => _thinking = false);
    _checkEnd();
  }

  bool _checkEnd() {
    final p = _pos;
    String? status;
    double? result;
    if (p.isCheckmate) {
      final learnerWon = p.turn != widget.learner;
      result = learnerWon ? 1 : 0;
      status = learnerWon ? 'Checkmate. You won.' : 'Checkmate. ${widget.opponent.name} won.';
    } else if (p.isStalemate) {
      result = 0.5;
      status = 'Stalemate. It\'s a draw.';
    } else if (p.hasInsufficientMaterial) {
      result = 0.5;
      status = 'Not enough pieces left to checkmate. A draw.';
    } else if (p.halfmoveClock >= 100) {
      result = 0.5;
      status = 'Fifty moves without a capture or pawn move. A draw.';
    } else if (_history.where((h) => h.repetitionKey == p.repetitionKey).length >= 3) {
      result = 0.5;
      status = 'The same position three times. A draw.';
    }
    if (result == null) return false;
    _endGame(result, status!);
    return true;
  }

  Future<void> _endGame(double result, String status) async {
    setState(() {
      _stopBot();
      _trying = null;
      _over = true;
      _result = result;
      _status = status;
      _mood = result == 1 ? CoachMood.happy : CoachMood.calm;
      _coachLine = result == 1
          ? 'Well played. Let\'s look at the key moments.'
          : result == 0
              ? 'Every loss teaches something. Let\'s see what happened.'
              : 'A fair result. Want to see the key moments?';
    });
    _clock.stop();
    final app = context.app;
    app.sounds.gameEnd();
    final progress = app.progress;
    final record = GameRecord(
      at: progress.now,
      botName: widget.opponent.name,
      botRating: widget.opponent.rating,
      learnerSide: widget.learner.letter,
      result: result,
      moves: _moves.map((m) => m.uci).toList(),
      startFen: startFen,
      piecesDropped: _dropped,
    );
    if (_takebacks == 0) {
      progress.recordGame(record);
    } else {
      progress.games.insert(0, record);
    }
    progress.recordActivity(
      _clock.elapsed,
      area: ActivityArea.games,
      detail: widget.opponent.name,
      good: result == 1 ? 1 : 0,
    );
    await progress.save();
    if (!mounted) return;
    await Future<void>.delayed(const Duration(milliseconds: 600));
    if (mounted && _over) _showEnd();
  }

  void _showEnd() {
    final p = context.palette;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: p.surface,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.xl),
          child: _SheetWidth(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CoachAvatar(
                    size: 72,
                    mood: _result == 1 ? CoachMood.happy : CoachMood.calm),
                const SizedBox(height: Gap.m),
                Text(_status,
                    style: ctx.text.headlineMedium, textAlign: TextAlign.center),
                const SizedBox(height: Gap.s),
                Text(_coachLine,
                    style: ctx.text.bodyMedium!.copyWith(color: p.inkSoft),
                    textAlign: TextAlign.center),
                const SizedBox(height: Gap.xl),
                BigButton(
                  label: 'Review the game',
                  onPressed: () {
                    Navigator.pop(ctx);
                    _openReview();
                  },
                ),
                const SizedBox(height: Gap.m),
                BigButton(
                  label: 'Play again',
                  outlined: true,
                  onPressed: () {
                    Navigator.pop(ctx);
                    Navigator.of(context).pushReplacement(MaterialPageRoute(
                      builder: (_) => GameScreen(
                          opponent: widget.opponent,
                          learner: widget.learner.opposite),
                    ));
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _openReview() {
    Navigator.of(context).pushReplacement(MaterialPageRoute(
      builder: (_) => ReviewScreen(
        startFen: startFen,
        moves: _moves,
        learner: widget.learner,
        opponentName: widget.opponent.name,
        result: _result ?? 0.5,
        savePuzzles: true,
      ),
    ));
  }

  /// Needs a move of the learner's to undo: as Black, taking back only the
  /// computer's first move would leave nobody to play.
  bool get _canTakeBack =>
      _trying == null &&
      _moves.length > (_pos.turn == widget.learner ? 1 : 0);

  void _takeBack() {
    if (!_canTakeBack) return;
    setState(() {
      _stopBot();
      _animate = false;
      // Undo the bot's reply and the learner's move.
      var n = _pos.turn == widget.learner ? 2 : 1;
      while (n-- > 0 && _moves.isNotEmpty) {
        _moves.removeLast();
        _history.removeLast();
      }
      _takebacks++;
      _over = false;
      _mood = CoachMood.calm;
      _coachLine = 'Taken back. Have another look.';
    });
  }

  Future<void> _resign() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: ctx.palette.surface,
        title: Text('Resign this game?', style: ctx.text.headlineSmall),
        content: Text('You can still review it afterwards.',
            style: ctx.text.bodyMedium),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Keep playing')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text('Resign', style: TextStyle(color: ctx.palette.clay))),
        ],
      ),
    );
    if (ok == true && mounted && !_over) _endGame(0, 'You resigned.');
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final settings = context.app.progress.settings;
    final board = ChessBoard(
      position: _trying == null ? _pos : _pos.play(_trying!),
      orientation: widget.learner,
      lastMove: _trying ?? _last,
      animateLastMove: _animate,
      onMove: _onMove,
      interactive: !_over &&
          !_thinking &&
          _trying == null &&
          _pos.turn == widget.learner,
      marks: _marks,
      arrows: _arrows,
      showCoordinates: settings.coordinates,
      showLegalMoves: settings.legalMoves,
    );
    final turn = _TurnStrip(
      side: _pos.turn,
      state: _over
          ? _Turn.over
          : _pos.turn == widget.learner
              ? _Turn.yours
              : _Turn.thinking,
      text: _over
          ? _status
          : _pos.turn == widget.learner
              ? 'Your turn'
              : '${widget.opponent.name} is thinking',
    );
    final sanMoves = <String>[];
    for (var i = 0; i < _moves.length; i++) {
      sanMoves.add(_history[i].san(_moves[i]));
    }
    final info = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        CoachSays(_coachLine, mood: _mood),
        const SizedBox(height: Gap.m),
        SizedBox(
          height: math.max(32, MediaQuery.textScalerOf(context).scale(20) + 8),
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            reverse: true,
            itemCount: (sanMoves.length / 2).ceil(),
            separatorBuilder: (_, _) => const SizedBox(width: Gap.m),
            itemBuilder: (_, i) {
              final idx = (sanMoves.length / 2).ceil() - 1 - i;
              final w = sanMoves[idx * 2];
              final b = idx * 2 + 1 < sanMoves.length ? sanMoves[idx * 2 + 1] : '';
              return Center(
                child: Text('${idx + 1}. $w $b',
                    style: context.text.bodySmall!.copyWith(
                        fontFeatures: const [FontFeature.tabularFigures()])),
              );
            },
          ),
        ),
      ],
    );
    // Wraps on narrow screens and with large text.
    final controls = Wrap(
      alignment: WrapAlignment.spaceEvenly,
      children: [
        TextButton.icon(
          onPressed: _canTakeBack ? _takeBack : null,
          icon: const Icon(Icons.undo_rounded),
          label: const Text('Take back'),
        ),
        TextButton.icon(
          onPressed: () {
            final s = context.app.progress.settings;
            setState(() => s.coach = !s.coach);
            context.app.progress.save();
          },
          icon: Icon(settings.coach
              ? Icons.record_voice_over_rounded
              : Icons.voice_over_off_rounded),
          label: Text(settings.coach ? 'Coach on' : 'Coach off'),
        ),
        if (!_over)
          TextButton.icon(
            onPressed: _resign,
            icon: const Icon(Icons.flag_outlined),
            label: const Text('Resign'),
          )
        else
          TextButton.icon(
            onPressed: _openReview,
            icon: const Icon(Icons.insights_rounded),
            label: const Text('Review'),
          ),
      ],
    );
    return Scaffold(
      backgroundColor: p.paper,
      appBar: AppBar(
        title: Row(
          children: [
            PieceIcon(Piece(Side.black, widget.opponent.piece), size: 28),
            const SizedBox(width: Gap.s),
            Flexible(
              child: Text(widget.opponent.name,
                  style: context.text.titleLarge,
                  overflow: TextOverflow.ellipsis),
            ),
          ],
        ),
      ),
      body: SafeArea(
        child: LayoutBuilder(builder: (context, c) {
          final wide = c.maxWidth > 860;
          if (wide) {
            return Padding(
              padding: const EdgeInsets.all(Gap.xl),
              child: Row(
                children: [
                  Expanded(
                    flex: 6,
                    child: Center(
                      child: ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: c.maxHeight - Gap.xxl),
                        child: board,
                      ),
                    ),
                  ),
                  const SizedBox(width: Gap.xxl),
                  Expanded(
                    flex: 4,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        turn,
                        const SizedBox(height: Gap.l),
                        info,
                        const SizedBox(height: Gap.xl),
                        controls,
                      ],
                    ),
                  ),
                ],
              ),
            );
          }
          final size = math.min(c.maxWidth - Gap.l * 2, c.maxHeight * 0.62);
          return ListView(
            padding: const EdgeInsets.all(Gap.l),
            children: [
              // The board stays put; the coach's changing text goes below.
              Center(child: SizedBox(width: size, child: turn)),
              const SizedBox(height: Gap.s),
              Center(child: SizedBox(width: size, child: board)),
              const SizedBox(height: Gap.s),
              Readable(
                child: SizedBox(width: double.infinity, child: controls),
              ),
              const SizedBox(height: Gap.s),
              Readable(child: info),
            ],
          );
        }),
      ),
    );
  }
}

enum _Turn { yours, thinking, over }

/// Whose turn it is, next to the board: filled when it is the learner's,
/// with moving dots while the computer thinks. Always the same height.
class _TurnStrip extends StatelessWidget {
  const _TurnStrip({required this.side, required this.state, required this.text});
  final Side side;
  final _Turn state;
  final String text;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final yours = state == _Turn.yours;
    return Semantics(
      liveRegion: true,
      child: AnimatedContainer(
        duration: Motion.medium,
        height: math.max(44, MediaQuery.textScalerOf(context).scale(34) + 10),
        padding: const EdgeInsets.symmetric(horizontal: Gap.m),
        decoration: BoxDecoration(
          color: yours ? p.moss : p.surface,
          borderRadius: BorderRadius.circular(Radii.s),
          border: Border.all(color: yours ? p.moss : p.line, width: 1.5),
        ),
        child: Row(
          children: [
            Container(
              width: 18,
              height: 18,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: side == Side.white ? Colors.white : const Color(0xFF2A2823),
                border: Border.all(color: p.inkFaint, width: 1.5),
              ),
            ),
            const SizedBox(width: Gap.s + 2),
            Flexible(
              child: Text(text,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.titleMedium!.copyWith(
                      color: yours ? p.surface : p.ink,
                      fontSize: state == _Turn.over ? 14 : null,
                      height: 1.2)),
            ),
            if (state == _Turn.thinking) ...[
              const SizedBox(width: Gap.s),
              const ThinkingDots(),
            ],
          ],
        ),
      ),
    );
  }
}

/// Three dots that hop in turn, for as long as they are on screen.
class ThinkingDots extends StatefulWidget {
  const ThinkingDots({super.key});

  @override
  State<ThinkingDots> createState() => _ThinkingDotsState();
}

class _ThinkingDotsState extends State<ThinkingDots>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 1100))
    ..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = context.palette.moss;
    return ExcludeSemantics(
      child: AnimatedBuilder(
        animation: _c,
        builder: (_, _) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < 3; i++)
              Builder(builder: (_) {
                final t = (_c.value - i * 0.16) % 1.0;
                final hop = t < 0.5 ? math.sin(t * 2 * math.pi) : 0.0;
                return Transform.translate(
                  offset: Offset(0, -6 * hop),
                  child: Container(
                    width: 8,
                    height: 8,
                    margin: const EdgeInsets.symmetric(horizontal: 2),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: color.withValues(alpha: 0.45 + 0.55 * hop),
                    ),
                  ),
                );
              }),
          ],
        ),
      ),
    );
  }
}

/// Reading width for a bottom sheet, only as tall as its content ([Readable]
/// centres, which stretches a sheet over the board); scrolls when that is
/// more than the screen.
class _SheetWidth extends StatelessWidget {
  const _SheetWidth({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Align(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: SingleChildScrollView(child: child),
        ),
      );
}
