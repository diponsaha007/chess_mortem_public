import 'dart:async';

import 'package:flutter/material.dart';

import '../accounts/find_games_screen.dart';
import '../accounts/game_lookup.dart';
import '../accounts/new_games.dart';
import '../accounts/player_account.dart';
import '../accounts/remote_game_card.dart';
import '../analysis/analysis_session.dart';
import '../feedback/haptics.dart';
import '../llm/llm_config_store.dart';
import '../model/game_library.dart';
import '../model/hint_store.dart';
import '../model/saved_game.dart';
import '../platform/incoming_pgn.dart';
import '../widgets/app_bar_parts.dart';
import '../widgets/game_card_parts.dart';
import '../widgets/safe_bottom.dart';
import 'app_routes.dart';
import 'board_screen.dart';

/// The home screen: find or paste a game, or reopen a saved one. New games
/// of the user's accounts are listed on top.
class LibraryScreen extends StatefulWidget {
  const LibraryScreen({
    super.key,
    required this.session,
    required this.configStore,
    required this.library,
    this.hints = const HintStore(),
    this.incoming,
    this.lookup,
    this.seenStore = const SeenStore(),
  });

  final AnalysisSession session;
  final LlmConfigStore configStore;
  final GameLibrary library;

  /// Which one-time hints were dismissed.
  final HintStore hints;

  /// PGNs shared into the app or opened with it; null where nothing can be.
  final IncomingPgn? incoming;

  /// Injectable for tests; created (and disposed) here otherwise.
  final GameLookup? lookup;
  final SeenStore seenStore;

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  AnalysisSession get session => widget.session;
  GameLibrary get library => widget.library;

  /// The "set your name" card: until a name is set or it is dismissed.
  /// Hidden until the store has answered, so it never flashes.
  bool _nameHintDismissed = true;

  bool get _showsNameHint => !_nameHintDismissed && session.playerNames.isEmpty;

  late final GameLookup _lookup = widget.lookup ?? GameLookup();
  late final NewGames _newGames = NewGames(
    lookup: _lookup,
    store: widget.seenStore,
  );

  /// The accounts the last check asked, to check again only on a change.
  String _checked = '';

  /// "More new games" lists up to [NewGames.most].
  bool _allNewGames = false;

  @override
  void initState() {
    super.initState();
    unawaited(_loadHints());
    unawaited(widget.incoming?.listen(_receive));
    unawaited(_checkNewGames());
  }

  @override
  void dispose() {
    widget.incoming?.stop();
    _newGames.dispose();
    if (widget.lookup == null) _lookup.dispose();
    super.dispose();
  }

  /// Asks the user's accounts for games since the last visit, once per set
  /// of accounts.
  Future<void> _checkNewGames() async {
    final List<PlayerAccount> accounts;
    try {
      accounts = (await widget.configStore.load()).accounts
          .where((a) => a.site.canLookUp)
          .toList();
    } catch (_) {
      return;
    }
    final keys = (accounts.map((a) => a.key).toList()..sort()).join(',');
    if (keys == _checked || !mounted) return;
    _checked = keys;
    // With no account left this empties the list.
    await _newGames.check(accounts, isSaved: _isSaved);
  }

  bool _isSaved(SavedGame game) => library.find(game.fingerprint) != null;

  Future<void> _openNew(RemoteGame game) async {
    final saved = await library.add(game.pgn);
    if (saved != null && mounted) _open(saved);
  }

  Future<void> _addGame() async {
    final find = await showModalBottomSheet<bool>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text(
                'Add a game',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            ListTile(
              key: findGamesTileKey,
              leading: const Icon(Icons.search),
              title: const Text('Find from sites'),
              onTap: () => Navigator.pop(context, true),
            ),
            ListTile(
              key: pasteTileKey,
              leading: const Icon(Icons.content_paste),
              title: const Text('Paste PGN'),
              onTap: () => Navigator.pop(context, false),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (!mounted || find == null) return;
    return find ? _find() : _paste();
  }

  /// The Find screen; the game picked there opens here.
  Future<void> _find() async {
    final game = await Navigator.of(context).push<SavedGame>(
      MaterialPageRoute(
        builder: (_) => FindGamesScreen(
          lookup: _lookup,
          library: library,
          configStore: widget.configStore,
          session: session,
        ),
      ),
    );
    if (!mounted) return;
    setState(() {}); // a new account may have named the user
    unawaited(_checkNewGames());
    if (game != null) _open(game);
  }

  Future<void> _loadHints() async {
    final dismissed = await widget.hints.isNameHintDismissed();
    if (mounted) setState(() => _nameHintDismissed = dismissed);
  }

  void _dismissNameHint() {
    setState(() => _nameHintDismissed = true);
    unawaited(widget.hints.dismissNameHint());
  }

  /// A PGN shared into the app or opened with it: saved and opened like a
  /// pasted one, over whatever screen was showing.
  Future<void> _receive(String text) async {
    final game = await library.add(text);
    if (!mounted) return;
    if (game == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('That could not be read as a PGN of a whole game.'),
        ),
      );
      return;
    }
    Navigator.of(context).popUntil((route) => route.isFirst);
    _open(game);
  }

  /// Loads [game] and pushes the board. `loadPgn` is NOT awaited — it awaits
  /// the whole sweep, and the board should show while the engine works.
  /// Every way a game is opened ends here, so a new game opened from
  /// anywhere leaves the new-games list.
  void _open(SavedGame game) {
    unawaited(_newGames.opened(game.fingerprint));
    unawaited(library.touch(game));
    unawaited(session.loadPgn(game.pgn, gameId: game.id));
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            BoardScreen(session: session, configStore: widget.configStore),
      ),
    );
  }

  /// Pastes a PGN and, if it is one, opens it.
  Future<void> _paste() async {
    final game = await showDialog<SavedGame>(
      context: context,
      builder: (_) => _PasteDialog(library: library),
    );
    if (game != null && mounted) _open(game);
  }

  /// Confirms, then offers Undo: the PGN may be the user's only copy.
  Future<void> _delete(SavedGame game) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete game?'),
        content: Text(
          '${_titleOf(game)} and its analysis will be removed from your '
          'library.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    Haptics.step();
    await library.remove(game);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Removed ${_titleOf(game)}'),
        // A snackbar with an action stays until tapped unless told
        // otherwise; Undo is a few seconds' chance, not a standing prompt.
        persist: false,
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () => unawaited(library.restore(game)),
        ),
      ),
    );
  }

  /// The name decides the YOU chip on every card, so the list rebuilds.
  Future<void> _openSettings({bool addAccount = false}) => openSettings(
    context,
    session: session,
    configStore: widget.configStore,
    addAccount: addAccount,
    onPlayerNamesChanged: () {
      if (mounted) setState(() {});
    },
  ).then((_) => _checkNewGames());

  bool get _isEmpty => library.isEmpty && _newGames.games.isEmpty;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const AppTitle(),
        actions: [AppMenu(onSettings: () => unawaited(_openSettings()))],
      ),
      body: ListenableBuilder(
        listenable: Listenable.merge([library, _newGames]),
        builder: (context, _) => _isEmpty ? _empty(context) : _list(context),
      ),
      // The empty state has its own button.
      floatingActionButton: ListenableBuilder(
        listenable: Listenable.merge([library, _newGames]),
        builder: (context, _) => _isEmpty
            ? const SizedBox.shrink()
            : FloatingActionButton.extended(
                key: addGameKey,
                onPressed: _addGame,
                icon: const Icon(Icons.add),
                label: const Text('Add game'),
              ),
      ),
    );
  }

  Widget _list(BuildContext context) {
    final theme = Theme.of(context);
    final games = library.games;
    return ListView.separated(
      // The bottom pad clears the floating button.
      padding: withSafeBottom(
        context,
        const EdgeInsets.fromLTRB(12, 6, 12, 88),
      ),
      itemCount: games.length + 1,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (context, index) {
        if (index == 0) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_showsNameHint)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: _NameHint(
                    onSetName: () => unawaited(_openSettings(addAccount: true)),
                    onDismiss: _dismissNameHint,
                  ),
                ),
              ..._newGameRows(theme),
              if (games.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(2, 6, 2, 0),
                  child: Text(
                    'HISTORY',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.outline,
                      letterSpacing: 1,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
            ],
          );
        }
        final game = games[index - 1];
        return _GameCard(
          game: game,
          playerNames: session.playerNames,
          onOpen: () => _open(game),
          onDelete: () => unawaited(_delete(game)),
        );
      },
    );
  }

  /// The new games, above the saved ones. Each stays until it is opened.
  List<Widget> _newGameRows(ThemeData theme) {
    final all = _newGames.games;
    if (all.isEmpty) return const [];
    final games = all
        .take(_allNewGames ? NewGames.most : NewGames.shown)
        .toList();
    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(2, 6, 2, 10),
        child: Text(
          'UP NEXT',
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.primary,
            letterSpacing: 1,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      for (final game in games)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: RemoteGameCard(
            game: game,
            playerNames: session.playerNames,
            highlight: true,
            onTap: () => unawaited(_openNew(game)),
          ),
        ),
      if (!_allNewGames && games.length < all.length)
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(
            key: moreNewGamesKey,
            onPressed: () => setState(() => _allNewGames = true),
            child: const Text('More new games'),
          ),
        ),
      const SizedBox(height: 8),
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
              'They are saved and analysed here.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.outline,
              ),
            ),
            const SizedBox(height: 18),
            FilledButton.icon(
              onPressed: _find,
              icon: const Icon(Icons.search),
              label: const Text('Find my games'),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _paste,
              icon: const Icon(Icons.content_paste),
              label: const Text('Paste PGN'),
            ),
          ],
        ),
      ),
    );
  }

  String _titleOf(SavedGame game) =>
      '${game.white ?? 'White'} vs ${game.black ?? 'Black'}';
}

const nameHintKey = ValueKey('libraryNameHint');
const addGameKey = ValueKey('libraryAddGame');
const findGamesTileKey = ValueKey('libraryFindGames');
const pasteTileKey = ValueKey('libraryPaste');
const moreNewGamesKey = ValueKey('libraryMoreNewGames');

/// The one-time nudge to add an account: what it changes, and the way there.
/// Gone for good once dismissed or once a name is set.
class _NameHint extends StatelessWidget {
  const _NameHint({required this.onSetName, required this.onDismiss});

  final VoidCallback onSetName;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      key: nameHintKey,
      margin: EdgeInsets.zero,
      color: theme.colorScheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 6, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Which player are you?',
              style: theme.textTheme.titleSmall?.copyWith(
                color: theme.colorScheme.onSecondaryContainer,
              ),
            ),
            const SizedBox(height: 4),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Text(
                'Add your username to see your new games here and review '
                'from your side.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSecondaryContainer,
                ),
              ),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(onPressed: onDismiss, child: const Text('Not now')),
                TextButton(onPressed: onSetName, child: const Text('Add')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Paste a PGN; an unreadable one is refused with the reason under the field.
/// Stateful so the controller is disposed only once the dialog unmounts.
class _PasteDialog extends StatefulWidget {
  const _PasteDialog({required this.library});

  final GameLibrary library;

  @override
  State<_PasteDialog> createState() => _PasteDialogState();
}

class _PasteDialogState extends State<_PasteDialog> {
  final _controller = TextEditingController();
  String? _error;

  /// A second tap while saving would pop twice: this dialog, then the board.
  bool _submitting = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting) return;
    _submitting = true;
    final added = await widget.library.add(_controller.text);
    if (!mounted) return;
    if (added == null) {
      setState(() {
        _submitting = false;
        _error = 'That PGN could not be read.';
      });
      return;
    }
    Navigator.pop(context, added);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Paste PGN'),
      content: TextField(
        controller: _controller,
        maxLines: 8,
        autofocus: true,
        decoration: InputDecoration(
          hintText: 'Paste a PGN here',
          errorText: _error,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => unawaited(_submit()),
          child: const Text('Analyze'),
        ),
      ],
    );
  }
}

/// One saved game: its players and result, when it was last opened, and a
/// delete button.
class _GameCard extends StatelessWidget {
  const _GameCard({
    required this.game,
    required this.playerNames,
    required this.onOpen,
    required this.onDelete,
  });

  final SavedGame game;
  final List<String> playerNames;
  final VoidCallback onOpen;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final radius = BorderRadius.circular(14);
    return Material(
      color: theme.colorScheme.surfaceContainer,
      borderRadius: radius,
      child: InkWell(
        onTap: onOpen,
        borderRadius: radius,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 11, 4, 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              GamePlayers(game: game, playerNames: playerNames),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '${game.moveCount} moves · '
                      '${libraryTimeLabel(game.lastOpenedAt)}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.outline,
                      ),
                    ),
                  ),
                  // Constrained so the 48 px tap target does not set the
                  // card's height.
                  SizedBox(
                    width: 36,
                    height: 32,
                    child: IconButton(
                      onPressed: onDelete,
                      padding: EdgeInsets.zero,
                      iconSize: 19,
                      tooltip: 'Delete game',
                      icon: Icon(
                        Icons.delete_outline,
                        color: theme.colorScheme.error,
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
