import 'dart:convert';

import 'package:flutter/services.dart';

import '../chess/position.dart';

/// Course content model. Content lives in JSON under assets/course/;
/// see docs/CONTENT_FORMAT.md for the format.

enum ExerciseType {
  /// Explanation card with a board, highlights and arrows. No task.
  show,

  /// Move one piece around to collect every star (enemy pieces don't move).
  collect,

  /// Capture every enemy piece; enemy pieces don't move.
  capture,

  /// Find the right move (or line of moves) in a real position.
  findMove,

  /// Multiple-choice question, optionally with a board.
  quiz,

  /// Tap the named square(s) on the board.
  tapSquare,

  /// Play out a position against the computer until a goal is met.
  playout,

  /// "Guess the move" through a real game: the learner predicts one side's
  /// moves, the other side's moves play automatically.
  guessMove,
}

class Highlight {
  const Highlight(this.square, this.kind);
  final String square;
  final String kind; // good | bad | focus | hint

  factory Highlight.fromJson(Map<String, dynamic> j) =>
      Highlight(j['square'] as String, (j['kind'] as String?) ?? 'focus');
}

class ArrowSpec {
  const ArrowSpec(this.from, this.to, this.kind);
  final String from;
  final String to;
  final String kind;

  factory ArrowSpec.fromJson(dynamic j) {
    if (j is List) {
      return ArrowSpec(j[0] as String, j[1] as String,
          j.length > 2 ? j[2] as String : 'focus');
    }
    final m = j as Map<String, dynamic>;
    return ArrowSpec(m['from'] as String, m['to'] as String,
        (m['kind'] as String?) ?? 'focus');
  }
}

class HelperHint {
  const HelperHint({required this.fen, this.view, required this.text});
  final String fen;
  final String? view;
  final String text;

  factory HelperHint.fromJson(Map<String, dynamic> j) => HelperHint(
        fen: j['fen'] as String,
        view: j['view'] as String?,
        text: j['text'] as String,
      );
}

/// Blindfold settings: show the pieces for a few seconds, then hide them.
/// With [moves], the learner instead pictures the position reached after
/// those moves from the exercise `fen`.
class BlindSpec {
  const BlindSpec({this.showFor = 0, this.moves = const []});

  /// Seconds the pieces (of `fen`) stay visible before they fade out.
  final int showFor;

  /// UCI moves played from `fen` in the learner's head, shown as text.
  final List<String> moves;

  factory BlindSpec.fromJson(Map<String, dynamic> j) => BlindSpec(
        showFor: (j['showFor'] as num?)?.toInt() ?? 0,
        moves: ((j['moves'] as List?) ?? const [])
            .map((e) => e as String)
            .toList(),
      );
}

Map<int, String> _intKeyStrings(Object? raw) => ((raw as Map?) ?? const {})
    .map((k, v) => MapEntry(int.parse(k.toString()), v as String));

Map<int, List<String>> _intKeyLists(Object? raw) =>
    ((raw as Map?) ?? const {}).map((k, v) => MapEntry(
        int.parse(k.toString()),
        v is String
            ? [v]
            : (v as List).map((e) => e as String).toList()));

class Exercise {
  Exercise({
    required this.id,
    required this.type,
    this.fen,
    this.view,
    this.orientation,
    required this.prompt,
    this.stars = const [],
    this.par,
    this.solutions = const [],
    this.line = const [],
    this.goal,
    this.maxMoves,
    this.squares = const [],
    this.question,
    this.choices = const [],
    this.answer,
    this.highlights = const [],
    this.arrows = const [],
    this.hints = const [],
    this.helper,
    this.explain,
    this.wrong = const {},
    this.pattern,
    this.movable,
    this.avoid = const [],
    this.lineAccept = const {},
    this.game = const [],
    this.side,
    this.notes = const {},
    this.accept = const {},
    this.think,
    this.blind,
  });

  final String id;
  final ExerciseType type;
  final String? fen;
  final String? view;
  final String? orientation;
  final String prompt;
  final List<String> stars;
  final int? par;
  final List<String> solutions;
  final List<String> line;
  final String? goal;
  final int? maxMoves;
  final List<String> squares;
  final String? question;
  final List<String> choices;
  final int? answer;
  final List<Highlight> highlights;
  final List<ArrowSpec> arrows;
  final List<String> hints;
  final HelperHint? helper;
  final String? explain;

  /// Explanations for specific wrong moves (UCI -> text).
  final Map<String, String> wrong;
  final String? pattern;

  /// For collect: the square of the piece the learner moves (defaults to the
  /// only piece of the side to move).
  final String? movable;

  /// For collect: squares the piece must not land on (attacked squares).
  final List<String> avoid;

  /// For findMove with a `line`: extra accepted UCI moves per learner step
  /// (0 = first learner move). The line's replies stay the same.
  final Map<int, List<String>> lineAccept;

  /// For guessMove: the game's moves (UCI) from `fen`.
  final List<String> game;

  /// For guessMove: the side whose moves the learner guesses.
  final String? side;

  /// For guessMove: one-sentence comments shown after a ply (index in
  /// [game]).
  final Map<int, String> notes;

  /// For guessMove: extra accepted UCI moves per ply index in [game].
  final Map<int, List<String>> accept;

  /// Seconds of quiet thinking before the board accepts input (findMove,
  /// guessMove, quiz). The learner can skip ahead with "Ready".
  final int? think;

  /// Blindfold mode (findMove, quiz, tapSquare).
  final BlindSpec? blind;

  /// The position the question is about: `fen`, plus the blindfold moves
  /// when there are any.
  String? get questionFen {
    final f = fen;
    if (f == null) return null;
    final b = blind;
    if (b == null || b.moves.isEmpty) return f;
    var p = Position.fromFen(f);
    for (final u in b.moves) {
      p = p.play(Move.parseUci(u));
    }
    return p.fen;
  }

  /// The side whose moves the learner guesses in a guessMove exercise.
  Side get guessSide => side == 'black' ? Side.black : Side.white;

  /// Long exercises (a whole game or a playout) are left out of quick
  /// spaced reviews and re-asks.
  bool get isLong =>
      type == ExerciseType.playout || type == ExerciseType.guessMove;

  factory Exercise.fromJson(Map<String, dynamic> j) {
    List<String> strs(String k) =>
        ((j[k] as List?) ?? const []).map((e) => e as String).toList();
    return Exercise(
      id: j['id'] as String,
      type: ExerciseType.values.byName(j['type'] as String),
      fen: j['fen'] as String?,
      view: j['view'] as String?,
      orientation: j['orientation'] as String?,
      prompt: (j['prompt'] as String?) ?? '',
      stars: strs('stars'),
      par: j['par'] as int?,
      solutions: strs('solutions'),
      line: strs('line'),
      goal: j['goal'] as String?,
      maxMoves: j['maxMoves'] as int?,
      squares: strs('squares'),
      question: j['question'] as String?,
      choices: strs('choices'),
      answer: j['answer'] as int?,
      highlights: ((j['highlights'] as List?) ?? const [])
          .map((e) => Highlight.fromJson(e as Map<String, dynamic>))
          .toList(),
      arrows: ((j['arrows'] as List?) ?? const [])
          .map(ArrowSpec.fromJson)
          .toList(),
      hints: strs('hints'),
      helper: j['helper'] == null
          ? null
          : HelperHint.fromJson(j['helper'] as Map<String, dynamic>),
      explain: j['explain'] as String?,
      wrong: ((j['wrong'] as Map?) ?? const {})
          .map((k, v) => MapEntry(k as String, v as String)),
      pattern: j['pattern'] as String?,
      movable: j['movable'] as String?,
      avoid: strs('avoid'),
      lineAccept: _intKeyLists(j['lineAccept']),
      game: strs('game'),
      side: j['side'] as String?,
      notes: _intKeyStrings(j['notes']),
      accept: _intKeyLists(j['accept']),
      think: (j['think'] as num?)?.toInt(),
      blind: j['blind'] == null
          ? null
          : BlindSpec.fromJson(j['blind'] as Map<String, dynamic>),
    );
  }

  /// Whether this exercise asks the learner to do something (not just read).
  bool get isTask => type != ExerciseType.show;
}

class Lesson {
  /// A lesson with its exercises.
  Lesson({
    required this.id,
    required this.title,
    required this.goal,
    this.intro,
    required List<Exercise> exercises,
    this.isCheckpoint = false,
  })  : _exercises = exercises,
        _loaded = true,
        _steps = exercises.length,
        _tasks = exercises.where((e) => e.isTask).length,
        patterns = {
          for (final e in exercises)
            if (e.isTask && e.pattern != null) e.pattern!,
        };

  /// A lesson from the course outline: titles, counts and review patterns,
  /// with its exercises fetched later ([Course.loadLesson]).
  Lesson.outline({
    required this.id,
    required this.title,
    required this.goal,
    this.intro,
    this.isCheckpoint = false,
    required this._steps,
    required this._tasks,
    required this.patterns,
  })  : _exercises = const [],
        _loaded = false;

  final String id;
  final String title;

  /// One sentence: what the learner will be able to do.
  final String goal;
  final String? intro;
  final bool isCheckpoint;

  /// Review patterns this lesson's tasks practise.
  final Set<String> patterns;

  List<Exercise> _exercises;
  bool _loaded;
  final int _steps;
  final int _tasks;

  /// Whether the exercises are here (see [Course.loadLesson]).
  bool get loaded => _loaded;

  List<Exercise> get exercises {
    if (!_loaded) {
      throw StateError('Lesson $id is not loaded yet: call Course.loadLesson first');
    }
    return _exercises;
  }

  int get stepCount => _loaded ? _exercises.length : _steps;
  int get taskCount => _loaded ? _exercises.where((e) => e.isTask).length : _tasks;

  void _fill(Lesson full) {
    _exercises = full._exercises;
    _loaded = true;
  }

  factory Lesson.fromJson(Map<String, dynamic> j) => Lesson(
        id: j['id'] as String,
        title: j['title'] as String,
        goal: j['goal'] as String,
        intro: j['intro'] as String?,
        isCheckpoint: (j['checkpoint'] as bool?) ?? false,
        exercises: (j['exercises'] as List)
            .map((e) => Exercise.fromJson(e as Map<String, dynamic>))
            .toList(),
      );

  factory Lesson.fromOutline(Map<String, dynamic> j) => Lesson.outline(
        id: j['id'] as String,
        title: j['title'] as String,
        goal: j['goal'] as String,
        intro: j['intro'] as String?,
        isCheckpoint: (j['checkpoint'] as bool?) ?? false,
        steps: j['steps'] as int,
        tasks: j['tasks'] as int,
        patterns: {for (final p in j['patterns'] as List) p as String},
      );
}

class Unit {
  Unit({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.lessons,
    this.file,
  });

  final String id;
  final String title;
  final String subtitle;

  /// Piece letter used as the unit's icon: k q r b n p.
  final String icon;
  final List<Lesson> lessons;

  /// Where the unit's exercises are, under assets/course/ (outline units).
  final String? file;

  bool get loaded => lessons.every((l) => l.loaded);

  factory Unit.fromJson(Map<String, dynamic> j) => Unit(
        id: j['id'] as String,
        title: j['title'] as String,
        subtitle: (j['subtitle'] as String?) ?? '',
        icon: (j['icon'] as String?) ?? 'p',
        lessons: (j['lessons'] as List)
            .map((e) => Lesson.fromJson(e as Map<String, dynamic>))
            .toList(),
      );

  factory Unit.fromOutline(Map<String, dynamic> j) => Unit(
        id: j['id'] as String,
        title: j['title'] as String,
        subtitle: (j['subtitle'] as String?) ?? '',
        icon: (j['icon'] as String?) ?? 'p',
        file: j['file'] as String,
        lessons: (j['lessons'] as List)
            .map((e) => Lesson.fromOutline(e as Map<String, dynamic>))
            .toList(),
      );
}

class Stage {
  Stage({
    required this.id,
    required this.number,
    required this.title,
    required this.band,
    required this.description,
    required this.units,
  });

  final String id;
  final int number;
  final String title;

  /// Rating band label shown only after ratings are revealed, e.g. "0-400".
  final String band;
  final String description;
  final List<Unit> units;

  factory Stage.fromOutline(Map<String, dynamic> j) => Stage(
        id: j['id'] as String,
        number: j['number'] as int,
        title: j['title'] as String,
        band: j['band'] as String,
        description: j['description'] as String,
        units: [
          for (final u in j['units'] as List) Unit.fromOutline(u as Map<String, dynamic>),
        ],
      );
}

/// The whole course. It opens from a small outline (titles and counts) and
/// fetches each unit's exercises the first time one of its lessons, or a
/// review of one of its patterns, needs them.
class Course {
  Course(this.stages, {this.bundle});
  final List<Stage> stages;

  /// Where unit files come from; null when every lesson is already loaded.
  final AssetBundle? bundle;
  final Map<Unit, Future<void>> _loading = {};

  Iterable<Unit> get units => stages.expand((s) => s.units);
  Iterable<Lesson> get lessons => units.expand((u) => u.lessons);

  Lesson? lessonById(String id) {
    for (final l in lessons) {
      if (l.id == id) return l;
    }
    return null;
  }

  Unit unitOf(Lesson lesson) =>
      units.firstWhere((u) => u.lessons.contains(lesson));

  Stage stageOf(Unit unit) => stages.firstWhere((s) => s.units.contains(unit));

  /// Exercises tagged with a pattern, for spaced review, from the lessons
  /// loaded so far (see [loadPatterns]).
  Map<String, List<Exercise>> get patterns {
    final map = <String, List<Exercise>>{};
    for (final l in lessons) {
      if (!l.loaded) continue;
      for (final e in l.exercises) {
        final p = e.pattern;
        if (p != null && e.isTask) (map[p] ??= []).add(e);
      }
    }
    return map;
  }

  /// Fetches a unit's exercises (once; later calls wait for the same fetch).
  Future<void> loadUnit(Unit unit) {
    if (unit.loaded) return Future.value();
    final b = bundle, file = unit.file;
    if (b == null || file == null) return Future.value();
    return _loading[unit] ??= () async {
      try {
        final full = Unit.fromJson(
            jsonDecode(await b.loadString('assets/course/$file', cache: false))
                as Map<String, dynamic>);
        final byId = {for (final l in full.lessons) l.id: l};
        for (final l in unit.lessons) {
          final f = byId[l.id];
          if (f != null) l._fill(f);
        }
      } catch (_) {
        _loading.remove(unit); // let a later call try again
        rethrow;
      }
    }();
  }

  Future<void> loadLesson(Lesson lesson) => loadUnit(unitOf(lesson));

  /// Fetches every unit with exercises for these review patterns.
  Future<void> loadPatterns(Iterable<String> patterns) {
    final want = patterns.toSet();
    return Future.wait([
      for (final u in units)
        if (u.lessons.any((l) => l.patterns.any(want.contains))) loadUnit(u),
    ]);
  }

  /// Fetches everything (tests and tools).
  Future<void> loadAll() => Future.wait([for (final u in units) loadUnit(u)]);

  /// Opens the course from assets/course/outline.json (one small file).
  static Future<Course> load(AssetBundle bundle) async {
    final outline =
        jsonDecode(await bundle.loadString('assets/course/outline.json')) as Map<String, dynamic>;
    return Course([
      for (final s in outline['stages'] as List) Stage.fromOutline(s as Map<String, dynamic>),
    ], bundle: bundle);
  }
}
