import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../app/app_scope.dart';
import '../app/theme.dart';
import '../board/chess_board.dart';
import '../chess/position.dart';
import '../engine/bot.dart';
import '../engine/coach.dart' as coach;
import '../lessons/model.dart';
import '../lessons/rules.dart';
import '../lessons/session.dart';
import '../ui/widgets.dart';

/// Runs a sequence of exercises: a lesson, a review warm-up, or both.
class LessonScreen extends StatefulWidget {
  const LessonScreen({
    super.key,
    required this.title,
    required this.items,
    this.lesson,
    this.alternatives = const {},
  });

  final String title;
  final List<SessionItem> items;
  final Lesson? lesson;

  /// Other exercises per pattern, used to re-ask an idea the learner needed
  /// the answer for (a fresh position with the same idea).
  final Map<String, List<Exercise>> alternatives;

  @override
  State<LessonScreen> createState() => _LessonScreenState();
}

enum _Phase { playing, correct, wrong, waiting }

class _LessonScreenState extends State<LessonScreen> {
  late final List<SessionItem> _queue = List.of(widget.items);
  final List<ItemOutcome> _outcomes = [];
  final Stopwatch _clock = Stopwatch()..start();
  int _index = 0;

  // Per-exercise state.
  late Position _pos;
  Move? _lastMove;
  _Phase _phase = _Phase.playing;
  Set<int> _starsLeft = {};
  int _movesUsed = 0;
  int _lineStep = 0;
  int _attempts = 0;
  int _hintLevel = 0;
  bool _answerShown = false;
  String? _feedback;
  String? _feedbackTitle;
  Map<int, MarkKind> _marks = {};
  List<BoardArrow> _arrows = [];
  int? _pulse;
  final Set<int> _tapped = {};
  int? _choice;
  int? _drillStars;
  Timer? _hintTimer;
  bool _hintReady = false;
  final DefenderBot _defender = DefenderBot();

  /// Positions of the current playout so far (for repetitions).
  final List<Position> _playoutHistory = [];
  int _successStreak = 0;

  SessionItem get _item => _queue[_index];
  Exercise get _ex => _item.exercise;

  @override
  void initState() {
    super.initState();
    _setup();
  }

  @override
  void dispose() {
    _hintTimer?.cancel();
    super.dispose();
  }

  void _setup() {
    final e = _ex;
    _pos = e.fen != null ? Position.fromFen(e.fen!) : Position.fromFen('8/8/8/8/8/8/8/8 w - - 0 1');
    _lastMove = null;
    _phase = _Phase.playing;
    _starsLeft = e.stars.map(parseSquare).toSet();
    _movesUsed = 0;
    _playoutHistory
      ..clear()
      ..add(_pos);
    _lineStep = 0;
    _attempts = 0;
    _hintLevel = 0;
    _answerShown = false;
    _feedback = null;
    _feedbackTitle = null;
    _marks = {
      for (final h in e.highlights) parseSquare(h.square): _markKind(h.kind)
    };
    _arrows = [
      for (final a in e.arrows)
        BoardArrow(parseSquare(a.from), parseSquare(a.to),
            kind: _markKind(a.kind))
    ];
    _pulse = null;
    _tapped.clear();
    _choice = null;
    _drillStars = null;
    _hintReady = false;
    _hintTimer?.cancel();
    if (e.isTask) {
      _hintTimer = Timer(const Duration(seconds: 25), () {
        if (mounted) setState(() => _hintReady = true);
      });
    }
  }

  /// Restarts the current exercise after a mistake (keeps hint level).
  void _retry() {
    final hints = _hintLevel;
    final attempts = _attempts;
    final shown = _answerShown;
    setState(() {
      _setup();
      _hintLevel = hints;
      _attempts = attempts;
      _answerShown = shown;
      _hintReady = true;
      _applyHintMarks();
    });
  }

  MarkKind _markKind(String k) => switch (k) {
        'good' => MarkKind.good,
        'bad' => MarkKind.bad,
        'hint' => MarkKind.hint,
        _ => MarkKind.focus,
      };

  Side get _orientation {
    final o = _ex.orientation;
    if (o == 'black') return Side.black;
    if (o == 'white') return Side.white;
    return _pos.turn;
  }

  // Moves ---------------------------------------------------------------------

  List<Move> _movesFrom(int from) {
    if (_phase != _Phase.playing) return const [];
    final e = _ex;
    switch (e.type) {
      case ExerciseType.collect:
        final sq = _collectSquare();
        if (from != sq) return const [];
        return collectMoves(_pos, from);
      case ExerciseType.capture:
        final pc = _pos.pieceAt(from);
        if (pc == null || pc.side != _learner) return const [];
        return collectMoves(_pos, from);
      case ExerciseType.findMove:
      case ExerciseType.playout:
        if (_pos.turn != _learner) return const [];
        return _pos.legalMoves().where((m) => m.from == from).toList();
      default:
        return const [];
    }
  }

  late Side _learner = Position.fromFen(_ex.fen ?? '8/8/8/8/8/8/8/8 w - - 0 1').turn;
  int? _collectPiece;

  int _collectSquare() {
    _collectPiece ??= collectPieceSquare(_ex, Position.fromFen(_ex.fen!));
    return _collectPiece!;
  }

  void _onMove(Move m) {
    final e = _ex;
    final sounds = context.app.sounds;
    switch (e.type) {
      case ExerciseType.collect:
      case ExerciseType.capture:
        final captured = _pos.pieceAt(m.to) != null;
        final next = applyDrillMove(_pos, m);
        sounds.playForMove(capture: captured, check: false, castle: false);
        _movesUsed++;
        setState(() {
          _pos = next;
          _lastMove = m;
          if (e.type == ExerciseType.collect) _collectPiece = m.to;
        });
        final unsafe = isUnsafeLanding(
            next, m.to, _learner, e.avoid.map(parseSquare).toSet());
        if (unsafe) {
          final attackers = next.attackersOf(m.to, _learner.opposite);
          _fail(
            title: 'Careful',
            text: attackers.isEmpty
                ? 'That square is off limits here.'
                : 'The ${_name(next, attackers.first)} guards ${squareName(m.to)}, so your piece would be taken.',
            marks: {
              m.to: MarkKind.bad,
              for (final a in attackers) a: MarkKind.focus
            },
            arrows: [
              for (final a in attackers) BoardArrow(a, m.to, kind: MarkKind.bad)
            ],
          );
          return;
        }
        if (e.type == ExerciseType.collect) {
          if (_starsLeft.remove(m.to)) sounds.star();
          if (_starsLeft.isEmpty) {
            _drillStars = starsFor(_movesUsed, e.par ?? _movesUsed);
            _succeed();
          }
        } else if (!hasEnemyPieces(next, _learner)) {
          _drillStars = starsFor(_movesUsed, e.par ?? _movesUsed);
          _succeed();
        }
      case ExerciseType.findMove:
        _onFindMove(m);
      case ExerciseType.playout:
        _onPlayout(m);
      default:
        break;
    }
  }

  void _playRealMove(Move m) {
    final capture = _pos.isCapture(m);
    final castle = _pos.isCastling(m);
    final next = _pos.play(m);
    context.app.sounds
        .playForMove(capture: capture, check: next.inCheck(), castle: castle);
    setState(() {
      _pos = next;
      _lastMove = m;
      _marks = {};
      _arrows = [];
      _pulse = null;
    });
  }

  void _onFindMove(Move m) {
    final e = _ex;
    final before = _pos;
    if (isAcceptedMove(e, before, m, step: _lineStep)) {
      _playRealMove(m);
      final replyIdx = _lineStep * 2 + 1;
      if (e.line.isNotEmpty && replyIdx < e.line.length) {
        _lineStep++;
        setState(() => _phase = _Phase.waiting);
        Future.delayed(const Duration(milliseconds: 650), () {
          if (!mounted) return;
          _playRealMove(Move.parseUci(e.line[replyIdx]));
          setState(() => _phase = _Phase.playing);
        });
        return;
      }
      _succeed();
      return;
    }
    // Wrong move: show it, explain, then let them try again.
    _playRealMove(m);
    String text = e.wrong[m.uci] ?? '';
    final marks = <int, MarkKind>{m.to: MarkKind.bad};
    final arrows = <BoardArrow>[];
    if (text.isEmpty) {
      final warnings = coach.checkMove(before, m);
      if (warnings.isNotEmpty) {
        text = warnings.first.message;
        for (final a in warnings.first.arrows) {
          arrows.add(BoardArrow(a.from, a.to, kind: MarkKind.bad));
        }
      } else if (e.goal == 'mate' && !before.play(m).isCheckmate) {
        text = before.play(m).isStalemate
            ? 'That leaves the king with no moves but not in check: stalemate, a draw.'
            : 'The king still has a way out after that move.';
      } else {
        text = 'That move works on the board, but it isn\'t the idea here.';
      }
    }
    _fail(title: 'Not quite', text: text, marks: marks, arrows: arrows);
  }

  Future<void> _onPlayout(Move m) async {
    final e = _ex;
    _playRealMove(m);
    _movesUsed++;
    final hold = e.goal == 'draw';
    if (hold) {
      _playoutHistory.add(_pos);
      if (_judgeHold()) return;
    } else if (_playoutGoalMet(m)) {
      _succeed();
      return;
    }
    if (_pos.isStalemate) {
      _fail(
          title: 'Stalemate',
          text:
              'The king has no legal move but isn\'t in check, so the game is a draw. Leave it a square to breathe.');
      return;
    }
    if (_pos.legalMoves().isEmpty || _pos.hasInsufficientMaterial) {
      _fail(title: 'Let\'s try again', text: 'The game ended before the goal.');
      return;
    }
    if (_movesUsed >= (e.maxMoves ?? 30)) {
      _fail(
          title: 'Out of moves',
          text: e.goal == 'mate'
              ? 'That took more than ${e.maxMoves} moves. Try to keep the box shrinking every move.'
              : 'That took more than ${e.maxMoves} moves. Try a more direct plan.');
      return;
    }
    setState(() => _phase = _Phase.waiting);
    await Future<void>.delayed(const Duration(milliseconds: 350));
    final reply = await _defender.chooseMove(
      _pos,
      history: hold
          ? _playoutHistory.sublist(0, _playoutHistory.length - 1)
          : null,
    );
    if (!mounted) return;
    _playRealMove(reply);
    if (hold) {
      _playoutHistory.add(_pos);
      if (_judgeHold()) return;
    }
    if (e.goal == 'win' || e.goal == 'promote') {
      // If the defender captured something important, the goal may be gone.
      if (_pos.legalMoves().isEmpty) {
        _fail(title: 'Let\'s try again', text: 'The game ended before the goal.');
        return;
      }
    }
    setState(() => _phase = _Phase.playing);
  }

  /// For goal "draw": ends the exercise if the draw is held or lost.
  bool _judgeHold() {
    final e = _ex;
    final result = drawGoalResult(
      start: Position.fromFen(e.fen!),
      now: _pos,
      learner: _learner,
      learnerMoves: _movesUsed,
      maxMoves: e.maxMoves ?? 30,
      seen: [for (final p in _playoutHistory) p.repetitionKey],
    );
    switch (result) {
      case HoldResult.held:
        _succeed();
        return true;
      case HoldResult.lost:
        _fail(
          title: 'Let\'s try again',
          text: _pos.isCheckmate
              ? 'That was checkmate. Look for the squares that keep your king safe.'
              : 'The computer got ahead, so the draw slipped away. Try another route.',
        );
        return true;
      case HoldResult.ongoing:
        return false;
    }
  }

  bool _playoutGoalMet(Move m) {
    switch (_ex.goal) {
      case 'mate':
        return _pos.isCheckmate;
      case 'promote':
        return m.promotion != null;
      case 'win':
        return !hasEnemyPieces(_pos, _learner);
      default:
        return false;
    }
  }

  // Taps and quizzes -----------------------------------------------------------

  void _onSquareTap(int sq) {
    if (_phase != _Phase.playing) return;
    final e = _ex;
    final targets = e.squares.map(parseSquare).toSet();
    if (targets.contains(sq)) {
      context.app.sounds.move();
      setState(() {
        _tapped.add(sq);
        _marks = {..._marks, sq: MarkKind.good};
      });
      if (e.goal != 'all' || _tapped.containsAll(targets)) _succeed();
    } else {
      _fail(
        title: 'Not quite',
        text: 'That square is ${squareName(sq)}.',
        marks: {..._marks, sq: MarkKind.bad},
      );
    }
  }

  void _onChoice(int i) {
    if (_phase != _Phase.playing) return;
    setState(() => _choice = i);
    if (i == _ex.answer) {
      _succeed();
    } else {
      _fail(
        title: 'Not quite',
        text: _ex.hints.isNotEmpty
            ? _ex.hints.first
            : 'Look at the board once more.',
        revealExplain: false,
      );
    }
  }

  // Outcomes -------------------------------------------------------------------

  static const _cheers = [
    'That\'s it.',
    'Exactly.',
    'Well spotted.',
    'Yes, that works.',
    'Nicely done.',
    'Right.',
  ];

  void _succeed() {
    _hintTimer?.cancel();
    final sounds = context.app.sounds;
    if (_ex.isTask) sounds.correct();
    _successStreak = _attempts == 0 ? _successStreak + 1 : 0;
    setState(() {
      _phase = _Phase.correct;
      _feedbackTitle = _attempts == 0
          ? _cheers[(_index + _queue.length) % _cheers.length]
          : 'Got it.';
      _feedback = _ex.explain;
      _pulse = null;
    });
  }

  void _fail({
    required String title,
    required String text,
    Map<int, MarkKind>? marks,
    List<BoardArrow>? arrows,
    bool revealExplain = false,
  }) {
    context.app.sounds.wrong();
    _attempts++;
    _successStreak = 0;
    setState(() {
      _phase = _Phase.wrong;
      _feedbackTitle = title;
      _feedback = text;
      if (marks != null) _marks = marks;
      if (arrows != null) _arrows = arrows;
      _hintReady = true;
    });
  }

  void _next() {
    final e = _ex;
    if (e.isTask) {
      _outcomes.add(ItemOutcome(
        item: _item,
        firstTry: _attempts == 0,
        answerShown: _answerShown,
        hintsUsed: _hintLevel,
        stars: _drillStars,
      ));
      // Ask the idea again later in the session if the answer was needed.
      if (_answerShown && !_item.retry) {
        final alts = (widget.alternatives[e.pattern] ?? const [])
            .where((x) => x.id != e.id && x.type != ExerciseType.playout)
            .toList();
        final again = alts.isNotEmpty ? alts[_index % alts.length] : e;
        _queue.add(SessionItem(again, retry: true, review: _item.review));
      }
    }
    if (_index + 1 >= _queue.length) {
      _finish();
      return;
    }
    setState(() {
      _index++;
      _collectPiece = null;
      _learner = Position.fromFen(_ex.fen ?? '8/8/8/8/8/8/8/8 w - - 0 1').turn;
      _setup();
    });
  }

  void _finish() {
    _clock.stop();
    Navigator.of(context)
        .pop(SessionResult(_outcomes, _clock.elapsed));
  }

  // Hints ----------------------------------------------------------------------

  /// Hint ladder: written nudges, then a tiny helper position, then the
  /// piece to move, then the answer.
  int get _maxHintLevel {
    var n = _ex.hints.length;
    if (_ex.helper != null) n++;
    if (_answerMove() != null || _ex.type == ExerciseType.quiz) n += 2;
    return n;
  }

  Move? _answerMove() {
    final e = _ex;
    switch (e.type) {
      case ExerciseType.findMove:
        if (e.line.isNotEmpty) {
          final idx = _lineStep * 2;
          return idx < e.line.length ? Move.parseUci(e.line[idx]) : null;
        }
        if (e.solutions.isNotEmpty) return Move.parseUci(e.solutions.first);
        if (e.goal != null) {
          for (final m in _pos.legalMoves()) {
            if (meetsGoal(_pos, m, e.goal!)) return m;
          }
        }
        return null;
      case ExerciseType.collect:
      case ExerciseType.capture:
        return null;
      default:
        return null;
    }
  }

  String? get _hintText {
    final e = _ex;
    if (_hintLevel == 0) return null;
    if (_hintLevel <= e.hints.length) return e.hints[_hintLevel - 1];
    return null;
  }

  void _useHint() {
    if (_hintLevel >= _maxHintLevel) return;
    setState(() {
      _hintLevel++;
      _applyHintMarks();
    });
    final e = _ex;
    final helperLevel = e.hints.length + 1;
    if (e.helper != null && _hintLevel == helperLevel) {
      _showHelper(e.helper!);
    }
  }

  void _applyHintMarks() {
    final e = _ex;
    final base = e.hints.length + (e.helper != null ? 1 : 0);
    final answer = _answerMove();
    if (e.type == ExerciseType.quiz) {
      if (_hintLevel >= base + 2) _answerShown = true;
      return;
    }
    if (e.type == ExerciseType.tapSquare && _hintLevel > base) {
      _marks = {..._marks, for (final s in e.squares) parseSquare(s): MarkKind.hint};
      _answerShown = true;
      return;
    }
    if (answer == null) return;
    if (_hintLevel >= base + 1) _pulse = answer.from;
    if (_hintLevel >= base + 2) {
      _answerShown = true;
      _arrows = [BoardArrow(answer.from, answer.to, kind: MarkKind.hint)];
    }
  }

  Future<void> _showHelper(HelperHint h) async {
    final pos = Position.fromFen(h.fen);
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: context.palette.surface,
      showDragHandle: true,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('A smaller version of the idea',
                style: ctx.text.titleMedium),
            const SizedBox(height: Gap.m),
            SizedBox(
              width: 220,
              child: ChessBoard(
                position: pos,
                window: BoardWindow.parse(h.view),
                interactive: false,
                orientation: pos.turn,
              ),
            ),
            const SizedBox(height: Gap.m),
            Text(h.text, style: ctx.text.bodyLarge, textAlign: TextAlign.center),
            const SizedBox(height: Gap.l),
            BigButton(label: 'Back to the puzzle', onPressed: () => Navigator.pop(ctx)),
          ],
        ),
      ),
    );
  }

  // Build ----------------------------------------------------------------------

  String _name(Position p, int sq) {
    final pc = p.pieceAt(sq);
    if (pc == null) return 'piece on ${squareName(sq)}';
    return '${pc.type.label} on ${squareName(sq)}';
  }

  Future<bool> _confirmExit() async {
    final r = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: ctx.palette.surface,
        title: Text('Leave this lesson?', style: ctx.text.headlineSmall),
        content: Text('Your progress in this lesson won\'t be saved.',
            style: ctx.text.bodyMedium),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Keep going')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text('Leave', style: TextStyle(color: ctx.palette.clay))),
        ],
      ),
    );
    return r ?? false;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final total = _queue.length;
    final progress = (_index + (_phase == _Phase.correct ? 1 : 0)) / total;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await _confirmExit() && context.mounted) Navigator.of(context).pop();
      },
      child: Scaffold(
        backgroundColor: p.paper,
        body: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(Gap.s, Gap.s, Gap.l, 0),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: 'Leave',
                      icon: Icon(Icons.close_rounded, color: p.inkSoft),
                      onPressed: () async {
                        if (await _confirmExit() && context.mounted) {
                          Navigator.of(context).pop();
                        }
                      },
                    ),
                    Expanded(child: SoftProgress(value: progress)),
                    const SizedBox(width: Gap.m),
                    if (_successStreak >= 3)
                      Pill('$_successStreak in a row',
                          color: p.amber, icon: Icons.bolt_rounded),
                  ],
                ),
              ),
              Expanded(
                child: LayoutBuilder(builder: (context, c) {
                  final wide = c.maxWidth > 860;
                  return wide ? _wideLayout(c) : _narrowLayout(c);
                }),
              ),
              _footer(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header() {
    final e = _ex;
    final label = _item.retry
        ? 'One more time'
        : _item.review
            ? 'Warm-up review'
            : null;
    final mood = switch (_phase) {
      _Phase.correct => CoachMood.happy,
      _Phase.wrong => CoachMood.concerned,
      _ => CoachMood.calm,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (label != null) ...[
          Pill(label, color: context.palette.sky, icon: Icons.replay_rounded),
          const SizedBox(height: Gap.s),
        ],
        CoachSays(
          e.type == ExerciseType.quiz && e.question != null
              ? (e.prompt.isEmpty ? e.question! : '${e.prompt} ${e.question}')
              : e.prompt,
          mood: mood,
          secondary: _hintText,
        ),
      ],
    );
  }

  Widget? _board(double maxSize) {
    final e = _ex;
    if (e.fen == null) return null;
    final window = BoardWindow.parse(e.view);
    final s = context.app.progress.settings;
    final tapMode = e.type == ExerciseType.tapSquare;
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxSize, maxHeight: maxSize),
      child: AspectRatio(
        aspectRatio: window.files / window.ranks,
        child: ChessBoard(
          position: _pos,
          orientation: _orientation,
          window: window,
          movesFrom: _movesFrom,
          onMove: _onMove,
          lastMove: _lastMove,
          marks: _marks,
          arrows: _arrows,
          stars: _starsLeft,
          showCoordinates: s.coordinates || e.id.startsWith('u01'),
          showLegalMoves: s.legalMoves,
          interactive: _phase == _Phase.playing &&
              e.type != ExerciseType.show &&
              e.type != ExerciseType.quiz &&
              !tapMode,
          highlightPiece: _pulse,
          onSquareTap: tapMode && _phase == _Phase.playing ? _onSquareTap : null,
        ),
      ),
    );
  }

  Widget _narrowLayout(BoxConstraints c) {
    final board = _board(math.min(c.maxWidth - 2 * Gap.l, c.maxHeight * 0.66));
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(Gap.l, Gap.l, Gap.l, Gap.l),
      child: Readable(
        child: Column(
          children: [
            _header(),
            const SizedBox(height: Gap.l),
            if (board != null) Center(child: board),
            if (_ex.type == ExerciseType.collect && _ex.par != null) ...[
              const SizedBox(height: Gap.m),
              _drillCounter(),
            ],
          ],
        ),
      ),
    );
  }

  Widget _wideLayout(BoxConstraints c) {
    final board = _board(math.min(c.maxHeight - Gap.xl, c.maxWidth * 0.55));
    return Padding(
      padding: const EdgeInsets.all(Gap.xl),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            flex: 6,
            child: Center(child: board ?? const SizedBox()),
          ),
          const SizedBox(width: Gap.xxl),
          Expanded(
            flex: 4,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _header(),
                if (_ex.type == ExerciseType.collect && _ex.par != null) ...[
                  const SizedBox(height: Gap.l),
                  _drillCounter(),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _drillCounter() {
    final p = context.palette;
    return Text(
      'Moves: $_movesUsed  ·  best: ${_ex.par}',
      style: context.text.labelMedium!.copyWith(color: p.inkFaint),
    );
  }

  Widget _footer() {
    final p = context.palette;
    final e = _ex;
    Widget content;
    Color bg = p.paper;
    if (_phase == _Phase.correct || _phase == _Phase.wrong) {
      final ok = _phase == _Phase.correct;
      bg = ok ? p.mossSoft : p.claySoft;
      content = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(ok ? Icons.check_circle_rounded : Icons.info_rounded,
                  color: ok ? p.moss : p.clay, size: 26),
              const SizedBox(width: Gap.s),
              Expanded(
                child: Text(_feedbackTitle ?? '',
                    style: context.text.headlineSmall!
                        .copyWith(color: ok ? p.moss : p.clay)),
              ),
              if (_drillStars != null) Stars(_drillStars!),
            ],
          ),
          if (_feedback != null && _feedback!.isNotEmpty) ...[
            const SizedBox(height: Gap.s),
            Text(_feedback!, style: context.text.bodyLarge),
          ],
          const SizedBox(height: Gap.l),
          if (ok)
            BigButton(label: 'Continue', onPressed: _next)
          else
            Row(
              children: [
                if (e.type != ExerciseType.quiz &&
                    _hintLevel < _maxHintLevel) ...[
                  Expanded(
                    child: BigButton(
                      label: 'Hint',
                      outlined: true,
                      icon: Icons.lightbulb_outline_rounded,
                      onPressed: () {
                        _retry();
                        _useHint();
                      },
                    ),
                  ),
                  const SizedBox(width: Gap.m),
                ],
                Expanded(
                  child: BigButton(
                    label: 'Try again',
                    color: p.clay,
                    onPressed: _retry,
                  ),
                ),
              ],
            ),
        ],
      );
    } else if (e.type == ExerciseType.show) {
      content = BigButton(label: 'Continue', onPressed: _next);
    } else if (e.type == ExerciseType.quiz) {
      content = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < e.choices.length; i++) ...[
            _ChoiceButton(
              label: e.choices[i],
              selected: _choice == i,
              revealed: _answerShown && i == e.answer,
              onTap: () => _onChoice(i),
            ),
            if (i < e.choices.length - 1) const SizedBox(height: Gap.s),
          ],
          if (_hintReady || _attempts > 0) ...[
            const SizedBox(height: Gap.s),
            _hintButton(),
          ],
        ],
      );
    } else {
      content = Row(
        children: [
          _hintButton(),
          const Spacer(),
          if (e.type == ExerciseType.collect ||
              e.type == ExerciseType.capture ||
              e.type == ExerciseType.playout)
            TextButton.icon(
              onPressed: _phase == _Phase.playing ? _retry : null,
              icon: const Icon(Icons.restart_alt_rounded),
              label: const Text('Start over'),
            ),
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
      child: Readable(child: content),
    );
  }

  Widget _hintButton() {
    final p = context.palette;
    final available = _hintLevel < _maxHintLevel &&
        _phase == _Phase.playing &&
        (_hintReady || _attempts > 0);
    final next = _hintLevel + 1;
    final base = _ex.hints.length + (_ex.helper != null ? 1 : 0);
    final label = next > base + 1
        ? 'Show me'
        : next > base
            ? 'Which piece?'
            : 'Hint';
    return AnimatedOpacity(
      duration: Motion.medium,
      opacity: available ? 1 : 0.35,
      child: TextButton.icon(
        onPressed: available ? _useHint : null,
        style: TextButton.styleFrom(foregroundColor: p.amber),
        icon: const Icon(Icons.lightbulb_outline_rounded),
        label: Text(label),
      ),
    );
  }
}

class _ChoiceButton extends StatelessWidget {
  const _ChoiceButton({
    required this.label,
    required this.selected,
    required this.revealed,
    required this.onTap,
  });
  final String label;
  final bool selected;
  final bool revealed;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final border = revealed ? p.moss : (selected ? p.sky : p.line);
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? p.sky.withValues(alpha: 0.08) : p.surface,
        borderRadius: BorderRadius.circular(Radii.m),
        child: InkWell(
          borderRadius: BorderRadius.circular(Radii.m),
          onTap: onTap,
          child: AnimatedContainer(
            duration: Motion.fast,
            width: double.infinity,
            padding: const EdgeInsets.symmetric(
                horizontal: Gap.l, vertical: Gap.m + 2),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(Radii.m),
              border: Border.all(color: border, width: 2),
            ),
            child: Text(label, style: context.text.titleMedium),
          ),
        ),
      ),
    );
  }
}
