import 'package:dartchess/dartchess.dart';
import 'package:flutter/material.dart';

import '../model/game_result.dart';
import '../model/saved_game.dart';
import 'mini_board.dart';
import 'section_heading.dart';
import 'side_marks.dart';

/// A game as a row names it: both players, and "Won" when the user's side is
/// known, else "White won".
class GameSummaryText {
  GameSummaryText(this.game, List<String> playerNames)
    : userSide = game.userSide(playerNames);

  final SavedGame game;
  final Side? userSide;

  /// The side at the bottom of the row's board.
  Side get orientation => userSide ?? Side.white;

  /// Both players with their ratings, White first.
  List<({Side side, String name, String? elo})> get players => [
    (side: Side.white, name: game.white ?? 'White', elo: game.whiteElo),
    (side: Side.black, name: game.black ?? 'Black', elo: game.blackElo),
  ];

  String? get outcome {
    final result = game.result;
    if (result == null) return null;
    final side = userSide;
    if (side == null) {
      return switch (result) {
        GameResult.whiteWon => 'White won',
        GameResult.blackWon => 'Black won',
        GameResult.draw => 'Draw',
      };
    }
    if (result.isDraw) return 'Drew';
    return result.wonBy(side) ? 'Won' : 'Lost';
  }

  Color outcomeColor(ColorScheme scheme) => switch (outcome) {
    'Won' => scheme.primary,
    'Lost' => scheme.error,
    _ => scheme.onSurfaceVariant,
  };
}

/// One game in a list: its last position, both players and how it ended.
class GameRow extends StatelessWidget {
  const GameRow({
    super.key,
    required this.game,
    required this.playerNames,
    required this.meta,
    required this.onTap,
    required this.trailing,
    this.endPadding = 16,
  });

  final SavedGame game;
  final List<String> playerNames;

  /// The line under the players: "33 moves".
  final String meta;
  final VoidCallback onTap;
  final Widget trailing;
  final double endPadding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final text = GameSummaryText(game, playerNames);
    final metaStyle = mutedText(theme);
    // As tall as the two players and the line under them, at any text size.
    final scaler = MediaQuery.textScalerOf(context);
    final boardSize =
        2 * scaler.scale(GamePlayerNames.fontSize) * GamePlayerNames.lineRatio +
        scaler.scale(metaStyle?.fontSize ?? 13) * (metaStyle?.height ?? 1.4);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 8, endPadding, 8),
        child: Row(
          children: [
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  MiniBoard(
                    fen: game.finalFen,
                    orientation: text.orientation,
                    size: boardSize,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        GamePlayerNames(text: text),
                        Text(meta, style: metaStyle),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (text.outcome case final outcome?) ...[
              const SizedBox(width: 12),
              // "White won" goes on two lines where the names need the room.
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 76),
                child: Text(
                  outcome,
                  textAlign: TextAlign.end,
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: text.outcomeColor(theme.colorScheme),
                  ),
                ),
              ),
            ],
            trailing,
          ],
        ),
      ),
    );
  }
}

/// Both players, White above Black, the user's own name dimmed. A long name
/// wraps, so it is never cut.
class GamePlayerNames extends StatelessWidget {
  const GamePlayerNames({super.key, required this.text});

  final GameSummaryText text;

  static const double fontSize = 15;
  static const double lineRatio = 20 / 15;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final line = MediaQuery.textScalerOf(context).scale(fontSize) * lineRatio;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final player in text.players)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Beside the first line of a name that wraps.
              SizedBox(
                height: line,
                child: Center(child: SideDot(side: player.side)),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text.rich(
                  TextSpan(
                    text: player.name,
                    children: [
                      if (player.elo case final elo?)
                        TextSpan(
                          text: '  $elo',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.outline,
                          ),
                        ),
                    ],
                  ),
                  style: theme.textTheme.bodyLarge?.copyWith(
                    fontSize: fontSize,
                    height: lineRatio,
                    color: player.side == text.userSide
                        ? theme.colorScheme.onSurfaceVariant
                        : null,
                  ),
                ),
              ),
            ],
          ),
      ],
    );
  }
}
