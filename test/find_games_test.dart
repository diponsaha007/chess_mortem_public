import 'dart:async';

import 'package:chess_mortem/accounts/find_games_screen.dart';
import 'package:chess_mortem/accounts/game_lookup.dart';
import 'package:chess_mortem/accounts/player_account.dart';
import 'package:chess_mortem/analysis/analysis_session.dart';
import 'package:chess_mortem/llm/llm_config.dart';
import 'package:chess_mortem/llm/llm_config_store.dart';
import 'package:chess_mortem/model/game_library.dart';
import 'package:chess_mortem/model/saved_game.dart';
import 'package:chess_mortem/screens/board_screen.dart';
import 'package:chess_mortem/screens/home_screen.dart';
import 'package:chess_mortem/screens/library_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes/fake_engine.dart';
import 'fakes/fake_game_lookup.dart';
import 'fakes/fake_library_store.dart';
import 'fakes/fake_secure_storage.dart';

const _me = 'Queen_Walker_Test';
const _lichess = PlayerAccount(GameSite.lichess, _me);

const _sizes = [Size(320, 568), Size(360, 740)];

RemoteGame _game(String opponent, {Duration ago = const Duration(hours: 1)}) {
  final at = DateTime.now().subtract(ago);
  return RemoteGame(
    account: _lichess,
    game: SavedGame.fromPgn(
      '[White "$_me"]\n[Black "$opponent"]\n[Result "1-0"]\n\n'
      '1. e4 e5 2. Nf3 Nc6 1-0',
    )!,
    startedAt: at,
    endedAt: at,
    timeControl: 'Blitz 5+0',
  );
}

void _phone(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

Future<GameLibrary> _library() async {
  final library = GameLibrary(store: FakeLibraryStore(const []));
  await library.load();
  return library;
}

/// Fails the first "Load older games", then answers.
class _FlakyOlder extends FakeGameLookup {
  _FlakyOlder(super.games);

  bool failed = false;

  @override
  Future<List<RemoteGame>> recentGames(
    PlayerAccount account, {
    int max = 20,
    DateTime? before,
  }) async {
    if (before == null) return super.recentGames(account, max: max);
    if (!failed) {
      failed = true;
      throw const LookupError(LookupFailure.busy);
    }
    return [_game('Opponent_Old', ago: const Duration(days: 9))];
  }
}

void main() {
  group('Find games', () {
    late LlmConfigStore store;
    late AnalysisSession session;
    late GameLibrary library;
    SavedGame? picked;

    Future<void> pumpFind(WidgetTester tester, FakeGameLookup lookup) async {
      session = AnalysisSession(engine: FakeEngine());
      addTearDown(session.dispose);
      library = await _library();
      picked = null;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  picked = await Navigator.of(context).push<SavedGame>(
                    MaterialPageRoute(
                      builder: (_) => FindGamesScreen(
                        lookup: lookup,
                        library: library,
                        configStore: store,
                        session: session,
                      ),
                    ),
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    setUp(() => store = LlmConfigStore(FakeSecureStorage()));

    for (final size in _sizes) {
      testWidgets('a found player is saved and a game picked at '
          '${size.width.toInt()}x${size.height.toInt()}', (tester) async {
        _phone(tester, size);
        await pumpFind(
          tester,
          FakeGameLookup({
            _lichess: [_game('Opponent_A'), _game('Opponent_B')],
          }),
        );

        await tester.enterText(find.byKey(findUsernameFieldKey), _me);
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();

        expect(find.text('Opponent_B'), findsOne);
        expect(find.text('YOU'), findsNWidgets(2));
        expect((await store.load()).accounts, [_lichess]);
        expect(session.playerNames, [_me]);

        await tester.tap(find.text('Opponent_B'));
        await tester.pumpAndSettle();
        expect(picked?.black, 'Opponent_B');
        expect(library.games, hasLength(1));
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('a saved account is filled in and searched at once', (
      tester,
    ) async {
      await store.save(LlmConfig(accounts: const [_lichess]));
      await pumpFind(
        tester,
        FakeGameLookup({
          _lichess: [_game('Opponent_A')],
        }),
      );

      expect(find.text(_me), findsWidgets);
      expect(find.text('Opponent_A'), findsOne);
    });

    testWidgets('someone else looked up leaves the saved account', (
      tester,
    ) async {
      await store.save(LlmConfig(accounts: const [_lichess]));
      const friend = PlayerAccount(GameSite.lichess, 'Night_Owl_Test');
      await pumpFind(
        tester,
        FakeGameLookup({
          friend: [_game('Opponent_A')],
        }),
      );
      await tester.enterText(find.byKey(findUsernameFieldKey), friend.name);
      await tester.tap(find.byTooltip('Find'));
      await tester.pumpAndSettle();

      expect((await store.load()).accounts, [_lichess]);
    });

    testWidgets('a failed Load older games can be tried again', (tester) async {
      await pumpFind(
        tester,
        _FlakyOlder({
          _lichess: [_game('Opponent_A')],
        }),
      );
      await tester.enterText(find.byKey(findUsernameFieldKey), _me);
      await tester.tap(find.byTooltip('Find'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(findLoadMoreKey));
      await tester.pumpAndSettle();
      expect(find.text(LookupFailure.busy.message), findsOne);

      await tester.tap(find.byKey(findLoadMoreKey));
      await tester.pumpAndSettle();
      expect(find.text(LookupFailure.busy.message), findsNothing);
      expect(find.text('Opponent_Old'), findsOne);
    });

    testWidgets('an answer that comes after an invalid name is dropped', (
      tester,
    ) async {
      final lookup = FakeGameLookup({
        _lichess: [_game('Opponent_A')],
      })..hold = Completer<void>();
      await pumpFind(tester, lookup);
      await tester.enterText(find.byKey(findUsernameFieldKey), _me);
      await tester.tap(find.byTooltip('Find'));
      await tester.pump();
      await tester.enterText(find.byKey(findUsernameFieldKey), 'two words');
      await tester.tap(find.byTooltip('Find'));
      await tester.pump();
      lookup.hold!.complete();
      await tester.pumpAndSettle();

      expect(find.text('Opponent_A'), findsNothing);
      expect(find.text(LookupFailure.notFound.message), findsOne);
      expect((await store.load()).accounts, isEmpty);
    });

    testWidgets('an unknown player says so and is not saved', (tester) async {
      await pumpFind(tester, FakeGameLookup(const {}, failing: {_lichess}));
      await tester.enterText(find.byKey(findUsernameFieldKey), _me);
      await tester.tap(find.byTooltip('Find'));
      await tester.pumpAndSettle();

      expect(find.text(LookupFailure.offline.message), findsOne);
      expect((await store.load()).accounts, isEmpty);
    });

    testWidgets('nothing found on the second site explains the delay', (
      tester,
    ) async {
      await pumpFind(tester, FakeGameLookup(const {}));
      await tester.tap(find.text('Chess.com'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(findUsernameFieldKey), _me);
      await tester.tap(find.byTooltip('Find'));
      await tester.pumpAndSettle();

      expect(find.textContaining('can take a few hours'), findsOne);
    });
  });

  group('the library', () {
    Future<GameLibrary> pumpLibrary(
      WidgetTester tester, {
      required FakeGameLookup lookup,
      MemorySeenStore? seen,
      bool withSavedGame = true,
    }) async {
      final store = LlmConfigStore(FakeSecureStorage());
      await store.save(LlmConfig(accounts: const [_lichess]));
      final session = AnalysisSession(engine: FakeEngine(), playerNames: [_me]);
      addTearDown(session.dispose);
      final library = await _library();
      if (withSavedGame) {
        await library.add(
          '[White "Rook_Example"]\n[Black "$_me"]\n[Result "0-1"]\n\n1. d4 d5 0-1',
        );
      }
      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(
            session: session,
            configStore: store,
            library: library,
            lookup: lookup,
            seenStore: seen ?? MemorySeenStore(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return library;
    }

    for (final size in _sizes) {
      testWidgets('lists new games on top at '
          '${size.width.toInt()}x${size.height.toInt()}', (tester) async {
        _phone(tester, size);
        await pumpLibrary(
          tester,
          lookup: FakeGameLookup({
            _lichess: [_game('Opponent_A')],
          }),
        );

        expect(find.text('New games'), findsOne);
        expect(find.text('History'), findsOne);
        expect(find.text('Lichess · 1 h ago'), findsOne);
        expect(find.text('Won · Blitz 5+0'), findsOne);
        expect(find.text('Opponent_A'), findsOne);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('Analyze adds the game and opens it', (tester) async {
      final library = await pumpLibrary(
        tester,
        lookup: FakeGameLookup({
          _lichess: [_game('Opponent_A')],
        }),
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Analyze'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      expect(find.byType(BoardScreen), findsOne);
      expect(library.games.map((g) => g.black), contains('Opponent_A'));
    });

    testWidgets('an empty library still lists new games', (tester) async {
      await pumpLibrary(
        tester,
        lookup: FakeGameLookup({
          _lichess: [_game('Opponent_A')],
        }),
        withSavedGame: false,
      );
      expect(find.text('New games'), findsOne);
      expect(find.text('Opponent_A'), findsOne);
      expect(find.text('History'), findsNothing);
      expect(find.byKey(addGameKey), findsOne);
    });

    testWidgets('More new games lists up to five in place', (tester) async {
      await pumpLibrary(
        tester,
        lookup: FakeGameLookup({
          _lichess: [
            for (var i = 1; i <= 7; i++)
              _game('Opponent_$i', ago: Duration(hours: i)),
          ],
        }),
        // With a mark every game since it is new, not just the latest two.
        seen: MemorySeenStore({
          _lichess.key: DateTime.now().subtract(const Duration(days: 1)),
        }),
      );
      expect(find.textContaining('Opponent_3'), findsOne);
      expect(find.text('Opponent_4'), findsNothing);

      await tester.ensureVisible(find.byKey(moreNewGamesKey));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(moreNewGamesKey));
      await tester.pumpAndSettle();
      expect(find.text('Opponent_5'), findsOne);
      expect(find.text('Opponent_6'), findsNothing);
      expect(find.byKey(moreNewGamesKey), findsNothing);
    });

    testWidgets('Add game offers Find and Paste', (tester) async {
      await pumpLibrary(tester, lookup: FakeGameLookup(const {}));
      await tester.tap(find.byKey(addGameKey));
      await tester.pumpAndSettle();
      expect(find.byKey(findGamesTileKey), findsOne);

      await tester.tap(find.byKey(pasteTileKey));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(AlertDialog, 'Paste PGN'), findsOne);
    });
  });
}
