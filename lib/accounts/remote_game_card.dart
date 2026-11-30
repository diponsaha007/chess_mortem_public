import 'package:flutter/material.dart';

import '../appearance/app_theme.dart';
import '../widgets/game_card_parts.dart';
import 'game_lookup.dart';

/// A game found online, with both its players. [trailing] sits at the
/// end of the details line: "In library", or "Review".
class RemoteGameCard extends StatelessWidget {
  const RemoteGameCard({
    super.key,
    required this.game,
    required this.playerNames,
    required this.onTap,
    this.trailing,
  });

  final RemoteGame game;
  final List<String> playerNames;
  final VoidCallback onTap;

  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final radius = BorderRadius.circular(cardRadius);
    final details = [
      game.account.site.label,
      ?game.timeControl,
      '${game.game.moveCount} moves',
      libraryTimeLabel(game.endedAt),
    ].join(' · ');
    return Material(
      color: theme.colorScheme.surfaceContainerLow,
      shape: cardShape(theme.colorScheme),
      child: InkWell(
        onTap: onTap,
        borderRadius: radius,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 11, 12, 11),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              GamePlayers(game: game.game, playerNames: playerNames),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      details,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.outline,
                      ),
                    ),
                  ),
                  ?trailing,
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "✓ In library".
class InLibraryMark extends StatelessWidget {
  const InLibraryMark({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = theme.colorScheme.primary;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.check, size: 14, color: color),
        const SizedBox(width: 4),
        Text(
          'In library',
          style: theme.textTheme.bodySmall?.copyWith(color: color),
        ),
      ],
    );
  }
}
