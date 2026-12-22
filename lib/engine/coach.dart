// The in-game safety net ("Are you sure?") and short praise.
//
// The coach stays quiet unless a quick search confirms the move really
// costs something (at least [Coach.gateCentipawns] compared with the best
// move), and a rule-based detector can say why in one plain sentence.
// Staying quiet is always better than nagging.

import '../chess/position.dart';
import 'motifs.dart';
import 'search.dart';

enum CoachWarningKind {
  /// After the move the opponent can checkmate at once.
  allowsMate,

  /// The move leaves a piece where it can be won.
  hangsPiece,

  /// A piece was already under attack and still is.
  ignoresThreat,

  /// The learner had checkmate in one and played something else.
  missesMate,

  /// An enemy piece could have been won for free.
  missesFreePiece,
}

class CoachWarning {
  const CoachWarning({
    required this.kind,
    required this.squares,
    required this.message,
    this.arrows = const [],
    this.suggestion,
  });

  final CoachWarningKind kind;

  /// Squares to highlight on the board.
  final List<int> squares;

  /// Arrows to draw (for example from the attacker to the piece at risk).
  final List<BoardArrow> arrows;

  /// One plain, friendly sentence.
  final String message;

  /// A move the UI may reveal on request (the mate, the free capture).
  final Move? suggestion;

  @override
  String toString() => '${kind.name}: $message';
}

class _Analysis {
  _Analysis(this.key, this.bestScore, this.playedScore, this.bestMove);
  final String key;
  final int bestScore; // learner's view
  final int playedScore; // learner's view
  final Move? bestMove;
  int get loss => _clip(bestScore) - _clip(playedScore);
  static int _clip(int s) => s > 5000 ? 5000 : (s < -5000 ? -5000 : s);
}

class Coach {
  Coach({this.depth = 3, this.nodeLimit = 40000});

  /// Search depth used to confirm a warning.
  final int depth;
  final int nodeLimit;

  /// A move must lose at least this much (versus the best move) before the
  /// coach says anything about material.
  static const int gateCentipawns = 150;

  final Searcher _searcher = Searcher(ttBits: 15);
  _Analysis? _cache;

  _Analysis _analyse(Position before, Move m) {
    final key = '${before.fen}|${m.uci}';
    final c = _cache;
    if (c != null && c.key == key) return c;
    final after = before.play(m);
    final r0 = _searcher.search(before, maxDepth: depth, nodeLimit: nodeLimit);
    final r1 = _searcher.search(
      after,
      maxDepth: depth - 1,
      nodeLimit: nodeLimit,
    );
    var played = -r1.score;
    if (after.isCheckmate) played = mateValue;
    if (after.isStalemate) played = 0;
    var best = r0.score;
    if (played > best) best = played; // search noise: never negative loss
    return _cache = _Analysis(key, best, played, r0.bestMove);
  }

  /// Warnings for the learner's proposed move [m] in [before], most
  /// important first. Empty when the move is fine.
  List<CoachWarning> checkMove(Position before, Move m) {
    if (!before.isLegal(m)) return const [];
    final after = before.play(m);
    if (after.isCheckmate) return const [];
    final learner = before.turn;
    final seed = before.fullmoveNumber * 2 + (learner == Side.black ? 1 : 0);
    final warnings = <CoachWarning>[];
    final a = _analyse(before, m);

    // 1. Allows mate in one.
    final oppMates = matesInOne(after);
    final doomed =
        isMateScore(a.bestScore) &&
        a.bestScore < 0 &&
        (mateInMoves(a.bestScore) ?? 0) >= -1;
    if (oppMates.isNotEmpty && !doomed) {
      final mate = _pickMate(after, oppMates);
      final who = describe(after, mate.from, learner: learner);
      final String msg;
      if (isBackRankMate(after, mate)) {
        msg = pickVariant([
          'Careful: your king is stuck on the back rank, and $who can '
              'checkmate you on ${squareName(mate.to)}.',
          'Watch your back rank: $who could go to ${squareName(mate.to)} '
              'and it would be checkmate.',
        ], seed);
      } else {
        msg = pickVariant([
          'Careful: after this move, $who can checkmate you on '
              '${squareName(mate.to)}.',
          'Wait: this lets $who give checkmate on ${squareName(mate.to)}.',
        ], seed);
      }
      warnings.add(
        CoachWarning(
          kind: CoachWarningKind.allowsMate,
          squares: [mate.from, mate.to],
          arrows: [BoardArrow(mate.from, mate.to)],
          message: msg,
        ),
      );
    }

    final myMates = matesInOne(before);
    final confirmed = a.loss >= gateCentipawns;
    if (!confirmed) return warnings;

    // 2. Hangs a piece / 3. ignores a threat.
    final captured = before.capturedBy(m);
    final gained = captured == null ? 0 : pieceValue(captured.type);
    final hangingBefore = hangingPieces(before, learner);
    final hangingAfter = hangingPieces(after, learner);
    for (final h in hangingAfter) {
      if (h.loss - gained < gateCentipawns) continue;
      final wasHanging =
          h.square != m.to &&
          hangingBefore.any((x) => x.square == h.square && x.piece == h.piece);
      final mine = describe(after, h.square, learner: learner);
      final theirs = describe(after, h.attacker, learner: learner);
      if (wasHanging) {
        warnings.add(
          CoachWarning(
            kind: CoachWarningKind.ignoresThreat,
            squares: [h.square, h.attacker],
            arrows: [BoardArrow(h.attacker, h.square)],
            message: pickVariant([
              'Heads up: $mine is still under attack from $theirs.',
              'Your ${h.piece.type.label} on ${squareName(h.square)} is still '
                  'in danger: $theirs can take it.',
            ], seed),
          ),
        );
      } else {
        final String msg;
        if (h.square != m.to &&
            !h.defended &&
            _wasDefended(before, h.square, learner)) {
          msg = pickVariant([
            'Careful: this leaves $mine without a defender, and $theirs '
                'can take it.',
            'Careful: after this, nothing protects $mine, so $theirs can '
                'take it.',
          ], seed);
        } else if (!h.defended) {
          msg = pickVariant([
            'Careful: $mine has no defender, and $theirs can take it.',
            'Careful: $theirs can take $mine, and nothing protects it.',
          ], seed);
        } else if (pieceValue(h.attackerPiece.type) <
            pieceValue(h.piece.type) - 50) {
          msg = pickVariant([
            'Careful: $mine can be taken by $theirs.',
            'Careful: $theirs can take $mine, and that trade is bad for you.',
          ], seed);
        } else {
          msg = pickVariant([
            'Careful: $mine is attacked more times than it is defended.',
            'Careful: $theirs can win $mine, because it has too few '
                'defenders.',
          ], seed);
        }
        warnings.add(
          CoachWarning(
            kind: CoachWarningKind.hangsPiece,
            squares: [h.square, h.attacker],
            arrows: [BoardArrow(h.attacker, h.square)],
            message: msg,
          ),
        );
      }
      break; // one material warning is enough
    }

    // 4. Missed mate in one.
    if (myMates.isNotEmpty && !myMates.contains(m)) {
      final mate = myMates.first;
      warnings.add(
        CoachWarning(
          kind: CoachWarningKind.missesMate,
          squares: [mate.from],
          message: pickVariant([
            'Look again: you have a move that gives checkmate right now.',
            'Wait! There is a checkmate on the board for you. Can you find it?',
          ], seed),
          suggestion: mate,
        ),
      );
    }

    // 5. Missed a free piece.
    if (myMates.isEmpty) {
      final free = hangingPieces(before, learner.opposite, minLoss: 200);
      for (final h in free) {
        if (m.to == h.square) break;
        if (gained >= pieceValue(h.piece.type)) break;
        final grab = Move(
          h.attacker,
          h.square,
          promotion: _promoFor(before, h.attacker, h.square),
        );
        if (!before.isLegal(grab)) continue;
        // Only if grabbing it really was clearly better than what was played.
        final grabScore = _scoreOf(before, grab);
        if (grabScore - a.playedScore < gateCentipawns) continue;
        final target = describe(before, h.square, learner: learner);
        final hunter = describe(before, h.attacker, learner: learner);
        warnings.add(
          CoachWarning(
            kind: CoachWarningKind.missesFreePiece,
            squares: [h.square, h.attacker],
            arrows: [BoardArrow(h.attacker, h.square)],
            message: h.defended
                ? pickVariant([
                    'Look again: $hunter can take $target and win material.',
                    'Tip: $target can be won. ${capitalize(hunter)} is ready to '
                        'take it.',
                  ], seed)
                : pickVariant([
                    'Look again: $target has no defender. Can you take it?',
                    'Tip: $target is free. ${capitalize(hunter)} can take it.',
                  ], seed),
            suggestion: grab,
          ),
        );
        break;
      }
    }

    warnings.sort((x, y) => x.kind.index.compareTo(y.kind.index));
    return warnings;
  }

  /// One short sentence for a clearly good move, or null.
  String? praise(Position before, Move m) {
    if (!before.isLegal(m)) return null;
    final after = before.play(m);
    final learner = before.turn;
    final seed = before.fullmoveNumber * 2 + (learner == Side.black ? 1 : 0);
    if (after.isCheckmate) {
      return pickVariant([
        'Checkmate! Beautifully done.',
        'Checkmate! You found it.',
        'That is checkmate. Well played!',
      ], seed);
    }
    final a = _analyse(before, m);
    if (a.loss > 40) return null;

    final captured = before.capturedBy(m);
    if (captured != null) {
      final gain = staticExchange(before, m);
      if (gain >= 250) {
        final free = gain >= pieceValue(captured.type) - 20;
        final name = captured.type.label;
        return free
            ? pickVariant([
                'Nice: you won the $name for free.',
                'Good eye: that $name had no protection.',
              ], seed)
            : pickVariant([
                'Good trade: you came out ahead.',
                'Nice: that exchange wins material.',
              ], seed);
      }
    }

    final fork = forkFrom(after, m.to);
    if (fork != null && a.playedScore >= 150) {
      final names = [
        for (final t in fork.targets.take(3))
          'the ${after.board[t]!.type.label}',
      ];
      return pickVariant([
        'Nice fork! Your ${fork.piece.type.label} attacks '
            '${joinAnd(names)} at once.',
        'Great: your ${fork.piece.type.label} on ${squareName(m.to)} '
            'hits ${joinAnd(names)} together.',
      ], seed);
    }

    final hangingBefore = hangingPieces(before, learner, minLoss: 200);
    if (hangingBefore.isNotEmpty) {
      final hangingAfter = hangingPieces(after, learner);
      if (hangingAfter.isEmpty) {
        final h = hangingBefore.first;
        if (h.square == m.from) {
          return pickVariant([
            'Good save: your ${h.piece.type.label} is safe on '
                '${squareName(m.to)}.',
            'Well spotted: you moved your ${h.piece.type.label} out of danger.',
          ], seed);
        }
        return pickVariant([
          'Good thinking: your ${h.piece.type.label} on '
              '${squareName(h.square)} is safe now.',
          'Nice defence: nothing of yours is left hanging.',
        ], seed);
      }
    }

    if (before.isCastling(m)) {
      return pickVariant([
        'Good habit: castling tucks your king away safely.',
        'Nice: your king is safer after castling.',
      ], seed);
    }
    return null;
  }

  int _scoreOf(Position before, Move m) {
    final after = before.play(m);
    if (after.isCheckmate) return mateValue;
    final r = _searcher.search(
      after,
      maxDepth: depth - 1,
      nodeLimit: nodeLimit,
    );
    return -r.score;
  }

  static PieceType? _promoFor(Position p, int from, int to) {
    final pc = p.board[from];
    if (pc?.type == PieceType.pawn && (rankOf(to) == 0 || rankOf(to) == 7)) {
      return PieceType.queen;
    }
    return null;
  }

  static bool _wasDefended(Position before, int square, Side owner) {
    final pc = before.board[square];
    if (pc == null || pc.side != owner) return false;
    return before.attackersOf(square, owner).isNotEmpty;
  }

  static Move _pickMate(Position p, List<Move> mates) {
    // Prefer a queen or rook mate (easier to see on the board).
    final sorted = List<Move>.of(mates)
      ..sort(
        (a, b) =>
            pieceValue(p.board[b.from]!.type)
                .compareTo(pieceValue(p.board[a.from]!.type)),
      );
    return sorted.first;
  }
}

final Coach _defaultCoach = Coach();

/// Warnings for the learner's move [m] in [before] (shared default coach).
List<CoachWarning> checkMove(Position before, Move m) =>
    _defaultCoach.checkMove(before, m);

/// Short praise for a clearly good move, or null (shared default coach).
String? praise(Position before, Move m) => _defaultCoach.praise(before, m);
