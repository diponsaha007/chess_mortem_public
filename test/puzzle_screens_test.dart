import 'dart:io';

import 'package:chess_mortem/widgets/material_bar.dart';
import 'package:chess_mortem/puzzles/puzzle_repeats.dart';
import 'package:chess_mortem/feedback/move_sounds.dart';
import 'package:chess_mortem/analysis/analysis_session.dart';
import 'package:chess_mortem/appearance/app_theme.dart';
import 'package:chess_mortem/model/eval.dart';
import 'package:chess_mortem/model/game_library.dart';
import 'package:chess_mortem/puzzles/puzzle.dart';
import 'package:chess_mortem/puzzles/puzzle_library.dart';
import 'package:chess_mortem/puzzles/puzzle_progress.dart';
import 'package:chess_mortem/puzzles/puzzle_set.dart';
import 'package:chess_mortem/puzzles/puzzle_themes.dart';
import 'package:chess_mortem/screens/home_screen.dart';
import 'package:chess_mortem/screens/puzzle_rating_screen.dart';
import 'package:chess_mortem/screens/puzzle_screen.dart';
import 'package:chess_mortem/screens/puzzle_themes_screen.dart';
import 'package:chess_mortem/screens/puzzles_screen.dart';
import 'package:chess_mortem/widgets/mini_board.dart';
import 'package:chessground/chessground.dart' show Chessboard;
import 'package:dartchess/dartchess.dart' hide File;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes/fake_config_store.dart';
import 'fakes/fake_engine.dart';
import 'fakes/fake_library_store.dart';

/// Back-rank mate in 2 for White: 1.Qxe8+ Qxe8 2.Rxe8#.
const _fen = '4r1k1/5ppp/3q4/8/8/8/4QPPP/4R1K1 b - - 0 1';
const _moves = ['d6d7', 'e2e8', 'd7e8', 'e1e8'];

class _RecordingPlayer implements SoundPlayer {
  final played = <MoveSound>[];

  @override
  void play(MoveSound sound) => played.add(sound);

  @override
  void dispose() {}
}

class MemoryPuzzleStore extends PuzzleStore {
  final Map<String, Object?> files = {};
  final Set<String> damaged = {};

  @override
  Future<Object?> read(String name) async {
    if (damaged.contains(name)) throw const FormatException('damaged');
    return files[name];
  }

  @override
  Future<void> write(String name, Object? json) async => files[name] = json;
}

PuzzleSet _set() => PuzzleSet.decode(
  PuzzleSet.encode([
    for (final (id, rating, themes) in [
      ('a1', 1500, ['fork', 'endgame', 'short']),
      ('a2', 1450, ['pin', 'endgame', 'short']),
      ('a3', 1520, ['mate', 'mateIn2', 'middlegame', 'short']),
      ('a4', 1480, ['zugzwang', 'endgame', 'short']),
    ])
      BundledPuzzle(
        id: id,
        fen: _fen,
        moves: _moves,
        rating: rating,
        themes: themes,
      ),
  ]),
);

Puzzle _mine() => const Puzzle(
  id: 'g:1:2',
  fen: _fen,
  moves: _moves,
  themes: ['mate', 'mateIn2', 'short'],
  origin: GamePuzzleOrigin(
    gameId: '1',
    ply: 2,
    source: GamePuzzleSource.afterSlip,
    slipper: Side.black,
    found: false,
    white: 'Ann_Test',
    black: 'Bo_Test',
    userSide: Side.black,
    stepWinPcts: [97, 97],
  ),
);

Future<PuzzleLibrary> _library({List<Puzzle> mine = const []}) async {
  final library = PuzzleLibrary(store: MemoryPuzzleStore(), set: _set());
  await library.load();
  if (mine.isNotEmpty) await library.addGamePuzzles('1', mine);
  return library;
}

void _size(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Future<void> _pump(WidgetTester tester, Widget screen) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: appTheme(),
      home: Material(child: screen),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _pumpPuzzles(WidgetTester tester, PuzzleLibrary library) =>
    _pump(tester, PuzzlesScreen(library: library));

Future<void> _pumpPuzzle(
  WidgetTester tester,
  PuzzleLibrary library,
  Puzzle puzzle, {
  EvaluatePosition? evaluate,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: PuzzleScreen(library: library, puzzle: puzzle, evaluate: evaluate),
    ),
  );
  await tester.pump(setupDelay);
  await tester.pump();
}

void _play(WidgetTester tester, String uci) {
  tester.widget<Chessboard>(find.byType(Chessboard)).onMove!(
    Move.parse(uci)!,
    viaDragAndDrop: false,
  );
}

const _sizes = [Size(320, 568), Size(360, 640), Size(412, 915), Size(844, 390)];

void main() {
  for (final size in _sizes) {
    testWidgets('the Puzzles tab lays out at $size', (tester) async {
      _size(tester, size);
      for (final mine in [
        <Puzzle>[],
        [_mine()],
      ]) {
        await _pumpPuzzles(tester, await _library(mine: mine));
        expect(find.byKey(puzzleRatingRowKey), findsOneWidget);
        // Nothing to say before the first attempt.
        expect(find.text('–'), findsNWidgets(2));
        for (final kind in PuzzleKind.values) {
          await tester.tap(find.byKey(puzzleKindKey(kind)));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('the themes lay out at $size', (tester) async {
      _size(tester, size);
      final library = await _library();
      await _pump(tester, PuzzleThemesScreen(library: library));
      expect(find.text('Use all puzzles'), findsOneWidget);
      // A pictured tactic is a tile, the rest are rows.
      expect(find.byKey(themeKey('fork')), findsOneWidget);
      await tester.scrollUntilVisible(
        find.byKey(themeKey('zugzwang')),
        100,
        scrollable: find
            .descendant(
              of: find.byType(CustomScrollView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('a puzzle is solved at $size', (tester) async {
      _size(tester, size);
      final library = await _library();
      await _pumpPuzzle(tester, library, Puzzle.bundled(_set().puzzleAt(2)));
      expect(find.text('White to move'), findsOneWidget);
      // Neither how hard it is nor what it is about.
      expect(find.text('Rated puzzle'), findsOneWidget);
      expect(find.textContaining('1520'), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(puzzleThemesKey),
          matching: find.byType(Text),
        ),
        findsNothing,
      );
      // One box: how many moves there are is not told.
      expect(find.byKey(puzzleStepKey(0)), findsOneWidget);
      expect(find.byKey(puzzleStepKey(1)), findsNothing);
      final boardSize = tester.getSize(find.byType(Chessboard));
      expect(boardSize.width, greaterThan(200));

      _play(tester, 'e2e8');
      await tester.pump();
      expect(find.text('Right, keep going'), findsOneWidget);
      expect(find.byKey(puzzleRightMarkKey), findsOneWidget);
      await tester.pump(replyDelay);
      expect(find.byKey(puzzleStepKey(1)), findsOneWidget);
      _play(tester, 'e1e8');
      await tester.pump();
      expect(find.text('Solved'), findsOneWidget);
      expect(find.text('Both moves found'), findsOneWidget);
      expect(find.byKey(puzzleDeltaKey), findsOneWidget);
      expect(find.text('Mate in 2'), findsOneWidget);
      expect(find.byKey(puzzleNextKey), findsOneWidget);
      // Every state keeps the board's size.
      expect(tester.getSize(find.byType(Chessboard)), boardSize);
      expect(library.progress.solvedCount, 1);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('large text fits the solve screen and the tab', (tester) async {
    _size(tester, const Size(360, 640));
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final library = await _library(mine: [_mine()]);
    await _pumpPuzzles(tester, library);
    expect(tester.takeException(), isNull);
    await _pumpPuzzle(tester, library, _mine());
    expect(tester.takeException(), isNull);
  });

  testWidgets('the two kinds stay in place; the user\'s own lead', (
    tester,
  ) async {
    _size(tester, const Size(384, 832));
    final library = await _library(mine: [_mine()]);
    await _pumpPuzzles(tester, library);
    Finder inCard(String text) => find.descendant(
      of: find.byKey(puzzleNextCardKey),
      matching: find.text(text),
    );
    Finder inRow(String text) => find.descendant(
      of: find.byKey(myPuzzleKey(_mine().id)),
      matching: find.text(text),
    );
    expect(find.text('Your games · 1'), findsOneWidget);
    expect(inCard('1 new'), findsOneWidget);
    expect(inCard('Move 2 · Opponent missed it'), findsOneWidget);
    // Both players are named.
    expect(inCard('Ann_Test vs Bo_Test'), findsOneWidget);
    expect(find.text('0 of 1 solved'), findsOneWidget);
    expect(inRow('New'), findsOneWidget);

    library.record(_mine(), solved: true, hinted: false, practice: false);
    await tester.pumpAndSettle();
    // Nothing waits: the list stays, and never reads as a wait.
    expect(find.text('Your games'), findsOneWidget);
    expect(find.byKey(puzzleNextCardKey), findsNothing);
    expect(inRow('Solved'), findsOneWidget);
    expect(find.text('1 of 1 solved'), findsOneWidget);
    expect(find.textContaining('tomorrow'), findsNothing);

    await tester.tap(find.byKey(puzzleKindKey(PuzzleKind.rated)));
    await tester.pumpAndSettle();
    expect(inCard('All themes'), findsOneWidget);
    expect(inCard('4'), findsOneWidget);
    expect(find.byKey(myPuzzleKey(_mine().id)), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('any of the user\'s own opens from the list, due or not', (
    tester,
  ) async {
    _size(tester, const Size(384, 832));
    final library = await _library(mine: [_mine()]);
    library.record(_mine(), solved: false, hinted: false, practice: false);
    await _pumpPuzzles(tester, library);
    await tester.tap(find.byKey(puzzleKindKey(PuzzleKind.mine)));
    await tester.pumpAndSettle();
    expect(find.text('Failed'), findsOneWidget);
    await tester.tap(find.byKey(myPuzzleKey(_mine().id)));
    await tester.pumpAndSettle();
    expect(find.byType(PuzzleScreen), findsOneWidget);
  });

  testWidgets('new puzzles from a game show when the tab comes back', (
    tester,
  ) async {
    _size(tester, const Size(384, 832));
    final library = await _library();
    Future<void> show({required bool active}) =>
        _pump(tester, PuzzlesScreen(library: library, active: active));
    await show(active: true);
    expect(find.byKey(puzzleThemesButtonKey), findsOneWidget);
    await show(active: false);
    await library.addGamePuzzles('1', [_mine()]);
    await show(active: true);
    expect(find.byKey(myPuzzleKey(_mine().id)), findsOneWidget);
  });

  testWidgets('with none of their own it says how to get some', (tester) async {
    _size(tester, const Size(384, 832));
    await _pumpPuzzles(tester, await _library());
    await tester.tap(find.byKey(puzzleKindKey(PuzzleKind.mine)));
    await tester.pumpAndSettle();
    expect(find.textContaining('None yet.'), findsOneWidget);
  });

  testWidgets('the rated puzzle stays put until it is tried', (tester) async {
    _size(tester, const Size(384, 832));
    final library = await _library();
    await _pumpPuzzles(tester, library);
    final first = library.nextRated()!.puzzle;
    expect(find.textContaining('Rated ${first.rating}'), findsNothing);
    await tester.tap(find.byKey(puzzleSolveKey));
    await tester.pumpAndSettle();
    expect(find.byType(PuzzleScreen), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    // Looked at, not tried: the same one.
    expect(library.nextRated()!.puzzle.id, first.id);
    library.record(first, solved: true, hinted: false, practice: false);
    expect(library.nextRated()!.puzzle.id, isNot(first.id));
  });

  testWidgets('a set that cannot be read says so and can be retried', (
    tester,
  ) async {
    _size(tester, const Size(384, 832));
    final library = PuzzleLibrary(
      store: MemoryPuzzleStore(),
      loadSet: () async => throw const FormatException('no file'),
    );
    await library.load();
    await tester.pump();
    await _pumpPuzzles(tester, library);
    expect(find.text('Puzzles could not be loaded.'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
  });

  testWidgets('OR inside a group, AND across groups, on screen', (
    tester,
  ) async {
    _size(tester, const Size(384, 832));
    final library = await _library();
    await _pump(tester, PuzzleThemesScreen(library: library));
    await tester.tap(find.byKey(themeKey('fork')));
    await tester.pumpAndSettle();
    expect(find.text('Use 1 puzzle'), findsOneWidget);
    await tester.tap(find.byKey(themeKey('pin')));
    await tester.pumpAndSettle();
    expect(find.text('Use 2 puzzles'), findsOneWidget);
    // The tab counts its picks.
    expect(
      find.descendant(
        of: find.byKey(themeTabKey(ThemeGroup.tactics)),
        matching: find.text('2'),
      ),
      findsOneWidget,
    );
    // Middlegame has no fork or pin: nothing happens.
    await tester.tap(find.byKey(themeTabKey(ThemeGroup.phase)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(themeKey('middlegame')));
    await tester.pumpAndSettle();
    expect(library.progress.selectedThemes, {'fork', 'pin'});
    await tester.tap(find.byKey(clearThemesKey));
    await tester.pumpAndSettle();
    expect(find.text('Use all puzzles'), findsOneWidget);
  });

  testWidgets('the rating screen: chart, results, a puzzle again', (
    tester,
  ) async {
    _size(tester, const Size(384, 832));
    final library = await _library(mine: [_mine()]);
    library.record(
      Puzzle.bundled(_set().puzzleAt(0)),
      solved: true,
      hinted: false,
      practice: false,
    );
    library.record(_mine(), solved: false, hinted: false, practice: false);
    await _pumpPuzzles(tester, library);
    expect(find.text('+20'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(puzzleRatingRowKey),
        matching: find.text('Total solved'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(puzzleRatingRowKey),
        matching: find.text('1'),
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(puzzleRatingRowKey));
    await tester.pumpAndSettle();
    expect(find.byType(PuzzleRatingScreen), findsOneWidget);
    expect(find.text('1 solved, 0 failed'), findsOneWidget);
    expect(find.byKey(puzzleChartKey), findsOneWidget);
    expect(find.text('Today'), findsOneWidget);
    expect(find.textContaining('rated puzzle'), findsNothing);
    expect(find.text('Fork'), findsOneWidget);
    expect(find.text('Solved · rated 1500'), findsOneWidget);
    expect(
      find.text('Move 2 · Opponent missed it · vs Ann_Test'),
      findsOneWidget,
    );
    expect(find.text('Failed · from your games'), findsOneWidget);
    expect(find.byType(MiniBoard), findsNWidgets(2));
    await tester.tap(find.text('Fork'));
    await tester.pumpAndSettle();
    expect(find.text('Practice'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('every past puzzle is kept, 30 more at each Load more', (
    tester,
  ) async {
    _size(tester, const Size(360, 640));
    final library = await _library();
    for (var i = 0; i < 70; i++) {
      library.record(
        Puzzle.bundled(_set().puzzleAt(0)),
        solved: true,
        hinted: false,
        practice: true,
      );
    }
    expect(
      PuzzleProgress.fromJson(library.progress.toJson()).recent,
      hasLength(70),
    );
    await _pump(tester, PuzzleRatingScreen(library: library, onOpen: (_) {}));
    int items() => tester
        .widget<ListView>(find.byType(ListView))
        .childrenDelegate
        .estimatedChildCount!;
    final button = find.byKey(puzzleLoadMoreKey);
    final first = items();
    for (final added in [30, 39]) {
      await tester.scrollUntilVisible(button, 800);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(items(), first + added);
    }
    // All 70 are listed: no button.
    await tester.drag(find.byType(ListView), const Offset(0, -20000));
    await tester.pumpAndSettle();
    expect(button, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the rating screen before the first puzzle', (tester) async {
    _size(tester, const Size(320, 568));
    await _pump(
      tester,
      PuzzleRatingScreen(library: await _library(), onOpen: (_) {}),
    );
    expect(find.text('Solve a puzzle to start your rating.'), findsOneWidget);
    expect(find.byKey(puzzleChartKey), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the solution fails it; a tap on a box shows that move', (
    tester,
  ) async {
    _size(tester, const Size(384, 832));
    final library = await _library();
    await _pumpPuzzle(tester, library, Puzzle.bundled(_set().puzzleAt(2)));
    await tester.tap(find.byKey(puzzleSolutionKey));
    for (var i = 0; i < 4; i++) {
      await tester.pump(replyDelay);
    }
    expect(find.text('Failed'), findsOneWidget);
    expect(find.text('0 of 2 moves found'), findsOneWidget);
    expect(find.text('Rated puzzle · 1520'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(puzzleThemesKey),
        matching: find.byType(Text),
      ),
      findsWidgets,
    );
    expect(library.progress.failedCount, 1);
    Chessboard board() => tester.widget<Chessboard>(find.byType(Chessboard));
    final end = board().controller.game.fen;
    await tester.tap(find.byKey(puzzleStepKey(0)));
    await tester.pumpAndSettle();
    expect(board().controller.game.fen, isNot(end));
    await tester.tap(find.byKey(puzzleStepKey(1)));
    await tester.pumpAndSettle();
    expect(board().controller.game.fen, end);
  });

  testWidgets('a hint names the idea, then rings the piece', (tester) async {
    _size(tester, const Size(384, 832));
    await _pumpPuzzle(
      tester,
      await _library(),
      Puzzle.bundled(_set().puzzleAt(2)),
    );
    await tester.tap(find.byKey(puzzleHintKey));
    await tester.pump();
    expect(find.text('Look for a mate'), findsOneWidget);
    expect(find.textContaining('hinted'), findsNothing);
    await tester.tap(find.text('Show the piece'));
    await tester.pump();
    expect(find.text('Move the circled piece'), findsOneWidget);
    expect(
      tester.widget<Chessboard>(find.byType(Chessboard)).shapes,
      isNotEmpty,
    );
  });

  testWidgets('a wrong move is marked and can be tried again', (tester) async {
    _size(tester, const Size(360, 640));
    final library = await _library();
    await _pumpPuzzle(tester, library, Puzzle.bundled(_set().puzzleAt(0)));
    _play(tester, 'e2e4');
    await tester.pump();
    expect(find.byKey(puzzleWrongMarkKey), findsOneWidget);
    expect(find.text('Not this one'), findsOneWidget);
    expect(find.text('Qe4'), findsOneWidget);
    // The fail is recorded at once: leaving now still counts.
    expect(library.progress.failedCount, 1);
    await tester.tap(find.byKey(puzzleTryAgainKey));
    await tester.pump();
    _play(tester, 'e2e8');
    await tester.pump(replyDelay);
    _play(tester, 'e1e8');
    await tester.pump();
    expect(find.text('Failed'), findsOneWidget);
    expect(find.text('1 of 2 moves found'), findsOneWidget);
  });

  testWidgets('a puzzle from the games: its source, the engine, not rated', (
    tester,
  ) async {
    _size(tester, const Size(390, 844));
    final library = await _library(mine: [_mine()]);
    // Another move as good as the engine's.
    await _pumpPuzzle(
      tester,
      library,
      _mine(),
      evaluate: (_) async =>
          const EngineEval(mateIn: 3, bestMoveUci: 'a1a2', depth: 15),
    );
    expect(
      find.text('Move 2 · Opponent missed it · vs Ann_Test'),
      findsOneWidget,
    );
    _play(tester, 'e2e7');
    await tester.pump();
    await tester.pump();
    expect(find.text('That works too'), findsOneWidget);
    expect(find.byKey(puzzleDeltaKey), findsNothing);
    expect(library.progress.ratedCount, 0);
    expect(library.progress.cards[_mine().id]?.box, 2);
    // None of theirs is left to go on to.
    expect(find.text('Done'), findsOneWidget);
    // No game to open here.
    expect(find.byKey(puzzleOpenGameKey), findsNothing);
  });

  testWidgets('home: the tab\'s badge, a puzzle, and its game', (tester) async {
    _size(tester, const Size(390, 844));
    final puzzles = await _library(mine: [_mine()]);
    final games = GameLibrary(store: FakeLibraryStore(const []));
    await games.load();
    await games.add('[White "Ann_Test"]\n[Black "Bo_Test"]\n\n1. e4 e5 *');
    final session = AnalysisSession(engine: FakeEngine(), puzzles: puzzles);
    addTearDown(session.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          session: session,
          configStore: FakeConfigStore(hasKey: false),
          library: games,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final tab = find.byKey(homeTabKey(HomeTab.puzzles));
    expect(find.descendant(of: tab, matching: find.text('1')), findsWidgets);
    await tester.tap(tab);
    await tester.pumpAndSettle();
    expect(find.byType(PuzzlesScreen), findsOneWidget);
    await tester.tap(find.byKey(puzzleSolveKey));
    await tester.pumpAndSettle();
    expect(find.byType(PuzzleScreen), findsOneWidget);
    // Its game is not in this library, so the end offers no Open game.
    await tester.tap(find.byKey(puzzleSolutionKey));
    for (var i = 0; i < 4; i++) {
      await tester.pump(replyDelay);
    }
    expect(find.text('Failed'), findsOneWidget);
    expect(find.textContaining('again'), findsNothing);
    expect(find.byKey(puzzleOpenGameKey), findsNothing);
    await tester.tap(find.byKey(puzzleNextKey));
    await tester.pumpAndSettle();
    expect(find.byType(PuzzlesScreen), findsOneWidget);
    expect(find.descendant(of: tab, matching: find.text('1')), findsNothing);
  });

  test('no puzzle screen or model names a site', () {
    final files = [
      ...Directory('lib/puzzles').listSync().whereType<File>(),
      for (final name in [
        'puzzles',
        'puzzle',
        'puzzle_themes',
        'puzzle_rating',
      ])
        File('lib/screens/${name}_screen.dart'),
    ];
    for (final file in files) {
      final text = file.readAsStringSync().toLowerCase();
      expect(text, isNot(contains('lichess')), reason: file.path);
      expect(text, isNot(contains('chess.com')), reason: file.path);
    }
  });

  test('a damaged record is never saved over', () async {
    final store = MemoryPuzzleStore()..damaged.add('progress');
    final library = PuzzleLibrary(store: store, set: _set());
    await library.load();
    library.toggleTheme('fork');
    await library.flush();
    expect(store.files.containsKey('progress'), isFalse);
  });

  testWidgets('the sounds: a wrong move, then each move, then solved', (
    tester,
  ) async {
    _size(tester, const Size(360, 640));
    final player = _RecordingPlayer();
    Future<void> open({required int at}) async {
      await tester.pumpWidget(
        MoveSoundsScope(
          sounds: MoveSounds(player: player),
          child: MaterialApp(
            home: PuzzleScreen(
              key: ValueKey(at),
              library: await _library(),
              puzzle: Puzzle.bundled(_set().puzzleAt(at)),
            ),
          ),
        ),
      );
      await tester.pump(setupDelay);
      await tester.pump();
      player.played.clear();
    }

    await open(at: 0);
    _play(tester, 'e2e4');
    await tester.pump();
    expect(player.played, [MoveSound.failed]);

    await open(at: 1);
    _play(tester, 'e2e8');
    await tester.pump(replyDelay);
    _play(tester, 'e1e8');
    await tester.pump();
    expect(player.played, [
      MoveSound.check,
      MoveSound.capture,
      MoveSound.solved,
    ]);
  });

  testWidgets('both sides\' material, as the board stands', (tester) async {
    _size(tester, const Size(360, 640));
    await _pumpPuzzle(
      tester,
      await _library(),
      Puzzle.bundled(_set().puzzleAt(0)),
    );
    List<MaterialBar> bars() =>
        tester.widgetList<MaterialBar>(find.byType(MaterialBar)).toList();
    // The solver's is below the board, as it plays.
    expect(bars().map((b) => b.side), [Side.black, Side.white]);
    final before = bars().first.board;
    _play(tester, 'e2e8');
    await tester.pump(replyDelay);
    expect(bars().first.board, isNot(before));
    // The queen is gone, and a white rook has not got it back yet.
    expect(find.text('+4'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('a game added again keeps its puzzles\' record', () async {
    final store = MemoryPuzzleStore();
    final library = PuzzleLibrary(store: store, set: _set());
    await library.load();
    await library.addGamePuzzles('1', [_mine()]);
    library.record(_mine(), solved: true, hinted: false, practice: false);
    final built = library.lastBuild.value;

    final again = Puzzle.fromJson({
      ..._mine().toJson(),
      'id': 'g:2:2',
      'origin': {..._mine().origin!.toJson(), 'game': '2'},
    })!;
    await library.addGamePuzzles('2', [again]);
    expect(library.mine.single.id, 'g:2:2');
    expect(library.progress.cards['g:2:2']?.box, 2);
    expect(library.progress.attempted('g:1:2'), isFalse);
    expect(library.waitingMineCount, 0);
    // Nothing new to announce.
    expect(library.lastBuild.value, same(built));

    // Copies stored before are joined when the files are read.
    store.files['mine'] = {
      'puzzles': [again.toJson(), _mine().toJson()],
      'built': {'1': 1, '2': 1},
    };
    final reopened = PuzzleLibrary(store: store, set: _set());
    await reopened.load();
    expect(reopened.mine.single.id, 'g:2:2');
    expect(reopened.progress.cards['g:2:2']?.box, 2);
  });

  test('a puzzle inside another\'s line is dropped; a damaged one kept', () {
    final setup = _mine().setupPosition;
    final first = setup.play(Move.parse(_moves[0])!);
    final second = first.play(Move.parse(_moves[1])!);
    Puzzle part(String game, int ply) => Puzzle.fromJson({
      ..._mine().toJson(),
      'id': 'g:$game:$ply',
      'fen': second.fen,
      'moves': _moves.sublist(2),
      'origin': {..._mine().origin!.toJson(), 'game': game, 'ply': ply},
    })!;
    const damaged = Puzzle(id: 'x', fen: 'x', moves: [], themes: []);
    expect(
      [
        for (final p in withoutRepeats([
          _mine(),
          part('1', 4),
          part('2', 6),
          damaged,
        ], PuzzleProgress()))
          p.id,
      ],
      ['g:1:2', 'g:2:6', 'x'],
    );
  });

  testWidgets('a solved puzzle keeps its star', (tester) async {
    _size(tester, const Size(390, 844));
    final library = await _library();
    await _pumpPuzzle(tester, library, Puzzle.bundled(_set().puzzleAt(2)));
    _play(tester, 'e2e8');
    await tester.pump(replyDelay);
    _play(tester, 'e1e8');
    await tester.pump();
    expect(find.byKey(puzzleRightMarkKey), findsOneWidget);
    // Back to the solver's own first move: a star there too.
    await tester.tap(find.byKey(puzzleStepKey(0)));
    await tester.pumpAndSettle();
    expect(find.byKey(puzzleRightMarkKey), findsOneWidget);
  });

  test('progress survives the store', () async {
    final store = MemoryPuzzleStore();
    final library = PuzzleLibrary(store: store, set: _set());
    await library.load();
    library.toggleTheme('fork');
    library.record(
      Puzzle.bundled(_set().puzzleAt(0)),
      solved: true,
      hinted: false,
      practice: false,
    );
    await library.flush();
    final again = PuzzleLibrary(store: store, set: _set());
    await again.load();
    expect(again.progress.selectedThemes, {'fork'});
    expect(again.progress.ratedCount, 1);
    expect(again.progress.shownRating, isNot(startingRating));
  });
}
