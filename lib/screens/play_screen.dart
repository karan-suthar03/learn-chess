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
import '../online/play_people_card.dart';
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

/// Shows a challenge link the app was opened with (see play_people_card.dart).
/// Here so the home screen can reach it through this deferred library.
Future<void> openPendingChallenge(BuildContext context) => handlePendingChallenge(context);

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
                // People come after the computer players: learning first.
                const SizedBox(height: Gap.l),
                const PlayPeopleCard(),
                if (progress.games.isNotEmpty) ...[
                  const SizedBox(height: Gap.xl),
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
    showDragHandle: true,
    backgroundColor: context.palette.surface,
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.xl),
        child: Readable(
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
    showDragHandle: true,
    backgroundColor: context.palette.surface,
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.xl),
        child: Readable(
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
  const GameScreen({super.key, required this.opponent, required this.learner});
  final Opponent opponent;
  final Side learner;

  @override
  State<GameScreen> createState() => _GameScreenState();
}

class _GameScreenState extends State<GameScreen> {
  final List<Position> _history = [Position.initial()];
  final List<Move> _moves = [];
  late final Bot _bot = botForRating(widget.opponent.rating);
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
    if (_over || _thinking || _pos.turn != widget.learner) return;
    final before = _pos;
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
          _mood = CoachMood.calm;
          _coachLine = 'Good call. Look around: what is safe here?';
        });
        return;
      }
    }
    if (warnings.any((w) => w.kind != coach.CoachWarningKind.allowsMate)) {
      _dropped++;
    }
    _play(m);
    final praise = coach.praise(before, m);
    setState(() {
      if (praise != null) {
        _mood = CoachMood.happy;
        _coachLine = praise;
      } else if (warnings.isEmpty) {
        _mood = CoachMood.calm;
      }
    });
    if (!_checkEnd()) await _botMove();
  }

  Future<bool> _askSure(String message) async {
    final p = context.palette;
    final r = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: p.surface,
      barrierColor: Colors.black.withValues(alpha: 0.15),
      isDismissible: false,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(Gap.xl),
          child: Readable(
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

  void _play(Move m) {
    final capture = _pos.isCapture(m);
    final castle = _pos.isCastling(m);
    final next = _pos.play(m);
    context.app.sounds
        .playForMove(capture: capture, check: next.inCheck(), castle: castle);
    setState(() {
      _history.add(next);
      _moves.add(m);
    });
  }

  Future<void> _botMove() async {
    if (_over) return;
    setState(() => _thinking = true);
    final started = DateTime.now();
    final bot = _bot;
    if (bot is ClubBot) {
      // Earlier positions, so the bot sees repetitions as draws.
      bot.history = _history.sublist(0, _history.length - 1);
    }
    final m = await bot.chooseMove(_pos);
    // A natural pause, so the reply doesn't feel instant.
    final elapsed = DateTime.now().difference(started);
    final pause = Duration(milliseconds: 450 + math.Random().nextInt(500));
    if (elapsed < pause) await Future<void>.delayed(pause - elapsed);
    if (!mounted || _over) return;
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
    if (mounted) _showEnd();
  }

  void _showEnd() {
    final p = context.palette;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: p.surface,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.xl),
          child: Readable(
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

  void _takeBack() {
    if (_thinking || _moves.isEmpty) return;
    setState(() {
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
    if (ok == true && mounted) _endGame(0, 'You resigned.');
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final settings = context.app.progress.settings;
    final board = ChessBoard(
      position: _pos,
      orientation: widget.learner,
      lastMove: _last,
      onMove: _onMove,
      interactive: !_over && !_thinking && _pos.turn == widget.learner,
      marks: _marks,
      arrows: _arrows,
      showCoordinates: settings.coordinates,
      showLegalMoves: settings.legalMoves,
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
          height: 32,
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
    final controls = Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        TextButton.icon(
          onPressed: _moves.isEmpty || _thinking ? null : _takeBack,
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
            Text(widget.opponent.name, style: context.text.titleLarge),
            const SizedBox(width: Gap.s),
            if (_thinking)
              Text('is thinking…', style: context.text.bodySmall)
            else if (_over)
              Text(_status, style: context.text.bodySmall),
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
                      children: [info, const SizedBox(height: Gap.xl), controls],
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
              Readable(child: info),
              const SizedBox(height: Gap.l),
              Center(child: SizedBox(width: size, child: board)),
              const SizedBox(height: Gap.m),
              Readable(child: controls),
            ],
          );
        }),
      ),
    );
  }
}
