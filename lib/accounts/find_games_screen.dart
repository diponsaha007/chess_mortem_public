import 'dart:async';

import 'package:flutter/material.dart';

import '../analysis/analysis_session.dart';
import '../llm/llm_config_store.dart';
import '../logging/app_log.dart';
import '../model/game_library.dart';
import '../model/saved_game.dart';
import '../widgets/safe_bottom.dart';
import 'game_lookup.dart';
import 'player_account.dart';
import 'remote_game_card.dart';

const findUsernameFieldKey = ValueKey('findUsername');
const findLoadMoreKey = ValueKey('findLoadMore');

/// Looks up an account's recent games. A lookup that finds the player saves
/// the account, so the name is typed once. Pops the game picked, already
/// added to the library.
class FindGamesScreen extends StatefulWidget {
  const FindGamesScreen({
    super.key,
    required this.lookup,
    required this.library,
    required this.configStore,
    required this.session,
    this.site,
  });

  final GameLookup lookup;
  final GameLibrary library;
  final LlmConfigStore configStore;
  final AnalysisSession session;

  /// The site to open on; otherwise the last one used.
  final GameSite? site;

  @override
  State<FindGamesScreen> createState() => _FindGamesScreenState();
}

class _FindGamesScreenState extends State<FindGamesScreen> {
  static const _page = 20;

  final _name = TextEditingController();
  GameSite _site = GameSite.lichess;
  List<PlayerAccount> _accounts = const [];

  List<RemoteGame>? _games;
  LookupFailure? _error;
  bool _loading = false;
  bool _exhausted = false;

  /// Bumped by every new search, so a late answer to an old one is dropped.
  int _request = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_loadAccounts());
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _loadAccounts() async {
    try {
      _accounts = (await widget.configStore.load()).accounts;
    } catch (_) {}
    if (!mounted) return;
    final site =
        widget.site ??
        _accounts.where((a) => a.site.canLookUp).firstOrNull?.site ??
        GameSite.lichess;
    _pickSite(site);
  }

  /// Fills in the saved name for [site] and, with one, searches at once.
  void _pickSite(GameSite site) {
    final saved = accountOn(_accounts, site)?.name ?? '';
    setState(() {
      _site = site;
      _name.text = saved;
      _games = null;
      _error = null;
      _loading = false;
      _request++;
    });
    if (saved.isNotEmpty) unawaited(_search());
  }

  Future<void> _search() async {
    final name = _name.text.trim();
    if (name.isEmpty) return;
    FocusScope.of(context).unfocus();
    if (!isValidUsername(name)) {
      setState(() {
        _games = null;
        _error = LookupFailure.notFound;
        _loading = false;
        _request++; // a search still running is dropped
      });
      return;
    }
    final account = PlayerAccount(_site, name);
    final request = ++_request;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final games = await widget.lookup.recentGames(account, max: _page);
      if (!mounted || request != _request) return;
      setState(() {
        _games = games;
        _exhausted = games.isEmpty;
        _loading = false;
      });
      await _remember(account);
    } on LookupError catch (e) {
      if (!mounted || request != _request) return;
      setState(() {
        _games = null;
        _error = e.failure;
        _loading = false;
      });
    }
  }

  Future<void> _loadMore() async {
    final games = _games;
    if (games == null || games.isEmpty || _loading) return;
    final account = games.first.account;
    final request = ++_request;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final older = await widget.lookup.recentGames(
        account,
        max: _page,
        before: games.last.listedAt,
      );
      if (!mounted || request != _request) return;
      setState(() {
        _games = [...games, ...older];
        _exhausted = older.isEmpty;
        _loading = false;
      });
    } on LookupError catch (e) {
      if (!mounted || request != _request) return;
      setState(() {
        _error = e.failure;
        _loading = false;
      });
    }
  }

  /// The player exists: keep the name when the site has none yet, and let
  /// the session know it is the user's.
  Future<void> _remember(PlayerAccount account) async {
    try {
      final config = await widget.configStore.load();
      // Someone else's games looked up: the saved account stays.
      final saved = accountOn(config.accounts, account.site);
      if (saved != null && saved != account) return;
      final next = config.copyWith(
        accounts: withAccount(config.accounts, account),
      );
      await widget.configStore.save(next);
      _accounts = next.accounts;
      widget.session.playerNames = next.playerNames;
    } catch (e) {
      AppLog.instance.error('accounts', 'could not save the account: $e');
    }
    if (mounted) setState(() {});
  }

  Future<void> _pick(RemoteGame game) async {
    final saved = await widget.library.add(game.pgn);
    if (!mounted) return;
    if (saved == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('That game could not be opened.')),
      );
      return;
    }
    Navigator.pop<SavedGame>(context, saved);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Find games')),
      body: ListenableBuilder(
        listenable: widget.library,
        builder: (context, _) => ListView(
          padding: withSafeBottom(
            context,
            const EdgeInsets.fromLTRB(12, 4, 12, 16),
          ),
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: SegmentedButton<GameSite>(
                segments: [
                  for (final site in GameSite.values)
                    if (site.canLookUp)
                      ButtonSegment(value: site, label: Text(site.label)),
                ],
                selected: {_site},
                onSelectionChanged: (picked) => _pickSite(picked.single),
              ),
            ),
            const SizedBox(height: 16),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: TextField(
                key: findUsernameFieldKey,
                controller: _name,
                autocorrect: false,
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => unawaited(_search()),
                decoration: InputDecoration(
                  border: const OutlineInputBorder(),
                  labelText: 'Username',
                  suffixIcon: IconButton(
                    tooltip: 'Find',
                    icon: const Icon(Icons.search),
                    onPressed: () => unawaited(_search()),
                  ),
                ),
              ),
            ),
            SizedBox(
              height: 12,
              child: _loading
                  ? const Padding(
                      padding: EdgeInsets.fromLTRB(4, 8, 4, 0),
                      child: LinearProgressIndicator(),
                    )
                  : null,
            ),
            ..._results(theme),
          ],
        ),
      ),
    );
  }

  List<Widget> _results(ThemeData theme) {
    final error = _error;
    final games = _games;
    if (error != null && (games == null || games.isEmpty)) {
      return [_Message(text: error.message, color: theme.colorScheme.error)];
    }
    if (games == null) return const [];
    if (games.isEmpty) {
      return [
        _Message(
          text: _site == GameSite.chessCom
              ? 'No games found. A game you just finished can take a few '
                    'hours to be listed there.'
              : 'No games found.',
        ),
      ];
    }
    final names = widget.session.playerNames;
    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(6, 10, 6, 10),
        child: Text(
          'LATEST GAMES',
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.outline,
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
            playerNames: names,
            onTap: () => unawaited(_pick(game)),
            trailing: _inLibrary(game) ? const InLibraryMark() : null,
          ),
        ),
      if (error != null)
        _Message(text: error.message, color: theme.colorScheme.error),
      if (!_exhausted)
        Center(
          child: TextButton(
            key: findLoadMoreKey,
            onPressed: _loading ? null : () => unawaited(_loadMore()),
            child: const Text('Load older games'),
          ),
        ),
    ];
  }

  bool _inLibrary(RemoteGame game) =>
      widget.library.find(game.game.fingerprint) != null;
}

class _Message extends StatelessWidget {
  const _Message({required this.text, this.color});

  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 32, 16, 0),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: theme.textTheme.bodyMedium?.copyWith(
          color: color ?? theme.colorScheme.outline,
        ),
      ),
    );
  }
}
