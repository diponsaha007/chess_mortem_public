import 'dart:async';
import 'dart:io' show File;

import 'package:dartchess/dartchess.dart' show Chess;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../accounts/find_games_screen.dart';
import '../accounts/game_lookup.dart';
import '../accounts/new_games.dart';
import '../accounts/player_account.dart';
import '../analysis/analysis_session.dart';
import '../feedback/haptics.dart';
import '../llm/llm_config_store.dart';
import '../model/game_library.dart';
import '../model/hint_store.dart';
import '../model/saved_game.dart';
import '../platform/incoming_pgn.dart';
import '../vision/picture_reader.dart';
import '../widgets/key_help.dart';
import '../widgets/play_store.dart';
import 'app_routes.dart';
import 'board_screen.dart';
import 'library_screen.dart';
import 'picture_import.dart';
import 'puzzles_screen.dart';

enum HomeTab { analyze, board, puzzles, settings }

const addGameKey = ValueKey('libraryAddGame');
const findGamesTileKey = ValueKey('libraryFindGames');
const pasteTileKey = ValueKey('libraryPaste');
ValueKey<HomeTab> homeTabKey(HomeTab tab) => ValueKey(tab);

/// The app's home: Analyze, Board, Puzzles and Settings as tabs. It owns what
/// every tab shares, above all opening a game.
class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.session,
    required this.configStore,
    required this.library,
    this.hints = const HintStore(),
    this.incoming,
    this.lookup,
    this.seenStore = const SeenStore(),
    this.launchLink = launchInBrowser,
    this.pickPicture = pickPictureFromPhone,
    this.readPicture = PictureReading.start,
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

  /// Opens the Play listing; injectable for tests.
  final LinkLauncher launchLink;

  /// The Board tab's picture source and reader; injectable for tests.
  final PicturePicker pickPicture;
  final PictureReaderFn readPicture;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  AnalysisSession get session => widget.session;
  GameLibrary get library => widget.library;

  HomeTab _tab = HomeTab.analyze;

  /// Tabs opened so far. A tab is built on its first visit and then kept, so
  /// its scroll position, and an engine download in Settings, survive.
  final Set<HomeTab> _visited = {HomeTab.analyze};

  late final GameLookup _lookup = widget.lookup ?? GameLookup();
  late final NewGames _newGames = NewGames(
    lookup: _lookup,
    store: widget.seenStore,
  );

  /// The accounts the last check asked, to check again only on a change.
  String _checked = '';

  /// The tabs there are: no Puzzles without a puzzle library.
  List<HomeTab> get _tabs => [
    HomeTab.analyze,
    HomeTab.board,
    if (session.puzzles != null) HomeTab.puzzles,
    HomeTab.settings,
  ];

  /// The Board tab's own session, made on its first visit and kept, so the
  /// moves played there survive opening a game.
  AnalysisSession? _freeBoard;

  AnalysisSession get freeBoard =>
      _freeBoard ??= AnalysisSession.freeBoard(session)
        ..loadPosition(Chess.initial.fen);

  @override
  void initState() {
    super.initState();
    unawaited(widget.incoming?.listen(_receive, onPicture: _receivePicture));
    unawaited(_checkNewGames());
  }

  @override
  void dispose() {
    widget.incoming?.stop();
    _newGames.dispose();
    _freeBoard?.dispose();
    if (widget.lookup == null) _lookup.dispose();
    super.dispose();
  }

  void _show(HomeTab tab) {
    if (tab == _tab) return;
    setState(() {
      _tab = tab;
      _visited.add(tab);
    });
    // An account may have been added in Settings.
    if (tab == HomeTab.analyze) unawaited(_checkNewGames());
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
    _show(HomeTab.analyze);
    _open(game);
  }

  /// A picture shared to the app: its board is read onto the Board tab, over
  /// whatever screen was showing. The cached copy is deleted once read.
  Future<void> _receivePicture(String path) async {
    Uint8List? bytes;
    if (path.isNotEmpty) {
      final file = File(path);
      try {
        bytes = await file.readAsBytes();
      } catch (_) {
        // Reported below.
      }
      try {
        await file.delete();
      } catch (_) {
        // Already gone.
      }
    }
    if (!mounted) return;
    Navigator.of(context).popUntil((route) => route.isFirst);
    _show(HomeTab.board);
    if (bytes == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('That picture could not be opened.')),
      );
      return;
    }
    await openPictureOnBoard(
      context,
      bytes: bytes,
      board: freeBoard,
      read: widget.readPicture,
    );
  }

  /// Loads [game] and pushes the board. `loadPgn` is NOT awaited — it awaits
  /// the whole sweep, and the board should show while the engine works.
  /// Every way a game is opened ends here, so a new game opened from
  /// anywhere leaves the new-games list.
  void _open(SavedGame game, {int? atPly}) {
    unawaited(_newGames.opened(game.fingerprint));
    unawaited(library.touch(game));
    unawaited(session.loadPgn(game.pgn, gameId: game.id, atPly: atPly));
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

  Future<void> _addAccount() => openSettings(
    context,
    session: session,
    configStore: widget.configStore,
    addAccount: true,
    onPlayerNamesChanged: _namesChanged,
  ).then((_) => _checkNewGames());

  /// The names decide whose side every row is told from.
  void _namesChanged() {
    if (mounted) setState(() {});
  }

  bool get _isEmpty => library.isEmpty && _newGames.games.isEmpty;

  SavedGame? _gameWithId(String id) {
    for (final game in library.games) {
      if (game.id == id) return game;
    }
    return null;
  }

  bool _openGameAt(String id, int ply) {
    final game = _gameWithId(id);
    if (game == null) return false;
    _open(game, atPly: ply);
    return true;
  }

  Widget _page(HomeTab tab) => switch (tab) {
    HomeTab.analyze => LibraryScreen(
      library: library,
      newGames: _newGames,
      hints: widget.hints,
      playerNames: session.playerNames,
      onOpen: _open,
      onOpenNew: (game) => unawaited(_openNew(game)),
      onDelete: (game) => unawaited(_delete(game)),
      onFind: () => unawaited(_find()),
      onPaste: () => unawaited(_paste()),
      onAddAccount: () => unawaited(_addAccount()),
      onReview: () =>
          unawaited(openPlayListing(context, launch: widget.launchLink)),
    ),
    HomeTab.puzzles => PuzzlesScreen(
      library: session.puzzles!,
      evaluate: (fen) =>
          session.engine.evaluate(fen, depth: session.searchDepth),
      hasGame: (id) => _gameWithId(id) != null,
      openGame: _openGameAt,
      active: _tab == HomeTab.puzzles,
    ),
    HomeTab.board => BoardScreen(
      session: freeBoard,
      configStore: widget.configStore,
      pickPicture: widget.pickPicture,
      readPicture: widget.readPicture,
    ),
    HomeTab.settings => settingsScreen(
      session: session,
      configStore: widget.configStore,
      onPlayerNamesChanged: _namesChanged,
      active: _tab == HomeTab.settings,
    ),
  };

  @override
  Widget build(BuildContext context) {
    final tabs = _tabs;
    final scheme = Theme.of(context).colorScheme;
    return PopScope(
      // Back leaves the app from Analyze only.
      canPop: _tab == HomeTab.analyze,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _show(HomeTab.analyze);
      },
      // Two of the tabs have no AppBar to set the status bar's icons.
      child: AnnotatedRegion(
        value: const SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: Brightness.light,
          statusBarBrightness: Brightness.dark,
        ),
        child: Scaffold(
          body: IndexedStack(
            index: tabs.indexOf(_tab),
            children: [
              for (final tab in tabs)
                _visited.contains(tab)
                    ? TickerMode(enabled: tab == _tab, child: _page(tab))
                    : const SizedBox.shrink(),
            ],
          ),
          // The empty state has its own buttons.
          floatingActionButton: _tab != HomeTab.analyze
              ? null
              : ListenableBuilder(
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
          bottomNavigationBar: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              border: Border(
                top: BorderSide(
                  color: scheme.onSurface.withValues(alpha: 0.06),
                ),
              ),
            ),
            child: ListenableBuilder(
              listenable: Listenable.merge([?session.puzzles]),
              builder: (context, _) => NavigationBar(
                height: 64,
                backgroundColor: scheme.surfaceContainerLow,
                selectedIndex: tabs.indexOf(_tab),
                onDestinationSelected: (i) => _show(tabs[i]),
                destinations: [for (final tab in tabs) _destination(tab)],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _destination(HomeTab tab) {
    final waiting = tab == HomeTab.puzzles
        ? session.puzzles!.waitingMineCount
        : 0;
    Widget icon({required bool selected}) {
      final scheme = Theme.of(context).colorScheme;
      return Badge(
        isLabelVisible: waiting > 0,
        backgroundColor: scheme.tertiary,
        textColor: scheme.onTertiary,
        label: Text(waiting > 9 ? '9+' : '$waiting'),
        child: _TabIcon(
          tab,
          color: selected
              ? scheme.onSecondaryContainer
              : scheme.onSurfaceVariant,
        ),
      );
    }

    return NavigationDestination(
      key: homeTabKey(tab),
      label: switch (tab) {
        HomeTab.analyze => 'Analyze',
        HomeTab.puzzles => 'Puzzles',
        HomeTab.board => 'Board',
        HomeTab.settings => 'Settings',
      },
      icon: icon(selected: false),
      selectedIcon: icon(selected: true),
    );
  }
}

/// The tabs' icons: a board, a pawn, a puzzle piece and two sliders.
class _TabIcon extends StatelessWidget {
  const _TabIcon(this.tab, {required this.color});

  final HomeTab tab;
  final Color color;

  static const _paths = {
    HomeTab.analyze: 'M4 4h16v16H4zM4 12h16M12 4v16',
    HomeTab.puzzles:
        'M10 4.5a2 2 0 1 1 4 0V6h4a1 1 0 0 1 1 1v3.5h-1.3a2 2 0 1 0 0 4H19V19'
        'a1 1 0 0 1-1 1H6a1 1 0 0 1-1-1v-4.5h1.3a2 2 0 1 0 0-4H5V7a1 1 0 0 1 '
        '1-1h4z',
    HomeTab.board:
        'M9.5 6a2.5 2.5 0 1 0 5 0a2.5 2.5 0 1 0-5 0M9 10h6M10 10l-1.5 6M14 10'
        'l1.5 6M6.5 20h11v-2a2 2 0 0 0-2-2h-7a2 2 0 0 0-2 2z',
    HomeTab.settings:
        'M4 7h9M19 7h1M4 17h1M11 17h9M13 7a3 3 0 1 0 6 0a3 3 0 1 0-6 0M5 17a3 '
        '3 0 1 0 6 0a3 3 0 1 0-6 0',
  };

  @override
  Widget build(BuildContext context) => SvgPicture.string(
    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" '
    'stroke="#fff" stroke-width="1.8" stroke-linecap="round" '
    'stroke-linejoin="round"><path d="${_paths[tab]}"/></svg>',
    width: 22,
    height: 22,
    colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
    excludeFromSemantics: true,
  );
}

String _titleOf(SavedGame game) =>
    '${game.white ?? 'White'} vs ${game.black ?? 'Black'}';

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
