import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:learn_chess/chess/position.dart';
import 'package:learn_chess/lessons/model.dart';
import 'package:learn_chess/lessons/rules.dart';

/// Validates every lesson file under assets/course/.
void main() {
  final index = jsonDecode(File('assets/course/index.json').readAsStringSync())
      as Map<String, dynamic>;
  final ids = <String>{};

  for (final s in index['stages'] as List) {
    final stage = s as Map<String, dynamic>;
    for (final file in stage['units'] as List) {
      final path = 'assets/course/$file';
      if (!File(path).existsSync()) {
        test(path, () {}, skip: 'not written yet');
        continue;
      }
      group(path, () {
        final unit = Unit.fromJson(
            jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>);

        test('ids are unique and well formed', () {
          expect(ids.add(unit.id), isTrue, reason: 'duplicate unit ${unit.id}');
          expect(unit.lessons, isNotEmpty);
          for (final l in unit.lessons) {
            expect(ids.add(l.id), isTrue, reason: 'duplicate lesson ${l.id}');
            expect(l.id.startsWith('${unit.id}-l'), isTrue, reason: l.id);
            expect(l.goal.length, lessThanOrEqualTo(120), reason: l.id);
            expect(l.exercises.length, inInclusiveRange(3, 12), reason: l.id);
            expect(l.taskCount, greaterThanOrEqualTo(2), reason: l.id);
            if (l.intro != null) {
              expect(l.intro!.length, lessThanOrEqualTo(260), reason: l.id);
            }
            for (final e in l.exercises) {
              expect(ids.add(e.id), isTrue, reason: 'duplicate exercise ${e.id}');
              expect(e.id.startsWith('${l.id}-e'), isTrue, reason: e.id);
            }
          }
        });

        for (final lesson in unit.lessons) {
          for (final e in lesson.exercises) {
            test('${e.id} (${e.type.name})', () => _checkExercise(e));
          }
        }
      });
    }
  }
}

void _checkExercise(Exercise e) {
  expect(e.prompt.length, lessThanOrEqualTo(130), reason: 'prompt too long');
  if (e.explain != null) {
    expect(e.explain!.length, lessThanOrEqualTo(240),
        reason: 'explain too long');
  }
  expect(e.hints.length, lessThanOrEqualTo(3));
  if (e.isTask && e.type != ExerciseType.show) {
    expect(e.pattern, isNotNull, reason: 'task needs a pattern');
    expect(RegExp(r'^[a-z0-9]+(-[a-z0-9]+)*$').hasMatch(e.pattern!), isTrue,
        reason: 'pattern must be kebab-case');
  }

  // Thinking time, blindfold and lineAccept settings.
  expect(toolProblems(e), isEmpty, reason: 'lesson tools');

  // The position the question is about (after any blindfold moves).
  Position? pos;
  if (e.fen != null) {
    pos = Position.fromFen(e.questionFen!);
  }
  if (e.view != null) {
    // Throws if malformed.
    final parts = e.view!.split('-');
    expect(parts.length, 2);
    parseSquare(parts[0]);
    parseSquare(parts[1]);
  }
  for (final h in e.highlights) {
    parseSquare(h.square);
    expect(['good', 'bad', 'focus', 'hint'], contains(h.kind));
  }
  for (final a in e.arrows) {
    parseSquare(a.from);
    parseSquare(a.to);
  }
  for (final w in e.wrong.keys) {
    final m = Move.parseUci(w);
    if (pos != null && e.type == ExerciseType.findMove) {
      expect(pos.isLegal(m), isTrue, reason: 'wrong-move key $w is not legal');
    }
  }
  if (e.helper != null) Position.fromFen(e.helper!.fen);

  switch (e.type) {
    case ExerciseType.show:
      expect(pos, isNotNull, reason: 'show needs a fen');
    case ExerciseType.collect:
      expect(pos, isNotNull);
      expect(e.stars, isNotEmpty);
      final min = collectMinMoves(e);
      expect(min, isNotNull, reason: 'stars cannot all be collected');
      expect(e.par, min, reason: 'par should be the true minimum ($min)');
    case ExerciseType.capture:
      expect(pos, isNotNull);
      expect(pos!.kingSquare(Side.white), isNull, reason: 'no kings in capture');
      expect(pos.kingSquare(Side.black), isNull, reason: 'no kings in capture');
      final min = captureMinMoves(e);
      expect(min, isNotNull, reason: 'cannot capture everything');
      expect(e.par, min, reason: 'par should be the true minimum ($min)');
    case ExerciseType.findMove:
      expect(pos, isNotNull);
      expect(e.solutions.isNotEmpty || e.line.isNotEmpty || e.goal != null,
          isTrue,
          reason: 'needs solutions, line or goal');
      for (final s in e.solutions) {
        final m = Move.parseUci(s);
        expect(pos!.isLegal(m), isTrue, reason: 'solution $s is not legal');
        if (e.goal != null) {
          expect(meetsGoal(pos, m, e.goal!), isTrue,
              reason: 'solution $s does not meet goal ${e.goal}');
        }
      }
      if (e.goal != null && e.line.isEmpty) {
        // With a line, the goal is met by the line's last move (checked below).
        expect(pos!.legalMoves().any((m) => meetsGoal(pos!, m, e.goal!)),
            isTrue,
            reason: 'no move meets goal ${e.goal}');
      }
      if (e.line.isNotEmpty) {
        var p = pos!;
        for (final u in e.line) {
          final m = Move.parseUci(u);
          expect(p.isLegal(m), isTrue, reason: 'line move $u is not legal');
          p = p.play(m);
        }
        expect(e.line.length.isOdd, isTrue,
            reason: 'line must end with a learner move');
        if (e.goal == 'mate') {
          expect(p.isCheckmate, isTrue, reason: 'line does not end in mate');
        }
      }
    case ExerciseType.quiz:
      expect(e.question, isNotNull);
      expect(e.choices.length, inInclusiveRange(2, 4));
      expect(e.answer, isNotNull);
      expect(e.answer!, inInclusiveRange(0, e.choices.length - 1));
    case ExerciseType.tapSquare:
      expect(pos, isNotNull);
      expect(e.squares, isNotEmpty);
      for (final s in e.squares) {
        parseSquare(s);
      }
    case ExerciseType.guessMove:
      expect(guessMoveProblems(e), isEmpty, reason: 'guessMove');
    case ExerciseType.playout:
      expect(pos, isNotNull);
      expect(pos!.kingSquare(Side.white), isNotNull);
      expect(pos.kingSquare(Side.black), isNotNull);
      expect(['mate', 'promote', 'win', 'draw'], contains(e.goal));
      expect(e.maxMoves, isNotNull);
      expect(pos.legalMoves(), isNotEmpty);
  }
}
