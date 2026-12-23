// The board, clocks and controls for one live game against a person, on the
// Learn Chess server or on Lichess (anything behind LiveGame).
//
// Fair play: against a person there are no coach hints, no evaluations and
// no engine help while the game is on. The coach comes in afterwards, in the
// review.

import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../app/app_scope.dart';
import '../app/theme.dart';
import '../board/chess_board.dart';
import '../chess/position.dart';
import '../progress/progress.dart';
import '../screens/review_screen.dart';
import '../ui/widgets.dart';
import 'live_game.dart';
import 'online_local.dart';
import 'server_game.dart';

/// Low time: the clock turns this colour below it.
const lowTime = Duration(seconds: 20);

/// A clock in words: 9:59, 0:19.4 under ten seconds, 1:02:00 over an hour.
String clockText(Duration d) {
  final ms = d.inMilliseconds;
  if (ms < 10000) {
    final tenths = (ms / 100).floor();
    return '0:0${tenths ~/ 10}.${tenths % 10}';
  }
  final total = (ms / 1000).ceil();
  final h = total ~/ 3600, m = (total % 3600) ~/ 60, s = total % 60;
  final ss = s.toString().padLeft(2, '0');
  if (h > 0) return '$h:${m.toString().padLeft(2, '0')}:$ss';
  return '$m:$ss';
}

/// Time left to move, in words: "2 days left", "5 hours left", "3 min left".
String deadlineText(Duration d) {
  // A fresh 2-day turn reads "2 days left", not "47 hours left".
  if (d.inHours >= 47) return '${(d.inMinutes / 1440).round()} days left';
  if (d.inHours >= 2) return '${d.inHours} hours left';
  if (d.inHours == 1) return '1 hour left';
  if (d.inMinutes >= 1) return '${d.inMinutes} min left';
  return '${d.inSeconds} s left';
}

class OnlineGameScreen extends StatefulWidget {
  const OnlineGameScreen({super.key, required this.game, this.reviewScreen});

  final LiveGame game;

  /// Builds the review for a finished game (the coach's review by default).
  final Widget Function(LiveGame game, bool savePuzzles)? reviewScreen;

  @override
  State<OnlineGameScreen> createState() => _OnlineGameScreenState();
}

class _OnlineGameScreenState extends State<OnlineGameScreen> with WidgetsBindingObserver {
  late LiveGame _game = widget.game;

  /// Rematch games this screen started (it closes them).
  final List<LiveGame> _owned = [];
  Timer? _tick;
  late int _plies = _game.moves.length;
  late LiveStatus _status = _game.status;
  late bool _drawOffered = _game.opponentOffersDraw;
  bool _rematching = false;
  bool _leaving = false;
  final Stopwatch _played = Stopwatch()..start();

  @override
  void initState() {
    super.initState();
    _game.addListener(_onChange);
    _startTick();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Back from the background: catch up at once.
    if (state != AppLifecycleState.resumed) return;
    final g = _game;
    if (g is ServerGame) {
      g.realtime?.reconnect();
      g.refresh();
    }
  }

  @override
  void didUpdateWidget(OnlineGameScreen old) {
    super.didUpdateWidget(old);
    if (old.game != widget.game && _owned.isEmpty) _switchTo(widget.game);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _tick?.cancel();
    _game.removeListener(_onChange);
    for (final g in _owned) {
      g.close();
    }
    super.dispose();
  }

  AppScope? get _scope => context.getInheritedWidgetOfExactType<AppScope>();

  bool get _active => _game.status == LiveStatus.active;

  void _startTick() {
    _tick?.cancel();
    if (_game.status == LiveStatus.finished || _game.status == LiveStatus.aborted) return;
    // Often enough for tenths of a second on a low clock.
    _tick = Timer.periodic(const Duration(milliseconds: 200), (_) {
      if (!mounted) return;
      final running = _game.clockRunning != null || _game.moveDeadline != null || !_game.opponentConnected;
      if (running) setState(() {});
    });
  }

  void _switchTo(LiveGame g) {
    _game.removeListener(_onChange);
    _game = g;
    _plies = g.moves.length;
    _status = g.status;
    _drawOffered = g.opponentOffersDraw;
    g.addListener(_onChange);
    _played
      ..reset()
      ..start();
    _startTick();
  }

  void _onChange() {
    if (!mounted) return;
    final g = _game;
    final sounds = _scope?.sounds;
    final n = g.moves.length;
    if (n > _plies && sounds != null) {
      var before = Position.fromFen(g.startFen);
      for (final m in g.moves.take(n - 1)) {
        before = before.play(m);
      }
      final m = g.moves.last;
      sounds.playForMove(
          capture: before.isCapture(m), check: before.play(m).inCheck(), castle: before.isCastling(m));
    }
    _plies = n;
    if (g.opponentOffersDraw && !_drawOffered) sounds?.notify();
    _drawOffered = g.opponentOffersDraw;
    if (g.status != _status) {
      final ended = g.status == LiveStatus.finished || g.status == LiveStatus.aborted;
      if (ended && _status != LiveStatus.connecting) sounds?.gameEnd();
      if (g.status == LiveStatus.finished && n >= 2) _recordPractice(g);
      _status = g.status;
      if (ended) _tick?.cancel();
      if (g.status == LiveStatus.active) _startTick();
    }
    setState(() {});
  }

  /// A game against a person counts as practice time.
  void _recordPractice(LiveGame g) {
    final progress = _scope?.progress;
    if (progress == null) return;
    _played.stop();
    progress.recordActivity(
      _played.elapsed,
      area: ActivityArea.games,
      detail: '${g.opponent.name} (online)',
      good: g.myScore == 1 ? 1 : 0,
    );
    unawaited(progress.save());
  }

  // ---- Actions -----------------------------------------------------------

  Future<bool> _confirm({
    required String title,
    required String body,
    required String yes,
    required String no,
    bool danger = false,
  }) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: ctx.palette.surface,
        title: Text(title, style: ctx.text.headlineSmall),
        content: Text(body, style: ctx.text.bodyMedium),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(no)),
          TextButton(
            key: const Key('online-confirm-yes'),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(yes, style: danger ? TextStyle(color: ctx.palette.clay) : null),
          ),
        ],
      ),
    );
    return ok == true;
  }

  Future<void> _resign() async {
    final ok = await _confirm(
      title: 'Resign this game?',
      body: 'The game ends and ${_game.opponent.name} wins. You can still review it with your coach.',
      yes: 'Resign',
      no: 'Keep playing',
      danger: true,
    );
    if (ok && mounted) await _game.resign();
  }

  Future<bool> _confirmLeave() => _confirm(
        title: 'Leave this game?',
        body: _game.daily
            ? 'It\'s a daily game, so you can come back to it any time from the online page.'
            : 'The game goes on while you\'re away, and your clock keeps running. You can come back to it from the online page.',
        yes: 'Leave',
        no: 'Stay',
      );

  Future<void> _chat() async {
    final key = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      backgroundColor: context.palette.surface,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.xl),
          child: Readable(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Say something', style: ctx.text.headlineSmall),
                const SizedBox(height: Gap.xs),
                Text('Only these friendly lines can be sent.', style: ctx.text.bodySmall),
                const SizedBox(height: Gap.l),
                Wrap(
                  spacing: Gap.s,
                  runSpacing: Gap.s,
                  children: [
                    for (final e in chatPresets.entries)
                      ActionChip(
                        key: Key('online-chat-${e.key}'),
                        label: Text(e.value),
                        onPressed: () => Navigator.pop(ctx, e.key),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (key != null && mounted) await _game.sendChat(key);
  }

  Future<void> _rematch() async {
    if (_rematching) return;
    setState(() => _rematching = true);
    final next = await _game.rematch();
    if (!mounted) {
      next?.close();
      return;
    }
    setState(() => _rematching = false);
    if (next == null) return;
    final old = _game;
    _owned.add(next);
    _switchTo(next);
    if (_owned.contains(old)) {
      _owned.remove(old);
      old.close();
    }
    setState(() {});
  }

  void _review() {
    final g = _game;
    final key = '${g.serverName}:${g.id}';
    final save = !OnlineLocal.instance.wasReviewed(key);
    unawaited(OnlineLocal.instance.markReviewed(key));
    final builder = widget.reviewScreen;
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => builder != null
          ? builder(g, save)
          : ReviewScreen(
              startFen: g.startFen,
              moves: g.moves,
              learner: g.mySide,
              opponentName: g.opponent.name,
              result: g.myScore ?? 0.5,
              savePuzzles: save,
            ),
    ));
  }

  // ---- Building ----------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final g = _game;
    final settings = _scope?.progress.settings;
    final myTurn = _active && g.position.turn == g.mySide;
    final board = ChessBoard(
      key: const Key('online-board'),
      position: g.position,
      orientation: g.mySide,
      lastMove: g.moves.isEmpty ? null : g.moves.last,
      onMove: (m) => g.move(m),
      interactive: myTurn,
      showCoordinates: settings?.coordinates ?? true,
      showLegalMoves: settings?.legalMoves ?? true,
    );
    final top = _PlayerBar(game: g, side: g.mySide.opposite, isMe: false);
    final bottom = _PlayerBar(game: g, side: g.mySide, isMe: true);
    final info = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _statusLine(context),
        ..._banners(context),
        const SizedBox(height: Gap.m),
        if (_active) _controls(context) else if (g.status != LiveStatus.connecting) _endCard(context),
        if (g.chat.isNotEmpty) ...[
          const SizedBox(height: Gap.m),
          _chatLines(context),
        ],
      ],
    );
    return PopScope(
      canPop: !_active || _leaving,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await _confirmLeave() && mounted) {
          setState(() => _leaving = true);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) Navigator.of(context).pop();
          });
        }
      },
      child: Scaffold(
        backgroundColor: p.paper,
        appBar: AppBar(
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Against ${g.opponent.name}', style: context.text.titleLarge),
              Text(
                [g.serverName, if (g.timeControl.isNotEmpty) g.timeControl, g.rated ? 'rated' : 'casual'].join(' · '),
                style: context.text.bodySmall,
              ),
            ],
          ),
        ),
        body: SafeArea(
          child: LayoutBuilder(builder: (context, c) {
            if (c.maxWidth > 860) {
              return Padding(
                padding: const EdgeInsets.all(Gap.xl),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      flex: 6,
                      child: Center(
                        child: ConstrainedBox(
                          constraints: BoxConstraints(maxWidth: math.max(240, c.maxHeight - Gap.xxl)),
                          child: board,
                        ),
                      ),
                    ),
                    const SizedBox(width: Gap.xxl),
                    Expanded(
                      flex: 4,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          top,
                          const SizedBox(height: Gap.m),
                          Expanded(
                            child: ListView(
                              children: [
                                _moveList(context, wrap: true),
                                const SizedBox(height: Gap.l),
                                info,
                              ],
                            ),
                          ),
                          const SizedBox(height: Gap.m),
                          bottom,
                        ],
                      ),
                    ),
                  ],
                ),
              );
            }
            final size = math.max(200.0, math.min(c.maxWidth - Gap.l * 2, c.maxHeight * 0.56));
            return ListView(
              padding: const EdgeInsets.all(Gap.l),
              children: [
                Readable(child: top),
                const SizedBox(height: Gap.s),
                Center(child: SizedBox(width: size, child: board)),
                const SizedBox(height: Gap.s),
                Readable(child: bottom),
                const SizedBox(height: Gap.m),
                Readable(child: _moveList(context, wrap: false)),
                const SizedBox(height: Gap.m),
                Readable(child: info),
              ],
            );
          }),
        ),
      ),
    );
  }

  Widget _statusLine(BuildContext context) {
    final g = _game;
    final p = context.palette;
    String text;
    switch (g.status) {
      case LiveStatus.connecting:
        text = 'Connecting to the game…';
      case LiveStatus.active:
        final mine = g.position.turn == g.mySide;
        final deadline = g.moveDeadline;
        if (g.daily) {
          text = mine
              ? 'Your move.${deadline == null ? '' : ' ${_cap(deadlineText(deadline))} to make it.'}'
              : 'Waiting for ${g.opponent.name}\'s move. Daily games go at their own pace.';
        } else if (g.moves.length < 2 && deadline != null) {
          text = mine
              ? 'Your first move. Make it within ${deadline.inSeconds} s, or the game is called off.'
              : 'Waiting for ${g.opponent.name}\'s first move (${deadline.inSeconds} s).';
        } else {
          text = mine ? 'Your move.' : 'Waiting for ${g.opponent.name}\'s move.';
        }
      case LiveStatus.finished:
      case LiveStatus.aborted:
        text = g.resultText ?? 'The game is over.';
    }
    return Text(text,
        key: const Key('online-status'),
        style: context.text.bodyLarge!.copyWith(color: g.status == LiveStatus.active ? p.ink : p.inkSoft));
  }

  static String _cap(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

  List<Widget> _banners(BuildContext context) {
    final p = context.palette;
    final g = _game;
    final out = <Widget>[];
    Widget banner(Key key, Color color, Widget child) => Padding(
          padding: const EdgeInsets.only(top: Gap.m),
          child: Panel(key: key, color: color, borderColor: color, padding: const EdgeInsets.all(Gap.m), child: child),
        );
    if (g.reconnecting) {
      out.add(banner(
        const Key('online-reconnecting'),
        p.surface,
        Row(children: [
          SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: p.sky)),
          const SizedBox(width: Gap.m),
          Expanded(child: Text('Reconnecting… Your moves will go through once the connection is back.',
              style: context.text.bodyMedium)),
        ]),
      ));
    }
    if (g.problem != null) {
      out.add(banner(const Key('online-problem'), p.amberSoft, Text(g.problem!, style: context.text.bodyMedium)));
    }
    if (g.opponentOffersDraw) {
      out.add(banner(
        const Key('online-draw-offer'),
        p.mossSoft,
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('${g.opponent.name} offers a draw.', style: context.text.titleMedium),
            const SizedBox(height: Gap.m),
            Row(children: [
              Expanded(child: BigButton(key: const Key('online-draw-accept'), label: 'Accept', onPressed: () => g.answerDraw(true))),
              const SizedBox(width: Gap.m),
              Expanded(
                child: BigButton(
                    key: const Key('online-draw-decline'),
                    label: 'Decline',
                    outlined: true,
                    onPressed: () => g.answerDraw(false)),
              ),
            ]),
          ],
        ),
      ));
    }
    if (_active && !g.opponentConnected) {
      out.add(banner(
        const Key('online-opponent-gone'),
        p.amberSoft,
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              g.canClaimVictory
                  ? '${g.opponent.name} seems to have left. You can wait a little longer, or claim the win.'
                  : '${g.opponent.name} seems to have lost the connection. Give them a moment to come back.',
              style: context.text.bodyMedium,
            ),
            if (g.canClaimVictory) ...[
              const SizedBox(height: Gap.m),
              BigButton(key: const Key('online-claim'), label: 'Claim the win', onPressed: () => g.claimVictory()),
            ],
          ],
        ),
      ));
    }
    return out;
  }

  Widget _controls(BuildContext context) {
    final g = _game;
    return Wrap(
      alignment: WrapAlignment.spaceEvenly,
      spacing: Gap.s,
      runSpacing: Gap.xs,
      children: [
        if (g.canAbort)
          TextButton.icon(
            key: const Key('online-abort'),
            onPressed: () => g.abort(),
            icon: const Icon(Icons.close_rounded),
            label: const Text('Abort'),
          ),
        if (!g.opponentOffersDraw)
          TextButton.icon(
            key: const Key('online-offer-draw'),
            onPressed: g.iOfferDraw || g.moves.length < 2 ? null : () => g.offerDraw(),
            icon: const Icon(Icons.handshake_outlined),
            label: Text(g.iOfferDraw ? 'Draw offered' : 'Offer draw'),
          ),
        TextButton.icon(
          key: const Key('online-resign'),
          onPressed: _resign,
          icon: const Icon(Icons.flag_outlined),
          label: const Text('Resign'),
        ),
        TextButton.icon(
          key: const Key('online-chat'),
          onPressed: _chat,
          icon: const Icon(Icons.chat_bubble_outline_rounded),
          label: const Text('Chat'),
        ),
      ],
    );
  }

  Widget _endCard(BuildContext context) {
    final p = context.palette;
    final g = _game;
    final score = g.myScore;
    final aborted = g.status == LiveStatus.aborted;
    final headline = aborted
        ? 'Game called off'
        : score == 1
            ? 'You won!'
            : score == 0
                ? 'You lost this one'
                : score == 0.5
                    ? 'A draw'
                    : 'Game over';
    final change = g.myRatingChange;
    final rating = g.me.rating;
    final ratingLine = aborted
        ? null
        : change != null
            ? 'Your rating: ${rating == null ? '' : '$rating → ${rating + change} '}(${change >= 0 ? '+' : ''}$change)'
            : g.rated
                ? null
                : 'A casual game, so ratings stay the same.';
    final canReview = !aborted && g.moves.length >= 2;
    return Panel(
      key: const Key('online-end'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            CoachAvatar(size: 52, mood: score == 1 ? CoachMood.happy : CoachMood.calm),
            const SizedBox(width: Gap.m),
            Expanded(child: Text(headline, style: context.text.headlineMedium)),
          ]),
          const SizedBox(height: Gap.m),
          if (g.resultText != null) Text(g.resultText!, style: context.text.bodyMedium),
          if (ratingLine != null) ...[
            const SizedBox(height: Gap.xs),
            Text(ratingLine,
                key: const Key('online-rating-change'),
                style: context.text.bodyMedium!.copyWith(
                    color: change == null ? p.inkSoft : (change >= 0 ? p.moss : p.clay), fontWeight: FontWeight.w700)),
          ],
          if (canReview) ...[
            const SizedBox(height: Gap.m),
            Text(
              score == 1
                  ? 'Well played. Let\'s look at the moments that mattered.'
                  : 'Every game teaches something. Your mistakes become practice, like with the computer players.',
              style: context.text.bodySmall,
            ),
          ],
          const SizedBox(height: Gap.l),
          if (canReview) ...[
            BigButton(key: const Key('online-review'), label: 'Review with your coach', onPressed: _review),
            const SizedBox(height: Gap.m),
          ],
          if (g.canRematch) ...[
            BigButton(
              key: const Key('online-rematch'),
              label: g.iWantRematch || _rematching
                  ? 'Waiting for ${g.opponent.name}…'
                  : g.opponentWantsRematch
                      ? 'Accept the rematch'
                      : 'Rematch',
              outlined: !g.opponentWantsRematch,
              onPressed: g.iWantRematch || _rematching ? null : _rematch,
            ),
            if (g.opponentWantsRematch)
              Padding(
                padding: const EdgeInsets.only(top: Gap.xs),
                child: Text('${g.opponent.name} would like another game.', style: context.text.bodySmall),
              ),
            const SizedBox(height: Gap.m),
          ],
          BigButton(
            key: const Key('online-back'),
            label: 'Back',
            outlined: true,
            onPressed: () => Navigator.of(context).maybePop(),
          ),
        ],
      ),
    );
  }

  Widget _moveList(BuildContext context, {required bool wrap}) {
    final g = _game;
    final sans = <String>[];
    var pos = Position.fromFen(g.startFen);
    for (final m in g.moves) {
      sans.add(pos.san(m));
      pos = pos.play(m);
    }
    final pairs = (sans.length / 2).ceil();
    final style = context.text.bodySmall!.copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
    String pair(int i) => '${i + 1}. ${sans[i * 2]} ${i * 2 + 1 < sans.length ? sans[i * 2 + 1] : ''}'.trimRight();
    if (sans.isEmpty) {
      return Text('No moves yet. White moves first.', key: const Key('online-moves'), style: style);
    }
    if (wrap) {
      return Wrap(
        key: const Key('online-moves'),
        spacing: Gap.m,
        runSpacing: Gap.xs,
        children: [for (var i = 0; i < pairs; i++) Text(pair(i), style: style)],
      );
    }
    return SizedBox(
      key: const Key('online-moves'),
      height: 28,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        reverse: true,
        itemCount: pairs,
        separatorBuilder: (_, _) => const SizedBox(width: Gap.m),
        itemBuilder: (_, i) => Center(child: Text(pair(pairs - 1 - i), style: style)),
      ),
    );
  }

  Widget _chatLines(BuildContext context) {
    final p = context.palette;
    final g = _game;
    final lines = g.chat.length > 4 ? g.chat.sublist(g.chat.length - 4) : g.chat;
    return Column(
      key: const Key('online-chat-lines'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final l in lines)
          Padding(
            padding: const EdgeInsets.only(bottom: Gap.xs),
            child: Text.rich(TextSpan(children: [
              TextSpan(
                text: l.side == null ? '' : (l.side == g.mySide ? 'You: ' : '${g.opponent.name}: '),
                style: context.text.bodySmall!.copyWith(fontWeight: FontWeight.w800, color: p.ink),
              ),
              TextSpan(text: l.text, style: context.text.bodySmall),
            ])),
          ),
      ],
    );
  }
}

/// A player's name, rating, presence and clock.
class _PlayerBar extends StatelessWidget {
  const _PlayerBar({required this.game, required this.side, required this.isMe});

  final LiveGame game;
  final Side side;
  final bool isMe;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final player = isMe ? game.me : game.opponent;
    final active = game.status == LiveStatus.active;
    final toMove = active && game.position.turn == side;
    final left = game.timeLeft(side);
    final running = game.clockRunning == side;
    final low = left != null && left < lowTime && active;
    Widget? right;
    if (left != null) {
      right = AnimatedContainer(
        key: Key(isMe ? 'online-my-clock' : 'online-their-clock'),
        duration: Motion.fast,
        padding: const EdgeInsets.symmetric(horizontal: Gap.m, vertical: Gap.s),
        decoration: BoxDecoration(
          color: running ? (low ? p.claySoft : p.mossSoft) : p.paper,
          borderRadius: BorderRadius.circular(Radii.s),
          border: Border.all(color: running ? (low ? p.clay : p.moss) : p.line, width: 1.5),
        ),
        child: Text(
          clockText(left),
          style: context.text.titleLarge!.copyWith(
            color: low ? p.clay : (running ? p.ink : p.inkSoft),
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      );
    } else if (game.daily && toMove && game.moveDeadline != null) {
      right = Pill(deadlineText(game.moveDeadline!),
          key: Key(isMe ? 'online-my-deadline' : 'online-their-deadline'), color: isMe ? p.moss : p.inkSoft,
          icon: Icons.schedule_rounded);
    }
    final connected = isMe || game.opponentConnected;
    return Panel(
      padding: const EdgeInsets.symmetric(horizontal: Gap.m, vertical: Gap.s),
      borderColor: toMove ? p.moss.withValues(alpha: 0.5) : null,
      child: Row(
        children: [
          Stack(
            clipBehavior: Clip.none,
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(color: p.paper, borderRadius: BorderRadius.circular(12)),
                padding: const EdgeInsets.all(3),
                child: PieceIcon(Piece(side, PieceType.king), size: 30),
              ),
              if (!isMe && active)
                Positioned(
                  right: -2,
                  bottom: -2,
                  child: Container(
                    key: Key(connected ? 'online-opponent-here' : 'online-opponent-away'),
                    width: 12,
                    height: 12,
                    decoration: BoxDecoration(
                      color: connected ? p.moss : p.inkFaint,
                      shape: BoxShape.circle,
                      border: Border.all(color: p.surface, width: 2),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(width: Gap.m),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isMe ? '${player.name} (you)' : '${player.title == null ? '' : '${player.title} '}${player.name}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.titleMedium,
                ),
                Text(
                  [
                    side == Side.white ? 'White' : 'Black',
                    if (player.ratingText.isNotEmpty) player.ratingText,
                  ].join(' · '),
                  style: context.text.bodySmall,
                ),
              ],
            ),
          ),
          ?right,
        ],
      ),
    );
  }
}
