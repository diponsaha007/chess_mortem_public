import 'package:dartchess/dartchess.dart';
import 'package:flutter/material.dart';

import '../model/game_result.dart';
import '../model/saved_game.dart';
import '../model/sides.dart';
import 'side_marks.dart';

/// A game's two players (winner bold, loser dimmed) beside the result in
/// digits and words. Shared by every list of games.
class GamePlayers extends StatelessWidget {
  const GamePlayers({super.key, required this.game, required this.playerNames});

  final SavedGame game;
  final List<String> playerNames;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final userSide = game.userSide(playerNames);
    final result = game.result;
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _PlayerLine(
                side: Side.white,
                name: game.white,
                elo: game.whiteElo,
                isYou: userSide == Side.white,
                result: result,
              ),
              const SizedBox(height: 4),
              _PlayerLine(
                side: Side.black,
                name: game.black,
                elo: game.blackElo,
                isYou: userSide == Side.black,
                result: result,
              ),
            ],
          ),
        ),
        if (result != null) ...[
          const SizedBox(width: 10),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  result.label,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  _outcomeWord(result, userSide),
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.outline,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.6,
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  /// From the user's side when known, by colour otherwise.
  static String _outcomeWord(GameResult result, Side? userSide) {
    if (result.isDraw) return 'DRAWN';
    if (userSide == null) {
      return result == GameResult.whiteWon ? 'WHITE WON' : 'BLACK WON';
    }
    return result.wonBy(userSide) ? 'YOU WON' : 'YOU LOST';
  }
}

class _PlayerLine extends StatelessWidget {
  const _PlayerLine({
    required this.side,
    required this.name,
    required this.elo,
    required this.isYou,
    required this.result,
  });

  final Side side;
  final String? name;
  final String? elo;
  final bool isYou;
  final GameResult? result;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final won = result?.wonBy(side) ?? false;
    final lost = result != null && !result!.isDraw && !won;
    return Row(
      children: [
        SideDot(side: side),
        const SizedBox(width: 7),
        Flexible(
          child: Text(
            name ?? sideName(side),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: lost ? theme.colorScheme.outline : null,
              fontWeight: won ? FontWeight.w600 : null,
            ),
          ),
        ),
        if (elo != null) ...[
          const SizedBox(width: 6),
          Text(
            elo!,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.outline,
            ),
          ),
        ],
        if (isYou) ...[const SizedBox(width: 6), const YouChip()],
      ],
    );
  }
}

/// How long ago a game was last opened, roughly.
String libraryTimeLabel(DateTime when, {DateTime? now}) {
  final delta = (now ?? DateTime.now()).difference(when);
  if (delta.inMinutes < 1) return 'Just now';
  if (delta.inMinutes < 60) return '${delta.inMinutes} min ago';
  if (delta.inHours < 24) {
    return '${delta.inHours} ${delta.inHours == 1 ? 'hour' : 'hours'} ago';
  }
  if (delta.inDays == 1) return 'Yesterday';
  if (delta.inDays < 7) return '${delta.inDays} days ago';
  if (delta.inDays < 14) return 'Last week';
  if (delta.inDays < 60) return '${delta.inDays ~/ 7} weeks ago';
  final months = delta.inDays ~/ 30;
  return months < 12 ? '$months months ago' : 'Over a year ago';
}
