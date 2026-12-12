import 'dart:async';
import 'dart:io';

import 'package:chess_mortem/analysis/analysis_session.dart';
import 'package:chess_mortem/model/board_setup.dart';
import 'package:chess_mortem/model/game_library.dart';
import 'package:chess_mortem/platform/incoming_pgn.dart';
import 'package:chess_mortem/screens/board_screen.dart';
import 'package:chess_mortem/screens/board_setup_screen.dart';
import 'package:chess_mortem/screens/home_screen.dart';
import 'package:chess_mortem/screens/picture_import.dart';
import 'package:chess_mortem/vision/board_finder.dart' show Box;
import 'package:chess_mortem/vision/picture_board.dart';
import 'package:chess_mortem/vision/picture_reader.dart';
import 'package:chessground/chessground.dart' show ChessboardEditor;
import 'package:dartchess/dartchess.dart' hide File;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes/fake_analysis_store.dart';
import 'fakes/fake_config_store.dart';
import 'fakes/fake_engine.dart';
import 'fakes/fake_library_store.dart';

const _endgame = '8/8/4k3/8/8/4K3/4P3/8 w - - 0 1';

/// A picture's board: an endgame with no pawn of Black's, so the side at
/// the bottom is unknown, and d4 unsure.
PictureBoard _found() => PictureBoard(
  board: Board.parseFen('4k3/8/8/8/8/8/4P3/4K3'),
  unsure: SquareSet.fromSquare(Square.d4),
  viewedFrom: null,
  reliable: false,
  box: const Box(0, 0, 8, 8),
);

/// A reader that answers [outcome] at once, or waits for Cancel.
PictureReaderFn _reader(PictureOutcome? outcome, {List<Uint8List>? read}) =>
    (bytes) {
      read?.add(bytes);
      final done = Completer<PictureOutcome>();
      if (outcome != null) done.complete(outcome);
      return PictureReading(done.future, () {
        if (!done.isCompleted) done.complete(const ReadCancelled());
      });
    };

final _picked = Uint8List.fromList([1, 2, 3]);

Future<AnalysisSession> _pumpHome(
  WidgetTester tester, {
  Size size = const Size(360, 740),
  PictureReaderFn? read,
  IncomingPgn? incoming,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final main = AnalysisSession(engine: FakeEngine());
  addTearDown(main.dispose);
  final library = GameLibrary(store: FakeLibraryStore(const []));
  await library.load();
  await tester.pumpWidget(
    MaterialApp(
      home: HomeScreen(
        session: main,
        configStore: FakeConfigStore(hasKey: false),
        library: library,
        incoming: incoming,
        pickPicture: () async => _picked,
        readPicture: read ?? _reader(const NoBoardFound()),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return main;
}

Future<AnalysisSession> _openBoardTab(WidgetTester tester) async {
  await tester.tap(find.byKey(homeTabKey(HomeTab.board)));
  await tester.pumpAndSettle();
  return tester.widget<BoardScreen>(find.byType(BoardScreen)).session;
}

void main() {
  group('AnalysisSession.freeBoard', () {
    test('reads and writes the main session\'s settings', () {
      final main = AnalysisSession(
        engine: FakeEngine(),
        searchDepth: 12,
        ranksAlternatives: false,
        playerNames: ['Someone_Test'],
      );
      final free = AnalysisSession.freeBoard(main);
      expect(free.isFreeBoard, isTrue);
      expect(main.isFreeBoard, isFalse);
      expect(free.searchDepth, 12);
      expect(free.ranksAlternatives, isFalse);

      main.searchDepth = 18;
      expect(free.searchDepth, 18);
      // Settings opened from the free board's menu reach the main session.
      free.ranksAlternatives = true;
      free.playerNames = ['Other_Test'];
      expect(main.ranksAlternatives, isTrue);
      expect(main.playerNames, ['Other_Test']);
    });

    test('shares the engine and leaves it to the main session', () {
      final engine = FakeEngine();
      final main = AnalysisSession(engine: engine);
      final free = AnalysisSession.freeBoard(main);
      expect(identical(free.engine, engine), isTrue);
      free.dispose();
      expect(engine.disposeCount, 0);
      main.dispose();
      expect(engine.disposeCount, 1);
    });

    test(
      'a position loads with no moves, and moves played are judged',
      () async {
        final engine = FakeEngine();
        final free = AnalysisSession.freeBoard(AnalysisSession(engine: engine));
        await free.loadPosition(_endgame);
        expect(free.loadError, isNull);
        expect(free.tree.mainline, isEmpty);
        expect(free.tree.root.position.fen, _endgame);
        expect(free.tree.root.eval, isNotNull);

        final node = await free.playMove(Move.parse('e3d4')!);
        expect(node.san, 'Kd4');
        expect(node.eval, isNotNull);
        expect(node.classification, isNotNull);
        // A free board is never saved or cut into puzzles.
        expect(free.gameId, isNull);
        expect(free.puzzles, isNull);
      },
    );

    test('nothing played on it reaches the main session\'s store', () async {
      final store = FakeAnalysisStore();
      final main = AnalysisSession(engine: FakeEngine(), store: store);
      final free = AnalysisSession.freeBoard(main);
      await free.loadPosition(Chess.initial.fen);
      await free.playMove(Move.parse('e2e4')!);
      await free.playMove(Move.parse('e7e5')!);
      await pumpEventQueue();
      expect(store.saves, 0);
      expect(store.files, isEmpty);
    });

    test('a new position replaces the moves played', () async {
      final free = AnalysisSession.freeBoard(
        AnalysisSession(engine: FakeEngine()),
      );
      await free.loadPosition(Chess.initial.fen);
      await free.playMove(Move.parse('e2e4')!);
      expect(free.tree.mainline, hasLength(1));
      await free.loadPosition(Chess.initial.fen);
      expect(free.tree.mainline, isEmpty);
      expect(free.current, same(free.tree.root));
    });
  });

  for (final size in const [Size(320, 568), Size(360, 740)]) {
    testWidgets('the Board tab is a free board at $size', (tester) async {
      final main = await _pumpHome(tester, size: size);
      final board = await _openBoardTab(tester);
      expect(tester.takeException(), isNull);
      expect(board.isFreeBoard, isTrue);
      expect(board.tree.root.position.fen, Chess.initial.fen);
      // The main session, which games open in, is left alone.
      expect(main.tree.root.children, isEmpty);
      // No game to sum up or share; it is set up instead.
      expect(find.byTooltip('Game summary'), findsNothing);
      // Settings is the tab bar's; the board does not repeat it.
      expect(
        find.descendant(
          of: find.byType(BoardScreen),
          matching: find.byTooltip('Settings'),
        ),
        findsNothing,
      );
      expect(find.byKey(homeTabKey(HomeTab.settings)), findsOne);
      expect(find.byKey(boardFromPictureKey), findsOne);
      expect(find.byKey(editPositionKey), findsOne);
      expect(find.byType(BackButton), findsNothing);

      // Back from the Board tab returns to Games.
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(BoardScreen), findsNothing);
    });

    testWidgets('a picture is checked, then played on, at $size', (
      tester,
    ) async {
      final image = await tester.runAsync(
        () => createTestImage(width: 8, cache: false),
      );
      final read = <Uint8List>[];
      await _pumpHome(
        tester,
        size: size,
        read: _reader(BoardFound(_found(), image!), read: read),
      );
      final board = await _openBoardTab(tester);

      await tester.tap(find.byKey(boardFromPictureKey));
      await tester.pumpAndSettle();
      expect(read.single, _picked);
      expect(find.byType(BoardSetupScreen), findsOne);
      expect(tester.takeException(), isNull);
      expect(find.text('Check the position'), findsOne);
      expect(find.text('1 square to check'), findsOne);
      // No pawn of Black's: the side at the bottom is asked, not guessed.
      expect(find.text('Black at the bottom? Turn the pieces round'), findsOne);
      expect(find.byKey(setupPictureKey), findsOne);

      // A picture does not say whose move it is.
      expect(
        tester.widget<FilledButton>(find.byKey(setupAnalyzeKey)).onPressed,
        isNull,
      );
      expect(find.text('Choose who moves next.'), findsOne);
      // The smallest phone scrolls to reach the controls.
      await tester.ensureVisible(find.text('Black'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Black'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(setupAnalyzeKey));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(setupAnalyzeKey));
      await tester.pumpAndSettle();

      expect(find.byType(BoardSetupScreen), findsNothing);
      expect(board.tree.root.position.fen, '4k3/8/8/8/8/8/4P3/4K3 b - - 0 1');
    });
  }

  testWidgets('turning the pieces round turns the marks too', (tester) async {
    final image = await tester.runAsync(
      () => createTestImage(width: 8, cache: false),
    );
    await _pumpHome(tester, read: _reader(BoardFound(_found(), image!)));
    await _openBoardTab(tester);
    await tester.tap(find.byKey(boardFromPictureKey));
    await tester.pumpAndSettle();

    Iterable<Square> marked() => tester
        .widget<ChessboardEditor>(find.byType(ChessboardEditor))
        .squareHighlights
        .keys;
    expect(marked(), [Square.d4]);

    await tester.tap(find.byKey(setupTurnPiecesKey));
    await tester.pumpAndSettle();
    expect(marked(), [Square.e5]);
    await tester.tap(find.text('White'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(setupAnalyzeKey));
    await tester.pumpAndSettle();
    final board = tester.widget<BoardScreen>(find.byType(BoardScreen)).session;
    // Each piece keeps its colour; only the squares turn.
    expect(board.tree.root.position.fen, '3K4/3P4/8/8/8/8/8/3k4 w - - 0 1');
  });

  testWidgets('Cancel stops the read and opens nothing', (tester) async {
    await _pumpHome(tester, read: _reader(null));
    final board = await _openBoardTab(tester);
    await tester.tap(find.byKey(boardFromPictureKey));
    await tester.pump();
    expect(find.byKey(readingPictureKey), findsOne);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.byKey(readingPictureKey), findsNothing);
    expect(find.byType(BoardSetupScreen), findsNothing);
    expect(board.tree.root.position.fen, Chess.initial.fen);
  });

  testWidgets('no board found offers to set one up by hand', (tester) async {
    await _pumpHome(tester, read: _reader(const NoBoardFound()));
    await _openBoardTab(tester);
    await tester.tap(find.byKey(boardFromPictureKey));
    await tester.pumpAndSettle();
    expect(find.byType(BoardSetupScreen), findsOne);
    expect(find.textContaining('No chessboard was found'), findsOne);
    expect(find.text('Each side needs exactly one king.'), findsOne);
  });

  testWidgets('a file that is not a picture says so', (tester) async {
    await _pumpHome(tester, read: _reader(const NotAPicture()));
    await _openBoardTab(tester);
    await tester.tap(find.byKey(boardFromPictureKey));
    await tester.pumpAndSettle();
    expect(find.byType(BoardSetupScreen), findsNothing);
    expect(find.text('That picture could not be opened.'), findsOne);
  });

  testWidgets('Edit position starts from the board shown', (tester) async {
    await _pumpHome(tester);
    final board = await _openBoardTab(tester);
    await tester.runAsync(() => board.playMove(Move.parse('e2e4')!));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(editPositionKey));
    await tester.pumpAndSettle();
    expect(find.text('Edit position'), findsOne);
    // The position after 1.e4, Black to move, nothing to fix.
    expect(find.text('Choose who moves next.'), findsNothing);
    await tester.tap(find.byKey(setupClearKey));
    await tester.pumpAndSettle();
    expect(find.text('Each side needs exactly one king.'), findsOne);
    await tester.tap(find.byKey(setupStartKey));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(setupAnalyzeKey));
    await tester.pumpAndSettle();
    expect(board.tree.root.position.fen, Chess.initial.fen);
    expect(board.tree.mainline, isEmpty);
  });

  testWidgets('pieces are put down and erased from the tray', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: BoardSetupScreen(initial: BoardSetup.empty)),
    );
    await tester.pumpAndSettle();
    Future<void> tapSquare(String name) async {
      final box = tester.getRect(find.byType(ChessboardEditor));
      final square = Square.fromName(name);
      final size = box.width / 8;
      await tester.tapAt(
        box.topLeft +
            Offset((square.file + 0.5) * size, (7.5 - square.rank) * size),
      );
      await tester.pumpAndSettle();
    }

    await tester.tap(find.byKey(setupTrayKey(Piece.whiteKing)));
    await tester.pumpAndSettle();
    await tapSquare('e1');
    await tester.tap(find.byKey(setupTrayKey(Piece.blackKing)));
    await tester.pumpAndSettle();
    await tapSquare('e8');
    await tapSquare('d8');
    expect(find.text('Each side needs exactly one king.'), findsOne);
    await tester.tap(find.byKey(setupEraserKey));
    await tester.pumpAndSettle();
    await tapSquare('d8');
    expect(find.text('Choose who moves next.'), findsOne);
  });

  Future<void> tapSquare(WidgetTester tester, String name) async {
    final box = tester.getRect(find.byType(ChessboardEditor));
    final square = Square.fromName(name);
    final size = box.width / 8;
    await tester.tapAt(
      box.topLeft +
          Offset((square.file + 0.5) * size, (7.5 - square.rank) * size),
    );
    await tester.pumpAndSettle();
  }

  Map<Square, Piece> editorPieces(WidgetTester tester) =>
      tester.widget<ChessboardEditor>(find.byType(ChessboardEditor)).pieces;

  testWidgets('a tap picks a piece up and the next tap moves it', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(home: BoardSetupScreen(initial: BoardSetup.initial)),
    );
    await tester.pumpAndSettle();
    expect(find.text('Set up position'), findsOne);

    await tapSquare(tester, 'g1');
    expect(find.text('Tap the square it goes to.'), findsOne);
    // Another piece of the same colour is picked up instead.
    await tapSquare(tester, 'b1');
    await tapSquare(tester, 'c3');
    expect(editorPieces(tester)[Square.c3], Piece.whiteKnight);
    expect(editorPieces(tester)[Square.b1], isNull);
    expect(editorPieces(tester)[Square.g1], Piece.whiteKnight);
    // An empty square picks nothing up.
    await tapSquare(tester, 'e4');
    expect(find.text('Tap the square it goes to.'), findsNothing);
  });

  testWidgets('a piece dragged off the board goes back', (tester) async {
    await tester.pumpWidget(
      MaterialApp(home: BoardSetupScreen(initial: BoardSetup.initial)),
    );
    await tester.pumpAndSettle();
    final box = tester.getRect(find.byType(ChessboardEditor));
    final size = box.width / 8;
    // The knight on g1, dragged down past the board's edge.
    final g1 = box.topLeft + Offset(6.5 * size, 7.5 * size);
    final gesture = await tester.startGesture(g1);
    for (var i = 0; i < 10; i++) {
      await gesture.moveBy(Offset(0, size));
      await tester.pump();
    }
    await gesture.up();
    await tester.pumpAndSettle();

    expect(editorPieces(tester)[Square.g1], Piece.whiteKnight);
    expect(editorPieces(tester).length, 32);
  });

  testWidgets('a piece dragged to another square moves there', (tester) async {
    await tester.pumpWidget(
      MaterialApp(home: BoardSetupScreen(initial: BoardSetup.initial)),
    );
    await tester.pumpAndSettle();
    final box = tester.getRect(find.byType(ChessboardEditor));
    final size = box.width / 8;
    final g1 = box.topLeft + Offset(6.5 * size, 7.5 * size);
    final gesture = await tester.startGesture(g1);
    // Up two squares and left one, to f3.
    for (var i = 0; i < 4; i++) {
      await gesture.moveBy(Offset(-size / 4, -size / 2));
      await tester.pump();
    }
    await gesture.up();
    await tester.pumpAndSettle();

    expect(editorPieces(tester)[Square.f3], Piece.whiteKnight);
    expect(editorPieces(tester)[Square.g1], isNull);

    // Onto its own side's pawn on e2: nothing changes.
    final f3 = box.topLeft + Offset(5.5 * size, 5.5 * size);
    final again = await tester.startGesture(f3);
    for (var i = 0; i < 4; i++) {
      await again.moveBy(Offset(-size / 4, size / 4));
      await tester.pump();
    }
    await again.up();
    await tester.pumpAndSettle();
    expect(editorPieces(tester)[Square.f3], Piece.whiteKnight);
    expect(editorPieces(tester)[Square.e2], Piece.whitePawn);
  });

  testWidgets('tapping a placed piece again takes it off', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: BoardSetupScreen(initial: BoardSetup.empty)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(setupTrayKey(Piece.blackQueen)));
    await tester.pumpAndSettle();
    expect(find.textContaining('put a black queen there'), findsOne);
    await tapSquare(tester, 'd8');
    expect(editorPieces(tester)[Square.d8], Piece.blackQueen);
    await tapSquare(tester, 'd8');
    expect(editorPieces(tester)[Square.d8], isNull);
    // A second tap on the tray goes back to moving pieces.
    await tester.tap(find.byKey(setupTrayKey(Piece.blackQueen)));
    await tester.pumpAndSettle();
    expect(find.textContaining('Tap a piece, then its new square'), findsOne);
  });

  // The board takes what the fixed controls leave; only a very small phone
  // scrolls, since a scroll view competes with drags on the board.
  for (final (size, board, scrolls) in const [
    (Size(412, 915), 412.0, false),
    (Size(360, 740), 296.0, false),
    (Size(320, 568), 240.0, true),
  ]) {
    testWidgets('the set-up board at $size', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        const MaterialApp(home: BoardSetupScreen(initial: BoardSetup.empty)),
      );

      expect(tester.getSize(find.byType(ChessboardEditor)).width, board);
      expect(
        find.byType(SingleChildScrollView),
        scrolls ? findsOne : findsNothing,
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('the far side\'s pieces are above the board', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: BoardSetupScreen(initial: BoardSetup.empty)),
    );
    await tester.pumpAndSettle();
    double top(Piece piece) =>
        tester.getTopLeft(find.byKey(setupTrayKey(piece))).dy;
    final board = tester.getRect(find.byType(ChessboardEditor));
    expect(top(Piece.blackKing), lessThan(board.top));
    expect(top(Piece.whiteKing), greaterThan(board.bottom));
    await tester.tap(find.byTooltip('Flip board'));
    await tester.pumpAndSettle();
    expect(top(Piece.whiteKing), lessThan(board.top));
  });

  group('a picture shared to the app', () {
    const channel = MethodChannel('chess_mortem/incoming');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    testWidgets('opens on the Board tab and its copy is deleted', (
      tester,
    ) async {
      final file = (await tester.runAsync(() async {
        final dir = await Directory.systemTemp.createTemp('incoming');
        final file = File('${dir.path}/picture');
        await file.writeAsBytes([9, 9, 9]);
        return file;
      }))!;
      messenger.setMockMethodCallHandler(
        channel,
        (call) async =>
            call.method == 'takePending' ? {'picture': file.path} : null,
      );
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      final read = <Uint8List>[];
      await _pumpHome(
        tester,
        incoming: IncomingPgn(),
        read: _reader(const NoBoardFound(), read: read),
      );
      // The copy is read and deleted with real file I/O.
      for (var i = 0; i < 20 && read.isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();

      expect(read.single, [9, 9, 9]);
      expect(find.byType(BoardSetupScreen), findsOne);
      expect(await tester.runAsync(file.exists), isFalse);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.byType(BoardScreen), findsOne);
    });

    testWidgets('one arriving during a read cancels that read', (tester) async {
      messenger.setMockMethodCallHandler(channel, (call) async => null);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final cancelled = <bool>[];
      await _pumpHome(
        tester,
        incoming: IncomingPgn(),
        read: (bytes) {
          final done = Completer<PictureOutcome>();
          return PictureReading(done.future, () {
            cancelled.add(true);
            if (!done.isCompleted) done.complete(const ReadCancelled());
          });
        },
      );
      await _openBoardTab(tester);
      await tester.tap(find.byKey(boardFromPictureKey));
      await tester.pump();
      expect(find.byKey(readingPictureKey), findsOne);

      // A picture that could not be copied arrives while the first is read.
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(
          const MethodCall('incoming', {'picture': ''}),
        ),
        (_) {},
      );
      await tester.pumpAndSettle();

      expect(cancelled, isNotEmpty);
      expect(find.byKey(readingPictureKey), findsNothing);
      expect(find.byType(BoardSetupScreen), findsNothing);
      expect(find.byType(BoardScreen), findsOne);
    });

    testWidgets('one that could not be copied says so', (tester) async {
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => call.method == 'takePending' ? {'picture': ''} : null,
      );
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await _pumpHome(tester, incoming: IncomingPgn());
      await tester.pumpAndSettle();
      expect(find.text('That picture could not be opened.'), findsOne);
      expect(find.byType(BoardScreen), findsOne);
    });
  });
}
