import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../app/active_clock.dart';
import '../app/app_scope.dart';
import '../app/theme.dart';
import '../board/chess_board.dart';
import '../chess/position.dart';
import '../engine/bot.dart';
import '../engine/coach.dart' as coach;
import '../lessons/model.dart';
import '../lessons/rules.dart';
import '../lessons/session.dart';
import '../ui/lesson_tools.dart';
import '../ui/task_look.dart';
import '../ui/widgets.dart';

/// Runs a sequence of exercises: a lesson, a review warm-up, or both.
class LessonScreen extends StatefulWidget {
  const LessonScreen({
    super.key,
    required this.title,
    required this.items,
    this.lesson,
    this.alternatives = const {},
    this.newDefender = DefenderBot.new,
  });

  final String title;
  final List<SessionItem> items;
  final Lesson? lesson;

  /// Other exercises per pattern, used to re-ask an idea the learner needed
  /// the answer for (a fresh position with the same idea).
  final Map<String, List<Exercise>> alternatives;

  /// Makes the computer opponent for playouts.
  final DefenderBot Function() newDefender;

  @override
  State<LessonScreen> createState() => _LessonScreenState();
}

enum _Phase {
  playing,
  correct,
  wrong,
  waiting,

  /// Guess the move: the game move is shown after a learner ply.
  review,
}

class _LessonScreenState extends State<LessonScreen> {
  late final List<SessionItem> _queue = List.of(widget.items);
  final List<ItemOutcome> _outcomes = [];
  final ActiveClock _clock = ActiveClock()..start();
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
  late DefenderBot _defender = widget.newDefender();

  /// Playout: the computer is choosing its reply.
  bool _replying = false;

  // Lesson tools ---------------------------------------------------------------
  /// Changes with every exercise setup, so late async work can tell that the
  /// exercise moved on.
  int _token = 0;

  /// Quiet thinking time before the board accepts input.
  bool _thinking = false;

  /// Blindfold: the pieces are on show for a few seconds.
  bool _memorising = false;

  /// Blindfold: the pieces are hidden (once memorising is over).
  bool _blindHidden = false;

  /// Blindfold: the memorising phase is over for this exercise (kept when
  /// the learner tries again).
  bool _blindSeen = false;
  bool _peeking = false;
  int _peeks = 0;
  Timer? _peekTimer;

  /// Blindfold: moves played during the exercise, as numbered SAN.
  final List<String> _blindPlayed = [];

  /// Guess the move: the next ply of the game, the credit for each learner
  /// ply so far, and the move strip.
  int _ply = 0;
  final List<GuessCredit> _credits = [];
  final List<GuessEntry> _guessLog = [];
  String? _note;
  bool _checking = false;
  int _guessHints = 0;
  GuessCredit? _reviewCredit;
  String? _reviewTitle;
  String? _reviewText;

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
    _peekTimer?.cancel();
    _clock.dispose();
    super.dispose();
  }

  /// Prepares the current exercise. [again] = the learner is retrying after
  /// a mistake: no second thinking pause or memorising phase.
  void _setup({bool again = false}) {
    final e = _ex;
    _token++;
    if (_replying) {
      // The old search may still be running; don't share it.
      _defender = widget.newDefender();
      _replying = false;
    }
    final qfen = e.questionFen;
    _pos = Position.fromFen(qfen ?? '8/8/8/8/8/8/8/8 w - - 0 1');
    _lastMove = null;
    _phase = _Phase.playing;
    _starsLeft = e.stars.map(parseSquare).toSet();
    _collectPiece = null; // Start over puts the piece back on its square.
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
    _peekTimer?.cancel();
    _peeking = false;
    if (!again) {
      _peeks = 0;
      _blindSeen = false;
    }
    _blindPlayed.clear();
    _thinking = false;
    _memorising = false;
    _ply = 0;
    _credits.clear();
    _guessLog.clear();
    _note = null;
    _checking = false;
    _guessHints = 0;
    _reviewCredit = null;
    _reviewTitle = null;
    _reviewText = null;
    final blind = e.blind;
    _blindHidden = blind != null;
    if (blind != null && !_blindSeen) {
      if (blind.showFor > 0) {
        _memorising = true;
      } else {
        _blindSeen = true;
      }
    }
    if (e.type == ExerciseType.guessMove) {
      final token = _token;
      Future.microtask(() {
        if (mounted && token == _token) _guessAdvance();
      });
      return;
    }
    if (_memorising) return;
    if (!again && _thinks) {
      _thinking = true;
      return;
    }
    _startHintTimer();
  }

  /// Whether the exercise asks for a quiet thinking pause.
  bool get _thinks =>
      (_ex.think ?? 0) > 0 &&
      (_ex.type == ExerciseType.findMove ||
          _ex.type == ExerciseType.guessMove ||
          _ex.type == ExerciseType.quiz);

  /// Input waits while the learner thinks or memorises.
  bool get _locked => _thinking || _memorising;

  void _startHintTimer() {
    _hintTimer?.cancel();
    _hintReady = false;
    if (!_ex.isTask) return;
    _hintTimer = Timer(const Duration(seconds: 25), () {
      if (mounted) setState(() => _hintReady = true);
    });
  }

  void _endThink() {
    if (!_thinking || !mounted) return;
    setState(() {
      _thinking = false;
      _startHintTimer();
    });
  }

  void _endMemorise() {
    if (!_memorising || !mounted) return;
    setState(() {
      _memorising = false;
      _blindSeen = true;
      if (_thinks) {
        _thinking = true;
      } else {
        _startHintTimer();
      }
    });
  }

  /// Blindfold: shows the pieces for a moment. Counts as a hint.
  void _peek() {
    if (_peeking) return;
    setState(() {
      _peeks++;
      _peeking = true;
    });
    _peekTimer?.cancel();
    _peekTimer = Timer(const Duration(milliseconds: 2500), () {
      if (mounted) setState(() => _peeking = false);
    });
  }

  /// The position drawn on the board: while memorising a blindfold line of
  /// moves, the start position; otherwise the live position.
  Position get _shownPos {
    final b = _ex.blind;
    if (_memorising && b != null && b.moves.isNotEmpty) {
      return Position.fromFen(_ex.fen!);
    }
    return _pos;
  }

  bool get _piecesHidden =>
      _blindHidden &&
      !_memorising &&
      !_peeking &&
      _phase != _Phase.correct;

  /// Restarts the current exercise after a mistake (keeps hint level).
  void _retry() {
    final hints = _hintLevel;
    final attempts = _attempts;
    final shown = _answerShown;
    setState(() {
      _setup(again: true);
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
    // The learner's side stays at the bottom, also while replies play.
    return _learner;
  }

  // Moves ---------------------------------------------------------------------

  List<Move> _movesFrom(int from) {
    if (_phase != _Phase.playing || _locked) return const [];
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
      case ExerciseType.guessMove:
      case ExerciseType.playout:
        if (_pos.turn != _learner) return const [];
        return _pos.legalMoves().where((m) => m.from == from).toList();
      default:
        return const [];
    }
  }

  late Side _learner = _learnerFor(_ex);

  static Side _learnerFor(Exercise e) {
    if (e.type == ExerciseType.guessMove) return e.guessSide;
    return Position.fromFen(e.questionFen ?? '8/8/8/8/8/8/8/8 w - - 0 1').turn;
  }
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
      case ExerciseType.guessMove:
        _onGuessMove(m);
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
      if (e.blind != null) _blindPlayed.add(numberedSan(before, m));
      _playRealMove(m);
      final replyIdx = _lineStep * 2 + 1;
      if (e.line.isNotEmpty && replyIdx < e.line.length) {
        _lineStep++;
        setState(() => _phase = _Phase.waiting);
        final token = _token;
        Future.delayed(const Duration(milliseconds: 650), () {
          if (!mounted || token != _token) return;
          final reply = Move.parseUci(e.line[replyIdx]);
          if (e.blind != null) _blindPlayed.add(numberedSan(_pos, reply));
          _playRealMove(reply);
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
    final before = _pos;
    _playRealMove(m);
    _movesUsed++;
    final hold = e.goal == 'draw';
    if (hold) {
      _playoutHistory.add(_pos);
      if (_judgeHold()) return;
    } else if (playoutGoalMet(e.goal ?? '', before, m, _learner)) {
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
    setState(() {
      _phase = _Phase.waiting;
      _replying = true;
    });
    final token = _token;
    // Long enough to see whose turn it is.
    await Future<void>.delayed(const Duration(milliseconds: 500));
    if (!mounted || token != _token) return;
    Move reply;
    try {
      reply = await _defender.chooseMove(
        _pos,
        history: hold
            ? _playoutHistory.sublist(0, _playoutHistory.length - 1)
            : null,
      );
    } catch (error, stack) {
      // Any legal move keeps the exercise going.
      debugPrint('Playout reply failed: $error\n$stack');
      reply = before.play(m).legalMoves().first;
    }
    // Started over or moved on in the meantime: this reply is stale.
    if (!mounted || token != _token) return;
    _replying = false;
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

  // Guess the move -------------------------------------------------------------

  /// Moves the game on: plays the opponent's moves, then waits for the
  /// learner's next guess (after a thinking pause, if the exercise has one).
  void _guessAdvance() {
    final e = _ex;
    if (_ply >= e.game.length) {
      _finishGuess();
      return;
    }
    if (isLearnerPly(e, _ply)) {
      setState(() {
        _phase = _Phase.playing;
        _hintLevel = 0;
        _pulse = null;
        _reviewCredit = null;
        _reviewTitle = null;
        _reviewText = null;
        if (_thinks) {
          _thinking = true;
        } else {
          _startHintTimer();
        }
      });
      return;
    }
    setState(() {
      _phase = _Phase.waiting;
      _reviewCredit = null;
    });
    final token = _token;
    Future.delayed(Duration(milliseconds: _ply == 0 ? 600 : 750), () {
      if (!mounted || token != _token) return;
      final m = Move.parseUci(e.game[_ply]);
      _guessLog.add(GuessEntry(_guessLabel(_pos, m), GuessMark.opponent));
      _playRealMove(m);
      _note = e.notes[_ply];
      _ply++;
      _guessAdvance();
    });
  }

  /// Short numbered SAN for the move strip ("12. Nf3", "12... Nf6").
  String _guessLabel(Position p, Move m) => numberedSan(p, m);

  Future<void> _onGuessMove(Move m) async {
    final e = _ex;
    final before = _pos;
    final ply = _ply;
    final token = _token;
    final game = Move.parseUci(e.game[ply]);
    final gameSan = before.san(game);
    final mySan = before.san(m);
    final label = _guessLabel(before, game);
    // "Which piece?" limits the move to half a point; "Show me" to none.
    final helped = _hintLevel;
    _hintTimer?.cancel();
    _guessHints += helped;
    final note = e.notes[ply];

    if (isGuessMatch(e, ply, m)) {
      final credit = helped >= 2
          ? GuessCredit.none
          : helped == 1
              ? GuessCredit.partial
              : GuessCredit.full;
      final same = m == game;
      _playRealMove(m);
      if (credit == GuessCredit.full) context.app.sounds.star();
      _credits.add(credit);
      _guessLog.add(GuessEntry(label, _markFor(credit)));
      _note = note;
      _ply++;
      if (same && credit == GuessCredit.full && note == null) {
        setState(() => _phase = _Phase.waiting);
        Future.delayed(const Duration(milliseconds: 450), () {
          if (mounted && token == _token) _guessAdvance();
        });
        return;
      }
      if (!same) {
        // An accepted alternative: the game goes on with its own move.
        setState(() => _phase = _Phase.waiting);
        await Future<void>.delayed(const Duration(milliseconds: 700));
        if (!mounted || token != _token) return;
      }
      setState(() {
        if (!same) {
          _pos = before.play(game);
          _lastMove = game;
          _arrows = [BoardArrow(game.from, game.to, kind: MarkKind.good)];
        }
        _phase = _Phase.review;
        _reviewCredit = credit;
        _reviewTitle = same
            ? 'Yes, the game went $gameSan.'
            : 'That works too. The game continued $gameSan.';
        _reviewText = [
          if (credit == GuessCredit.partial) 'Half a point, as you used a hint.',
          if (credit == GuessCredit.none) 'No point this time, as you were shown it.',
          ?note,
        ].join(' ');
      });
      return;
    }

    // Not the game move: show theirs, ask the engine how close it is, then
    // show the game move.
    _playRealMove(m);
    setState(() {
      _phase = _Phase.waiting;
      _checking = true;
    });
    final judged = helped > 0
        ? GuessCredit.none
        : await judgeGuess(before, m, game);
    if (!mounted || token != _token) return;
    await Future<void>.delayed(const Duration(milliseconds: 250));
    if (!mounted || token != _token) return;
    _credits.add(judged);
    _guessLog.add(GuessEntry(label, _markFor(judged)));
    _note = note;
    _ply++;
    setState(() {
      _checking = false;
      _pos = before.play(game);
      _lastMove = game;
      _arrows = [
        BoardArrow(m.from, m.to, kind: MarkKind.bad),
        BoardArrow(game.from, game.to, kind: MarkKind.good),
      ];
      _phase = _Phase.review;
      _reviewCredit = judged;
      _reviewTitle = 'The game continued $gameSan.';
      _reviewText = [
        judged == GuessCredit.partial
            ? 'Your $mySan was nearly as good: half a point.'
            : 'What does $gameSan do that $mySan doesn\'t?',
        ?note,
      ].join(' ');
    });
  }

  /// Whether a learner ply is still to come in the game.
  bool get _moreToGuess {
    for (var i = _ply; i < _ex.game.length; i++) {
      if (isLearnerPly(_ex, i)) return true;
    }
    return false;
  }

  GuessMark _markFor(GuessCredit c) => switch (c) {
        GuessCredit.full => GuessMark.full,
        GuessCredit.partial => GuessMark.partial,
        GuessCredit.none => GuessMark.none,
      };

  void _finishGuess() {
    final matched = _credits.where((c) => c == GuessCredit.full).length;
    final close = _credits.where((c) => c == GuessCredit.partial).length;
    final total = _credits.length;
    final stars = guessStars(_credits);
    _drillStars = stars;
    // A weak run is reviewed sooner (counts like a second try).
    _attempts = stars >= 2 ? 0 : 1;
    _hintLevel = _guessHints;
    final explain = _ex.explain;
    _succeed(
      title: 'You matched $matched of $total moves',
      text: [
        if (close > 0)
          close == 1
              ? 'One more was nearly as good.'
              : '$close more were nearly as good.',
        ?explain,
      ].join(' '),
    );
  }

  // Taps and quizzes -----------------------------------------------------------

  void _onSquareTap(int sq) {
    if (_phase != _Phase.playing || _locked) return;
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
    if (_phase != _Phase.playing || _locked) return;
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

  void _succeed({String? title, String? text}) {
    _hintTimer?.cancel();
    _peekTimer?.cancel();
    final sounds = context.app.sounds;
    if (_ex.isTask) sounds.correct();
    _successStreak = _attempts == 0 ? _successStreak + 1 : 0;
    setState(() {
      _phase = _Phase.correct;
      _thinking = false;
      _peeking = false;
      _feedbackTitle = title ??
          (_attempts == 0
              ? _cheers[(_index + _queue.length) % _cheers.length]
              : 'Got it.');
      _feedback = text ?? _ex.explain;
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
        hintsUsed: _hintLevel + _peeks,
        stars: _drillStars,
      ));
      // Ask the idea again later in the session if the answer was needed.
      if (_answerShown && !_item.retry && !e.isLong) {
        final alts = (widget.alternatives[e.pattern] ?? const [])
            .where((x) => x.id != e.id && !x.isLong)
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
      _learner = _learnerFor(_ex);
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
      case ExerciseType.guessMove:
        if (_ply < e.game.length && isLearnerPly(e, _ply)) {
          return Move.parseUci(e.game[_ply]);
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
      // In guess the move, "Show me" only costs that move's point.
      if (e.type != ExerciseType.guessMove) _answerShown = true;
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

  // Task look ------------------------------------------------------------------

  static bool _says(String text, String words) =>
      RegExp('\\b($words)\\b', caseSensitive: false).hasMatch(text);

  /// The number of squares to tap, when the prompt already gives it away.
  int? get _statedTapTotal {
    const words = {
      2: 'both|two',
      3: 'three',
      4: 'four',
      5: 'five',
      6: 'six',
      7: 'seven',
      8: 'eight',
    };
    final n = _ex.squares.length;
    final w = words[n];
    return w != null && _says(_ex.prompt, w) ? n : null;
  }

  /// [TaskKind.of], but "tap the piece" is one tap even when the data lists
  /// every square.
  TaskKind get _task {
    final kind = TaskKind.of(_ex);
    if (kind == TaskKind.tapAll &&
        _statedTapTotal == null &&
        !_says(_ex.prompt, 'every|all')) {
      return TaskKind.tap;
    }
    return kind;
  }

  /// The page background: paper with a hint of the task's colour.
  Color _tint(Palette p) => _ex.isTask
      ? Color.alphaBlend(_task.color(p).withValues(alpha: 0.05), p.paper)
      : p.paper;

  /// Pieces a capture drill still asks for.
  Set<int> _enemies(Position pos) => {
        for (var sq = 0; sq < 64; sq++)
          if (pos.pieceAt(sq) case final pc?
              when pc.side != _learner && pc.type != PieceType.king)
            sq,
      };

  Widget _banner() {
    final kind = _task;
    if (!_replying) {
      return TaskBanner(kind, trailing: _bannerTrailing(kind));
    }
    return Semantics(
      liveRegion: true,
      child: TaskBanner(
        kind,
        label: 'Computer thinking',
        trailing: SizedBox.square(
          dimension: 22,
          child: CircularProgressIndicator(
              strokeWidth: 3, color: kind.color(context.palette)),
        ),
      ),
    );
  }

  Widget? _bannerTrailing(TaskKind kind) {
    final e = _ex;
    final p = context.palette;
    final Widget? status;
    switch (e.type) {
      case ExerciseType.collect:
        final total = e.stars.toSet().length;
        status =
            TaskCount(kind, done: total - _starsLeft.length, total: total);
      case ExerciseType.capture:
        final total = _enemies(Position.fromFen(e.fen!)).length;
        status = TaskCount(kind,
            done: total - _enemies(_pos).length, total: total);
      case ExerciseType.tapSquare when kind == TaskKind.tapAll:
        final total = _statedTapTotal;
        status = total != null
            ? TaskCount(kind, done: _tapped.length, total: total)
            // The total would be a hint here, so only count what is found.
            : Text('${_tapped.length} found',
                style: context.text.titleSmall!.copyWith(color: kind.color(p)));
      case ExerciseType.findMove:
      case ExerciseType.guessMove:
      case ExerciseType.playout:
        status = SideToMove(_learner);
      default:
        status = null;
    }
    if (e.blind == null) return status;
    final hidden = _piecesHidden;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (status != null) ...[status, const SizedBox(width: Gap.s)],
        Icon(
          hidden ? Icons.visibility_off_rounded : Icons.visibility_rounded,
          color: kind.color(p),
          size: 22,
          semanticLabel: hidden ? 'Pieces hidden' : 'Pieces visible',
        ),
      ],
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
        backgroundColor: _tint(p),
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
        _banner(),
        const SizedBox(height: Gap.s),
        if (label != null) ...[
          Pill(label, color: context.palette.sky, icon: Icons.replay_rounded),
          const SizedBox(height: Gap.s),
        ],
        CoachSays(
          e.type == ExerciseType.quiz && e.question != null
              ? (e.prompt.isEmpty ? e.question! : '${e.prompt} ${e.question}')
              : e.prompt,
          mood: mood,
          secondary: e.type == ExerciseType.guessMove
              // In the review panel the note is part of the feedback.
              ? (_phase == _Phase.review ? null : _note)
              : _hintText,
        ),
        ..._toolsUnderHeader(),
      ],
    );
  }

  /// Extra panels under the coach: the moves to picture (blindfold) or the
  /// game strip (guess the move).
  List<Widget> _toolsUnderHeader() {
    final e = _ex;
    final b = e.blind;
    if (b != null && b.moves.isNotEmpty) {
      return [
        const SizedBox(height: Gap.m),
        MovesReadAloud(
          key: ValueKey('read-${e.id}-$_index'),
          tokens: movesAsTokens(Position.fromFen(e.fen!), b.moves),
          played: _blindPlayed,
        ),
      ];
    }
    if (b != null && _blindPlayed.isNotEmpty) {
      return [
        const SizedBox(height: Gap.s),
        Text('Moves so far: ${_blindPlayed.join(' ')}',
            style: context.text.bodyMedium!
                .copyWith(color: context.palette.inkSoft)),
      ];
    }
    if (e.type == ExerciseType.guessMove) {
      return [
        const SizedBox(height: Gap.m),
        GuessStrip(
          entries: _guessLog,
          matched: _credits.where((c) => c == GuessCredit.full).length,
          guessed: _credits.length,
          total: learnerPlyCount(e),
        ),
      ];
    }
    return const [];
  }

  Widget? _board(double maxSize) {
    final e = _ex;
    if (e.fen == null) return null;
    final window = BoardWindow.parse(e.view);
    final s = context.app.progress.settings;
    final tapMode = e.type == ExerciseType.tapSquare;
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxSize, maxHeight: maxSize),
      child: TaskFrame(
        _task,
        child: ChessBoard(
          position: _shownPos,
          orientation: _orientation,
          window: window,
          movesFrom: _movesFrom,
          onMove: _onMove,
          lastMove: _lastMove,
          marks: _marks,
          arrows: _arrows,
          stars: _starsLeft,
          targets: e.type == ExerciseType.capture ? _enemies(_pos) : const {},
          showCoordinates:
              s.coordinates || e.id.startsWith('u01') || e.blind != null,
          showLegalMoves: s.legalMoves && e.blind == null,
          interactive: _phase == _Phase.playing &&
              !_locked &&
              e.type != ExerciseType.show &&
              e.type != ExerciseType.quiz &&
              !tapMode,
          highlightPiece: _pulse,
          hidePieces: _piecesHidden,
          onSquareTap: tapMode && _phase == _Phase.playing && !_locked
              ? _onSquareTap
              : null,
        ),
      ),
    );
  }

  Widget _narrowLayout(BoxConstraints c) {
    final board = _board(math.min(c.maxWidth - 2 * Gap.l, c.maxHeight * 0.66));
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(Gap.l, Gap.m, Gap.l, Gap.l),
      child: Readable(
        child: Column(
          children: [
            _header(),
            const SizedBox(height: Gap.m),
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
    Color bg = _tint(p);
    if (_phase == _Phase.review) {
      bg = switch (_reviewCredit) {
        GuessCredit.full => p.mossSoft,
        GuessCredit.partial => p.amberSoft,
        _ => p.surface,
      };
    }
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
    } else if (_phase == _Phase.review) {
      content = _guessReview();
    } else if (e.type == ExerciseType.show) {
      content = BigButton(label: 'Continue', onPressed: _next);
    } else if (_locked && _phase == _Phase.playing) {
      content = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _memorising ? _memorisePanel() : _thinkPanel(),
          if (e.type == ExerciseType.quiz) ...[
            const SizedBox(height: Gap.l),
            IgnorePointer(
              child: Opacity(opacity: 0.45, child: _choices()),
            ),
          ],
        ],
      );
    } else if (e.type == ExerciseType.quiz) {
      content = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _choices(),
          if (_hintReady || _attempts > 0 || _canPeek) ...[
            const SizedBox(height: Gap.s),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (_hintReady || _attempts > 0) _hintButton(),
                if (_canPeek) _peekButton(),
              ],
            ),
          ],
        ],
      );
    } else if (e.type == ExerciseType.guessMove && _checking) {
      content = Row(
        children: [
          SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(strokeWidth: 2.5, color: p.sky),
          ),
          const SizedBox(width: Gap.m),
          Expanded(
            child: Text('Comparing your move with the game…',
                style: context.text.bodyMedium!.copyWith(color: p.inkSoft)),
          ),
        ],
      );
    } else {
      // Wraps rather than overflows on narrow phones.
      content = Wrap(
        alignment: WrapAlignment.spaceBetween,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [_hintButton(), if (_canPeek) _peekButton()],
          ),
          if (e.type == ExerciseType.collect ||
              e.type == ExerciseType.capture ||
              e.type == ExerciseType.playout)
            TextButton.icon(
              onPressed:
                  _phase == _Phase.playing || _replying ? _retry : null,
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
      padding: const EdgeInsets.fromLTRB(Gap.l, Gap.l, Gap.l, Gap.xl),
      child: Readable(
        child: SizedBox(width: double.infinity, child: content),
      ),
    );
  }

  Widget _choices() {
    final e = _ex;
    return Column(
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
      ],
    );
  }

  Widget _thinkPanel() {
    final guess = _ex.type == ExerciseType.guessMove;
    return TimedPanel(
      key: ValueKey('think-$_token-$_ply'),
      seconds: _ex.think!,
      title: 'Think first',
      body: guess
          ? 'What would you play here? Work it out before you touch a piece.'
          : _ex.type == ExerciseType.quiz
              ? 'Work it out in your head. The answers open when you are ready.'
              : 'Work it out in your head. The board wakes up when you are ready.',
      actionLabel: 'Ready',
      onAction: _endThink,
      onDone: _endThink,
    );
  }

  Widget _memorisePanel() {
    final p = context.palette;
    final moves = _ex.blind!.moves.isNotEmpty;
    return TimedPanel(
      key: ValueKey('memorise-$_token'),
      seconds: _ex.blind!.showFor,
      title: 'Take a good look',
      body: moves
          ? 'This is the start. Then the pieces fade and you follow the moves in your head.'
          : 'Remember where everything stands. Soon the pieces fade away.',
      actionLabel: 'Hide now',
      icon: Icons.visibility_off_rounded,
      color: p.sky,
      onAction: _endMemorise,
      onDone: _endMemorise,
    );
  }

  bool get _canPeek =>
      _ex.blind != null &&
      _blindHidden &&
      !_memorising &&
      _phase == _Phase.playing;

  Widget _peekButton() {
    final p = context.palette;
    return Tooltip(
      message: 'Show the pieces for a moment (counts as a hint)',
      child: TextButton.icon(
        onPressed: _peeking ? null : _peek,
        style: TextButton.styleFrom(foregroundColor: p.sky),
        icon: const Icon(Icons.visibility_rounded),
        label: const Text('Peek'),
      ),
    );
  }

  /// Guess the move: what happened on the learner's ply, then "Next move".
  Widget _guessReview() {
    final p = context.palette;
    final c = _reviewCredit ?? GuessCredit.none;
    final (Color color, IconData icon, String badge) = switch (c) {
      GuessCredit.full => (p.moss, Icons.check_circle_rounded, '+1'),
      GuessCredit.partial => (p.amber, Icons.contrast_rounded, '+½'),
      GuessCredit.none => (p.sky, Icons.info_rounded, ''),
    };
    final last = !_moreToGuess;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: color, size: 26),
            const SizedBox(width: Gap.s),
            Expanded(
              child: Text(_reviewTitle ?? '',
                  style: context.text.headlineSmall!.copyWith(color: color)),
            ),
            if (badge.isNotEmpty) Pill(badge, color: color),
          ],
        ),
        if (_reviewText != null && _reviewText!.isNotEmpty) ...[
          const SizedBox(height: Gap.s),
          Text(_reviewText!, style: context.text.bodyLarge),
        ],
        const SizedBox(height: Gap.l),
        BigButton(
          label: last ? 'See how you did' : 'Next move',
          onPressed: _guessAdvance,
        ),
      ],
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
