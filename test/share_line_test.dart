import 'dart:io' as io;

import 'package:chess_mortem/analysis/analysis_session.dart';
import 'package:chess_mortem/model/game_tree.dart';
import 'package:chess_mortem/platform/share_game.dart';
import 'package:chess_mortem/screens/board_screen.dart';
import 'package:chess_mortem/share/annotated_pgn.dart';
import 'package:chess_mortem/share/gif_frames.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes/fake_config_store.dart';
import 'fakes/fake_engine.dart';

/// Black to move, as a picture of a position often is.
const _blackToMove =
    'rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1';

/// A free board on [fen] with [moves] played in order (UCI).
Future<AnalysisSession> _board(String fen, List<String> moves) async {
  final session = AnalysisSession.freeBoard(
    AnalysisSession(engine: FakeEngine()),
  );
  await session.loadPosition(fen);
  for (final uci in moves) {
    await session.playMove(Move.parse(uci)!);
  }
  return session;
}

void main() {
  group('lineThrough', () {
    test('runs from the start through the node to its branch\'s end', () async {
      final session = await _board(Chess.initial.fen, ['e2e4', 'e7e5', 'g1f3']);
      final tree = session.tree;
      // A second move tried at the start: a branch of its own.
      session.goToNode(tree.root);
      await session.playMove(Move.parse('d2d4')!);
      await session.playMove(Move.parse('d7d5')!);

      List<String?> sans(GameNode node) =>
          tree.lineThrough(node).map((n) => n.san).toList();
      final e5 = tree.mainline[1];
      expect(sans(e5), ['e4', 'e5', 'Nf3']);
      expect(sans(session.current), ['d4', 'd5']);
      expect(sans(session.current.parent!), ['d4', 'd5']);
      // From the start, the first move's line.
      expect(sans(tree.root), ['e4', 'e5', 'Nf3']);
    });

    test('is empty with no move played', () async {
      final session = await _board(Chess.initial.fen, []);
      expect(session.tree.lineThrough(session.current), isEmpty);
    });
  });

  test(
    'moves are numbered from the position, not from the first move',
    () async {
      final session = await _board(_blackToMove, ['e7e5', 'g1f3', 'b8c6']);
      final labels = session.tree.mainline.map(moveLabelOf).toList();
      expect(labels, ['1… e5', '2. Nf3', '2… Nc6']);
    },
  );

  group('the GIF of a line', () {
    test(
      'captions the first move and the last, with no summary card',
      () async {
        final session = await _board(_blackToMove, ['e7e5', 'g1f3', 'b8c6']);
        final moves = session.tree.mainline;
        final frames = gifFramesForLine(
          session.tree.root,
          moves,
          coachLineFor: (node) => 'line for ${node.san}',
        );
        expect(frames, hasLength(4)); // the start, then one per move
        expect(frames.every((f) => f.summary == null), isTrue);
        expect(frames[0].board, session.tree.root.position.board);
        expect(frames[1].coachLine, 'line for e5'); // the move asked about
        expect(frames[2].coachLine, isNull);
        expect(frames[3].coachLine, 'line for Nc6'); // the last
        expect(frames[1].moveLabel, '1… e5');
      },
    );

    test('a game\'s GIF still closes on its summary card', () async {
      final session = await _board(Chess.initial.fen, ['e2e4', 'e7e5']);
      final frames = gifFramesFor(session.tree);
      expect(frames.last.summary, isNotNull);
    });
  });

  test(
    'the PGN of a line starts from its position and has no accuracy',
    () async {
      final session = await _board(_blackToMove, ['e7e5', 'g1f3']);
      final pgn = annotatedPgn(
        session.tree,
        moves: session.tree.mainline,
        coachLineFor: (node) => 'Line for ${node.san}.',
        appLink: 'https://example.com/app',
      );
      expect(pgn, contains('[SetUp "1"]'));
      expect(pgn, contains('[FEN "$_blackToMove"]'));
      expect(pgn, contains('1... e5'));
      expect(pgn, contains('2. Nf3'));
      expect(pgn, isNot(contains('Accuracy')));
      expect(
        pgn,
        contains('Analyzed with Chess Mortem: https://example.com/app'),
      );
      // It reads back as the same line.
      final read = GameTree.fromPgn(pgn);
      expect(read.mainline.map((n) => n.san), ['e5', 'Nf3']);
    },
  );

  group('sharing from the free board', () {
    Future<_FakeSharer> pumpAndShare(
      WidgetTester tester,
      AnalysisSession session, {
      io.Directory? cache,
    }) async {
      tester.view.physicalSize = const Size(360, 740);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final sharer = _FakeSharer();
      await tester.pumpWidget(
        MaterialApp(
          home: BoardScreen(
            session: session,
            configStore: FakeConfigStore(hasKey: false),
            sharer: sharer,
            cacheDirectory: () async => cache ?? io.Directory.systemTemp,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Share'));
      await tester.pumpAndSettle();
      return sharer;
    }

    testWidgets('offers the line as a GIF or a PGN, not the plain PGN', (
      tester,
    ) async {
      final session = await _board(_blackToMove, ['e7e5']);
      await pumpAndShare(tester, session);
      expect(find.text('Share this line'), findsOne);
      expect(find.text('GIF'), findsOne);
      expect(find.text('PGN with analysis'), findsOne);
      expect(find.text('PGN'), findsNothing);
    });

    testWidgets('with no move played there is nothing to pick', (tester) async {
      final session = await _board(_blackToMove, []);
      await pumpAndShare(tester, session);
      expect(find.text('Play a move first'), findsNWidgets(2));
      final gif = tester.widget<ListTile>(
        find.ancestor(of: find.text('GIF'), matching: find.byType(ListTile)),
      );
      expect(gif.enabled, isFalse);
    });

    testWidgets('the PGN is the line through the move on screen', (
      tester,
    ) async {
      final session = await _board(_blackToMove, ['e7e5', 'g1f3']);
      // A second answer tried, then back on it.
      session.goToNode(session.tree.root);
      await session.playMove(Move.parse('c7c5')!);
      final sharer = await pumpAndShare(tester, session);
      await tester.tap(find.text('PGN with analysis'));
      await tester.pumpAndSettle();
      final pgn = sharer.shared.single;
      expect(pgn, contains('1... c5'));
      expect(pgn, isNot(contains('e5')));
    });

    testWidgets('the GIF is made and shared as a file', (tester) async {
      final cache = io.Directory.systemTemp.createTempSync('line_gif_test');
      addTearDown(() => cache.deleteSync(recursive: true));
      final session = await _board(_blackToMove, ['e7e5', 'g1f3']);
      final sharer = await pumpAndShare(tester, session, cache: cache);
      await tester.tap(find.text('GIF'));
      await tester.pump();
      expect(find.text('Making GIF…'), findsOne);

      // Decoding the pieces and the encoder's isolate are real work.
      for (var i = 0; i < 200 && sharer.files.isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();

      expect(sharer.files.single, '${cache.path}/shared/chess-line.gif');
      expect(sharer.mimeType, 'image/gif');
      final bytes = io.File(sharer.files.single).readAsBytesSync();
      expect(String.fromCharCodes(bytes.take(6)), 'GIF89a');
    });
  });
}

/// Records what it was given; files can be shared, as on Android.
class _FakeSharer extends GameSharer {
  final shared = <String>[];
  final files = <String>[];
  String? mimeType;

  @override
  bool get sharesFiles => true;

  @override
  Future<bool> shareFile(
    String path, {
    required String mimeType,
    String? subject,
  }) async {
    files.add(path);
    this.mimeType = mimeType;
    return true;
  }

  @override
  Future<bool> share(String text, {String? subject, String? title}) async {
    shared.add(text);
    return true;
  }
}
