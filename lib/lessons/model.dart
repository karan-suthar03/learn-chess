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
  Lesson({
    required this.id,
    required this.title,
    required this.goal,
    this.intro,
    required this.exercises,
    this.isCheckpoint = false,
  });

  final String id;
  final String title;

  /// One sentence: what the learner will be able to do.
  final String goal;
  final String? intro;
  final List<Exercise> exercises;
  final bool isCheckpoint;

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

  int get taskCount => exercises.where((e) => e.isTask).length;
}

class Unit {
  Unit({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.lessons,
  });

  final String id;
  final String title;
  final String subtitle;

  /// Piece letter used as the unit's icon: k q r b n p.
  final String icon;
  final List<Lesson> lessons;

  factory Unit.fromJson(Map<String, dynamic> j) => Unit(
        id: j['id'] as String,
        title: j['title'] as String,
        subtitle: (j['subtitle'] as String?) ?? '',
        icon: (j['icon'] as String?) ?? 'p',
        lessons: (j['lessons'] as List)
            .map((e) => Lesson.fromJson(e as Map<String, dynamic>))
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
}

class Course {
  Course(this.stages);
  final List<Stage> stages;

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

  /// All exercises tagged with a pattern, for spaced review.
  Map<String, List<Exercise>> get patterns {
    final map = <String, List<Exercise>>{};
    for (final l in lessons) {
      for (final e in l.exercises) {
        final p = e.pattern;
        if (p != null && e.isTask) (map[p] ??= []).add(e);
      }
    }
    return map;
  }

  static Future<Course> load(AssetBundle bundle) async {
    final index = jsonDecode(await bundle.loadString('assets/course/index.json'))
        as Map<String, dynamic>;
    final available =
        (await AssetManifest.loadFromAssetBundle(bundle)).listAssets().toSet();
    // Fetch every unit file at once: on the web each file is a download, and
    // one after the other they kept the app on a blank screen for seconds.
    final stageList = [for (final s in index['stages'] as List) s as Map<String, dynamic>];
    final unitsByStage = await Future.wait([
      for (final sj in stageList)
        Future.wait([
          for (final file in sj['units'] as List)
            // Skip a unit listed in the index but not written yet.
            if (available.contains('assets/course/$file'))
              bundle
                  .loadString('assets/course/$file')
                  .then((raw) => Unit.fromJson(jsonDecode(raw) as Map<String, dynamic>)),
        ]),
    ]);
    final stages = <Stage>[];
    for (var i = 0; i < stageList.length; i++) {
      final sj = stageList[i];
      final units = unitsByStage[i];
      if (units.isEmpty) continue;
      stages.add(Stage(
        id: sj['id'] as String,
        number: sj['number'] as int,
        title: sj['title'] as String,
        band: sj['band'] as String,
        description: sj['description'] as String,
        units: units,
      ));
    }
    return Course(stages);
  }
}
