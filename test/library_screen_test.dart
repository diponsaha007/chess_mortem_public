import 'dart:async';

import 'package:chess_mortem/accounts/player_account.dart';
import 'package:chess_mortem/analysis/analysis_session.dart';
import 'package:chess_mortem/llm/llm_config.dart';
import 'package:chess_mortem/llm/llm_config_store.dart';
import 'package:chess_mortem/model/game_library.dart';
import 'package:chess_mortem/model/saved_game.dart';
import 'package:chess_mortem/screens/board_screen.dart';
import 'package:chess_mortem/screens/home_screen.dart';
import 'package:chess_mortem/screens/settings_screen.dart';
import 'package:chess_mortem/widgets/game_card_parts.dart';
import 'package:chess_mortem/widgets/mini_board.dart';
import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';

import 'fakes/fake_engine.dart';
import 'fakes/fake_config_store.dart';
import 'fakes/fake_library_store.dart';
import 'fakes/fake_secure_storage.dart';

const _wonPgn = '''
[White "Queen_Walker_Test"]
[Black "Night_Owl_Test"]
[Result "1-0"]
[WhiteElo "1290"]
[BlackElo "1325"]

1. e4 e5 2. Nf3 Nc6 3. Bb5 1-0
''';

const _lostPgn = '''
[White "Rook_Example"]
[Black "Queen_Walker_Test"]
[Result "1-0"]

1. d4 d5 2. c4 1-0
''';

/// Sizes worth checking: a small phone and a tall one.
const _sizes = [Size(320, 568), Size(360, 740)];

Future<GameLibrary> loadedLibrary([List<String> pgns = const []]) async {
  final library = GameLibrary(store: FakeLibraryStore(const []));
  await library.load();
  for (final pgn in pgns) {
    await library.add(pgn);
  }
  return library;
}

Future<void> pumpLibrary(
  WidgetTester tester,
  GameLibrary library, {
  String? playerName,
}) async {
  final session = AnalysisSession(
    engine: FakeEngine(),
    playerNames: [?playerName],
  );
  addTearDown(session.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: HomeScreen(
        session: session,
        configStore: FakeConfigStore(hasKey: false),
        library: library,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  for (final size in _sizes) {
    testWidgets('a saved game reads as a row at $size', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final library = await loadedLibrary([_wonPgn]);

      await pumpLibrary(tester, library, playerName: 'Queen_Walker_Test');

      // Both players and their ratings; the result from the user's side.
      expect(find.text('Queen_Walker_Test'), findsOne);
      expect(find.text('1290'), findsOne);
      expect(find.text('Night_Owl_Test'), findsOne);
      expect(find.text('1325'), findsOne);
      expect(find.text('Won'), findsOne);
      expect(find.text('3 moves'), findsOne);
      // Under the day it was last opened.
      expect(find.text('Today'), findsOne);
      expect(find.text('1 game'), findsOne);
      final board = tester.widget<MiniBoard>(find.byType(MiniBoard));
      expect(board.fen, library.games.single.finalFen);
      expect(board.orientation, Side.white);
      // No overflow at either size.
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a long name is cut short on one line', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final library = await loadedLibrary([
      _wonPgn
          .replaceAll('Queen_Walker_Test', 'Bartholomew Longname-Invented')
          .replaceAll('Night_Owl_Test', 'averyveryverylongusernamefortest'),
    ]);

    await pumpLibrary(tester, library);

    // Each name keeps to one line and ends in an ellipsis; the row stays
    // three lines tall.
    for (final name in ['Bartholomew', 'averyvery']) {
      final line = tester.renderObject<RenderParagraph>(
        find.textContaining(name),
      );
      expect(line.maxLines, 1);
      expect(line.overflow, TextOverflow.ellipsis);
    }
    expect(
      tester
          .renderObject<RenderParagraph>(find.textContaining('averyvery'))
          .didExceedMaxLines,
      isTrue,
    );
    // The result keeps to one line too.
    final result = tester.renderObject<RenderParagraph>(find.text('White won'));
    expect(result.didExceedMaxLines, isFalse);
    expect(result.maxLines, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the result is said from the user\'s side', (tester) async {
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final library = await loadedLibrary([_lostPgn, _wonPgn]);

    await pumpLibrary(tester, library, playerName: 'Queen_Walker_Test');

    expect(find.text('Won'), findsOne);
    expect(find.text('Lost'), findsOne);
    // Each board is seen from the user's side.
    expect(
      tester
          .widgetList<MiniBoard>(find.byType(MiniBoard))
          .map((b) => b.orientation),
      unorderedEquals([Side.white, Side.black]),
    );
  });

  testWidgets('with no player name the result is said by colour', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final library = await loadedLibrary([_wonPgn]);

    await pumpLibrary(tester, library);

    expect(find.text('Queen_Walker_Test'), findsOne);
    expect(find.text('1290'), findsOne);
    expect(find.text('Night_Owl_Test'), findsOne);
    expect(find.text('1325'), findsOne);
    expect(find.text('White won'), findsOne);
  });

  testWidgets('tapping a game loads it and opens the board', (tester) async {
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final library = await loadedLibrary([_wonPgn]);

    await pumpLibrary(tester, library, playerName: 'Queen_Walker_Test');
    await tester.tap(find.textContaining('Night_Owl_Test'));
    await tester.pumpAndSettle();

    expect(find.byType(BoardScreen), findsOne);
  });

  testWidgets('a game can be deleted, and the deletion undone', (tester) async {
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final library = await loadedLibrary([_wonPgn]);

    await pumpLibrary(tester, library, playerName: 'Queen_Walker_Test');
    await tester.tap(find.byTooltip('More for this game'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Night_Owl_Test  '), findsNothing);
    expect(find.text('No games yet'), findsOne);

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Night_Owl_Test'), findsOne);
  });

  testWidgets('the Undo offer goes away by itself', (tester) async {
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final library = await loadedLibrary([_wonPgn]);

    await pumpLibrary(tester, library, playerName: 'Queen_Walker_Test');
    await tester.tap(find.byTooltip('More for this game'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(find.text('Undo'), findsOne);

    // The default snackbar time is 4 s.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    expect(find.text('Undo'), findsNothing);
    expect(library.games, isEmpty);
  });

  testWidgets('cancelling the delete keeps the game', (tester) async {
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final library = await loadedLibrary([_wonPgn]);

    await pumpLibrary(tester, library, playerName: 'Queen_Walker_Test');
    await tester.tap(find.byTooltip('More for this game'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Night_Owl_Test'), findsOne);
    expect(library.games, hasLength(1));
  });

  testWidgets('an empty library asks for a PGN', (tester) async {
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await pumpLibrary(tester, await loadedLibrary());

    expect(find.text('No games yet'), findsOne);
    // One button, not the empty state's plus a floating one.
    expect(find.text('Paste PGN'), findsOne);
  });

  testWidgets('a PGN that will not parse is refused, not saved', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final library = await loadedLibrary();

    await pumpLibrary(tester, library);
    await tester.tap(find.text('Paste PGN'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'not a pgn at all');
    await tester.tap(find.widgetWithText(FilledButton, 'Analyze'));
    await tester.pumpAndSettle();

    // The dialog stays open, with the reason under the field.
    expect(find.textContaining('could not be read'), findsOne);
    expect(library.games, isEmpty);
  });

  testWidgets('a pasted game is saved and opened', (tester) async {
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final library = await loadedLibrary();

    await pumpLibrary(tester, library);
    await tester.tap(find.text('Paste PGN'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), _wonPgn);
    await tester.tap(find.widgetWithText(FilledButton, 'Analyze'));
    await tester.pumpAndSettle();

    expect(library.games.single.white, 'Queen_Walker_Test');
    expect(find.byType(BoardScreen), findsOne);
  });

  testWidgets('a double tap on Analyze submits once', (tester) async {
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final store = _SlowStore();
    final library = GameLibrary(store: store);
    await library.load();

    await pumpLibrary(tester, library);
    await tester.tap(find.text('Paste PGN'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), _wonPgn);
    // Both taps land while the first save is still in storage.
    await tester.tap(find.widgetWithText(FilledButton, 'Analyze'));
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Analyze'));
    await tester.pump();
    store.gate.complete();
    await tester.pumpAndSettle();

    // Saved when added, and again when the board opens it; a second submit
    // would add a third.
    expect(store.saves, 2);
    expect(find.byType(BoardScreen), findsOne);
  });

  testWidgets('the tabs switch, and back returns to Games', (tester) async {
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await pumpLibrary(tester, await loadedLibrary([_wonPgn]));
    expect(find.byKey(addGameKey), findsOne);
    // No puzzle library, no Puzzles tab.
    expect(find.byKey(homeTabKey(HomeTab.puzzles)), findsNothing);

    await tester.tap(find.byKey(homeTabKey(HomeTab.settings)));
    await tester.pumpAndSettle();
    expect(find.byType(SettingsScreen), findsOne);
    expect(find.byType(BackButton), findsNothing);
    expect(find.byKey(addGameKey), findsNothing);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(SettingsScreen), findsNothing);
    expect(find.byKey(addGameKey), findsOne);
  });

  testWidgets('the Settings tab reads again what changed elsewhere', (
    tester,
  ) async {
    final store = LlmConfigStore(FakeSecureStorage());
    final session = AnalysisSession(engine: FakeEngine());
    addTearDown(session.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          session: session,
          configStore: store,
          library: await loadedLibrary([_wonPgn]),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(homeTabKey(HomeTab.settings)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(homeTabKey(HomeTab.analyze)));
    await tester.pumpAndSettle();

    // Saved by the Find screen, say, while the tab is kept out of sight.
    await store.save(
      LlmConfig(
        accounts: const [PlayerAccount(GameSite.lichess, 'Queen_Walker_Test')],
      ),
    );
    await tester.tap(find.byKey(homeTabKey(HomeTab.settings)));
    await tester.pumpAndSettle();
    expect(find.text('Queen_Walker_Test'), findsOne);
    // A save here keeps it.
    await tester.tap(find.byKey(criticalMovesSwitchKey));
    await tester.pumpAndSettle();
    expect((await store.load()).accounts, hasLength(1));
  });

  test('a game is listed under the day or month it was opened', () {
    final now = DateTime(2026, 11, 29, 9);
    expect(libraryDayLabel(DateTime(2026, 11, 29, 1), now: now), 'Today');
    expect(libraryDayLabel(DateTime(2026, 11, 28, 23), now: now), 'Yesterday');
    expect(libraryDayLabel(DateTime(2026, 11, 2), now: now), 'November');
    expect(libraryDayLabel(DateTime(2025, 12, 2), now: now), 'December 2025');
  });

  group('libraryTimeLabel', () {
    final now = DateTime(2026, 8, 18, 12);
    String label(Duration ago) => libraryTimeLabel(now.subtract(ago), now: now);

    test('is short, then the date', () {
      expect(label(const Duration(seconds: 20)), 'just now');
      expect(label(const Duration(minutes: 5)), '5 min ago');
      expect(label(const Duration(hours: 1)), '1 h ago');
      expect(label(const Duration(hours: 23)), '23 h ago');
      expect(label(const Duration(days: 1)), 'yesterday');
      expect(label(const Duration(hours: 37)), '16 Aug');
      expect(label(const Duration(days: 3)), '15 Aug');
      expect(label(const Duration(days: 800)), '9 Jun 2024');
    });

    test('a clock that went backwards still reads', () {
      expect(label(const Duration(days: -2)), 'just now');
    });
  });
}

/// Holds every save until [gate] completes.
class _SlowStore extends FakeLibraryStore {
  _SlowStore() : super(const []);

  final gate = Completer<void>();

  @override
  Future<void> save(List<SavedGame> games) async {
    await gate.future;
    await super.save(games);
  }
}
