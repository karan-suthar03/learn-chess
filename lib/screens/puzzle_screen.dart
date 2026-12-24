import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../app/active_clock.dart';
import '../app/app_scope.dart';
import '../app/theme.dart';
import '../board/chess_board.dart';
import '../chess/position.dart';
import '../progress/progress.dart';
import '../puzzles/puzzle.dart';
import '../ui/task_look.dart';
import '../ui/widgets.dart';

/// One puzzle to solve: from the puzzle packs or from the learner's games.
class PuzzleTask {
  PuzzleTask({
    required this.id,
    required this.start,
    required this.line,
    required this.accepts,
    this.rating,
    this.patterns = const [],
    this.themes = const [],
    this.explanation,
    this.prompt,
  });

  factory PuzzleTask.fromPuzzle(Puzzle p) => PuzzleTask(
    id: p.id,
    start: p.position,
    line: p.moves.map(Move.parseUci).toList(),
    accepts: p.accepts,
    rating: p.rating,
    patterns: p.patterns,
    themes: p.themes,
  );

  factory PuzzleTask.personal(PersonalPuzzle pp) => PuzzleTask(
    id: 'mine-${pp.id}',
    start: Position.fromFen(pp.fen),
    line: [Move.parseUci(pp.accepted.first)],
    accepts: (i, m) => i == 0 && pp.accepted.contains(m.uci),
    patterns: ['mine-${pp.id}'],
    explanation: pp.message,
    prompt: 'From one of your games. Find a better move.',
  );

  final String id;
  final Position start;

  /// Solver, opponent, solver, ... ending with the solver's move.
  final List<Move> line;

  /// Whether a move is right at a step of [line].
  final bool Function(int index, Move move) accepts;

  /// Puzzle rating; null for puzzles that don't count toward the rating.
  final int? rating;
  final List<String> patterns;
  final List<String> themes;

  /// Shown after the puzzle; defaults to a sentence from the patterns.
  final String? explanation;
  final String? prompt;

  Side get solver => start.turn;
}

/// How a puzzle looks. [shown] is text the learner can already read (the
/// theme they picked, or the prompt), so a hidden mate stays "Best move".
TaskKind puzzleKind(String shown) =>
    RegExp(r'\b(check)?mates?\b', caseSensitive: false).hasMatch(shown)
    ? TaskKind.mate
    : TaskKind.move;

/// A source of puzzles for one sitting.
abstract class PuzzleSet {
  String get title;

  /// Number of puzzles, or null for an endless set.
  int? get total;

  /// Whether results move the puzzle rating.
  bool get rated;

  bool get isDaily => false;

  /// The next puzzle, given how many are finished; null when the set is done.
  PuzzleTask? next(AppScope app, int finished);
}

/// Endless puzzles near the learner's puzzle rating.
class RatedPuzzleSet extends PuzzleSet {
  RatedPuzzleSet({math.Random? random}) : _random = random ?? math.Random();
  final math.Random _random;
  final Set<String> _served = {};

  @override
  String get title => 'Rated puzzles';
  @override
  int? get total => null;
  @override
  bool get rated => true;

  @override
  PuzzleTask? next(AppScope app, int finished) {
    final bank = app.puzzlesOnDemand;
    if (bank == null) return null;
    final rating = app.progress.puzzleRating.rating.round();
    final p =
        bank.pick(
          rating: rating,
          exclude: {...app.progress.seenPuzzles, ..._served},
          random: _random,
        ) ??
        // Everything seen: repeats are fine, just not within this sitting.
        bank.pick(rating: rating, exclude: _served, random: _random);
    if (p == null) return null;
    _served.add(p.id);
    return PuzzleTask.fromPuzzle(p);
  }
}

/// A fixed list: a theme set, the learner's own mistakes, or the daily one.
class PuzzleListSet extends PuzzleSet {
  PuzzleListSet(
    this.title,
    this.tasks, {
    this.rated = true,
    this.isDaily = false,
  });

  @override
  final String title;
  final List<PuzzleTask> tasks;
  @override
  final bool rated;
  @override
  final bool isDaily;

  @override
  int? get total => tasks.length;

  @override
  PuzzleTask? next(AppScope app, int finished) =>
      finished < tasks.length ? tasks[finished] : null;
}

/// The first friendly sentence that fits a puzzle's patterns or themes.
String explainPuzzle(List<String> patterns, List<String> themes) {
  for (final id in [...patterns, ...themes]) {
    final s = _explanations[id];
    if (s != null) return s;
  }
  return 'Checks, captures and threats first: that is how this one is found.';
}

const _explanations = {
  'knight-fork': 'Your knight attacked two pieces at once.',
  'fork': 'One piece attacked two at once, and only one could be saved.',
  'double-attack': 'One move made two threats, and only one could be met.',
  'pin': 'The pinned piece could not move without exposing a bigger one behind it.',
  'absolute-pin':
      'The pinned piece could not move, because the king stood behind it.',
  'skewer':
      'The big piece had to step aside, leaving the one behind it to be taken.',
  'discovered-attack': 'Moving one piece uncovered an attack by another.',
  'discoveredAttack': 'Moving one piece uncovered an attack by another.',
  'discovered-check': 'Moving one piece uncovered a check, so your other piece was free to strike.',
  'double-check': 'Two pieces gave check at once, so the king had to move.',
  'doubleCheck': 'Two pieces gave check at once, so the king had to move.',
  'mate-in-one': 'That was checkmate: the king had no way out.',
  'mateIn1': 'That was checkmate: the king had no way out.',
  'mate-in-two': 'A forcing first move left the king no escape on the next.',
  'mateIn2': 'A forcing first move left the king no escape on the next.',
  'mate-in-three': 'Each check left fewer squares until the king was caught.',
  'mateIn3': 'Each check left fewer squares until the king was caught.',
  'spot-mate': 'That was checkmate: the king had no way out.',
  'back-rank-mate':
      'The king was trapped behind its own pawns on the back rank.',
  'backRankMate': 'The king was trapped behind its own pawns on the back rank.',
  'back-rank': 'The king was trapped behind its own pawns on the back rank.',
  'smothered-mate':
      'The king was boxed in by its own pieces, and the knight finished it.',
  'smotheredMate':
      'The king was boxed in by its own pieces, and the knight finished it.',
  'queen-mate-pattern':
      'The queen, guarded by another piece, took every escape square.',
  'queen-king-mate':
      'The queen, guarded by the king, took every escape square.',
  'two-rook-mate':
      'The rooks took turns cutting off the king until it ran out of room.',
  'rook-mate': 'The rook, helped by the king, pinned the king to the edge.',
  'hanging-piece': 'That piece had no defender, so it was free to take.',
  'hangingPiece': 'That piece had no defender, so it was free to take.',
  'free-piece': 'That piece had no defender, so it was free to take.',
  'trapped-piece': 'The piece had no safe square left to run to.',
  'trappedPiece': 'The piece had no safe square left to run to.',
  'removing-the-defender':
      'Taking the defender left the piece it guarded unprotected.',
  'remove-defender':
      'Taking the defender left the piece it guarded unprotected.',
  'capturingDefender':
      'Taking the defender left the piece it guarded unprotected.',
  'deflection': 'Your move pulled a defender away from its job.',
  'attraction': 'Your move lured a piece onto a square where it could be hit.',
  'interference':
      'Your piece stepped between a defender and what it was guarding.',
  'decoy': 'Your offer lured a piece onto a square where it could be hit.',
  'clearance':
      'Your first move cleared a square or line for another of your pieces.',
  'zwischenzug':
      'Before taking back, you slipped in a forcing in-between move first.',
  'intermezzo':
      'Before taking back, you slipped in a forcing in-between move first.',
  'defend-threat': 'Only one move met the threat; every other move lost.',
  'defensiveMove': 'Only one move met the threat; every other move lost.',
  'overloaded-piece': 'One defender had two jobs, and it could not do both.',
  'overloading': 'One defender had two jobs, and it could not do both.',
  'promotion': 'The pawn reached the last row and became a queen.',
  'underpromotion': 'A smaller piece than a queen was the right choice here.',
  'advancedPawn':
      'The far-advanced pawn was the most dangerous piece on the board.',
  'en-passant': 'The pawn took en passant, the special pawn capture.',
  'give-check': 'Starting with check kept your opponent busy.',
  'spot-check': 'Starting with check kept your opponent busy.',
  'escape-check': 'You found the safe way out of check.',
  'good-trade': 'You won more than you gave.',
  'piece-values': 'You won more than you gave.',
  'won-material': 'You won more than you gave.',
  'count-attackers':
      'Counting attackers and defenders showed the capture was safe.',
  'defended-piece': 'You checked who was guarding the piece before taking.',
  'quiet-move': 'A quiet move set up a threat that could not be stopped.',
  'quietMove': 'A quiet move set up a threat that could not be stopped.',
  'zugzwang': 'Any move your opponent made would make things worse for them.',
  'x-ray': 'Your piece was working right through another one.',
  'xRayAttack': 'Your piece was working right through another one.',
  'stalemate':
      'The king had no moves but was not in check, so the game was a draw.',
};

/// Friendly name for a pattern or theme id ("knight-fork" -> "Knight fork").
String patternName(String id) {
  final known = _names[id];
  if (known != null) return known;
  final words = id
      .replaceAllMapped(RegExp('([a-z])([A-Z0-9])'), (m) => '${m[1]} ${m[2]}')
      .replaceAll('-', ' ')
      .toLowerCase()
      .trim();
  if (words.isEmpty) return id;
  return words[0].toUpperCase() + words.substring(1);
}

const _names = {
  'mate-in-one': 'Checkmate in one',
  'mate-in-two': 'Checkmate in two',
  'mate-in-three': 'Checkmate in three',
  'spot-mate': 'Spotting checkmate',
  'back-rank-mate': 'Back-rank checkmate',
  'queen-mate-pattern': 'Checkmate with the queen',
  'queen-king-mate': 'Queen and king checkmate',
  'two-rook-mate': 'Two-rook checkmate',
  'rook-mate': 'Rook checkmate',
  'hanging-piece': 'Free pieces',
  'removing-the-defender': 'Removing the defender',
  'give-check': 'Giving check',
  'spot-check': 'Spotting checks',
  'escape-check': 'Getting out of check',
  'good-trade': 'Good trades',
  'en-passant': 'En passant',
  'x-ray': 'X-ray',
};

enum _Phase { playing, opponent, wrong, showing, finished, empty }

/// Solves puzzles one after another from a [PuzzleSet].
class PuzzleScreen extends StatefulWidget {
  const PuzzleScreen({super.key, required this.set});
  final PuzzleSet set;

  @override
  State<PuzzleScreen> createState() => _PuzzleScreenState();
}

class _PuzzleScreenState extends State<PuzzleScreen> {
  static const _replyDelay = Duration(milliseconds: 450);
  static const _showStep = Duration(milliseconds: 650);

  PuzzleTask? _task;
  int _finished = 0;
  int _clean = 0;
  int _streak = 0;
  int _gen = 0;
  final ActiveClock _clock = ActiveClock();

  late Position _pos;
  Move? _last;
  Position? _wrongPos;
  Move? _wrongMove;
  bool _animate = true;
  int _step = 0;
  int _attempts = 0;
  int _hint = 0;
  bool _shown = false;
  _Phase _phase = _Phase.playing;
  String _coach = '';
  CoachMood _mood = CoachMood.calm;
  Map<int, MarkKind> _marks = {};
  List<BoardArrow> _arrows = [];
  int? _pulse;
  PuzzleOutcome? _outcome;
  double _delta = 0;
  bool _setDone = false;

  @override
  void initState() {
    super.initState();
    _load(first: true);
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  void _load({bool first = false}) {
    final task = widget.set.next(AppScope.read(context), _finished);
    _gen++;
    if (task == null) {
      // Keep the last puzzle on screen while the end view fades in.
      if (first) {
        _phase = _Phase.empty;
        _pos = Position.initial();
      } else {
        _setDone = true;
      }
      return;
    }
    _task = task;
    _setDone = false;
    _pos = task.start;
    _last = null;
    _wrongPos = null;
    _wrongMove = null;
    _animate = true;
    _step = 0;
    _attempts = 0;
    _hint = 0;
    _shown = false;
    _phase = _Phase.playing;
    _mood = CoachMood.calm;
    _coach =
        task.prompt ??
        '${task.solver.name} to move. '
            '${_kind == TaskKind.mate ? 'Find the checkmate.' : 'Find the best move.'}';
    _marks = {};
    _arrows = [];
    _pulse = null;
    _outcome = null;
    _delta = 0;
    _clock
      ..reset()
      ..start();
  }

  void _next() {
    if (widget.set.total != null && _finished >= widget.set.total!) {
      setState(() => _setDone = true);
      return;
    }
    setState(_load);
  }

  void _play(Move m) {
    final capture = _pos.isCapture(m);
    final castle = _pos.isCastling(m);
    final next = _pos.play(m);
    AppScope.read(context).sounds
        .playForMove(capture: capture, check: next.inCheck(), castle: castle);
    _pos = next;
    _last = m;
    _animate = true;
  }

  Future<void> _onMove(Move m) async {
    final task = _task;
    if (task == null || _phase != _Phase.playing) return;
    if (!task.accepts(_step, m)) {
      _onWrong(m);
      return;
    }
    final gen = _gen;
    setState(() {
      _play(m);
      _step++;
      _arrows = [];
      _pulse = null;
      // The next move gets its own hints (this one is already counted).
      if (_shown) _hint = 0;
    });
    if (_step >= task.line.length || _pos.isCheckmate) {
      _finish();
      return;
    }
    setState(() => _phase = _Phase.opponent);
    await Future<void>.delayed(_replyDelay);
    if (!mounted || gen != _gen) return;
    final reply = task.line[_step];
    if (!_pos.isLegal(reply)) {
      // Another winning move left the line behind; that's solved too.
      _finish();
      return;
    }
    setState(() {
      _play(reply);
      _step++;
      _phase = _Phase.playing;
      _mood = CoachMood.happy;
      _coach = 'Good. Your opponent replied. Keep going.';
    });
    if (_step >= task.line.length) _finish();
  }

  void _onWrong(Move m) {
    final app = AppScope.read(context);
    app.sounds.wrong();
    setState(() {
      _attempts++;
      _wrongMove = m;
      _wrongPos = _pos.play(m);
      _animate = true;
      _marks = {m.to: MarkKind.bad};
      _arrows = [];
      _phase = _Phase.wrong;
      _mood = CoachMood.concerned;
    });
  }

  void _retry() {
    setState(() {
      _wrongPos = null;
      _wrongMove = null;
      _animate = false;
      _marks = {};
      _phase = _Phase.playing;
      _mood = CoachMood.calm;
      _coach = 'Take your time. Look for checks, captures and threats.';
      _applyHint();
    });
  }

  void _useHint() {
    if (_phase != _Phase.playing || _hint >= 3) return;
    setState(() {
      _hint++;
      _applyHint();
      _coach = switch (_hint) {
        1 => 'Look for checks, captures and threats.',
        2 => 'This piece has the answer.',
        _ => 'Here is the move. Play it to see the idea.',
      };
    });
  }

  void _applyHint() {
    final task = _task;
    if (task == null || _step >= task.line.length) return;
    final answer = task.line[_step];
    _pulse = _hint >= 2 ? answer.from : null;
    _arrows = _hint >= 3
        ? [BoardArrow(answer.from, answer.to, kind: MarkKind.hint)]
        : [];
    if (_hint >= 3) _shown = true;
  }

  Future<void> _showMe() async {
    final task = _task;
    if (task == null) return;
    final gen = _gen;
    setState(() {
      _shown = true;
      _wrongPos = null;
      _wrongMove = null;
      _animate = false;
      _marks = {};
      _pulse = null;
      _arrows = [];
      _phase = _Phase.showing;
      _mood = CoachMood.calm;
      _coach = 'Watch the idea.';
    });
    while (_step < task.line.length) {
      final m = task.line[_step];
      final solverMove = _step.isEven;
      setState(() {
        _arrows = [
          BoardArrow(
            m.from,
            m.to,
            kind: solverMove ? MarkKind.good : MarkKind.focus,
          ),
        ];
      });
      await Future<void>.delayed(_showStep);
      if (!mounted || gen != _gen) return;
      if (!_pos.isLegal(m)) break;
      setState(() {
        _play(m);
        _step++;
      });
      await Future<void>.delayed(_showStep);
      if (!mounted || gen != _gen) return;
    }
    _finish();
  }

  Future<void> _finish() async {
    final task = _task;
    if (task == null || _outcome != null) return;
    _clock.stop();
    final app = AppScope.read(context);
    final progress = app.progress;
    final outcome = _shown || _hint >= 3
        ? PuzzleOutcome.missed
        : (_attempts == 0 && _hint == 0
              ? PuzzleOutcome.clean
              : PuzzleOutcome.helped);
    final delta = progress.recordPuzzleResult(
      id: task.id,
      rating: widget.set.rated ? task.rating : null,
      patterns: task.patterns,
      outcome: outcome,
    );
    if (widget.set.isDaily) progress.markDailyDone();
    progress.recordActivity(
      _clock.elapsed,
      area: ActivityArea.puzzles,
      detail: widget.set.title,
      good: outcome == PuzzleOutcome.missed ? 0 : 1,
    );
    if (outcome != PuzzleOutcome.missed) app.sounds.correct();
    setState(() {
      _outcome = outcome;
      _delta = delta;
      _finished++;
      if (outcome == PuzzleOutcome.clean) {
        _clean++;
        _streak++;
      } else {
        _streak = 0;
      }
      _phase = _Phase.finished;
      _pulse = null;
      _mood = outcome == PuzzleOutcome.missed
          ? CoachMood.calm
          : CoachMood.happy;
      _coach = task.explanation ?? explainPuzzle(task.patterns, task.themes);
    });
    await progress.save();
  }

  // Build ---------------------------------------------------------------------

  bool get _personal => _task?.id.startsWith('mine-') ?? false;

  /// The task's look; while the answer plays there is nothing to do but watch.
  TaskKind get _kind => _phase == _Phase.showing
      ? TaskKind.learn
      : puzzleKind('${widget.set.title} ${_task?.prompt ?? ''}');

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final total = widget.set.total;
    return Scaffold(
      backgroundColor: p.paper,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(Gap.s, Gap.s, Gap.l, 0),
              child: Row(
                children: [
                  IconButton(
                    tooltip: 'Close',
                    icon: Icon(Icons.close_rounded, color: p.inkSoft),
                    onPressed: () => Navigator.of(context).maybePop(),
                  ),
                  if (total != null && total > 1)
                    Expanded(child: SoftProgress(value: _finished / total))
                  else
                    Expanded(
                      child: Text(
                        widget.set.title,
                        style: context.text.titleMedium,
                      ),
                    ),
                  const SizedBox(width: Gap.m),
                  AnimatedSwitcher(
                    duration: Motion.medium,
                    child: _streak >= 3
                        ? Pill(
                            '$_streak in a row',
                            key: ValueKey(_streak),
                            color: p.amber,
                            icon: Icons.bolt_rounded,
                          )
                        : const SizedBox.shrink(),
                  ),
                ],
              ),
            ),
            Expanded(
              child: AnimatedSwitcher(
                duration: Motion.medium,
                // Fill the space so the board sits at the top on phones.
                layoutBuilder: (current, previous) => Stack(
                  fit: StackFit.expand,
                  children: [...previous, ?current],
                ),
                child: _setDone || _phase == _Phase.empty
                    ? _endView()
                    : LayoutBuilder(
                        key: const ValueKey('solving'),
                        builder: (context, c) => c.maxWidth > 860
                            ? _wideLayout(c)
                            : _narrowLayout(c),
                      ),
              ),
            ),
            if (!_setDone && _phase != _Phase.empty) _footer(),
          ],
        ),
      ),
    );
  }

  Widget _endView() {
    final p = context.palette;
    final empty = _phase == _Phase.empty;
    final text = empty
        ? 'Puzzles are on their way.'
        : _finished == 0
        ? 'That\'s the end of this set.'
        : 'You solved $_clean of $_finished without help.';
    final secondary = empty
        ? 'There are none to show here yet. Lessons and games will bring some.'
        : 'Every puzzle you see here will come back when it\'s time to review.';
    return Center(
      key: const ValueKey('end'),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(Gap.xl),
        child: Readable(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CoachAvatar(
                size: 72,
                mood: empty ? CoachMood.calm : CoachMood.happy,
              ),
              const SizedBox(height: Gap.l),
              Text(
                text,
                style: context.text.headlineMedium,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: Gap.s),
              Text(
                secondary,
                style: context.text.bodyMedium!.copyWith(color: p.inkSoft),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: Gap.xl),
              BigButton(
                label: 'Back to puzzles',
                onPressed: () => Navigator.of(context).maybePop(),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header() {
    final p = context.palette;
    final task = _task;
    final show = context.app.progress.settings.showRating;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (task != null &&
            (widget.set.isDaily || (show && task.rating != null)))
          Padding(
            padding: const EdgeInsets.only(bottom: Gap.s),
            child: Wrap(
              spacing: Gap.s,
              children: [
                if (widget.set.isDaily)
                  Pill(
                    'Daily puzzle',
                    color: p.sky,
                    icon: Icons.wb_sunny_outlined,
                  ),
                if (show && task.rating != null)
                  Pill('Puzzle ${task.rating}', icon: Icons.speed_rounded),
              ],
            ),
          ),
        if (task != null) ...[
          TaskBanner(
            _kind,
            label: _phase == _Phase.showing
                ? 'Watch the idea'
                : _personal
                ? 'Find a better move'
                : null,
            trailing: SideToMove(task.solver),
          ),
          const SizedBox(height: Gap.m),
        ],
        Semantics(liveRegion: true, child: CoachSays(_coach, mood: _mood)),
      ],
    );
  }

  Widget _board(double maxSize) {
    final task = _task!;
    final s = context.app.progress.settings;
    final showingWrong = _wrongPos != null;
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxSize, maxHeight: maxSize),
      child: TaskFrame(
        _kind,
        child: ChessBoard(
          position: showingWrong ? _wrongPos! : _pos,
          orientation: task.solver,
          lastMove: showingWrong ? _wrongMove : _last,
          animateLastMove: _animate,
          onMove: _onMove,
          interactive: _phase == _Phase.playing,
          marks: _marks,
          arrows: _arrows,
          highlightPiece: _pulse,
          showCoordinates: s.coordinates,
          showLegalMoves: s.legalMoves,
        ),
      ),
    );
  }

  Widget _narrowLayout(BoxConstraints c) {
    final size = math.min(c.maxWidth - 2 * Gap.l, c.maxHeight * 0.66);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(Gap.l),
      child: Readable(
        child: Column(
          children: [
            _header(),
            const SizedBox(height: Gap.l),
            Center(child: _board(size)),
          ],
        ),
      ),
    );
  }

  Widget _wideLayout(BoxConstraints c) {
    final size = math.min(c.maxHeight - Gap.xl, c.maxWidth * 0.55);
    return Padding(
      padding: const EdgeInsets.all(Gap.xl),
      child: Row(
        children: [
          Expanded(flex: 6, child: Center(child: _board(size))),
          const SizedBox(width: Gap.xxl),
          Expanded(
            flex: 4,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [_header()],
            ),
          ),
        ],
      ),
    );
  }

  Widget _footer() {
    final p = context.palette;
    Widget content;
    var bg = p.paper;
    switch (_phase) {
      case _Phase.finished:
        final outcome = _outcome!;
        final solved = outcome != PuzzleOutcome.missed;
        bg = solved ? p.mossSoft : p.surface;
        final title = switch (outcome) {
          PuzzleOutcome.clean => 'Solved',
          PuzzleOutcome.helped => 'Solved, with a little help',
          PuzzleOutcome.missed => 'Now you\'ve seen it',
        };
        final showDelta =
            context.app.progress.settings.showRating &&
            widget.set.rated &&
            _task?.rating != null &&
            _delta.round() != 0;
        final more = widget.set.total == null || _finished < widget.set.total!;
        content = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Icon(
                  solved
                      ? Icons.check_circle_rounded
                      : Icons.visibility_outlined,
                  color: solved ? p.moss : p.inkSoft,
                  size: 26,
                ),
                const SizedBox(width: Gap.s),
                Expanded(
                  child: Text(
                    title,
                    style: context.text.headlineSmall!.copyWith(
                      color: solved ? p.moss : p.ink,
                    ),
                  ),
                ),
                if (showDelta)
                  Pill(
                    '${_delta > 0 ? '+' : ''}${_delta.round()}',
                    color: _delta > 0 ? p.moss : p.inkSoft,
                  ),
              ],
            ),
            if (outcome == PuzzleOutcome.missed) ...[
              const SizedBox(height: Gap.xs),
              Text(
                'It will come back for practice soon.',
                style: context.text.bodySmall,
              ),
            ],
            const SizedBox(height: Gap.l),
            BigButton(label: more ? 'Next puzzle' : 'Finish', onPressed: _next),
          ],
        );
      case _Phase.wrong:
        bg = p.claySoft;
        final canRetry = _attempts < 2;
        content = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Icon(Icons.info_rounded, color: p.clay, size: 26),
                const SizedBox(width: Gap.s),
                Expanded(
                  child: Text(
                    canRetry ? 'Not quite' : 'Not this time',
                    style: context.text.headlineSmall!.copyWith(color: p.clay),
                  ),
                ),
              ],
            ),
            const SizedBox(height: Gap.s),
            Text(
              canRetry
                  ? 'That move lets the chance slip. You get one more try.'
                  : 'That\'s all right. Watching the answer teaches the idea too.',
              style: context.text.bodyLarge,
            ),
            const SizedBox(height: Gap.l),
            if (canRetry)
              Row(
                children: [
                  Expanded(
                    child: BigButton(
                      label: 'Show me',
                      outlined: true,
                      onPressed: _showMe,
                    ),
                  ),
                  const SizedBox(width: Gap.m),
                  Expanded(
                    child: BigButton(
                      label: 'Try again',
                      color: p.clay,
                      onPressed: _retry,
                    ),
                  ),
                ],
              )
            else
              BigButton(label: 'Show me', onPressed: _showMe),
          ],
        );
      case _Phase.playing:
      case _Phase.opponent:
      case _Phase.showing:
      case _Phase.empty:
        content = Row(
          children: [
            _hintButton(),
            const Spacer(),
            if (_phase == _Phase.opponent)
              Text('Your opponent is moving…', style: context.text.bodySmall),
          ],
        );
    }
    return AnimatedContainer(
      duration: Motion.medium,
      curve: Motion.curve,
      width: double.infinity,
      decoration: BoxDecoration(
        color: bg,
        border: Border(top: BorderSide(color: p.line)),
      ),
      padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.l, Gap.xl, Gap.xl),
      child: Readable(
        child: AnimatedSize(
          duration: Motion.medium,
          curve: Motion.curve,
          alignment: Alignment.topCenter,
          child: content,
        ),
      ),
    );
  }

  Widget _hintButton() {
    final p = context.palette;
    final available = _phase == _Phase.playing && _hint < 3;
    final label = switch (_hint) {
      0 => 'Hint',
      1 => 'Which piece?',
      _ => 'Show the move',
    };
    return AnimatedOpacity(
      duration: Motion.medium,
      opacity: available ? 1 : 0.35,
      child: TextButton.icon(
        onPressed: available ? _useHint : null,
        style: TextButton.styleFrom(
          foregroundColor: p.amber,
          minimumSize: const Size(48, 48),
        ),
        icon: const Icon(Icons.lightbulb_outline_rounded),
        label: Text(label),
      ),
    );
  }
}
