// Chess rules: board representation, FEN, legal move generation, SAN.
//
// Squares are numbered 0..63 with a1 = 0, b1 = 1, ..., h8 = 63.
// Positions without kings are allowed (used by mini-board lessons); in that
// case king-safety checks are skipped for the side with no king.

enum Side {
  white,
  black;

  Side get opposite => this == Side.white ? Side.black : Side.white;
  String get letter => this == Side.white ? 'w' : 'b';
  String get name => this == Side.white ? 'White' : 'Black';
}

enum PieceType {
  pawn('p', 1, 'pawn'),
  knight('n', 3, 'knight'),
  bishop('b', 3, 'bishop'),
  rook('r', 5, 'rook'),
  queen('q', 9, 'queen'),
  king('k', 0, 'king');

  const PieceType(this.letter, this.value, this.label);
  final String letter;
  final int value;
  final String label;

  static PieceType fromLetter(String l) =>
      PieceType.values.firstWhere((t) => t.letter == l.toLowerCase());
}

class Piece {
  const Piece(this.side, this.type);
  final Side side;
  final PieceType type;

  String get fenChar =>
      side == Side.white ? type.letter.toUpperCase() : type.letter;

  /// Asset-style code such as "wN" or "bK".
  String get code => '${side.letter}${type.letter.toUpperCase()}';

  @override
  bool operator ==(Object other) =>
      other is Piece && other.side == side && other.type == type;

  @override
  int get hashCode => Object.hash(side, type);

  @override
  String toString() => fenChar;
}

int fileOf(int sq) => sq & 7;
int rankOf(int sq) => sq >> 3;
int squareAt(int file, int rank) => rank * 8 + file;

String squareName(int sq) =>
    '${String.fromCharCode(97 + fileOf(sq))}${rankOf(sq) + 1}';

int parseSquare(String name) {
  if (name.length != 2) throw FormatException('Bad square: $name');
  final f = name.codeUnitAt(0) - 97;
  final r = name.codeUnitAt(1) - 49;
  if (f < 0 || f > 7 || r < 0 || r > 7) {
    throw FormatException('Bad square: $name');
  }
  return squareAt(f, r);
}

class Move {
  const Move(this.from, this.to, {this.promotion});
  final int from;
  final int to;
  final PieceType? promotion;

  String get uci =>
      '${squareName(from)}${squareName(to)}${promotion?.letter ?? ''}';

  static Move parseUci(String uci) {
    final from = parseSquare(uci.substring(0, 2));
    final to = parseSquare(uci.substring(2, 4));
    final promo = uci.length > 4 ? PieceType.fromLetter(uci[4]) : null;
    return Move(from, to, promotion: promo);
  }

  @override
  bool operator ==(Object other) =>
      other is Move &&
      other.from == from &&
      other.to == to &&
      other.promotion == promotion;

  @override
  int get hashCode => Object.hash(from, to, promotion);

  @override
  String toString() => uci;
}

const _knightSteps = [
  [1, 2], [2, 1], [2, -1], [1, -2], [-1, -2], [-2, -1], [-2, 1], [-1, 2],
];
const _kingSteps = [
  [1, 0], [1, 1], [0, 1], [-1, 1], [-1, 0], [-1, -1], [0, -1], [1, -1],
];
const _rookDirs = [[1, 0], [-1, 0], [0, 1], [0, -1]];
const _bishopDirs = [[1, 1], [1, -1], [-1, 1], [-1, -1]];

const startFen = 'rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1';

class Position {
  Position._(this.board, this.turn, this.castling, this.epSquare,
      this.halfmoveClock, this.fullmoveNumber);

  /// board[sq] is the piece on that square or null.
  final List<Piece?> board;
  final Side turn;

  /// Castling rights as a subset of "KQkq".
  final String castling;

  /// En passant target square (the square passed over), or null.
  final int? epSquare;
  final int halfmoveClock;
  final int fullmoveNumber;

  factory Position.initial() => Position.fromFen(startFen);

  factory Position.fromFen(String fen) {
    final parts = fen.trim().split(RegExp(r'\s+'));
    if (parts.isEmpty) throw const FormatException('Empty FEN');
    final rows = parts[0].split('/');
    if (rows.length != 8) throw FormatException('Bad FEN board: $fen');
    final board = List<Piece?>.filled(64, null);
    for (var i = 0; i < 8; i++) {
      final rank = 7 - i;
      var file = 0;
      for (final ch in rows[i].split('')) {
        final n = int.tryParse(ch);
        if (n != null) {
          file += n;
        } else {
          if (file > 7) throw FormatException('Bad FEN row: ${rows[i]}');
          final side = ch == ch.toUpperCase() ? Side.white : Side.black;
          board[squareAt(file, rank)] = Piece(side, PieceType.fromLetter(ch));
          file++;
        }
      }
      if (file != 8) throw FormatException('Bad FEN row: ${rows[i]}');
    }
    final turn = (parts.length > 1 && parts[1] == 'b') ? Side.black : Side.white;
    final castling = (parts.length > 2 && parts[2] != '-') ? parts[2] : '';
    final ep = (parts.length > 3 && parts[3] != '-') ? parseSquare(parts[3]) : null;
    final half = parts.length > 4 ? int.parse(parts[4]) : 0;
    final full = parts.length > 5 ? int.parse(parts[5]) : 1;
    return Position._(board, turn, castling, ep, half, full);
  }

  Piece? pieceAt(int sq) => board[sq];

  String get fen {
    final rows = <String>[];
    for (var rank = 7; rank >= 0; rank--) {
      final sb = StringBuffer();
      var empty = 0;
      for (var file = 0; file < 8; file++) {
        final p = board[squareAt(file, rank)];
        if (p == null) {
          empty++;
        } else {
          if (empty > 0) sb.write(empty);
          empty = 0;
          sb.write(p.fenChar);
        }
      }
      if (empty > 0) sb.write(empty);
      rows.add(sb.toString());
    }
    return '${rows.join('/')} ${turn.letter} '
        '${castling.isEmpty ? '-' : castling} '
        '${epSquare == null ? '-' : squareName(epSquare!)} '
        '$halfmoveClock $fullmoveNumber';
  }

  /// FEN without move counters, used for repetition detection.
  String get repetitionKey {
    final f = fen.split(' ');
    return f.sublist(0, 4).join(' ');
  }

  int? kingSquare(Side side) {
    for (var sq = 0; sq < 64; sq++) {
      final p = board[sq];
      if (p != null && p.side == side && p.type == PieceType.king) return sq;
    }
    return null;
  }

  /// Squares from which pieces of [by] attack [target].
  List<int> attackersOf(int target, Side by) {
    final result = <int>[];
    final tf = fileOf(target), tr = rankOf(target);
    // Pawns
    final pawnDir = by == Side.white ? -1 : 1; // attacker sits behind target
    for (final df in const [-1, 1]) {
      final f = tf + df, r = tr + pawnDir;
      if (f >= 0 && f < 8 && r >= 0 && r < 8) {
        final p = board[squareAt(f, r)];
        if (p != null && p.side == by && p.type == PieceType.pawn) {
          result.add(squareAt(f, r));
        }
      }
    }
    for (final s in _knightSteps) {
      final f = tf + s[0], r = tr + s[1];
      if (f < 0 || f > 7 || r < 0 || r > 7) continue;
      final p = board[squareAt(f, r)];
      if (p != null && p.side == by && p.type == PieceType.knight) {
        result.add(squareAt(f, r));
      }
    }
    for (final s in _kingSteps) {
      final f = tf + s[0], r = tr + s[1];
      if (f < 0 || f > 7 || r < 0 || r > 7) continue;
      final p = board[squareAt(f, r)];
      if (p != null && p.side == by && p.type == PieceType.king) {
        result.add(squareAt(f, r));
      }
    }
    void slide(List<List<int>> dirs, PieceType a, PieceType b) {
      for (final d in dirs) {
        var f = tf + d[0], r = tr + d[1];
        while (f >= 0 && f < 8 && r >= 0 && r < 8) {
          final p = board[squareAt(f, r)];
          if (p != null) {
            if (p.side == by && (p.type == a || p.type == b)) {
              result.add(squareAt(f, r));
            }
            break;
          }
          f += d[0];
          r += d[1];
        }
      }
    }

    slide(_rookDirs, PieceType.rook, PieceType.queen);
    slide(_bishopDirs, PieceType.bishop, PieceType.queen);
    return result;
  }

  bool isAttacked(int sq, Side by) => attackersOf(sq, by).isNotEmpty;

  bool inCheck([Side? side]) {
    final s = side ?? turn;
    final k = kingSquare(s);
    if (k == null) return false;
    return isAttacked(k, s.opposite);
  }

  /// Moves that follow piece movement rules, ignoring king safety.
  List<Move> pseudoLegalMoves() {
    final moves = <Move>[];
    for (var sq = 0; sq < 64; sq++) {
      final p = board[sq];
      if (p == null || p.side != turn) continue;
      _pieceMoves(sq, p, moves);
    }
    return moves;
  }

  /// Squares a single piece could move to on this board, ignoring whose turn
  /// it is and king safety. Used by movement lessons.
  List<Move> movesForPieceOnSquare(int sq) {
    final p = board[sq];
    if (p == null) return const [];
    final moves = <Move>[];
    _pieceMoves(sq, p, moves);
    return moves;
  }

  void _pieceMoves(int sq, Piece p, List<Move> out) {
    final f0 = fileOf(sq), r0 = rankOf(sq);
    void addIfOk(int f, int r) {
      if (f < 0 || f > 7 || r < 0 || r > 7) return;
      final t = squareAt(f, r);
      final q = board[t];
      if (q == null || q.side != p.side) out.add(Move(sq, t));
    }

    void slide(List<List<int>> dirs) {
      for (final d in dirs) {
        var f = f0 + d[0], r = r0 + d[1];
        while (f >= 0 && f < 8 && r >= 0 && r < 8) {
          final t = squareAt(f, r);
          final q = board[t];
          if (q == null) {
            out.add(Move(sq, t));
          } else {
            if (q.side != p.side) out.add(Move(sq, t));
            break;
          }
          f += d[0];
          r += d[1];
        }
      }
    }

    switch (p.type) {
      case PieceType.knight:
        for (final s in _knightSteps) {
          addIfOk(f0 + s[0], r0 + s[1]);
        }
      case PieceType.bishop:
        slide(_bishopDirs);
      case PieceType.rook:
        slide(_rookDirs);
      case PieceType.queen:
        slide(_rookDirs);
        slide(_bishopDirs);
      case PieceType.king:
        for (final s in _kingSteps) {
          addIfOk(f0 + s[0], r0 + s[1]);
        }
        _castlingMoves(sq, p, out);
      case PieceType.pawn:
        _pawnMoves(sq, p, out);
    }
  }

  void _pawnMoves(int sq, Piece p, List<Move> out) {
    final dir = p.side == Side.white ? 1 : -1;
    final startRank = p.side == Side.white ? 1 : 6;
    final lastRank = p.side == Side.white ? 7 : 0;
    final f0 = fileOf(sq), r0 = rankOf(sq);

    void add(int to) {
      if (rankOf(to) == lastRank) {
        for (final t in const [
          PieceType.queen,
          PieceType.rook,
          PieceType.bishop,
          PieceType.knight
        ]) {
          out.add(Move(sq, to, promotion: t));
        }
      } else {
        out.add(Move(sq, to));
      }
    }

    final r1 = r0 + dir;
    if (r1 < 0 || r1 > 7) return;
    final one = squareAt(f0, r1);
    if (board[one] == null) {
      add(one);
      final r2 = r0 + 2 * dir;
      if (r0 == startRank && board[squareAt(f0, r2)] == null) {
        out.add(Move(sq, squareAt(f0, r2)));
      }
    }
    for (final df in const [-1, 1]) {
      final f = f0 + df;
      if (f < 0 || f > 7) continue;
      final t = squareAt(f, r1);
      final q = board[t];
      if (q != null && q.side != p.side) {
        add(t);
      } else if (q == null && epSquare == t) {
        out.add(Move(sq, t));
      }
    }
  }

  void _castlingMoves(int sq, Piece p, List<Move> out) {
    final white = p.side == Side.white;
    final home = white ? 4 : 60;
    if (sq != home) return;
    final enemy = p.side.opposite;
    if (isAttacked(sq, enemy)) return;
    final kChar = white ? 'K' : 'k';
    final qChar = white ? 'Q' : 'q';
    final rook = Piece(p.side, PieceType.rook);
    if (castling.contains(kChar) &&
        board[home + 3] == rook &&
        board[home + 1] == null &&
        board[home + 2] == null &&
        !isAttacked(home + 1, enemy) &&
        !isAttacked(home + 2, enemy)) {
      out.add(Move(sq, home + 2));
    }
    if (castling.contains(qChar) &&
        board[home - 4] == rook &&
        board[home - 1] == null &&
        board[home - 2] == null &&
        board[home - 3] == null &&
        !isAttacked(home - 1, enemy) &&
        !isAttacked(home - 2, enemy)) {
      out.add(Move(sq, home - 2));
    }
  }

  bool isCastling(Move m) {
    final p = board[m.from];
    return p != null &&
        p.type == PieceType.king &&
        (fileOf(m.to) - fileOf(m.from)).abs() == 2;
  }

  bool isEnPassant(Move m) {
    final p = board[m.from];
    return p != null &&
        p.type == PieceType.pawn &&
        m.to == epSquare &&
        fileOf(m.from) != fileOf(m.to) &&
        board[m.to] == null;
  }

  bool isCapture(Move m) => board[m.to] != null || isEnPassant(m);

  /// The piece a move captures, if any.
  Piece? capturedBy(Move m) {
    if (isEnPassant(m)) return Piece(turn.opposite, PieceType.pawn);
    return board[m.to];
  }

  /// Applies a move (assumed pseudo-legal) and returns the new position.
  Position play(Move m) {
    final b = List<Piece?>.of(board);
    final p = b[m.from]!;
    final captured = b[m.to];
    int? ep;
    if (isEnPassant(m)) {
      final capSq = squareAt(fileOf(m.to), rankOf(m.from));
      b[capSq] = null;
    }
    if (isCastling(m)) {
      final kingside = fileOf(m.to) > fileOf(m.from);
      final rookFrom = kingside ? m.from + 3 : m.from - 4;
      final rookTo = kingside ? m.from + 1 : m.from - 1;
      b[rookTo] = b[rookFrom];
      b[rookFrom] = null;
    }
    b[m.to] = m.promotion != null ? Piece(p.side, m.promotion!) : p;
    b[m.from] = null;
    if (p.type == PieceType.pawn && (m.to - m.from).abs() == 16) {
      ep = (m.from + m.to) ~/ 2;
    }
    var rights = castling;
    void drop(String c) => rights = rights.replaceAll(c, '');
    if (p.type == PieceType.king) {
      if (p.side == Side.white) {
        drop('K');
        drop('Q');
      } else {
        drop('k');
        drop('q');
      }
    }
    for (final sq in [m.from, m.to]) {
      if (sq == 0) drop('Q');
      if (sq == 7) drop('K');
      if (sq == 56) drop('q');
      if (sq == 63) drop('k');
    }
    final half = (p.type == PieceType.pawn || captured != null || isEnPassant(m))
        ? 0
        : halfmoveClock + 1;
    final full = turn == Side.black ? fullmoveNumber + 1 : fullmoveNumber;
    return Position._(b, turn.opposite, rights, ep, half, full);
  }

  /// Same position with the other side to move (used by movement lessons and
  /// threat detection). Clears en passant.
  Position withTurn(Side side) =>
      Position._(List.of(board), side, castling, null, halfmoveClock,
          fullmoveNumber);

  /// Returns a copy with [piece] placed on (or removed from) [sq].
  Position withPiece(int sq, Piece? piece) {
    final b = List<Piece?>.of(board);
    b[sq] = piece;
    return Position._(b, turn, castling, epSquare, halfmoveClock,
        fullmoveNumber);
  }

  List<Move>? _legalCache;

  List<Move> legalMoves() {
    final cached = _legalCache;
    if (cached != null) return cached;
    final me = turn;
    final hasKing = kingSquare(me) != null;
    final result = <Move>[];
    for (final m in pseudoLegalMoves()) {
      if (!hasKing) {
        result.add(m);
        continue;
      }
      final next = play(m);
      if (!next.inCheck(me)) result.add(m);
    }
    _legalCache = result;
    return result;
  }

  bool isLegal(Move m) => legalMoves().contains(m);

  /// Finds the legal move from [from] to [to]; promotes to a queen unless
  /// [promotion] is given.
  Move? findMove(int from, int to, {PieceType? promotion}) {
    for (final m in legalMoves()) {
      if (m.from == from && m.to == to) {
        if (m.promotion == null) return m;
        if (m.promotion == (promotion ?? PieceType.queen)) return m;
      }
    }
    return null;
  }

  bool get isCheckmate => inCheck() && legalMoves().isEmpty;
  bool get isStalemate =>
      !inCheck() && kingSquare(turn) != null && legalMoves().isEmpty;

  bool get hasInsufficientMaterial {
    final pieces = <Piece>[];
    for (final p in board) {
      if (p != null && p.type != PieceType.king) pieces.add(p);
    }
    if (pieces.isEmpty) return true;
    if (pieces.length == 1 &&
        (pieces[0].type == PieceType.bishop ||
            pieces[0].type == PieceType.knight)) {
      return true;
    }
    if (pieces.every((p) => p.type == PieceType.bishop)) {
      // Bishops all on the same colour of square.
      final colours = <int>{};
      for (var sq = 0; sq < 64; sq++) {
        final p = board[sq];
        if (p != null && p.type == PieceType.bishop) {
          colours.add((fileOf(sq) + rankOf(sq)) % 2);
        }
      }
      return colours.length == 1;
    }
    return false;
  }

  /// Total material for [side] in pawn units (king excluded).
  int material(Side side) {
    var total = 0;
    for (final p in board) {
      if (p != null && p.side == side) total += p.type.value;
    }
    return total;
  }

  /// Standard algebraic notation for a legal move.
  String san(Move m) {
    final p = board[m.from]!;
    String result;
    if (isCastling(m)) {
      result = fileOf(m.to) > fileOf(m.from) ? 'O-O' : 'O-O-O';
    } else {
      final sb = StringBuffer();
      final capture = isCapture(m);
      if (p.type == PieceType.pawn) {
        if (capture) {
          sb.write(String.fromCharCode(97 + fileOf(m.from)));
        }
      } else {
        sb.write(p.type.letter.toUpperCase());
        final others = legalMoves().where((o) =>
            o.to == m.to &&
            o.from != m.from &&
            board[o.from]?.type == p.type);
        if (others.isNotEmpty) {
          final sameFile = others.any((o) => fileOf(o.from) == fileOf(m.from));
          final sameRank = others.any((o) => rankOf(o.from) == rankOf(m.from));
          if (!sameFile) {
            sb.write(String.fromCharCode(97 + fileOf(m.from)));
          } else if (!sameRank) {
            sb.write(rankOf(m.from) + 1);
          } else {
            sb.write(squareName(m.from));
          }
        }
      }
      if (capture) sb.write('x');
      sb.write(squareName(m.to));
      if (m.promotion != null) {
        sb.write('=${m.promotion!.letter.toUpperCase()}');
      }
      result = sb.toString();
    }
    final next = play(m);
    if (next.isCheckmate) {
      result += '#';
    } else if (next.inCheck()) {
      result += '+';
    }
    return result;
  }

  /// Parses SAN for the side to move; returns null if not legal.
  Move? parseSan(String san) {
    final clean = san.replaceAll(RegExp(r'[+#!?]'), '');
    for (final m in legalMoves()) {
      if (this.san(m).replaceAll(RegExp(r'[+#]'), '') == clean) return m;
    }
    return null;
  }

  /// Counts leaf nodes to [depth]; used to test move generation.
  int perft(int depth) {
    if (depth == 0) return 1;
    final moves = legalMoves();
    if (depth == 1) return moves.length;
    var n = 0;
    for (final m in moves) {
      n += play(m).perft(depth - 1);
    }
    return n;
  }
}
