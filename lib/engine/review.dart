// Post-game review: finds the two to four moments a beginner should look
// at (one good moment when there is one, the biggest mistakes, and chances
// the learner missed after an opponent's slip) and explains each in one
// plain sentence.

import 'dart:async';
import 'dart:math' as math;

import '../chess/position.dart';
import 'motifs.dart';
import 'search.dart';

enum MomentKind { good, missed, mistake }

/// Lichess's conversion from centipawns to a win chance (0..100).
double winPercent(int cp) {
  final c = cp.clamp(-1000, 1000);
  return 50 + 50 * (2 / (1 + math.exp(-0.00368208 * c)) - 1);
}

int _clipScore(int s) {
  if (isMateScore(s)) return s > 0 ? 10000 : -10000;
  return s.clamp(-5000, 5000);
}

double _win(int s) => isMateScore(s) ? (s > 0 ? 100.0 : 0.0) : winPercent(s);

class ReviewMoment {
  const ReviewMoment({
    required this.ply,
    required this.moveNumber,
    required this.kind,
    required this.fenBefore,
    required this.played,
    required this.playedSan,
    required this.motif,
    required this.message,
    required this.winBefore,
    required this.winAfter,
    this.better,
    this.betterSan,
    this.acceptedMoves = const [],
    this.squares = const [],
    this.arrows = const [],
  });

  /// Index into the game's move list (0 = first move of the game).
  final int ply;

  /// Full-move number, as shown in move lists.
  final int moveNumber;
  final MomentKind kind;

  /// Position before the learner's move.
  final String fenBefore;
  final Move played;
  final String playedSan;

  /// The engine's preferred move (null for good moments).
  final Move? better;
  final String? betterSan;
  final Motif motif;

  /// One plain sentence.
  final String message;

  /// Learner's win chance (0..100) with the best move and after the move
  /// actually played.
  final double winBefore;
  final double winAfter;

  /// For missed/mistake moments: moves that are close enough to the best
  /// (within a few percent of win chance) to count as "found it" when the
  /// learner retries. Never contains [played].
  final List<Move> acceptedMoves;

  final List<int> squares;
  final List<BoardArrow> arrows;

  @override
  String toString() =>
      'Moment(ply $ply, ${kind.name}, ${motif.tag}, $playedSan'
      '${betterSan == null ? '' : ' -> $betterSan'}: $message)';
}

/// Reviews a game. Synchronous; see [reviewGameAsync] for UI use.
List<ReviewMoment> reviewGame({
  required String startFen,
  required List<Move> moves,
  required Side learner,
  int maxMoments = 3,
  int depth = 3,
  int nodeLimit = 25000,
}) {
  final r = _Reviewer(startFen, moves, learner, maxMoments, depth, nodeLimit);
  for (var i = 0; i < r.positions.length; i++) {
    r.evaluateAt(i);
  }
  return r.build();
}

/// Same as [reviewGame] but yields to the event loop between positions.
Future<List<ReviewMoment>> reviewGameAsync({
  required String startFen,
  required List<Move> moves,
  required Side learner,
  int maxMoments = 3,
  int depth = 3,
  int nodeLimit = 25000,
}) async {
  final r = _Reviewer(startFen, moves, learner, maxMoments, depth, nodeLimit);
  for (var i = 0; i < r.positions.length; i++) {
    r.evaluateAt(i);
    await Future<void>.delayed(Duration.zero);
  }
  return r.build();
}

class _Candidate {
  _Candidate(this.ply, this.kind, this.importance);
  final int ply;
  final MomentKind kind;
  final double importance;
}

class _Reviewer {
  _Reviewer(
    String startFen,
    List<Move> moves,
    this.learner,
    this.maxMoments,
    this.depth,
    this.nodeLimit,
  ) {
    positions.add(Position.fromFen(startFen));
    for (final m in moves) {
      final p = positions.last;
      if (!p.isLegal(m)) break;
      this.moves.add(m);
      positions.add(p.play(m));
    }
    results = List.filled(positions.length, null);
  }

  final Side learner;
  final int maxMoments;
  final int depth;
  final int nodeLimit;
  final List<Position> positions = [];
  final List<Move> moves = [];
  late final List<SearchResult?> results;
  final Searcher _searcher = Searcher();

  void evaluateAt(int i) {
    if (results[i] != null) return;
    results[i] = _searcher.search(
      positions[i],
      maxDepth: depth,
      nodeLimit: nodeLimit,
      history: positions.sublist(0, i),
    );
  }

  /// Score of position [i] from the learner's point of view.
  int e(int i) {
    final p = positions[i];
    int s;
    if (p.isCheckmate) {
      s = -mateValue;
    } else if (p.isStalemate || p.hasInsufficientMaterial) {
      s = 0;
    } else {
      evaluateAt(i);
      s = results[i]!.score;
    }
    return p.turn == learner ? s : -s;
  }

  List<ReviewMoment> build() {
    final bad = <_Candidate>[];
    final good = <_Candidate>[];
    for (var i = 0; i < moves.length; i++) {
      if (positions[i].turn != learner) continue;
      final m = moves[i];
      final before = positions[i];
      final after = positions[i + 1];
      var best = e(i);
      final played = e(i + 1);
      if (played > best) best = played;
      final wb = _win(best), wp = _win(played);
      final drop = wb - wp;
      final prev = i >= 1 ? e(i - 1) : e(i);
      final wprev = _win(prev);
      final cpLoss = _clipScore(best) - _clipScore(played);

      if (after.isCheckmate) {
        good.add(_Candidate(i, MomentKind.good, 100));
        continue;
      }
      final hadMate = isMateScore(best) && best > 0;
      final hadMateInOne = hadMate && mateInMoves(best) == 1;
      final playedMate = isMateScore(played) && played > 0;
      if ((drop >= 12 && cpLoss >= 120) || (hadMateInOne && !playedMate)) {
        final decided = (wb >= 97 && wp >= 90) || wb <= 5;
        if (decided && !hadMateInOne) continue;
        // "Missed": the learner did not make things worse than they were
        // before the opponent's move; they only failed to take a chance.
        final missed = hadMate || wp >= wprev - 8;
        final importance = decided ? 4.0 : math.max(drop, 8.0);
        bad.add(
          _Candidate(
            i,
            missed ? MomentKind.missed : MomentKind.mistake,
            importance,
          ),
        );
        continue;
      }
      if (drop <= 4 && cpLoss < 60) {
        final gain = wp - wprev;
        var notable = gain >= 8;
        final captured = before.capturedBy(m);
        if (captured != null &&
            captured.type != PieceType.pawn &&
            staticExchange(before, m) >= 200) {
          notable = true;
        }
        if (!notable && forkFrom(after, m.to) != null && gain >= 0) {
          notable = true;
        }
        if (notable && wprev < 97) {
          good.add(_Candidate(i, MomentKind.good, math.max(gain, 1)));
        }
      }
    }

    bad.sort((a, b) => b.importance.compareTo(a.importance));
    good.sort((a, b) => b.importance.compareTo(a.importance));
    final chosen = <_Candidate>[];
    if (good.isNotEmpty) chosen.add(good.first);
    for (final c in bad) {
      if (chosen.length >= maxMoments) break;
      chosen.add(c);
    }
    for (final c in good.skip(1)) {
      if (chosen.length >= maxMoments) break;
      chosen.add(c);
    }
    chosen.sort((a, b) => a.ply.compareTo(b.ply));
    return [for (final c in chosen) _moment(c)];
  }

  ReviewMoment _moment(_Candidate c) {
    final i = c.ply;
    final before = positions[i];
    final m = moves[i];
    final res = results[i];
    var best = e(i);
    final played = e(i + 1);
    if (played > best) best = played;
    final base = _Explained(Motif.other, '', const [], const []);
    _Explained ex;
    Move? better;
    var accepted = <Move>[];
    switch (c.kind) {
      case MomentKind.good:
        ex = _explainGood(i);
      case MomentKind.missed:
        better = res?.bestMove;
        ex = better == null ? base : _explainMissed(i, better);
        accepted = _accepted(i, m);
      case MomentKind.mistake:
        better = res?.bestMove;
        ex = _explainMistake(i, better);
        accepted = _accepted(i, m);
    }
    if (better != null && !accepted.contains(better) && better != m) {
      accepted.insert(0, better);
    }
    return ReviewMoment(
      ply: i,
      moveNumber: before.fullmoveNumber,
      kind: c.kind,
      fenBefore: before.fen,
      played: m,
      playedSan: before.san(m),
      better: c.kind == MomentKind.good ? null : better,
      betterSan: c.kind == MomentKind.good || better == null
          ? null
          : before.san(better),
      motif: ex.motif,
      message: ex.message,
      winBefore: _win(best),
      winAfter: _win(played),
      acceptedMoves: c.kind == MomentKind.good ? const [] : accepted,
      squares: ex.squares,
      arrows: ex.arrows,
    );
  }

  List<Move> _accepted(int i, Move played) {
    final r = _searcher.search(
      positions[i],
      maxDepth: depth,
      nodeLimit: nodeLimit * 2,
      exactRootScores: true,
      history: positions.sublist(0, i),
    );
    if (r.rootMoves.isEmpty) return [];
    final top = _win(r.rootMoves.first.score);
    final out = <Move>[];
    for (final rm in r.rootMoves) {
      if (rm.move == played) continue;
      if (_win(rm.score) >= top - 5 &&
          _clipScore(r.rootMoves.first.score) - _clipScore(rm.score) <= 80) {
        out.add(rm.move);
      }
    }
    return out;
  }

  String get _oppName => learner.opposite.name;

  _Explained _explainMistake(int i, Move? better) {
    final before = positions[i];
    final after = positions[i + 1];
    final m = moves[i];
    final r1 = results[i + 1];
    final reply = r1?.bestMove;
    final actualNext = i + 1 < moves.length ? moves[i + 1] : null;
    final betterSan = better == null ? null : before.san(better);
    final opp = r1?.score ?? 0;

    // Allowed a mate.
    if (reply != null && isMateScore(opp) && opp > 0) {
      if (mateInMoves(opp) == 1) {
        final who = describe(after, reply.from, learner: learner);
        if (isBackRankMate(after, reply)) {
          return _Explained(
            Motif.backRank,
            pickVariant([
              'Your king was stuck on the back rank, so $who could '
                  'checkmate on ${squareName(reply.to)}.',
              'Your own pawns boxed your king in: $who could give '
                  'checkmate on ${squareName(reply.to)}.',
            ], i),
            [reply.from, reply.to],
            [BoardArrow(reply.from, reply.to)],
          );
        }
        return _Explained(
          Motif.mate,
          pickVariant([
            'This let $who give checkmate on ${squareName(reply.to)}.',
            'After this, $who could checkmate on ${squareName(reply.to)}.',
          ], i),
          [reply.from, reply.to],
          [BoardArrow(reply.from, reply.to)],
        );
      }
      return _Explained(
        Motif.mate,
        'This allowed a forced checkmate, starting with '
        '${after.san(reply)}.',
        [reply.from, reply.to],
        [BoardArrow(reply.from, reply.to)],
      );
    }

    // Left a piece hanging.
    final captured = before.capturedBy(m);
    final gained = captured == null ? 0 : pieceValue(captured.type);
    final hanging = hangingPieces(
      after,
      learner,
    ).where((h) => h.loss - (h.square == m.to ? gained : 0) >= 150).toList();
    if (hanging.isNotEmpty) {
      var h = hanging.first;
      for (final x in hanging) {
        if (reply != null && reply.to == x.square) {
          h = x;
          break;
        }
      }
      final took = actualNext != null && actualNext.to == h.square;
      final piece = h.piece.type.label;
      final at = squareName(h.square);
      final attacker = h.attackerPiece.type.label;
      final attackerAt = squareName(h.attacker);
      String msg;
      if (!h.defended) {
        msg = took
            ? pickVariant([
                'Your $piece on $at had no defender, so the $attacker took it.',
                'Nothing protected your $piece on $at, and the $attacker on '
                    '$attackerAt took it.',
              ], i)
            : pickVariant([
                'Your $piece on $at had no defender, so the $attacker on '
                    '$attackerAt could take it.',
                'Nothing protected your $piece on $at: the $attacker on '
                    '$attackerAt could take it for free.',
              ], i);
      } else if (pieceValue(h.attackerPiece.type) <
          pieceValue(h.piece.type) - 50) {
        msg = took
            ? 'Your $piece on $at could be taken by the $attacker on '
                  '$attackerAt, and it was.'
            : pickVariant([
                'Your $piece on $at could be taken by the $attacker on '
                    '$attackerAt.',
                'The $attacker on $attackerAt could take your $piece on $at, '
                    'a bad trade for you.',
              ], i);
      } else {
        msg =
            'Your $piece on $at was attacked more times than it was '
            'defended, so it could be won.';
      }
      return _Explained(
        Motif.hangingPiece,
        msg,
        [h.square, h.attacker],
        [BoardArrow(h.attacker, h.square)],
      );
    }

    if (reply != null) {
      final afterReply = after.play(reply);
      final fork = forkFrom(afterReply, reply.to);
      if (fork != null) {
        final names = [
          for (final t in fork.targets.take(3))
            'your ${afterReply.board[t]!.type.label}',
        ];
        return _Explained(
          Motif.fork,
          pickVariant([
            'This let the ${fork.piece.type.label} jump to '
                '${squareName(reply.to)} and attack ${joinAnd(names)} at '
                'the same time.',
            'After this, the ${fork.piece.type.label} could go to '
                '${squareName(reply.to)} and hit ${joinAnd(names)} at once.',
          ], i),
          [reply.to, ...fork.targets],
          [
            BoardArrow(reply.from, reply.to),
            for (final t in fork.targets) BoardArrow(reply.to, t),
          ],
        );
      }
      final lines = lineTacticsFrom(afterReply, reply.to);
      if (lines.isNotEmpty) {
        final l = lines.first;
        final front = afterReply.board[l.front]!.type.label;
        final back = afterReply.board[l.back]!.type.label;
        final who = afterReply.board[l.attacker]!.type.label;
        final msg = l.motif == Motif.pin
            ? 'This let the $who pin your $front to your $back.'
            : 'This let the $who skewer your $front and win the $back '
                  'behind it.';
        return _Explained(
          l.motif,
          msg,
          [l.attacker, l.front, l.back],
          [BoardArrow(reply.from, reply.to), BoardArrow(l.attacker, l.back)],
        );
      }
    }

    if (better != null) {
      final alt = _explainMissed(i, better);
      if (alt.motif != Motif.other) return alt;
    }
    final msg = betterSan == null
        ? 'This move made your position worse.'
        : pickVariant([
            'There was a stronger move here: $betterSan.',
            '$betterSan was a safer choice here.',
          ], i);
    return _Explained(
      Motif.other,
      msg,
      [if (better != null) better.to],
      [if (better != null) BoardArrow(better.from, better.to)],
    );
  }

  _Explained _explainMissed(int i, Move bm) {
    final before = positions[i];
    final r = results[i]!;
    final san = before.san(bm);
    final pieceName = before.board[bm.from]!.type.label;
    final arrow = [BoardArrow(bm.from, bm.to)];
    if (r.isMate && r.score > 0) {
      if (r.mateIn == 1) {
        return _Explained(
          Motif.missedMate,
          pickVariant([
            'You had checkmate here: $pieceName to ${squareName(bm.to)}.',
            'Checkmate was one move away: $san.',
          ], i),
          [bm.from, bm.to],
          arrow,
        );
      }
      return _Explained(
        Motif.missedMate,
        'You had a forced checkmate here, starting with $san.',
        [bm.from, bm.to],
        arrow,
      );
    }
    final opp = learner.opposite;
    for (final h in hangingPieces(before, opp, minLoss: 150)) {
      if (h.square != bm.to) continue;
      final target = h.piece.type.label;
      final at = squareName(h.square);
      final msg = !h.defended
          ? pickVariant([
              '$_oppName left the $target on $at with no defender: your '
                  '$pieceName could take it for free.',
              'The $target on $at was free. Your $pieceName on '
                  '${squareName(bm.from)} could take it.',
            ], i)
          : 'Your $pieceName on ${squareName(bm.from)} could win the '
                '$target on $at.';
      return _Explained(Motif.hangingPiece, msg, [h.square, bm.from], arrow);
    }
    final afterBest = before.play(bm);
    final fork = forkFrom(afterBest, bm.to);
    if (fork != null) {
      final names = [
        for (final t in fork.targets.take(3))
          'the ${afterBest.board[t]!.type.label}',
      ];
      return _Explained(
        Motif.fork,
        '${capitalize(pieceName)} to ${squareName(bm.to)} would attack '
        '${joinAnd(names)} at the same time.',
        [bm.to, ...fork.targets],
        [...arrow, for (final t in fork.targets) BoardArrow(bm.to, t)],
      );
    }
    final lines = lineTacticsFrom(afterBest, bm.to);
    if (lines.isNotEmpty) {
      final l = lines.first;
      final front = afterBest.board[l.front]!.type.label;
      final back = afterBest.board[l.back]!.type.label;
      final msg = l.motif == Motif.pin
          ? '${capitalize(pieceName)} to ${squareName(bm.to)} would pin the '
                '$front to the $back.'
          : '${capitalize(pieceName)} to ${squareName(bm.to)} would skewer '
                'the $front and win the $back behind it.';
      return _Explained(l.motif, msg, [l.attacker, l.front, l.back], arrow);
    }
    for (final h in hangingPieces(afterBest, opp, minLoss: 200)) {
      if (h.attacker != bm.to) continue;
      return _Explained(
        Motif.wonMaterial,
        '${capitalize(pieceName)} to ${squareName(bm.to)} would attack the '
        '${h.piece.type.label} on ${squareName(h.square)}.',
        [bm.to, h.square],
        [...arrow, BoardArrow(bm.to, h.square)],
      );
    }
    if (before.isCapture(bm) && staticExchange(before, bm) > 0) {
      return _Explained(Motif.wonMaterial, '$san would have won material.', [
        bm.from,
        bm.to,
      ], arrow);
    }
    return _Explained(Motif.other, '$san was a strong chance here.', [
      bm.from,
      bm.to,
    ], arrow);
  }

  _Explained _explainGood(int i) {
    final before = positions[i];
    final after = positions[i + 1];
    final m = moves[i];
    final piece = after.board[m.to]!.type.label;
    final arrow = [BoardArrow(m.from, m.to)];
    if (after.isCheckmate) {
      return _Explained(
        Motif.mate,
        pickVariant([
          'Checkmate with the $piece on ${squareName(m.to)}. Well played!',
          'Your $piece finished the game on ${squareName(m.to)}: '
              'checkmate!',
        ], i),
        [m.to],
        arrow,
      );
    }
    final fork = forkFrom(after, m.to);
    if (fork != null) {
      final names = [
        for (final t in fork.targets.take(3))
          'the ${after.board[t]!.type.label}',
      ];
      return _Explained(
        Motif.fork,
        pickVariant([
          'Your $piece on ${squareName(m.to)} attacked ${joinAnd(names)} '
              'at once.',
          'Nice fork: your $piece hit ${joinAnd(names)} together.',
        ], i),
        [m.to, ...fork.targets],
        [...arrow, for (final t in fork.targets) BoardArrow(m.to, t)],
      );
    }
    final captured = before.capturedBy(m);
    if (captured != null) {
      final gain = staticExchange(before, m);
      final name = captured.type.label;
      final at = squareName(m.to);
      if (gain >= pieceValue(captured.type) - 20) {
        return _Explained(
          Motif.wonMaterial,
          pickVariant([
            'You took the free $name on $at.',
            'Good eye: the $name on $at had no protection, and you took it.',
          ], i),
          [m.to],
          arrow,
        );
      }
      if (gain > 0) {
        return _Explained(
          Motif.wonMaterial,
          'You won material by taking the $name on $at.',
          [m.to],
          arrow,
        );
      }
      if (gain == 0 || gain.abs() <= 20) {
        return _Explained(
          Motif.other,
          pickVariant([
            'Good trade on $at: swapping pieces kept you on track.',
            'Smart exchange on $at.',
          ], i),
          [m.to],
          arrow,
        );
      }
    }
    // The move attacks a piece that cannot be saved cheaply.
    for (final h in hangingPieces(after, learner.opposite, minLoss: 200)) {
      if (h.attacker != m.to) continue;
      final name = h.piece.type.label;
      return _Explained(
        Motif.wonMaterial,
        pickVariant([
          'Your $piece on ${squareName(m.to)} attacked the $name on '
              '${squareName(h.square)}.',
          'Good idea: your $piece went after the $name on '
              '${squareName(h.square)}.',
        ], i),
        [m.to, h.square],
        [...arrow, BoardArrow(m.to, h.square)],
      );
    }
    final lines = lineTacticsFrom(after, m.to);
    if (lines.isNotEmpty) {
      final l = lines.first;
      final front = after.board[l.front]!.type.label;
      final back = after.board[l.back]!.type.label;
      return _Explained(
        l.motif,
        l.motif == Motif.pin
            ? 'Your $piece pinned the $front to the $back.'
            : 'Your $piece skewered the $front, and the $back behind it '
                  'was next.',
        [l.attacker, l.front, l.back],
        [BoardArrow(l.attacker, l.back)],
      );
    }
    final threatened = hangingPieces(before, learner);
    if (threatened.isNotEmpty && hangingPieces(after, learner).isEmpty) {
      final h = threatened.first;
      return _Explained(
        Motif.other,
        'You saw the danger and kept your ${h.piece.type.label} safe.',
        [m.to],
        arrow,
      );
    }
    return _Explained(
      Motif.other,
      pickVariant([
        'Strong move: you made the most of $_oppName\'s slip.',
        'Good move: you kept the advantage.',
      ], i),
      [m.to],
      arrow,
    );
  }
}

class _Explained {
  const _Explained(this.motif, this.message, this.squares, this.arrows);
  final Motif motif;
  final String message;
  final List<int> squares;
  final List<BoardArrow> arrows;
}
