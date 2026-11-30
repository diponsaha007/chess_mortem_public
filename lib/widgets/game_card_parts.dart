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

const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

/// When something happened, for the end of a row: "20 min ago", "2 h ago",
/// "yesterday", then the date.
String libraryTimeLabel(DateTime when, {DateTime? now}) {
  final at = when.toLocal();
  final today = now ?? DateTime.now();
  final delta = today.difference(at);
  if (delta.inMinutes < 1) return 'just now';
  if (delta.inMinutes < 60) return '${delta.inMinutes} min ago';
  if (delta.inHours < 24) return '${delta.inHours} h ago';
  // In UTC, where every day has 24 hours.
  final days = DateTime.utc(
    today.year,
    today.month,
    today.day,
  ).difference(DateTime.utc(at.year, at.month, at.day)).inDays;
  if (days == 1) return 'yesterday';
  final date = '${at.day} ${_months[at.month - 1]}';
  return at.year == today.year ? date : '$date ${at.year}';
}

const _monthNames = [
  'January', 'February', 'March', 'April', 'May', 'June', //
  'July', 'August', 'September', 'October', 'November', 'December',
];

/// The group a game is listed under: "Today", "Yesterday", "November", or
/// "November 2025" in another year.
String libraryDayLabel(DateTime when, {DateTime? now}) {
  final at = when.toLocal();
  final today = now ?? DateTime.now();
  // In UTC, where every day has 24 hours.
  final days = DateTime.utc(
    today.year,
    today.month,
    today.day,
  ).difference(DateTime.utc(at.year, at.month, at.day)).inDays;
  if (days <= 0) return 'Today';
  if (days == 1) return 'Yesterday';
  final month = _monthNames[at.month - 1];
  return at.year == today.year ? month : '$month ${at.year}';
}
