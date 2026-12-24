import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import '../app/theme.dart';
import '../chess/position.dart';

/// Kinds of square marks a lesson or the coach can draw.
enum MarkKind { good, bad, focus, hint }

class BoardArrow {
  const BoardArrow(this.from, this.to, {this.kind = MarkKind.focus});
  final int from;
  final int to;
  final MarkKind kind;
}

/// The part of the board that is visible. Mini-boards use a smaller window.
class BoardWindow {
  const BoardWindow(this.minFile, this.minRank, this.maxFile, this.maxRank);
  final int minFile, minRank, maxFile, maxRank;

  static const full = BoardWindow(0, 0, 7, 7);

  /// Parses "a1-d4".
  factory BoardWindow.parse(String? spec) {
    if (spec == null || spec.isEmpty) return full;
    final parts = spec.split('-');
    final a = parseSquare(parts[0]), b = parseSquare(parts[1]);
    return BoardWindow(
      math.min(fileOf(a), fileOf(b)),
      math.min(rankOf(a), rankOf(b)),
      math.max(fileOf(a), fileOf(b)),
      math.max(rankOf(a), rankOf(b)),
    );
  }

  int get files => maxFile - minFile + 1;
  int get ranks => maxRank - minRank + 1;
  bool contains(int sq) =>
      fileOf(sq) >= minFile &&
      fileOf(sq) <= maxFile &&
      rankOf(sq) >= minRank &&
      rankOf(sq) <= maxRank;
}

typedef MovesFrom = List<Move> Function(int from);

/// An interactive chess board with tap-tap and drag moves, move animation,
/// highlights, stars and arrows.
class ChessBoard extends StatefulWidget {
  const ChessBoard({
    super.key,
    required this.position,
    this.orientation = Side.white,
    this.window = BoardWindow.full,
    this.movesFrom,
    this.onMove,
    this.lastMove,
    this.marks = const {},
    this.arrows = const [],
    this.stars = const {},
    this.targets = const {},
    this.showCoordinates = true,
    this.showLegalMoves = true,
    this.interactive = true,
    this.animateLastMove = true,
    this.highlightPiece,
    this.onSquareTap,
    this.hidePieces = false,
  });

  final Position position;
  final Side orientation;
  final BoardWindow window;

  /// Returns the moves the learner may make from a square (empty = not
  /// movable). When null the board uses the position's legal moves for the
  /// side to move.
  final MovesFrom? movesFrom;
  final ValueChanged<Move>? onMove;
  final Move? lastMove;
  final Map<int, MarkKind> marks;
  final List<BoardArrow> arrows;
  final Set<int> stars;

  /// Pieces to capture, drawn with crosshair corners.
  final Set<int> targets;
  final bool showCoordinates;
  final bool showLegalMoves;
  final bool interactive;
  final bool animateLastMove;

  /// A square whose piece gently pulses (used by hints).
  final int? highlightPiece;

  /// When set, taps report squares instead of selecting pieces.
  final ValueChanged<int>? onSquareTap;

  /// Blindfold mode: the pieces fade out (squares, coordinates, marks and
  /// arrows stay) and legal-move dots are not drawn. Moves still work.
  final bool hidePieces;

  @override
  State<ChessBoard> createState() => _ChessBoardState();
}

class _ChessBoardState extends State<ChessBoard>
    with SingleTickerProviderStateMixin {
  int? _selected;

  /// The square under the mouse (desktop and web), for the cursor.
  int? _hover;
  int? _dragFrom;
  Offset? _dragPos;
  Move? _pendingPromotion;

  /// The last move made by dropping a piece. The learner already carried that
  /// piece to its square, so it must not slide there again.
  Move? _dropped;
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  )..repeat(reverse: true);

  @override
  void didUpdateWidget(ChessBoard old) {
    super.didUpdateWidget(old);
    if (old.position.fen != widget.position.fen) {
      _selected = null;
      _pendingPromotion = null;
    }
    if (old.lastMove != widget.lastMove && widget.lastMove != _dropped) {
      _dropped = null;
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  List<Move> _moves(int from) {
    if (!widget.interactive) return const [];
    final f = widget.movesFrom;
    if (f != null) return f(from);
    return widget.position.legalMoves().where((m) => m.from == from).toList();
  }

  // Board geometry --------------------------------------------------------

  int _col(int sq) {
    final w = widget.window;
    return widget.orientation == Side.white
        ? fileOf(sq) - w.minFile
        : w.maxFile - fileOf(sq);
  }

  int _row(int sq) {
    final w = widget.window;
    return widget.orientation == Side.white
        ? w.maxRank - rankOf(sq)
        : rankOf(sq) - w.minRank;
  }

  int? _squareAtOffset(Offset o, double cell) {
    final col = (o.dx / cell).floor();
    final row = (o.dy / cell).floor();
    final w = widget.window;
    if (col < 0 || col >= w.files || row < 0 || row >= w.ranks) return null;
    final file =
        widget.orientation == Side.white ? w.minFile + col : w.maxFile - col;
    final rank =
        widget.orientation == Side.white ? w.maxRank - row : w.minRank + row;
    return squareAt(file, rank);
  }

  // Interaction -------------------------------------------------------------

  void _tapSquare(int sq) {
    if (widget.onSquareTap != null) {
      widget.onSquareTap!(sq);
      return;
    }
    if (!widget.interactive) return;
    final sel = _selected;
    if (sel != null) {
      final candidates = _moves(sel).where((m) => m.to == sq).toList();
      if (candidates.isNotEmpty) {
        _commit(candidates);
        return;
      }
    }
    if (_moves(sq).isNotEmpty) {
      HapticFeedback.selectionClick();
      setState(() => _selected = sq == sel ? null : sq);
    } else {
      setState(() => _selected = null);
    }
  }

  void _commit(List<Move> candidates, {bool dropped = false}) {
    _dropped = null;
    if (candidates.length > 1 && candidates.first.promotion != null) {
      setState(() => _pendingPromotion = candidates.first);
      return;
    }
    setState(() => _selected = null);
    if (dropped) _dropped = candidates.first;
    widget.onMove?.call(candidates.first);
  }

  void _choosePromotion(PieceType t) {
    final m = _pendingPromotion;
    if (m == null) return;
    setState(() {
      _pendingPromotion = null;
      _selected = null;
    });
    widget.onMove?.call(Move(m.from, m.to, promotion: t));
  }

  // Build ---------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final w = widget.window;
    return AspectRatio(
      aspectRatio: w.files / w.ranks,
      child: LayoutBuilder(builder: (context, c) {
        final cell = c.maxWidth / w.files;
        return _buildBoard(context, cell);
      }),
    );
  }

  Widget _buildBoard(BuildContext context, double cell) {
    final p = context.palette;
    final pos = widget.position;
    final w = widget.window;
    final children = <Widget>[];

    Rect rectOf(int sq) =>
        Rect.fromLTWH(_col(sq) * cell, _row(sq) * cell, cell, cell);

    // Squares, last move, check, marks.
    final checkSq = pos.inCheck() ? pos.kingSquare(pos.turn) : null;
    children.add(Positioned.fill(
      child: CustomPaint(
        painter: _SquaresPainter(
          window: w,
          cell: cell,
          col: _col,
          row: _row,
          palette: p,
          lastMove: widget.lastMove,
          selected: _selected,
          checkSquare: checkSq,
          marks: widget.marks,
          showCoordinates: widget.showCoordinates,
          orientation: widget.orientation,
        ),
      ),
    ));

    // Stars.
    for (final sq in widget.stars) {
      if (!w.contains(sq)) continue;
      final r = rectOf(sq);
      children.add(Positioned.fromRect(
        rect: r,
        child: IgnorePointer(
          child: Center(
            child: _Star(size: cell * 0.5, color: p.star),
          ),
        ),
      ));
    }

    // Pieces (in their own layer so blindfold mode can fade them out).
    final pieces = <Widget>[];
    final last = widget.lastMove;
    for (var sq = 0; sq < 64; sq++) {
      final piece = pos.pieceAt(sq);
      if (piece == null || !w.contains(sq)) continue;
      final r = rectOf(sq);
      Widget img = _PieceImage(piece: piece, size: cell);
      if (sq == _dragFrom) {
        img = Opacity(opacity: 0.3, child: img);
      }
      if (sq == widget.highlightPiece) {
        img = AnimatedBuilder(
          animation: _pulse,
          builder: (_, child) => Transform.scale(
            scale: 1 + 0.08 * Curves.easeInOut.transform(_pulse.value),
            child: child,
          ),
          child: img,
        );
      }
      // Animate the piece that just moved (and the rook when castling). A
      // piece dropped by hand is already there; only its rook still slides.
      Offset? startOffset;
      if (widget.animateLastMove && last != null) {
        if (sq == last.to && last != _dropped && w.contains(last.from)) {
          startOffset = Offset(
              (_col(last.from) - _col(sq)) * cell, (_row(last.from) - _row(sq)) * cell);
        }
        final king = pos.pieceAt(last.to);
        if (king != null &&
            king.type == PieceType.king &&
            (fileOf(last.to) - fileOf(last.from)).abs() == 2) {
          final kingside = fileOf(last.to) > fileOf(last.from);
          final rookTo = kingside ? last.from + 1 : last.from - 1;
          final rookFrom = kingside ? last.from + 3 : last.from - 4;
          if (sq == rookTo) {
            startOffset = Offset((_col(rookFrom) - _col(sq)) * cell,
                (_row(rookFrom) - _row(sq)) * cell);
          }
        }
      }
      if (startOffset != null && startOffset != Offset.zero) {
        img = TweenAnimationBuilder<Offset>(
          key: ValueKey('anim-${last!.uci}-${pos.fen}-$sq'),
          tween: Tween(begin: startOffset, end: Offset.zero),
          duration: Motion.medium,
          curve: Motion.curve,
          builder: (_, o, child) => Transform.translate(offset: o, child: child),
          child: img,
        );
      }
      pieces.add(Positioned.fromRect(
        rect: r,
        child: IgnorePointer(child: img),
      ));
    }
    children.add(Positioned.fill(
      child: IgnorePointer(
        child: AnimatedOpacity(
          key: const ValueKey('board-pieces'),
          opacity: widget.hidePieces ? 0 : 1,
          duration: Motion.slow * 2,
          curve: Curves.easeInOut,
          child: Stack(clipBehavior: Clip.none, children: pieces),
        ),
      ),
    ));

    // Crosshair corners on the pieces to capture.
    if (widget.targets.isNotEmpty && !widget.hidePieces) {
      children.add(Positioned.fill(
        child: IgnorePointer(
          child: CustomPaint(
            painter: _TargetPainter(
              rects: [
                for (final sq in widget.targets)
                  if (w.contains(sq)) rectOf(sq),
              ],
              color: p.clay,
            ),
          ),
        ),
      ));
    }

    // Legal move hints for the selected piece.
    final sel = _selected ?? _dragFrom;
    if (sel != null && widget.showLegalMoves && !widget.hidePieces) {
      for (final m in _moves(sel)) {
        if (!w.contains(m.to)) continue;
        final r = rectOf(m.to);
        final capture = pos.pieceAt(m.to) != null;
        children.add(Positioned.fromRect(
          rect: r,
          child: IgnorePointer(
            child: Center(
              child: capture
                  ? Container(
                      width: cell * 0.92,
                      height: cell * 0.92,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                            color: p.moss.withValues(alpha: 0.55),
                            width: cell * 0.07),
                      ),
                    )
                  : Container(
                      width: cell * 0.28,
                      height: cell * 0.28,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: p.moss.withValues(alpha: 0.45),
                      ),
                    ),
            ),
          ),
        ));
      }
    }

    // Arrows.
    if (widget.arrows.isNotEmpty) {
      children.add(Positioned.fill(
        child: IgnorePointer(
          child: CustomPaint(
            painter: _ArrowPainter(
              arrows: widget.arrows
                  .where((a) => w.contains(a.from) && w.contains(a.to))
                  .toList(),
              center: (sq) => rectOf(sq).center,
              cell: cell,
              palette: p,
            ),
          ),
        ),
      ));
    }

    // Dragged piece follows the pointer.
    if (_dragFrom != null && _dragPos != null && !widget.hidePieces) {
      final piece = pos.pieceAt(_dragFrom!);
      if (piece != null) {
        final size = cell * 1.15;
        children.add(Positioned(
          left: _dragPos!.dx - size / 2,
          top: _dragPos!.dy - size / 2 - cell * 0.25,
          width: size,
          height: size,
          child: IgnorePointer(child: _PieceImage(piece: piece, size: size)),
        ));
      }
    }

    // Promotion chooser.
    if (_pendingPromotion != null) {
      children.add(Positioned.fill(
        child: _PromotionChooser(
          side: pos.turn,
          onPick: _choosePromotion,
          onCancel: () => setState(() => _pendingPromotion = null),
        ),
      ));
    }

    return Semantics(
      label: _describeBoard(),
      child: MouseRegion(
        cursor: _cursor(),
        onHover: (e) {
          final sq = _squareAtOffset(e.localPosition, cell);
          if (sq != _hover) setState(() => _hover = sq);
        },
        onExit: (_) {
          if (_hover != null) setState(() => _hover = null);
        },
        child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: (d) {
          final sq = _squareAtOffset(d.localPosition, cell);
          if (sq != null) _tapSquare(sq);
        },
        onPanStart: (d) {
          if (!widget.interactive) return;
          final sq = _squareAtOffset(d.localPosition, cell);
          if (sq != null && _moves(sq).isNotEmpty) {
            HapticFeedback.selectionClick();
            setState(() {
              _dragFrom = sq;
              _dragPos = d.localPosition;
              _selected = sq;
            });
          }
        },
        onPanUpdate: (d) {
          if (_dragFrom == null) return;
          setState(() => _dragPos = d.localPosition);
        },
        onPanEnd: (_) {
          final from = _dragFrom;
          final at = _dragPos;
          setState(() {
            _dragFrom = null;
            _dragPos = null;
          });
          if (from == null || at == null) return;
          final to = _squareAtOffset(at, cell);
          if (to == null || to == from) return;
          final candidates = _moves(from).where((m) => m.to == to).toList();
          if (candidates.isNotEmpty) {
            _commit(candidates, dropped: true);
          } else {
            setState(() => _selected = null);
          }
        },
        onPanCancel: () => setState(() {
          _dragFrom = null;
          _dragPos = null;
        }),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(Radii.s),
          child: Stack(clipBehavior: Clip.none, children: children),
        ),
      ),
      ),
    );
  }

  /// A hand over pieces that can move and squares they can move to, a
  /// closed hand while dragging, the arrow everywhere else.
  MouseCursor _cursor() {
    if (_dragFrom != null) return SystemMouseCursors.grabbing;
    final sq = _hover;
    if (sq == null) return SystemMouseCursors.basic;
    if (widget.onSquareTap != null) return SystemMouseCursors.click;
    if (!widget.interactive || _pendingPromotion != null) return SystemMouseCursors.basic;
    final sel = _selected;
    if (sel != null && sq != sel && _moves(sel).any((m) => m.to == sq)) {
      return SystemMouseCursors.click;
    }
    if (_moves(sq).isNotEmpty) return SystemMouseCursors.grab;
    return SystemMouseCursors.basic;
  }

  String _describeBoard() {
    if (widget.hidePieces) return 'Chess board. The pieces are hidden.';
    final pos = widget.position;
    final parts = <String>[];
    for (var sq = 0; sq < 64; sq++) {
      final pc = pos.pieceAt(sq);
      if (pc != null && widget.window.contains(sq)) {
        parts.add('${pc.side.name} ${pc.type.label} on ${squareName(sq)}');
      }
    }
    if (widget.stars.isNotEmpty) {
      parts.add('stars on ${widget.stars.map(squareName).join(', ')}');
    }
    return 'Chess board. ${parts.join('. ')}';
  }
}

class _PieceImage extends StatelessWidget {
  const _PieceImage({required this.piece, required this.size});
  final Piece piece;
  final double size;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: Padding(
        padding: EdgeInsets.all(size * 0.04),
        child: SvgPicture.asset('assets/pieces/${piece.code}.svg'),
      ),
    );
  }
}

/// A piece icon for use outside the board.
class PieceIcon extends StatelessWidget {
  const PieceIcon(this.piece, {super.key, this.size = 32});
  final Piece piece;
  final double size;

  @override
  Widget build(BuildContext context) =>
      _PieceImage(piece: piece, size: size);
}

class _Star extends StatelessWidget {
  const _Star({required this.size, required this.color});
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.6, end: 1),
      duration: Motion.slow,
      curve: Curves.elasticOut,
      builder: (_, s, child) => Transform.scale(scale: s, child: child),
      child: CustomPaint(
        size: Size.square(size),
        painter: _StarPainter(color),
      ),
    );
  }
}

class _StarPainter extends CustomPainter {
  _StarPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final outer = size.width / 2;
    final inner = outer * 0.48;
    final path = Path();
    for (var i = 0; i < 10; i++) {
      final r = i.isEven ? outer : inner;
      final a = -math.pi / 2 + i * math.pi / 5;
      final pt = c + Offset(math.cos(a) * r, math.sin(a) * r);
      i == 0 ? path.moveTo(pt.dx, pt.dy) : path.lineTo(pt.dx, pt.dy);
    }
    path.close();
    canvas.drawPath(
        path.shift(const Offset(0, 1.5)),
        Paint()
          ..color = const Color(0x33000000)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2));
    canvas.drawPath(path, Paint()..color = color);
    canvas.drawPath(
        path,
        Paint()
          ..color = const Color(0x55FFFFFF)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2);
  }

  @override
  bool shouldRepaint(_StarPainter old) => old.color != color;
}

class _TargetPainter extends CustomPainter {
  _TargetPainter({required this.rects, required this.color});
  final List<Rect> rects;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    for (final rect in rects) {
      final r = rect.deflate(rect.width * 0.08);
      final len = rect.width * 0.2;
      final paint = Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = rect.width * 0.06;
      for (final (corner, dx, dy) in [
        (r.topLeft, len, len),
        (r.topRight, -len, len),
        (r.bottomLeft, len, -len),
        (r.bottomRight, -len, -len),
      ]) {
        canvas.drawPath(
            Path()
              ..moveTo(corner.dx + dx, corner.dy)
              ..lineTo(corner.dx, corner.dy)
              ..lineTo(corner.dx, corner.dy + dy),
            paint);
      }
    }
  }

  @override
  bool shouldRepaint(_TargetPainter old) => true;
}

class _SquaresPainter extends CustomPainter {
  _SquaresPainter({
    required this.window,
    required this.cell,
    required this.col,
    required this.row,
    required this.palette,
    required this.lastMove,
    required this.selected,
    required this.checkSquare,
    required this.marks,
    required this.showCoordinates,
    required this.orientation,
  });

  final BoardWindow window;
  final double cell;
  final int Function(int) col;
  final int Function(int) row;
  final Palette palette;
  final Move? lastMove;
  final int? selected;
  final int? checkSquare;
  final Map<int, MarkKind> marks;
  final bool showCoordinates;
  final Side orientation;

  Rect _rect(int sq) =>
      Rect.fromLTWH(col(sq) * cell, row(sq) * cell, cell, cell);

  @override
  void paint(Canvas canvas, Size size) {
    for (var sq = 0; sq < 64; sq++) {
      if (!window.contains(sq)) continue;
      final light = (fileOf(sq) + rankOf(sq)) % 2 == 1;
      canvas.drawRect(_rect(sq),
          Paint()..color = light ? palette.boardLight : palette.boardDark);
    }
    final lm = lastMove;
    if (lm != null) {
      for (final sq in [lm.from, lm.to]) {
        if (window.contains(sq)) {
          canvas.drawRect(_rect(sq), Paint()..color = palette.lastMove);
        }
      }
    }
    if (selected != null && window.contains(selected!)) {
      canvas.drawRect(_rect(selected!), Paint()..color = palette.selected);
    }
    if (checkSquare != null && window.contains(checkSquare!)) {
      final r = _rect(checkSquare!);
      canvas.drawCircle(
        r.center,
        r.width * 0.55,
        Paint()
          ..shader = RadialGradient(colors: [
            palette.clay.withValues(alpha: 0.85),
            palette.clay.withValues(alpha: 0),
          ]).createShader(Rect.fromCircle(center: r.center, radius: r.width * 0.55)),
      );
    }
    // Marks always combine a colour with a shape (accessibility).
    marks.forEach((sq, kind) {
      if (!window.contains(sq)) return;
      final r = _rect(sq).deflate(cell * 0.06);
      switch (kind) {
        case MarkKind.good:
          canvas.drawRRect(
              RRect.fromRectAndRadius(r, Radius.circular(cell * 0.14)),
              Paint()
                ..color = palette.moss
                ..style = PaintingStyle.stroke
                ..strokeWidth = cell * 0.08);
        case MarkKind.bad:
          final paint = Paint()
            ..color = palette.clay
            ..strokeWidth = cell * 0.08
            ..strokeCap = StrokeCap.round;
          final d = cell * 0.16;
          canvas.drawLine(r.topRight + Offset(-d * 1.6, d), r.topRight + Offset(-d * 0.4, d * 2.2), paint);
          canvas.drawLine(r.topRight + Offset(-d * 0.4, d), r.topRight + Offset(-d * 1.6, d * 2.2), paint);
          canvas.drawRRect(
              RRect.fromRectAndRadius(r, Radius.circular(cell * 0.14)),
              Paint()
                ..color = palette.clay.withValues(alpha: 0.8)
                ..style = PaintingStyle.stroke
                ..strokeWidth = cell * 0.05);
        case MarkKind.focus:
          canvas.drawCircle(
              r.center,
              r.width * 0.46,
              Paint()
                ..color = palette.amber
                ..style = PaintingStyle.stroke
                ..strokeWidth = cell * 0.07);
        case MarkKind.hint:
          canvas.drawRect(_rect(sq), Paint()..color = palette.amber.withValues(alpha: 0.35));
          canvas.drawCircle(
              r.center,
              r.width * 0.12,
              Paint()..color = palette.amber);
      }
    });
    if (showCoordinates) {
      _drawCoordinates(canvas);
    }
  }

  void _drawCoordinates(Canvas canvas) {
    final fontSize = (cell * 0.18).clamp(8.0, 13.0);
    void draw(String s, Offset at, bool onLight, {bool right = false}) {
      final tp = TextPainter(
        text: TextSpan(
          text: s,
          style: TextStyle(
            fontFamily: 'Nunito',
            fontSize: fontSize,
            fontWeight: FontWeight.w800,
            color: onLight ? palette.boardCoordLight : palette.boardCoordDark,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, right ? at - Offset(tp.width, tp.height) : at);
    }

    // Files along the bottom row, ranks along the left column.
    final bottomRank =
        orientation == Side.white ? window.minRank : window.maxRank;
    final leftFile = orientation == Side.white ? window.minFile : window.maxFile;
    for (var f = window.minFile; f <= window.maxFile; f++) {
      final sq = squareAt(f, bottomRank);
      final r = _rect(sq);
      final light = (f + bottomRank) % 2 == 1;
      draw(String.fromCharCode(97 + f), r.bottomRight - Offset(cell * 0.06, cell * 0.03), light,
          right: true);
    }
    for (var rk = window.minRank; rk <= window.maxRank; rk++) {
      final sq = squareAt(leftFile, rk);
      final r = _rect(sq);
      final light = (leftFile + rk) % 2 == 1;
      draw('${rk + 1}', r.topLeft + Offset(cell * 0.05, cell * 0.03), light);
    }
  }

  @override
  bool shouldRepaint(_SquaresPainter old) => true;
}

class _ArrowPainter extends CustomPainter {
  _ArrowPainter({
    required this.arrows,
    required this.center,
    required this.cell,
    required this.palette,
  });
  final List<BoardArrow> arrows;
  final Offset Function(int) center;
  final double cell;
  final Palette palette;

  @override
  void paint(Canvas canvas, Size size) {
    for (final a in arrows) {
      final color = switch (a.kind) {
        MarkKind.good => palette.moss,
        MarkKind.bad => palette.clay,
        MarkKind.focus => palette.amber,
        MarkKind.hint => palette.amber,
      }
          .withValues(alpha: 0.85);
      final s = center(a.from), e = center(a.to);
      final dir = (e - s);
      final len = dir.distance;
      if (len == 0) continue;
      final u = dir / len;
      final head = cell * 0.36;
      final end = e - u * cell * 0.18;
      final shaftEnd = end - u * head * 0.8;
      final start = s + u * cell * 0.42;
      canvas.drawLine(
          start,
          shaftEnd,
          Paint()
            ..color = color
            ..strokeWidth = cell * 0.16
            ..strokeCap = StrokeCap.round);
      final n = Offset(-u.dy, u.dx);
      final path = Path()
        ..moveTo(end.dx, end.dy)
        ..lineTo((end - u * head + n * head * 0.6).dx, (end - u * head + n * head * 0.6).dy)
        ..lineTo((end - u * head - n * head * 0.6).dx, (end - u * head - n * head * 0.6).dy)
        ..close();
      canvas.drawPath(path, Paint()..color = color);
    }
  }

  @override
  bool shouldRepaint(_ArrowPainter old) => true;
}

class _PromotionChooser extends StatelessWidget {
  const _PromotionChooser(
      {required this.side, required this.onPick, required this.onCancel});
  final Side side;
  final ValueChanged<PieceType> onPick;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return GestureDetector(
      onTap: onCancel,
      child: Container(
        color: p.paper.withValues(alpha: 0.75),
        alignment: Alignment.center,
        child: Container(
          padding: const EdgeInsets.all(Gap.m),
          decoration: BoxDecoration(
            color: p.surfaceRaised,
            borderRadius: BorderRadius.circular(Radii.m),
            boxShadow: const [
              BoxShadow(blurRadius: 24, color: Color(0x33000000), offset: Offset(0, 8))
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Promote to', style: context.text.titleSmall),
              const SizedBox(height: Gap.s),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final t in const [
                    PieceType.queen,
                    PieceType.rook,
                    PieceType.bishop,
                    PieceType.knight
                  ])
                    Semantics(
                      button: true,
                      label: t.label,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(Radii.s),
                        onTap: () => onPick(t),
                        child: Padding(
                          padding: const EdgeInsets.all(Gap.xs),
                          child: PieceIcon(Piece(side, t), size: 52),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
