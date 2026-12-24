// Compact alpha-beta search: negamax with iterative deepening, principal
// variation search, a transposition table, null-move pruning, a light
// late-move reduction, check extensions and a capture-only quiescence
// search ordered by MVV-LVA with SEE pruning.
//
// Scores are centipawns from the side to move's point of view. Mates are
// reported as +/-(mateValue - plies).

import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import '../chess/position.dart';
import 'board.dart';
import 'eval.dart';

const int mateValue = 100000;
const int _inf = 1000000;
const int maxSearchPly = 64;

bool isMateScore(int s) => s.abs() >= mateValue - 1000;

/// Full moves to mate for a mate score: positive if the side to move mates,
/// negative if it gets mated. Null for ordinary scores.
int? mateInMoves(int s) {
  if (!isMateScore(s)) return null;
  if (s > 0) return (mateValue - s + 1) ~/ 2;
  return -((mateValue + s + 1) ~/ 2);
}

/// Static evaluation of [p] in centipawns from the side to move's view.
int evaluatePosition(Position p) => evaluate(EngineBoard.fromPosition(p));

class RootMoveScore {
  const RootMoveScore(this.move, this.score, {this.exact = true});
  final Move move;

  /// Centipawns from the side to move's view (mates as large values).
  final int score;

  /// False if [score] is only an upper bound (the move failed low in a
  /// normal alpha-beta root search). Always true with exactRootScores.
  final bool exact;

  @override
  String toString() => '$move:$score${exact ? '' : '?'}';
}

class SearchResult {
  const SearchResult({
    required this.bestMove,
    required this.score,
    required this.depth,
    required this.nodes,
    required this.elapsed,
    required this.rootMoves,
    required this.pv,
  });

  /// Null only when the side to move has no legal moves.
  final Move? bestMove;
  final int score;

  /// Deepest fully completed iteration.
  final int depth;
  final int nodes;
  final Duration elapsed;

  /// Every legal root move with its score, best first.
  final List<RootMoveScore> rootMoves;
  final List<Move> pv;

  Map<Move, int> get scores => {for (final r in rootMoves) r.move: r.score};
  bool get isMate => isMateScore(score);
  int? get mateIn => mateInMoves(score);

  int? scoreOf(Move m) {
    for (final r in rootMoves) {
      if (r.move == m) return r.score;
    }
    return null;
  }

  @override
  String toString() =>
      'SearchResult(best: $bestMove, score: $score, depth: $depth, '
      'nodes: $nodes, ${elapsed.inMilliseconds} ms, pv: ${pv.join(' ')})';
}

/// Searches [p] with a fresh [Searcher].
SearchResult search(
  Position p, {
  int maxDepth = 4,
  int nodeLimit = 200000,
  Duration? timeLimit,
  bool exactRootScores = false,
  List<Position>? history,
}) => Searcher().search(
  p,
  maxDepth: maxDepth,
  nodeLimit: nodeLimit,
  timeLimit: timeLimit,
  exactRootScores: exactRootScores,
  history: history,
);

/// Same as [search] but yields to the event loop every few milliseconds, so
/// the UI keeps drawing (on the web everything shares one thread).
Future<SearchResult> searchAsync(
  Position p, {
  int maxDepth = 4,
  int nodeLimit = 200000,
  Duration? timeLimit,
  bool exactRootScores = false,
  List<Position>? history,
}) => Searcher().searchAsync(
  p,
  maxDepth: maxDepth,
  nodeLimit: nodeLimit,
  timeLimit: timeLimit,
  exactRootScores: exactRootScores,
  history: history,
);

class _TT {
  _TT(int bits)
    : mask = (1 << bits) - 1,
      lock = Uint32List(1 << bits),
      move = Int32List(1 << bits),
      score = Int32List(1 << bits),
      depth = Int8List(1 << bits),
      flag = Int8List(1 << bits);
  final int mask;
  final Uint32List lock;
  final Int32List move;
  final Int32List score;
  final Int8List depth;
  final Int8List flag; // 0 empty, 1 exact, 2 lower bound, 3 upper bound
}

const int _ttExact = 1, _ttLower = 2, _ttUpper = 3;

/// A reusable searcher. Keeping one around lets consecutive searches share
/// the transposition table.
class Searcher {
  Searcher({int ttBits = 16}) : _tt = _TT(ttBits);

  final _TT _tt;
  late EngineBoard _b;
  int _nodes = 0;
  int _nodeLimit = 0;
  int _timeLimitMs = -1;
  final Stopwatch _sw = Stopwatch();
  bool _stop = false;
  bool _canStop = false;

  final List<Int32List> _moves = List.generate(
    maxSearchPly + 2,
    (_) => Int32List(256),
  );
  final List<Int32List> _order = List.generate(
    maxSearchPly + 2,
    (_) => Int32List(256),
  );
  final Int32List _killer1 = Int32List(maxSearchPly + 2);
  final Int32List _killer2 = Int32List(maxSearchPly + 2);
  final Int32List _history = Int32List(2 * 64 * 64);

  // Root state.
  List<int> _rootMoves = const [];
  List<int> _rootScores = const [];
  List<bool> _rootExact = const [];
  int _completedDepth = 0;
  int _maxDepth = 4;
  bool _exactRoot = false;

  /// Few pieces on the board: a side that stands badly skips delta pruning
  /// in quiescence, because a capture there can turn a lost-looking
  /// position into a known draw (too little material, a drawn pawn ending)
  /// worth far more than the piece taken.
  bool _fewPieces = false;

  SearchResult search(
    Position p, {
    int maxDepth = 4,
    int nodeLimit = 200000,
    Duration? timeLimit,
    bool exactRootScores = false,
    List<Position>? history,
  }) {
    _start(p, maxDepth, nodeLimit, timeLimit, exactRootScores, history);
    while (_iterate()) {}
    return _result();
  }

  Future<SearchResult> searchAsync(
    Position p, {
    int maxDepth = 4,
    int nodeLimit = 200000,
    Duration? timeLimit,
    bool exactRootScores = false,
    List<Position>? history,
  }) async {
    _start(p, maxDepth, nodeLimit, timeLimit, exactRootScores, history);
    // The stopwatch keeps running while we yield; that is intended, the
    // time limit is wall-clock time.
    _slice
      ..reset()
      ..start();
    while (_canIterate) {
      final scores = List<int>.filled(_rootMoves.length, -_inf);
      final exact = List<bool>.filled(_rootMoves.length, false);
      final ok = await _searchRootAsync(_completedDepth + 1, scores, exact);
      if (!ok || !_finishIteration(scores, exact)) break;
      await _breathe();
    }
    return _result();
  }

  /// How long an async search works before it lets the UI draw.
  static const int _sliceMs = 8;

  /// Subtrees shallower than this are quick enough to search in one go.
  static const int _asyncDepth = 3;

  final Stopwatch _slice = Stopwatch();

  Future<void> _breathe() async {
    if (_slice.elapsedMilliseconds < _sliceMs) return;
    await Future<void>.delayed(Duration.zero);
    _slice.reset();
  }

  /// Quiescence-only score of [p] (captures resolved, no quiet moves), from
  /// the side to move's point of view.
  int quiesce(Position p) {
    _b = EngineBoard.fromPosition(p);
    _nodes = 0;
    _stop = false;
    _canStop = false;
    _fewPieces = p.board.where((x) => x != null).length <= 7;
    return _quiesce(-_inf, _inf, 0);
  }

  void _start(
    Position p,
    int maxDepth,
    int nodeLimit,
    Duration? timeLimit,
    bool exact,
    List<Position>? history,
  ) {
    _b = EngineBoard.fromPosition(p);
    if (history != null) {
      for (final h in history) {
        _b.addHistoryHash(EngineBoard.hashOf(h));
      }
    }
    _nodes = 0;
    _nodeLimit = nodeLimit;
    _timeLimitMs = timeLimit?.inMilliseconds ?? -1;
    _sw
      ..reset()
      ..start();
    _stop = false;
    _canStop = false;
    _maxDepth = math.max(1, math.min(maxDepth, maxSearchPly - 4));
    _exactRoot = exact;
    _fewPieces = p.board.where((x) => x != null).length <= 7;
    _completedDepth = 0;
    _killer1.fillRange(0, _killer1.length, 0);
    _killer2.fillRange(0, _killer2.length, 0);
    for (var i = 0; i < _history.length; i++) {
      _history[i] >>= 2;
    }
    _rootMoves = _b.legalMoves();
    // Initial order: captures by MVV-LVA, then the rest.
    _rootMoves.sort((a, b) => _quickOrder(b) - _quickOrder(a));
    _rootScores = List.filled(_rootMoves.length, 0);
    _rootExact = List.filled(_rootMoves.length, false);
  }

  int _quickOrder(int m) {
    final victim = _b.sq[moveTo(m)].abs();
    final attacker = _b.sq[moveFrom(m)].abs();
    var s = 0;
    if (victim != 0) s += 100 + victim * 10 - attacker;
    if (movePromo(m) == kQueen) s += 90;
    return s;
  }

  /// Runs one more iteration. Returns true if another one is useful.
  bool _iterate() {
    if (!_canIterate) return false;
    final scores = List<int>.filled(_rootMoves.length, -_inf);
    final exact = List<bool>.filled(_rootMoves.length, false);
    if (!_searchRoot(_completedDepth + 1, scores, exact)) return false;
    return _finishIteration(scores, exact);
  }

  bool get _canIterate =>
      _rootMoves.isNotEmpty && _completedDepth + 1 <= _maxDepth;

  /// Takes over a completed iteration's scores. Returns true if another
  /// iteration is useful.
  bool _finishIteration(List<int> scores, List<bool> exact) {
    final depth = _completedDepth + 1;
    // Sort root moves by score (stable: keeps previous order for ties).
    final idx = List<int>.generate(_rootMoves.length, (i) => i);
    idx.sort((a, b) {
      final c = scores[b].compareTo(scores[a]);
      return c != 0 ? c : a.compareTo(b);
    });
    _rootMoves = [for (final i in idx) _rootMoves[i]];
    _rootScores = [for (final i in idx) scores[i]];
    _rootExact = [for (final i in idx) exact[i]];
    _completedDepth = depth;
    _canStop = true;
    if (_stop) return false;
    final best = _rootScores[0];
    if (isMateScore(best) && mateValue - best.abs() <= depth) {
      // A forced mate (for or against us) has been fully resolved.
      if (!_exactRoot || best < 0) return false;
    }
    if (_rootMoves.length == 1 && depth >= 2 && !_exactRoot) return false;
    return true;
  }

  bool _searchRoot(int depth, List<int> scores, List<bool> exact) {
    var alpha = -_inf;
    const beta = _inf;
    var bestMove = 0;
    for (var i = 0; i < _rootMoves.length; i++) {
      final m = _rootMoves[i];
      _b.make(m);
      int s;
      if (_exactRoot || i == 0) {
        s = -_negamax(depth - 1, -_inf, _inf, 1, true);
        exact[i] = true;
      } else {
        s = -_negamax(depth - 1, -alpha - 1, -alpha, 1, true);
        if (s > alpha && !_stop) {
          s = -_negamax(depth - 1, -beta, -alpha, 1, true);
          exact[i] = true;
        }
      }
      _b.unmake();
      if (_stop && _canStop) return false;
      scores[i] = s;
      if (s > alpha) {
        alpha = s;
        bestMove = m;
      }
    }
    _storeTT(depth, alpha, _ttExact, bestMove, 0);
    return true;
  }

  /// [_searchRoot], pausing for the UI. Keep the two in step.
  Future<bool> _searchRootAsync(
    int depth,
    List<int> scores,
    List<bool> exact,
  ) async {
    var alpha = -_inf;
    const beta = _inf;
    var bestMove = 0;
    for (var i = 0; i < _rootMoves.length; i++) {
      final m = _rootMoves[i];
      _b.make(m);
      int s;
      if (_exactRoot || i == 0) {
        s = -await _negamaxAsync(depth - 1, -_inf, _inf, 1, true);
        exact[i] = true;
      } else {
        s = -await _negamaxAsync(depth - 1, -alpha - 1, -alpha, 1, true);
        if (s > alpha && !_stop) {
          s = -await _negamaxAsync(depth - 1, -beta, -alpha, 1, true);
          exact[i] = true;
        }
      }
      _b.unmake();
      await _breathe();
      if (_stop && _canStop) return false;
      scores[i] = s;
      if (s > alpha) {
        alpha = s;
        bestMove = m;
      }
    }
    _storeTT(depth, alpha, _ttExact, bestMove, 0);
    return true;
  }

  void _checkLimits() {
    if (!_canStop) return;
    if (_nodes >= _nodeLimit) {
      _stop = true;
    } else if (_timeLimitMs >= 0 && _sw.elapsedMilliseconds >= _timeLimitMs) {
      _stop = true;
    }
  }

  /// Fills this ply's move list with ordering scores; returns the count.
  int _generateOrdered(int ply, int ttMove) {
    final b = _b;
    final moves = _moves[ply];
    final order = _order[ply];
    final n = b.generate(moves);
    final sideIdx = b.side * 4096;
    for (var i = 0; i < n; i++) {
      final m = moves[i];
      int o;
      if (m == ttMove) {
        o = 2000000;
      } else {
        final victim = b.sq[moveTo(m)].abs();
        final flag = moveFlag(m);
        if (victim != 0 || flag == flagEnPassant) {
          final attacker = b.sq[moveFrom(m)].abs();
          final v = victim == 0 ? kPawn : victim;
          o = 1000000 + v * 16 - attacker;
          if (attacker > v && attacker != kKing && b.see(m) < 0) {
            o = -100000 + v * 16 - attacker;
          }
        } else if (movePromo(m) == kQueen) {
          o = 900000;
        } else if (m == _killer1[ply]) {
          o = 800000;
        } else if (m == _killer2[ply]) {
          o = 790000;
        } else {
          o = _history[sideIdx + (m & 4095)];
          if (o > 700000) o = 700000;
        }
      }
      order[i] = o;
    }
    return n;
  }

  /// Selection sort step: swaps the best move left into place [i].
  int _pickMove(int ply, int i, int n) {
    final moves = _moves[ply];
    final order = _order[ply];
    var bi = i;
    for (var j = i + 1; j < n; j++) {
      if (order[j] > order[bi]) bi = j;
    }
    final m = moves[bi];
    moves[bi] = moves[i];
    moves[i] = m;
    final om = order[bi];
    order[bi] = order[i];
    order[i] = om;
    return m;
  }

  int _negamax(int depth, int alpha, int beta, int ply, bool allowNull) {
    _nodes++;
    if ((_nodes & 1023) == 0) _checkLimits();
    if (_stop && _canStop) return 0;

    final b = _b;
    if (b.halfmove >= 100 || b.isRepetition()) return 0;

    // Mate distance pruning.
    final matedHere = -mateValue + ply;
    if (alpha < matedHere) alpha = matedHere;
    if (beta > mateValue - ply - 1) beta = mateValue - ply - 1;
    if (alpha >= beta) return alpha;

    final inCheck = b.inCheck();
    if (inCheck) depth++;
    if (depth <= 0) return _quiesce(alpha, beta, ply);
    if (ply >= maxSearchPly) return evaluate(b);

    final pvNode = beta - alpha > 1;
    final ttIdx = b.hash1 & _tt.mask;
    var ttMove = 0;
    if (_tt.flag[ttIdx] != 0 && _tt.lock[ttIdx] == b.hash2) {
      ttMove = _tt.move[ttIdx];
      if (!pvNode && _tt.depth[ttIdx] >= depth) {
        final s = _fromTT(_tt.score[ttIdx], ply);
        final f = _tt.flag[ttIdx];
        if (f == _ttExact) return s;
        if (f == _ttLower && s >= beta) return s;
        if (f == _ttUpper && s <= alpha) return s;
      }
    }

    // Null-move pruning (not in pawn endings, where zugzwang is common).
    if (allowNull &&
        !pvNode &&
        !inCheck &&
        depth >= 3 &&
        b.hasPieces(b.side) &&
        evaluate(b) >= beta) {
      b.makeNull();
      final s = -_negamax(depth - 3, -beta, -beta + 1, ply + 1, false);
      b.unmakeNull();
      if (_stop && _canStop) return 0;
      if (s >= beta) return isMateScore(s) ? beta : s;
    }

    final n = _generateOrdered(ply, ttMove);

    final origAlpha = alpha;
    var best = -_inf;
    var bestMove = 0;
    var legal = 0;
    for (var i = 0; i < n; i++) {
      final m = _pickMove(ply, i, n);
      final isCapture = b.sq[moveTo(m)] != 0 || moveFlag(m) == flagEnPassant;
      if (!b.make(m)) continue;
      legal++;
      final quiet = !isCapture && movePromo(m) == 0;
      int s;
      if (legal == 1) {
        s = -_negamax(depth - 1, -beta, -alpha, ply + 1, true);
      } else {
        var red = 0;
        if (depth >= 3 && legal > 4 && quiet && !inCheck && !b.inCheck()) {
          red = 1;
        }
        s = -_negamax(depth - 1 - red, -alpha - 1, -alpha, ply + 1, true);
        if (s > alpha && red > 0) {
          s = -_negamax(depth - 1, -alpha - 1, -alpha, ply + 1, true);
        }
        if (s > alpha && s < beta) {
          s = -_negamax(depth - 1, -beta, -alpha, ply + 1, true);
        }
      }
      b.unmake();
      if (_stop && _canStop) return 0;
      if (s > best) {
        best = s;
        bestMove = m;
        if (s > alpha) {
          alpha = s;
          if (s >= beta) {
            if (quiet) {
              if (_killer1[ply] != m) {
                _killer2[ply] = _killer1[ply];
                _killer1[ply] = m;
              }
              _history[b.side * 4096 + (m & 4095)] += depth * depth;
            }
            break;
          }
        }
      }
    }

    if (legal == 0) return inCheck ? -mateValue + ply : 0;

    final flag = best >= beta
        ? _ttLower
        : (best > origAlpha ? _ttExact : _ttUpper);
    _storeTT(depth, best, flag, bestMove, ply);
    return best;
  }

  /// [_negamax], pausing for the UI between subtrees. It visits the same
  /// nodes in the same order, so results match; keep the two in step.
  Future<int> _negamaxAsync(
    int depth,
    int alpha,
    int beta,
    int ply,
    bool allowNull,
  ) async {
    if (depth < _asyncDepth) {
      final s = _negamax(depth, alpha, beta, ply, allowNull);
      await _breathe();
      return s;
    }
    _nodes++;
    if ((_nodes & 1023) == 0) _checkLimits();
    if (_stop && _canStop) return 0;

    final b = _b;
    if (b.halfmove >= 100 || b.isRepetition()) return 0;

    // Mate distance pruning.
    final matedHere = -mateValue + ply;
    if (alpha < matedHere) alpha = matedHere;
    if (beta > mateValue - ply - 1) beta = mateValue - ply - 1;
    if (alpha >= beta) return alpha;

    final inCheck = b.inCheck();
    if (inCheck) depth++;
    if (depth <= 0) return _quiesce(alpha, beta, ply);
    if (ply >= maxSearchPly) return evaluate(b);

    final pvNode = beta - alpha > 1;
    final ttIdx = b.hash1 & _tt.mask;
    var ttMove = 0;
    if (_tt.flag[ttIdx] != 0 && _tt.lock[ttIdx] == b.hash2) {
      ttMove = _tt.move[ttIdx];
      if (!pvNode && _tt.depth[ttIdx] >= depth) {
        final s = _fromTT(_tt.score[ttIdx], ply);
        final f = _tt.flag[ttIdx];
        if (f == _ttExact) return s;
        if (f == _ttLower && s >= beta) return s;
        if (f == _ttUpper && s <= alpha) return s;
      }
    }

    // Null-move pruning (not in pawn endings, where zugzwang is common).
    if (allowNull &&
        !pvNode &&
        !inCheck &&
        depth >= 3 &&
        b.hasPieces(b.side) &&
        evaluate(b) >= beta) {
      b.makeNull();
      final s = -await _negamaxAsync(depth - 3, -beta, -beta + 1, ply + 1, false);
      b.unmakeNull();
      if (_stop && _canStop) return 0;
      if (s >= beta) return isMateScore(s) ? beta : s;
    }

    final n = _generateOrdered(ply, ttMove);

    final origAlpha = alpha;
    var best = -_inf;
    var bestMove = 0;
    var legal = 0;
    for (var i = 0; i < n; i++) {
      final m = _pickMove(ply, i, n);
      final isCapture = b.sq[moveTo(m)] != 0 || moveFlag(m) == flagEnPassant;
      if (!b.make(m)) continue;
      legal++;
      final quiet = !isCapture && movePromo(m) == 0;
      int s;
      if (legal == 1) {
        s = -await _negamaxAsync(depth - 1, -beta, -alpha, ply + 1, true);
      } else {
        var red = 0;
        if (depth >= 3 && legal > 4 && quiet && !inCheck && !b.inCheck()) {
          red = 1;
        }
        s = -await _negamaxAsync(depth - 1 - red, -alpha - 1, -alpha, ply + 1, true);
        if (s > alpha && red > 0) {
          s = -await _negamaxAsync(depth - 1, -alpha - 1, -alpha, ply + 1, true);
        }
        if (s > alpha && s < beta) {
          s = -await _negamaxAsync(depth - 1, -beta, -alpha, ply + 1, true);
        }
      }
      b.unmake();
      if (_stop && _canStop) return 0;
      if (s > best) {
        best = s;
        bestMove = m;
        if (s > alpha) {
          alpha = s;
          if (s >= beta) {
            if (quiet) {
              if (_killer1[ply] != m) {
                _killer2[ply] = _killer1[ply];
                _killer1[ply] = m;
              }
              _history[b.side * 4096 + (m & 4095)] += depth * depth;
            }
            break;
          }
        }
      }
    }

    if (legal == 0) return inCheck ? -mateValue + ply : 0;

    final flag = best >= beta
        ? _ttLower
        : (best > origAlpha ? _ttExact : _ttUpper);
    _storeTT(depth, best, flag, bestMove, ply);
    return best;
  }

  int _quiesce(int alpha, int beta, int ply) {
    _nodes++;
    if ((_nodes & 1023) == 0) _checkLimits();
    if (_stop && _canStop) return 0;
    final b = _b;
    if (ply >= maxSearchPly) return evaluate(b);

    final inCheck = b.inCheck();
    var best = -_inf;
    var stand = 0;
    if (!inCheck) {
      stand = evaluate(b);
      if (stand >= beta) return stand;
      if (stand > alpha) alpha = stand;
      best = stand;
    }

    final moves = _moves[ply];
    final order = _order[ply];
    final n = b.generate(moves, noisyOnly: !inCheck);
    for (var i = 0; i < n; i++) {
      final m = moves[i];
      final victim = b.sq[moveTo(m)].abs();
      final attacker = b.sq[moveFrom(m)].abs();
      var o = victim * 16 - attacker;
      if (movePromo(m) == kQueen) o += 80;
      if (inCheck && victim == 0) o = -1000;
      order[i] = o;
    }

    var legal = 0;
    for (var i = 0; i < n; i++) {
      var bi = i;
      for (var j = i + 1; j < n; j++) {
        if (order[j] > order[bi]) bi = j;
      }
      final m = moves[bi];
      moves[bi] = moves[i];
      moves[i] = m;
      final om = order[bi];
      order[bi] = order[i];
      order[i] = om;

      if (!inCheck) {
        final victim = b.sq[moveTo(m)].abs();
        final v = moveFlag(m) == flagEnPassant ? kPawn : victim;
        final promoGain = movePromo(m) != 0
            ? seeValue[kQueen] - seeValue[kPawn]
            : 0;
        // Delta pruning: even winning the piece cannot raise alpha.
        if (!(_fewPieces && stand < -300) &&
            stand + seeValue[v] + promoGain + 200 < alpha) {
          continue;
        }
        final attacker = b.sq[moveFrom(m)].abs();
        if (attacker > v && promoGain == 0 && b.see(m) < 0) continue;
      }
      if (!b.make(m)) continue;
      legal++;
      final s = -_quiesce(-beta, -alpha, ply + 1);
      b.unmake();
      if (_stop && _canStop) return 0;
      if (s > best) {
        best = s;
        if (s > alpha) {
          alpha = s;
          if (s >= beta) break;
        }
      }
    }
    if (inCheck && legal == 0) return -mateValue + ply;
    return best;
  }

  void _storeTT(int depth, int score, int flag, int move, int ply) {
    final i = _b.hash1 & _tt.mask;
    if (_tt.flag[i] != 0 &&
        _tt.lock[i] == _b.hash2 &&
        _tt.depth[i] > depth &&
        flag != _ttExact) {
      return;
    }
    _tt.lock[i] = _b.hash2;
    _tt.move[i] = move;
    _tt.score[i] = _toTT(score, ply);
    _tt.depth[i] = depth > 127 ? 127 : depth;
    _tt.flag[i] = flag;
  }

  static int _toTT(int s, int ply) {
    if (s >= mateValue - 1000) return s + ply;
    if (s <= -mateValue + 1000) return s - ply;
    return s;
  }

  static int _fromTT(int s, int ply) {
    if (s >= mateValue - 1000) return s - ply;
    if (s <= -mateValue + 1000) return s + ply;
    return s;
  }

  List<Move> _extractPv() {
    final pv = <Move>[];
    if (_rootMoves.isEmpty) return pv;
    var count = 0;
    var m = _rootMoves[0];
    while (count < _completedDepth + 4) {
      if (!_b.make(m)) break;
      pv.add(toPublicMove(m));
      count++;
      final i = _b.hash1 & _tt.mask;
      if (_tt.flag[i] == 0 || _tt.lock[i] != _b.hash2) break;
      final next = _tt.move[i];
      if (next == 0 || !_b.legalMoves().contains(next)) break;
      if (_b.isRepetition()) break;
      m = next;
    }
    for (var i = 0; i < count; i++) {
      _b.unmake();
    }
    return pv;
  }

  SearchResult _result() {
    _sw.stop();
    if (_rootMoves.isEmpty) {
      final mated = _b.inCheck();
      return SearchResult(
        bestMove: null,
        score: mated ? -mateValue : 0,
        depth: 0,
        nodes: _nodes,
        elapsed: _sw.elapsed,
        rootMoves: const [],
        pv: const [],
      );
    }
    final rootMoves = [
      for (var i = 0; i < _rootMoves.length; i++)
        RootMoveScore(
          toPublicMove(_rootMoves[i]),
          _rootScores[i],
          exact: _rootExact[i],
        ),
    ];
    return SearchResult(
      bestMove: rootMoves[0].move,
      score: _rootScores[0],
      depth: _completedDepth,
      nodes: _nodes,
      elapsed: _sw.elapsed,
      rootMoves: rootMoves,
      pv: _extractPv(),
    );
  }
}
