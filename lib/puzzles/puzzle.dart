// Tactics puzzles: the puzzle model and a bank to query them.
//
// Puzzles live in assets/puzzles/ (see docs/PUZZLES.md):
//   index.json  {"packs":[{"id":"gen-1","file":"gen_1.json","count":N}]}
//   gen_1.json  {"puzzles":[{"id","fen","moves","rating","themes","patterns"}]}
//
// The FEN has the solver to move. Moves are UCI and alternate solver,
// opponent, solver, ...; the last move is always the solver's.
//
// Everything except [PuzzleBank.load] is plain logic, so it can be tested
// without assets.

import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/services.dart' show AssetBundle;

import '../chess/position.dart';

class Puzzle {
  Puzzle({
    required this.id,
    required this.fen,
    required List<String> moves,
    required this.rating,
    List<String> themes = const [],
    List<String> patterns = const [],
  }) : moves = List.unmodifiable(moves),
       themes = List.unmodifiable(themes),
       patterns = List.unmodifiable(patterns);

  factory Puzzle.fromJson(Map<String, dynamic> j) => Puzzle(
    id: j['id'] as String,
    fen: j['fen'] as String,
    moves: (j['moves'] as List).cast<String>(),
    rating: (j['rating'] as num).round(),
    themes: ((j['themes'] as List?) ?? const []).cast<String>(),
    patterns: ((j['patterns'] as List?) ?? const []).cast<String>(),
  );

  final String id;

  /// Start position, solver to move.
  final String fen;

  /// UCI moves: solver, opponent, solver, ... ending with the solver.
  final List<String> moves;
  final int rating;

  /// Lichess-style theme tags, e.g. "fork", "mateIn2", "endgame".
  final List<String> themes;

  /// The app's pattern ids, e.g. "knight-fork", "mate-in-one".
  final List<String> patterns;

  Map<String, Object?> toJson() => {
    'id': id,
    'fen': fen,
    'moves': moves,
    'rating': rating,
    'themes': themes,
    'patterns': patterns,
  };

  Position get position => Position.fromFen(fen);

  /// The side that solves the puzzle.
  Side get solver => position.turn;

  List<Move> get solution => [for (final u in moves) Move.parseUci(u)];

  /// How many moves the solver has to find.
  int get solverMoveCount => (moves.length + 1) ~/ 2;

  /// True if the move at [index] is the solver's (even indices).
  bool isSolverMove(int index) =>
      index >= 0 && index < moves.length && index.isEven;

  /// The position before moves[index] (index == moves.length gives the
  /// final position).
  Position positionAt(int index) {
    var p = position;
    for (var i = 0; i < index && i < moves.length; i++) {
      p = p.play(Move.parseUci(moves[i]));
    }
    return p;
  }

  /// Whether [m] is a correct solver move at [index]: the expected move, or
  /// any checkmating move when the expected move also checkmates.
  bool accepts(int index, Move m) {
    if (!isSolverMove(index)) return false;
    final before = positionAt(index);
    if (!before.isLegal(m)) return false;
    final expected = Move.parseUci(moves[index]);
    if (m == expected) return true;
    return before.play(expected).isCheckmate && before.play(m).isCheckmate;
  }

  @override
  String toString() => 'Puzzle($id, $rating, ${moves.join(' ')})';
}

class PuzzleBank {
  /// A bank over [puzzles] (kept sorted by rating).
  PuzzleBank(Iterable<Puzzle> puzzles)
    : puzzles = List.unmodifiable(
        List.of(puzzles)..sort((a, b) {
          final c = a.rating.compareTo(b.rating);
          return c != 0 ? c : a.id.compareTo(b.id);
        }),
      ) {
    for (final p in this.puzzles) {
      _byId[p.id] = p;
      for (final pat in p.patterns) {
        (_byPattern[pat] ??= []).add(p);
      }
    }
  }

  /// A bank from decoded pack files ({"puzzles": [...]}).
  factory PuzzleBank.fromPacks(Iterable<Map<String, dynamic>> packs) =>
      PuzzleBank([
        for (final pack in packs)
          for (final j in (pack['puzzles'] as List))
            Puzzle.fromJson((j as Map).cast<String, dynamic>()),
      ]);

  /// The pack file names listed in a decoded index.json.
  static List<String> packFiles(Map<String, dynamic> index) => [
    for (final p in (index['packs'] as List? ?? const []))
      (p as Map)['file'] as String,
  ];

  /// Loads index.json and every pack it lists from [dir] in [bundle].
  static Future<PuzzleBank> load(
    AssetBundle bundle, {
    String dir = 'assets/puzzles',
  }) async {
    final index = (jsonDecode(await bundle.loadString('$dir/index.json'))
            as Map)
        .cast<String, dynamic>();
    // All packs at once (each one is a separate download on the web).
    final packs = await Future.wait([
      for (final f in packFiles(index))
        bundle
            .loadString('$dir/$f', cache: false)
            .then((raw) => (jsonDecode(raw) as Map).cast<String, dynamic>()),
    ]);
    return PuzzleBank.fromPacks(packs);
  }

  /// All puzzles, easiest first.
  final List<Puzzle> puzzles;
  final Map<String, Puzzle> _byId = {};
  final Map<String, List<Puzzle>> _byPattern = {};

  int get length => puzzles.length;
  bool get isEmpty => puzzles.isEmpty;

  Puzzle? byId(String id) => _byId[id];

  /// Pattern ids that have at least one puzzle.
  Set<String> get patterns => _byPattern.keys.toSet();

  /// Puzzles carrying [pattern], easiest first.
  List<Puzzle> byPattern(String pattern) =>
      List.unmodifiable(_byPattern[pattern] ?? const <Puzzle>[]);

  /// Puzzles with [lo] <= rating <= [hi], easiest first.
  List<Puzzle> inRange(int lo, int hi) => [
    for (final p in puzzles)
      if (p.rating >= lo && p.rating <= hi) p,
  ];

  /// A random puzzle within 150 points of [rating] (optionally with
  /// [pattern], never one whose id is in [exclude]). The window widens by
  /// 150 at a time until something fits. Null if nothing is left at all.
  Puzzle? pick({
    required int rating,
    String? pattern,
    Set<String> exclude = const {},
    math.Random? random,
  }) {
    final pool = [
      for (final p in pattern == null ? puzzles : byPattern(pattern))
        if (!exclude.contains(p.id)) p,
    ];
    if (pool.isEmpty) return null;
    final rng = random ?? math.Random();
    for (var window = 150; ; window += 150) {
      final near = [
        for (final p in pool)
          if ((p.rating - rating).abs() <= window) p,
      ];
      if (near.isNotEmpty) return near[rng.nextInt(near.length)];
    }
  }
}
