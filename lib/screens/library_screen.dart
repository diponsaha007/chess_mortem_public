import 'dart:async';

import 'package:flutter/material.dart';

import '../accounts/game_lookup.dart';
import '../accounts/new_games.dart';
import '../appearance/app_theme.dart';
import '../model/game_library.dart';
import '../model/hint_store.dart';
import '../model/saved_game.dart';
import '../widgets/game_card_parts.dart';
import '../widgets/game_row.dart';
import '../widgets/mini_board.dart';
import '../widgets/safe_bottom.dart';
import '../widgets/section_heading.dart';

const nameHintKey = ValueKey('libraryNameHint');
const reviewCardKey = ValueKey('libraryReviewCard');
const moreNewGamesKey = ValueKey('libraryMoreNewGames');
const newGameHeroKey = ValueKey('libraryNewGameHero');

/// The Analyze tab: the user's new games, then the saved ones.
class LibraryScreen extends StatefulWidget {
  const LibraryScreen({
    super.key,
    required this.library,
    required this.newGames,
    required this.hints,
    required this.playerNames,
    required this.onOpen,
    required this.onOpenNew,
    required this.onDelete,
    required this.onFind,
    required this.onPaste,
    required this.onAddAccount,
    required this.onReview,
  });

  final GameLibrary library;
  final NewGames newGames;
  final HintStore hints;
  final List<String> playerNames;
  final ValueChanged<SavedGame> onOpen;
  final ValueChanged<RemoteGame> onOpenNew;
  final ValueChanged<SavedGame> onDelete;
  final VoidCallback onFind;
  final VoidCallback onPaste;
  final VoidCallback onAddAccount;
  final VoidCallback onReview;

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  GameLibrary get library => widget.library;
  NewGames get newGames => widget.newGames;

  /// The "set your name" card: until a name is set or it is dismissed.
  /// Hidden until the store has answered, so it never flashes.
  bool _nameHintDismissed = true;

  bool get _showsNameHint => !_nameHintDismissed && widget.playerNames.isEmpty;

  /// The "leave a review" card: shown until it is answered, once ever.
  bool _showsReviewCard = false;

  /// "More new games" lists up to [NewGames.most].
  bool _allNewGames = false;

  @override
  void initState() {
    super.initState();
    unawaited(_loadHints());
  }

  Future<void> _loadHints() async {
    final dismissed = await widget.hints.isNameHintDismissed();
    final answered = await widget.hints.isReviewCardAnswered();
    if (!mounted) return;
    setState(() {
      _nameHintDismissed = dismissed;
      // One card per start: never in the place of a name card just answered.
      _showsReviewCard = !answered && !_showsNameHint;
    });
  }

  void _dismissNameHint() {
    setState(() => _nameHintDismissed = true);
    unawaited(widget.hints.dismissNameHint());
  }

  void _answerReviewCard() {
    setState(() => _showsReviewCard = false);
    unawaited(widget.hints.answerReviewCard());
  }

  void _leaveReview() {
    _answerReviewCard();
    widget.onReview();
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      bottom: false,
      child: ListenableBuilder(
        listenable: Listenable.merge([library, newGames]),
        builder: (context, _) => library.isEmpty && newGames.games.isEmpty
            ? Column(
                children: [
                  const _Title(),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, constraints) => SingleChildScrollView(
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            minHeight: constraints.maxHeight,
                          ),
                          child: _empty(context),
                        ),
                      ),
                    ),
                  ),
                ],
              )
            : _list(context),
      ),
    );
  }

  Widget _list(BuildContext context) {
    final rows = _history();
    final top = <Widget>[
      const _Title(),
      if (_showsNameHint)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: _HintCard(
            key: nameHintKey,
            title: 'Which player are you?',
            body:
                'Add your username to see your new games here and review '
                'from your side.',
            action: 'Add',
            onAction: widget.onAddAccount,
            onDismiss: _dismissNameHint,
          ),
        ),
      if (_showsReviewCard)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: _HintCard(
            key: reviewCardKey,
            title: 'Enjoying Chess Mortem?',
            body:
                "It's developed by a single person. A review on Google Play "
                'helps keep me motivated to work on it.',
            action: 'Leave a review',
            onAction: _leaveReview,
            dismiss: 'Leave me alone',
            onDismiss: _answerReviewCard,
          ),
        ),
      ..._newGames(),
      if (rows.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: SectionHeading(
            'History',
            trailing: switch (library.games.length) {
              1 => '1 game',
              final n => '$n games',
            },
          ),
        ),
    ];
    return ListView.builder(
      // The bottom pad clears the floating button.
      padding: withSafeBottom(context, const EdgeInsets.only(bottom: 88)),
      itemCount: top.length + rows.length,
      itemBuilder: (context, index) {
        if (index < top.length) return top[index];
        final row = rows[index - top.length];
        final game = row.game;
        if (game == null) return _DayHeading(row.label);
        return GameRow(
          key: ValueKey(game.id),
          game: game,
          playerNames: widget.playerNames,
          meta: '${game.moveCount} ${game.moveCount == 1 ? 'move' : 'moves'}',
          onTap: () => widget.onOpen(game),
          endPadding: 0,
          trailing: PopupMenuButton<void>(
            tooltip: 'More for this game',
            icon: const Icon(Icons.more_vert, size: 20),
            iconColor: Theme.of(context).colorScheme.outline,
            itemBuilder: (context) => [
              PopupMenuItem(
                onTap: () => widget.onDelete(game),
                child: const Text('Delete'),
              ),
            ],
          ),
        );
      },
    );
  }

  /// The saved games, newest opened first, under the day or month they were
  /// last opened.
  List<({String label, SavedGame? game})> _history() {
    final rows = <({String label, SavedGame? game})>[];
    final now = DateTime.now();
    for (final game in library.games) {
      final label = libraryDayLabel(game.lastOpenedAt, now: now);
      if (rows.isEmpty || rows.last.label != label) {
        rows.add((label: label, game: null));
      }
      rows.add((label: label, game: game));
    }
    return rows;
  }

  /// The new games on one card, the newest large. Each stays until it is
  /// opened.
  List<Widget> _newGames() {
    final all = newGames.games;
    if (all.isEmpty) return const [];
    final games = all
        .take(_allNewGames ? NewGames.most : NewGames.shown)
        .toList();
    final scheme = Theme.of(context).colorScheme;
    return [
      SectionHeading('New games', trailing: '${all.length}'),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Material(
          color: scheme.surfaceContainerLow,
          shape: cardShape(scheme),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              _NewGameHero(
                game: games.first,
                playerNames: widget.playerNames,
                onOpen: () => widget.onOpenNew(games.first),
              ),
              for (final game in games.skip(1))
                DecoratedBox(
                  position: DecorationPosition.foreground,
                  decoration: BoxDecoration(
                    border: Border(top: hairline(scheme)),
                  ),
                  child: GameRow(
                    game: game.game,
                    playerNames: widget.playerNames,
                    meta:
                        '${game.account.site.label} · '
                        '${libraryTimeLabel(game.endedAt)}',
                    onTap: () => widget.onOpenNew(game),
                    trailing: Icon(
                      Icons.chevron_right,
                      size: 20,
                      color: scheme.outline,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      if (!_allNewGames && games.length < all.length)
        Align(
          alignment: Alignment.centerRight,
          child: Padding(
            padding: const EdgeInsets.only(right: 8),
            child: TextButton(
              key: moreNewGamesKey,
              onPressed: () => setState(() => _allNewGames = true),
              child: const Text('More new games'),
            ),
          ),
        ),
    ];
  }

  Widget _empty(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: withSafeBottom(context, const EdgeInsets.all(44)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: theme.colorScheme.surfaceContainer,
              ),
              child: Icon(
                Icons.inbox_outlined,
                size: 30,
                color: theme.colorScheme.outline,
              ),
            ),
            const SizedBox(height: 12),
            Text('No games yet', style: theme.textTheme.titleMedium),
            const SizedBox(height: 6),
            Text(
              'Find your games by username, or paste a PGN from any site. '
              'They are saved and analyzed here.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.outline,
              ),
            ),
            const SizedBox(height: 18),
            FilledButton.icon(
              onPressed: widget.onFind,
              style: FilledButton.styleFrom(
                minimumSize: const Size(0, mainButtonHeight),
                textStyle: mainButtonText(theme),
              ),
              icon: const Icon(Icons.search),
              label: const Text('Find my games'),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: widget.onPaste,
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(0, mainButtonHeight),
                textStyle: mainButtonText(theme),
              ),
              icon: const Icon(Icons.content_paste),
              label: const Text('Paste PGN'),
            ),
          ],
        ),
      ),
    );
  }
}

/// The tab's title, scrolling with the list, as on the other tabs.
class _Title extends StatelessWidget {
  const _Title();

  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(minHeight: 56),
    padding: const EdgeInsets.symmetric(horizontal: 16),
    alignment: Alignment.centerLeft,
    child: Semantics(
      header: true,
      child: Text('Analyze', style: Theme.of(context).textTheme.titleLarge),
    ),
  );
}

/// "Today", "Yesterday" or the month, above its games.
class _DayHeading extends StatelessWidget {
  const _DayHeading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
    child: Text(
      text,
      style: mutedText(
        Theme.of(context),
      )?.copyWith(color: Theme.of(context).colorScheme.outline),
    ),
  );
}

/// The newest new game: its last position large, and Analyze.
class _NewGameHero extends StatelessWidget {
  const _NewGameHero({
    required this.game,
    required this.playerNames,
    required this.onOpen,
  });

  final RemoteGame game;
  final List<String> playerNames;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final text = GameSummaryText(game.game, playerNames);
    final outcome = text.outcome;
    final muted = mutedText(theme);
    return InkWell(
      key: newGameHeroKey,
      onTap: onOpen,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final board = (constraints.maxWidth * 0.4).clamp(88.0, 152.0);
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                MiniBoard(
                  fen: game.game.finalFen,
                  orientation: text.orientation,
                  size: board,
                  radius: 8,
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minHeight: board),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            GamePlayerNames(text: text),
                            const SizedBox(height: 4),
                            Text.rich(
                              TextSpan(
                                children: [
                                  if (outcome != null)
                                    TextSpan(
                                      text: outcome,
                                      style: TextStyle(
                                        color: text.outcomeColor(scheme),
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                  if (outcome != null &&
                                      game.timeControl != null)
                                    const TextSpan(text: ' · '),
                                  if (game.timeControl case final control?)
                                    TextSpan(text: control),
                                ],
                              ),
                              style: muted,
                            ),
                            Text(
                              '${game.account.site.label} · '
                              '${libraryTimeLabel(game.endedAt)}',
                              style: muted,
                            ),
                          ],
                        ),
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: FilledButton(
                            onPressed: onOpen,
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(0, mainButtonHeight),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                              ),
                              textStyle: mainButtonText(Theme.of(context)),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            child: const Text('Analyze', maxLines: 1),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// A one-time card above the games: what it asks, a way to dismiss it and one action.
class _HintCard extends StatelessWidget {
  const _HintCard({
    super.key,
    required this.title,
    required this.body,
    required this.action,
    required this.onAction,
    this.dismiss = 'Not now',
    required this.onDismiss,
  });

  final String title;
  final String body;
  final String action;
  final VoidCallback onAction;
  final String dismiss;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: EdgeInsets.zero,
      color: theme.colorScheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 6, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: theme.textTheme.titleSmall?.copyWith(
                color: theme.colorScheme.onSecondaryContainer,
              ),
            ),
            const SizedBox(height: 4),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Text(
                body,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSecondaryContainer,
                ),
              ),
            ),
            Align(
              alignment: Alignment.centerRight,
              // Stacked where large text leaves no room side by side.
              child: OverflowBar(
                overflowAlignment: OverflowBarAlignment.end,
                children: [
                  TextButton(onPressed: onDismiss, child: Text(dismiss)),
                  TextButton(onPressed: onAction, child: Text(action)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
