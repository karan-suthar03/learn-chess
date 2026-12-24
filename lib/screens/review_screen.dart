import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../app/app_scope.dart';
import '../app/theme.dart';
import '../board/chess_board.dart';
import '../chess/position.dart';
import '../engine/review.dart';
import '../progress/progress.dart';
import '../ui/task_look.dart';
import '../ui/widgets.dart';

/// Shows the 2-4 moments that mattered, lets the learner retry the misses,
/// and saves those positions for spaced review.
class ReviewScreen extends StatefulWidget {
  const ReviewScreen({
    super.key,
    required this.startFen,
    required this.moves,
    required this.learner,
    required this.opponentName,
    required this.result,
    required this.savePuzzles,
  });

  final String startFen;
  final List<Move> moves;
  final Side learner;
  final String opponentName;
  final double result;
  final bool savePuzzles;

  @override
  State<ReviewScreen> createState() => _ReviewScreenState();
}

class _ReviewScreenState extends State<ReviewScreen> {
  List<ReviewMoment>? _moments;
  int _index = 0;
  bool _retrying = false;
  bool _solved = false;
  bool _revealed = false;
  Position? _retryPos;
  Move? _retryLast;
  String? _retryFeedback;
  int _saved = 0;

  /// Puts the position back after a wrong try; the board waits meanwhile.
  Timer? _reset;
  final ScrollController _scroll = ScrollController();

  @override
  void dispose() {
    _reset?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  /// Back to the board and the banner, which may be scrolled off on phones.
  void _toTop() {
    if (_scroll.hasClients) {
      _scroll.animateTo(0, duration: Motion.medium, curve: Motion.curve);
    }
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final moments = await reviewGameAsync(
      startFen: widget.startFen,
      moves: widget.moves,
      learner: widget.learner,
      maxMoments: 3,
    );
    if (!mounted) return;
    var saved = 0;
    if (widget.savePuzzles) {
      final progress = context.app.progress;
      for (final m in moments) {
        if (m.kind == MomentKind.good || m.acceptedMoves.isEmpty) continue;
        final id = '${DateTime.now().millisecondsSinceEpoch}-${m.ply}';
        progress.addPersonalPuzzle(PersonalPuzzle(
          id: id,
          fen: m.fenBefore,
          accepted: m.acceptedMoves.map((x) => x.uci).toList(),
          message: m.message,
          motif: m.motif.tag,
          createdAt: progress.now,
        ));
        saved++;
      }
      progress.recordReview(
        opponent: widget.opponentName,
        result: widget.result,
        motifs: [
          for (final m in moments)
            if (m.kind != MomentKind.good) m.motif.tag,
        ],
      );
      await progress.save();
      if (!mounted) return;
    }
    setState(() {
      _moments = moments;
      _saved = saved;
    });
  }

  ReviewMoment get _m => _moments![_index];

  void _startRetry() {
    _toTop();
    setState(() {
      _retrying = true;
      _solved = false;
      _revealed = false;
      _retryPos = Position.fromFen(_m.fenBefore);
      _retryLast = null;
      _retryFeedback = null;
    });
  }

  void _onRetryMove(Move m) {
    final pos = _retryPos!;
    final ok = _m.acceptedMoves.contains(m);
    final sounds = context.app.sounds;
    sounds.playForMove(
        capture: pos.isCapture(m), check: pos.play(m).inCheck(), castle: pos.isCastling(m));
    setState(() {
      _retryPos = pos.play(m);
      _retryLast = m;
    });
    if (ok) {
      sounds.correct();
      setState(() {
        _solved = true;
        _retryFeedback = 'That\'s the idea.';
      });
    } else {
      sounds.wrong();
      setState(() => _retryFeedback = 'Not that one. Have another look.');
      _reset = Timer(const Duration(milliseconds: 900), () {
        setState(() {
          _reset = null;
          _retryPos = Position.fromFen(_m.fenBefore);
          _retryLast = null;
        });
      });
    }
  }

  void _next() {
    _reset?.cancel();
    _reset = null;
    _toTop();
    setState(() {
      _index++;
      _retrying = false;
      _solved = false;
      _revealed = false;
      _retryFeedback = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final moments = _moments;
    return Scaffold(
      backgroundColor: p.paper,
      appBar: AppBar(title: Text('Game review', style: context.text.titleLarge)),
      body: SafeArea(
        child: moments == null
            ? Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const CoachAvatar(size: 64),
                    const SizedBox(height: Gap.l),
                    Text('Looking through your game…', style: context.text.bodyLarge),
                    const SizedBox(height: Gap.l),
                    SizedBox(width: 160, child: LinearProgressIndicator(color: p.moss, backgroundColor: p.line)),
                  ],
                ),
              )
            : moments.isEmpty || _index >= moments.length
                ? _summary(moments)
                : _moment(),
      ),
    );
  }

  Widget _summary(List<ReviewMoment> moments) {
    final p = context.palette;
    return Readable(
      child: Padding(
        padding: const EdgeInsets.all(Gap.xl),
        child: Column(
          children: [
            const Spacer(),
            const CoachAvatar(size: 88, mood: CoachMood.happy),
            const SizedBox(height: Gap.xl),
            Text(
                moments.isEmpty
                    ? 'A clean game'
                    : 'That\'s the review',
                style: context.text.displaySmall),
            const SizedBox(height: Gap.m),
            Text(
              moments.isEmpty
                  ? 'Nothing big went wrong on either side. Play another when you\'re ready.'
                  : _saved > 0
                      ? 'I saved $_saved position${_saved == 1 ? '' : 's'} from this game. They\'ll come back in your reviews so the lesson sticks.'
                      : 'Each game you review makes the next one a little easier.',
              style: context.text.bodyLarge!.copyWith(color: p.inkSoft),
              textAlign: TextAlign.center,
            ),
            const Spacer(),
            BigButton(label: 'Done', onPressed: () => Navigator.pop(context)),
          ],
        ),
      ),
    );
  }

  Widget _moment() {
    final p = context.palette;
    final m = _m;
    final (label, color, icon) = switch (m.kind) {
      MomentKind.good => ('Good move', p.moss, Icons.thumb_up_alt_rounded),
      MomentKind.missed => ('Missed chance', p.amber, Icons.visibility_rounded),
      MomentKind.mistake => ('Mistake', p.clay, Icons.error_outline_rounded),
    };
    final before = Position.fromFen(m.fenBefore);
    final showPlayed = !_retrying;
    final position = _retrying ? _retryPos! : before.play(m.played);
    final arrows = <BoardArrow>[];
    final marks = <int, MarkKind>{};
    if (!_retrying) {
      for (final a in m.arrows) {
        arrows.add(BoardArrow(a.from, a.to,
            kind: m.kind == MomentKind.good ? MarkKind.good : MarkKind.bad));
      }
      for (final s in m.squares) {
        marks[s] = m.kind == MomentKind.good ? MarkKind.good : MarkKind.focus;
      }
    } else if (_revealed && m.better != null) {
      arrows.add(BoardArrow(m.better!.from, m.better!.to, kind: MarkKind.good));
    }
    Widget board = ChessBoard(
      position: position,
      orientation: widget.learner,
      lastMove: showPlayed ? m.played : _retryLast,
      marks: marks,
      arrows: arrows,
      interactive: _retrying && !_solved && _reset == null,
      onMove: _onRetryMove,
      showCoordinates: context.app.progress.settings.coordinates,
    );
    // Retrying is a task and looks like one; reading a moment stays plain.
    final banner = _retrying
        ? TaskBanner(
            TaskKind.move,
            label: _solved ? 'Found it' : 'Find a better move',
            trailing: SideToMove(widget.learner),
          )
        : null;
    if (_retrying) board = TaskFrame(TaskKind.move, child: board);
    final count = Text('${_index + 1} of ${_moments!.length}',
        style: context.text.labelMedium);
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!_retrying) ...[
          Row(
            children: [
              Pill(label, color: color, icon: icon),
              const Spacer(),
              count,
            ],
          ),
          const SizedBox(height: Gap.m),
        ],
        Row(
          children: [
            Expanded(
              child: Text(
                  _retrying
                      ? 'Instead of ${m.playedSan}'
                      : 'Move ${m.moveNumber}: ${m.playedSan}',
                  style: context.text.titleMedium),
            ),
            if (_retrying) count,
          ],
        ),
        const SizedBox(height: Gap.s),
        CoachSays(
          _retrying
              ? (_retryFeedback ??
                  'Your turn again. Can you find something better than ${m.playedSan}?')
              : m.message,
          mood: m.kind == MomentKind.good || _solved
              ? CoachMood.happy
              : CoachMood.calm,
          secondary: _retrying && (_solved || _revealed) && m.betterSan != null
              ? 'A strong move here: ${m.betterSan}.'
              : null,
        ),
        const SizedBox(height: Gap.xl),
        if (!_retrying && m.kind != MomentKind.good && m.acceptedMoves.isNotEmpty) ...[
          BigButton(label: 'Find a better move', onPressed: _startRetry),
          const SizedBox(height: Gap.m),
          BigButton(label: 'Next', outlined: true, onPressed: _next),
        ] else if (_retrying && !_solved) ...[
          BigButton(
            label: 'Show me',
            outlined: true,
            onPressed: () => setState(() => _revealed = true),
          ),
          const SizedBox(height: Gap.m),
          BigButton(label: 'Next', color: p.inkSoft, onPressed: _next),
        ] else
          BigButton(label: 'Next', onPressed: _next),
      ],
    );
    return LayoutBuilder(builder: (context, c) {
      if (c.maxWidth > 860) {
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
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (banner != null) ...[
                        banner,
                        const SizedBox(height: Gap.l),
                      ],
                      text,
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      }
      final size = c.maxWidth - Gap.l * 2;
      return ListView(
        controller: _scroll,
        padding: const EdgeInsets.all(Gap.l),
        children: [
          if (banner != null) ...[
            Readable(child: banner),
            const SizedBox(height: Gap.m),
          ],
          Center(child: SizedBox(width: size.clamp(0, c.maxHeight * 0.55), child: board)),
          const SizedBox(height: Gap.l),
          Readable(child: text),
        ],
      );
    });
  }
}
