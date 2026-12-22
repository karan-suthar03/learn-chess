// TEMPORARY STUB so the puzzle trainer compiles on its own branch.
// The real implementation lives on the puzzle-pack branch; keep that one when
// merging. Only the agreed API is used by the screens.
import 'dart:convert';
import 'dart:math';

import 'package:flutter/services.dart';

import '../chess/position.dart';

class Puzzle {
  Puzzle({
    required this.id,
    required this.fen,
    required this.moves,
    required this.rating,
    this.themes = const [],
    this.patterns = const [],
  });

  final String id;
  final String fen;

  /// UCI moves: solver, opponent, solver, ... The last one is the solver's.
  final List<String> moves;
  final int rating;
  final List<String> themes;
  final List<String> patterns;

  Position get position => Position.fromFen(fen);

  bool isSolverMove(int index) => index.isEven;

  /// Whether [m] is right at [index]: the line's move, or any mate on the
  /// final move.
  bool accepts(int index, Move m) {
    if (index < 0 || index >= moves.length) return false;
    if (m.uci == moves[index]) return true;
    if (index == moves.length - 1) {
      var p = position;
      for (var i = 0; i < index; i++) {
        p = p.play(Move.parseUci(moves[i]));
      }
      return p.isLegal(m) && p.play(m).isCheckmate;
    }
    return false;
  }

  factory Puzzle.fromJson(Map<String, dynamic> j) => Puzzle(
        id: j['id'] as String,
        fen: j['fen'] as String,
        moves: (j['moves'] as List).cast<String>(),
        rating: (j['rating'] as num).toInt(),
        themes: ((j['themes'] as List?) ?? const []).cast<String>(),
        patterns: ((j['patterns'] as List?) ?? const []).cast<String>(),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'fen': fen,
        'moves': moves,
        'rating': rating,
        'themes': themes,
        'patterns': patterns,
      };
}

class PuzzleBank {
  PuzzleBank._(this._all);

  final List<Puzzle> _all;

  static Future<PuzzleBank> load(AssetBundle bundle) async {
    final index = jsonDecode(
        await bundle.loadString('assets/puzzles/index.json')) as Map;
    final all = <Puzzle>[];
    for (final pack in (index['packs'] as List? ?? const [])) {
      final file = (pack as Map)['file'] as String;
      final path = file.startsWith('assets/') ? file : 'assets/puzzles/$file';
      final data = jsonDecode(await bundle.loadString(path)) as Map;
      for (final p in (data['puzzles'] as List? ?? const [])) {
        all.add(Puzzle.fromJson(Map<String, dynamic>.from(p as Map)));
      }
    }
    return PuzzleBank._(all);
  }

  List<Puzzle> byPattern(String pattern) =>
      _all.where((p) => p.patterns.contains(pattern)).toList();

  List<Puzzle> inRange(int lo, int hi) =>
      _all.where((p) => p.rating >= lo && p.rating <= hi).toList();

  Puzzle? pick({
    required int rating,
    String? pattern,
    Set<String> exclude = const {},
    Random? random,
  }) {
    final rnd = random ?? Random();
    final pool = (pattern == null ? _all : byPattern(pattern))
        .where((p) => !exclude.contains(p.id))
        .toList();
    if (pool.isEmpty) return null;
    for (var width = 100; width <= 3200; width *= 2) {
      final near =
          pool.where((p) => (p.rating - rating).abs() <= width).toList();
      if (near.isNotEmpty) return near[rnd.nextInt(near.length)];
    }
    return pool[rnd.nextInt(pool.length)];
  }
}
