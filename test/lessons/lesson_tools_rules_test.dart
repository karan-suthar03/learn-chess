// Unit tests for the later-stage lesson tools: guess the move, thinking
// time, blindfold play and lineAccept (model, rules and content checks).
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:learn_chess/chess/position.dart';
import 'package:learn_chess/lessons/model.dart';
import 'package:learn_chess/lessons/rules.dart';

Unit demoUnit() => Unit.fromJson(
    jsonDecode(File('test/fixtures/lesson_tools_demo.json').readAsStringSync())
        as Map<String, dynamic>);

Exercise ex(Map<String, dynamic> j) => Exercise.fromJson({
      'id': 'x-l1-e1',
      'prompt': 'Test.',
      ...j,
    });

const start = 'rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1';

void main() {
  final unit = demoUnit();
  final byId = {for (final e in unit.lessons.single.exercises) e.id: e};
  final guess = byId['tools-l1-e2']!;
  final calc = byId['tools-l1-e3']!;
  final blindMate = byId['tools-l1-e4']!;
  final blindTap = byId['tools-l1-e5']!;
  final blindQuiz = byId['tools-l1-e6']!;

  group('model', () {
    test('parses guessMove fields', () {
      expect(guess.type, ExerciseType.guessMove);
      expect(guess.game, hasLength(16));
      expect(guess.side, 'white');
      expect(guess.guessSide, Side.white);
      expect(guess.notes[4], startsWith('The bishop'));
      expect(guess.notes.keys, containsAll([4, 6, 11]));
      expect(guess.accept[6], ['d2d3', 'e1g1']);
      expect(guess.isTask, isTrue);
      expect(guess.isLong, isTrue);
    });

    test('parses think, blind and lineAccept', () {
      expect(calc.think, 10);
      expect(calc.lineAccept, {0: ['e7e8r']});
      expect(blindMate.blind!.showFor, 4);
      expect(blindMate.blind!.moves, isEmpty);
      expect(blindTap.blind!.showFor, 0);
      expect(blindTap.blind!.moves, hasLength(5));
      expect(blindQuiz.think, 5);
      expect(calc.isLong, isFalse);
    });

    test('accept and lineAccept also take a single string', () {
      final e = ex({
        'type': 'findMove',
        'lineAccept': {'1': 'a1a2'},
        'accept': {'0': 'e2e4'},
      });
      expect(e.lineAccept, {1: ['a1a2']});
      expect(e.accept, {0: ['e2e4']});
    });

    test('questionFen plays the blindfold moves', () {
      expect(blindMate.questionFen, blindMate.fen);
      final p = Position.fromFen(blindTap.questionFen!);
      expect(p.pieceAt(parseSquare('b5'))!.type, PieceType.bishop);
      expect(p.pieceAt(parseSquare('c6'))!.type, PieceType.knight);
      expect(p.turn, Side.black);
    });

    test('missing fields keep their defaults', () {
      final e = ex({'type': 'quiz', 'question': 'Q?', 'choices': ['a', 'b'], 'answer': 0});
      expect(e.think, isNull);
      expect(e.blind, isNull);
      expect(e.game, isEmpty);
      expect(e.notes, isEmpty);
      expect(e.lineAccept, isEmpty);
    });
  });

  group('guess the move rules', () {
    test('learner plies follow the side to move', () {
      expect(isLearnerPly(guess, 0), isTrue);
      expect(isLearnerPly(guess, 1), isFalse);
      expect(learnerPlyCount(guess), 8);
      final black = ex({
        'type': 'guessMove',
        'fen': start,
        'side': 'black',
        'game': ['e2e4', 'e7e5', 'g1f3'],
      });
      expect(isLearnerPly(black, 0), isFalse);
      expect(isLearnerPly(black, 1), isTrue);
      expect(learnerPlyCount(black), 1);
    });

    test('a match is the game move or an accepted one', () {
      expect(isGuessMatch(guess, 0, Move.parseUci('e2e4')), isTrue);
      expect(isGuessMatch(guess, 0, Move.parseUci('d2d4')), isFalse);
      expect(isGuessMatch(guess, 6, Move.parseUci('c2c3')), isTrue);
      expect(isGuessMatch(guess, 6, Move.parseUci('d2d3')), isTrue);
      expect(isGuessMatch(guess, 6, Move.parseUci('e1g1')), isTrue);
      expect(isGuessMatch(guess, 6, Move.parseUci('b1c3')), isFalse);
      expect(isGuessMatch(guess, 99, Move.parseUci('e2e4')), isFalse);
    });

    test('points and stars', () {
      const f = GuessCredit.full, p = GuessCredit.partial, n = GuessCredit.none;
      expect(guessPoints([f, p, n]), 1.5);
      expect(guessStars([f, f, f, f, n]), 3); // 80%
      expect(guessStars([f, f, f, n, n]), 2); // 60%
      expect(guessStars([f, p, n, n]), 1); // 37.5%
      expect(guessStars([p, p]), 2); // 50%
      expect(guessStars(const []), 3);
    });

    test('the engine gives no credit for a blunder', () async {
      // 1. e4 e5: 2. Ba6?? gives a bishop away; the game went 2. Nf3.
      var p = Position.initial();
      p = p.play(Move.parseUci('e2e4')).play(Move.parseUci('e7e5'));
      final gap =
          await guessGap(p, Move.parseUci('f1a6'), Move.parseUci('g1f3'));
      expect(gap, greaterThan(guessCloseMargin));
      expect(
          await judgeGuess(p, Move.parseUci('f1a6'), Move.parseUci('g1f3')),
          GuessCredit.none);
    });

    test('the game move itself is within the margin', () async {
      final p = Position.initial();
      expect(await judgeGuess(p, Move.parseUci('e2e4'), Move.parseUci('e2e4')),
          GuessCredit.partial);
    });
  });

  group('move text', () {
    test('numbered tokens and text', () {
      final p = Position.initial();
      expect(movesAsTokens(p, ['e2e4', 'e7e5', 'g1f3']),
          ['1. e4', 'e5', '2. Nf3']);
      expect(movesAsText(p, blindTap.blind!.moves), '1. e4 e5 2. Nf3 Nc6 3. Bb5');
    });

    test('a line that starts with Black uses an ellipsis', () {
      final p = Position.fromFen(
          'r1bqkbnr/pppp1ppp/2n5/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R b KQkq - 2 2');
      expect(movesAsText(p, ['g8f6', 'f3e5']), '2... Nf6 3. Nxe5');
      expect(numberedSan(p, Move.parseUci('g8f6')), '2... Nf6');
      expect(numberedSan(Position.initial(), Move.parseUci('e2e4')), '1. e4');
    });
  });

  group('lineAccept', () {
    test('accepts the extra move at its step only', () {
      final p = Position.fromFen(calc.fen!);
      expect(isAcceptedMove(calc, p, Move.parseUci('e7e8q')), isTrue);
      expect(isAcceptedMove(calc, p, Move.parseUci('e7e8r')), isTrue);
      expect(isAcceptedMove(calc, p, Move.parseUci('e7e8n')), isFalse);
      expect(isAcceptedMove(calc, p, Move.parseUci('e7e8r'), step: 1), isFalse);
    });

    test('the line still works after the accepted move', () {
      var p = Position.fromFen(calc.fen!);
      p = p.play(Move.parseUci('e7e8r')).play(Move.parseUci('f2f8'));
      expect(isAcceptedMove(calc, p, Move.parseUci('e8f8'), step: 1), isTrue);
      expect(p.play(Move.parseUci('e8f8')).isCheckmate, isTrue);
    });
  });

  group('content checks', () {
    test('the demo lesson passes every check', () {
      for (final e in unit.lessons.single.exercises) {
        expect(toolProblems(e), isEmpty, reason: e.id);
        if (e.type == ExerciseType.guessMove) {
          expect(guessMoveProblems(e), isEmpty, reason: e.id);
        }
      }
    });

    Map<String, dynamic> g(Map<String, dynamic> extra) => {
          'type': 'guessMove',
          'fen': start,
          'side': 'white',
          'game': ['e2e4', 'e7e5', 'g1f3'],
          ...extra,
        };

    test('guessMove problems are found', () {
      expect(guessMoveProblems(ex(g({}))), isEmpty);
      expect(guessMoveProblems(ex(g({'game': ['e2e5']}))),
          contains(contains('not legal')));
      expect(guessMoveProblems(ex(g({'game': ['e2e4', 'e2e4']}))),
          contains(contains('not legal')));
      expect(guessMoveProblems(ex(g({'side': 'red'}))),
          contains(contains('side')));
      expect(guessMoveProblems(ex(g({'notes': {'3': 'Too far.'}}))),
          contains(contains('outside')));
      expect(guessMoveProblems(ex(g({'accept': {'1': ['d7d5']}}))),
          contains(contains('not a white move')));
      expect(guessMoveProblems(ex(g({'accept': {'0': ['e2e5']}}))),
          contains(contains('not legal')));
      expect(guessMoveProblems(ex(g({'side': 'black', 'game': ['e2e4']}))),
          contains(contains('no black moves')));
      expect(guessMoveProblems(ex(g({'game': <String>[]}))),
          contains(contains('no moves')));
      expect(guessMoveProblems(ex(g({'hints': ['A hint?']}))),
          contains(contains('notes, not hints')));
      expect(guessMoveProblems(ex(g({'notes': {'0': 'x' * 161}}))),
          contains(contains('longer')));
    });

    test('think problems are found', () {
      expect(toolProblems(ex({'type': 'tapSquare', 'fen': start, 'think': 5})),
          contains(contains('think works on')));
      expect(toolProblems(ex({'type': 'quiz', 'think': 0})),
          contains(contains('1-120')));
      expect(toolProblems(ex({'type': 'quiz', 'think': 8})), isEmpty);
    });

    test('blind problems are found', () {
      Map<String, dynamic> b(Map<String, dynamic> blind,
              [String type = 'tapSquare']) =>
          {'type': type, 'fen': start, 'blind': blind};
      expect(toolProblems(ex(b({'showFor': 5}))), isEmpty);
      expect(toolProblems(ex(b({'showFor': 0}))),
          contains(contains('needs moves')));
      expect(toolProblems(ex(b({'showFor': 0, 'moves': ['e2e5']}))),
          contains(contains('not legal')));
      expect(toolProblems(ex(b({'showFor': 5}, 'playout'))),
          contains(contains('blind works on')));
      expect(toolProblems(ex({'type': 'quiz', 'blind': {'showFor': 2}})),
          contains(contains('needs a fen')));
    });

    test('lineAccept problems are found', () {
      Map<String, dynamic> l(Map<String, dynamic> accept) => {
            'type': 'findMove',
            'fen': calc.fen,
            'line': calc.line,
            'goal': 'mate',
            'lineAccept': accept,
          };
      expect(toolProblems(ex(l({'0': ['e7e8r']}))), isEmpty);
      // On the last step an extra move must be mate too.
      expect(toolProblems(ex(l({'1': ['e8g6']}))),
          contains(contains('not mate')));
      expect(toolProblems(ex(l({'1': ['h1h2']}))),
          contains(contains('not legal')));
      expect(toolProblems(ex(l({'2': ['e7e8q']}))),
          contains(contains('outside')));
      // After a king move the line's reply f2f8 is still legal but the
      // learner's e8f8 isn't (no piece on e8).
      expect(toolProblems(ex(l({'0': ['a1b1']}))),
          contains(contains('is not legal')));
      expect(
          toolProblems(ex({'type': 'quiz', 'lineAccept': {'0': ['e2e4']}})),
          contains(contains('needs a findMove line')));
    });
  });
}
