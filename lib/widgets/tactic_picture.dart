import 'dart:math' as math;

import 'package:dartchess/dartchess.dart';
import 'package:flutter/material.dart';

import '../appearance/board_appearance.dart';

/// A tactic's idea on a corner of a board, four squares by two.
class TacticSketch {
  const TacticSketch(this.pieces, {this.arrow});

  /// Each piece as its FEN letter, column and row: "P11" is a white pawn in
  /// the second column, bottom row.
  final String pieces;

  /// From and to, as column and row, where one move makes the idea.
  final (int, int, int, int)? arrow;
}

/// The tactics with a picture, by theme id.
const Map<String, TacticSketch> tacticPictures = {
  'fork': TacticSketch('k00 P11 r20'),
  'pin': TacticSketch('R01 n21 k31'),
  'skewer': TacticSketch('R01 k21 q31'),
  'discoveredAttack': TacticSketch('R01 B11 q31', arrow: (1, 1, 2, 0)),
  'discoveredCheck': TacticSketch('R01 B11 k31', arrow: (1, 1, 0, 0)),
  'doubleCheck': TacticSketch('R01 B20 k31'),
  'sacrifice': TacticSketch('Q01 p21 k30', arrow: (0, 1, 2, 1)),
  'hangingPiece': TacticSketch('R01 n31', arrow: (0, 1, 3, 1)),
  'trappedPiece': TacticSketch('b00 P11 K20'),
  'deflection': TacticSketch('R01 r20 k30', arrow: (0, 1, 0, 0)),
  'attraction': TacticSketch('Q01 k30', arrow: (0, 1, 2, 1)),
  'advancedPawn': TacticSketch('P11 k30', arrow: (1, 1, 1, 0)),
};

/// Draws a [TacticSketch] in the user's board colours and pieces, twice as
/// wide as high.
class TacticPicture extends StatelessWidget {
  const TacticPicture(this.sketch, {super.key, required this.appearance});

  final TacticSketch sketch;
  final BoardAppearance appearance;

  @override
  Widget build(BuildContext context) {
    final scheme = appearance.boardTheme.scheme;
    return ExcludeSemantics(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final square = constraints.maxWidth / 4;
          return Stack(
            children: [
              Positioned.fill(
                child: CustomPaint(
                  painter: _SquaresPainter(
                    scheme.lightSquare,
                    scheme.darkSquare,
                  ),
                ),
              ),
              for (final piece in sketch.pieces.split(' '))
                Positioned(
                  left: int.parse(piece[1]) * square,
                  top: int.parse(piece[2]) * square,
                  width: square,
                  height: square,
                  child: Image(
                    image: appearance.pieceStyle.image(
                      Piece.fromChar(piece[0])!,
                    ),
                    filterQuality: FilterQuality.medium,
                  ),
                ),
              if (sketch.arrow case final arrow?)
                Positioned.fill(
                  child: CustomPaint(painter: _ArrowPainter(arrow)),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _SquaresPainter extends CustomPainter {
  const _SquaresPainter(this.light, this.dark);

  final Color light;
  final Color dark;

  @override
  void paint(Canvas canvas, Size size) {
    final square = size.width / 4;
    canvas.drawRect(Offset.zero & size, Paint()..color = light);
    final paint = Paint()..color = dark;
    for (var y = 0; y < 2; y++) {
      for (var x = 1 - y; x < 4; x += 2) {
        canvas.drawRect(
          Rect.fromLTWH(x * square, y * square, square, square),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_SquaresPainter old) =>
      old.light != light || old.dark != dark;
}

class _ArrowPainter extends CustomPainter {
  const _ArrowPainter(this.arrow);

  final (int, int, int, int) arrow;

  static const _color = Color(0xD915781B);

  @override
  void paint(Canvas canvas, Size size) {
    final square = size.width / 4;
    final unit = square / 42;
    Offset centre(int x, int y) =>
        Offset((x + 0.5) * square, (y + 0.5) * square);
    final from = centre(arrow.$1, arrow.$2);
    final to = centre(arrow.$3, arrow.$4);
    final way = (to - from) / (to - from).distance;
    final side = Offset(-way.dy, way.dx);
    final base = to - way * (14 * unit);
    // One layer, so the line and the head do not darken where they meet.
    canvas.saveLayer(null, Paint()..color = _color.withValues(alpha: _color.a));
    final solid = _color.withValues(alpha: 1);
    canvas.drawLine(
      from + way * (8 * unit),
      base,
      Paint()
        ..color = solid
        ..strokeWidth = math.max(3, 7 * unit)
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawPath(
      Path()
        ..moveTo(to.dx, to.dy)
        ..lineTo((base + side * (10 * unit)).dx, (base + side * (10 * unit)).dy)
        ..lineTo((base - side * (10 * unit)).dx, (base - side * (10 * unit)).dy)
        ..close(),
      Paint()..color = solid,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ArrowPainter old) => old.arrow != arrow;
}
