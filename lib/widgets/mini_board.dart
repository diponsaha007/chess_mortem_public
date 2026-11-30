import 'package:chessground/chessground.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter/material.dart';

import '../appearance/appearance_controller.dart';

/// A small still board in the user's colours and pieces. It takes no taps:
/// the row or card it is on does.
class MiniBoard extends StatelessWidget {
  const MiniBoard({
    super.key,
    required this.fen,
    this.orientation = Side.white,
    this.size = 56,
    this.radius = 6,
    this.lastMove,
  });

  final String fen;
  final Side orientation;
  final double size;
  final double radius;
  final Move? lastMove;

  @override
  Widget build(BuildContext context) {
    final appearance = AppearanceScope.of(context);
    return ExcludeSemantics(
      child: IgnorePointer(
        child: RepaintBoundary(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(radius),
            child: StaticChessboard(
              size: size,
              orientation: orientation,
              fen: fen,
              lastMove: lastMove,
              settings: StaticChessboardSettings(
                colorScheme: appearance.boardTheme.scheme,
                pieceAssets: appearance.pieceStyle.assets,
                animationDuration: Duration.zero,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// [side]'s king on a dark square: whose move it is.
class KingTile extends StatelessWidget {
  const KingTile({super.key, required this.side, this.size = 36});

  final Side side;
  final double size;

  @override
  Widget build(BuildContext context) {
    final appearance = AppearanceScope.of(context);
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: appearance.boardTheme.scheme.darkSquare,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Image(
        image: appearance.pieceStyle.image(Piece(color: side, role: Role.king)),
        width: size - 4,
        height: size - 4,
        filterQuality: FilterQuality.medium,
        excludeFromSemantics: true,
      ),
    );
  }
}
