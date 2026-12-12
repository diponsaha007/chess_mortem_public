import 'package:chess_mortem/model/board_setup.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter_test/flutter_test.dart';

BoardSetup _setup(String placement, {Side? turn}) =>
    BoardSetup.fromBoard(Board.parseFen(placement), turn: turn);

void main() {
  group('setupProblem', () {
    test('the start position is fine', () {
      expect(setupProblem(BoardSetup.initial), isNull);
      expect(BoardSetup.initial.fen, Chess.initial.fen);
    });

    test('asks for one king a side', () {
      expect(
        setupProblem(_setup('8/8/8/8/8/8/8/4K3', turn: Side.white)),
        'Each side needs exactly one king.',
      );
      expect(
        setupProblem(_setup('k7/8/8/8/8/8/8/K3K3', turn: Side.white)),
        'Each side needs exactly one king.',
      );
      expect(setupProblem(BoardSetup.empty), isNotNull);
    });

    test('refuses pawns on the first or last rank', () {
      expect(
        setupProblem(_setup('P3k3/8/8/8/8/8/8/4K3', turn: Side.white)),
        "Pawns can't stand on the first or last rank.",
      );
    });

    test('refuses more pieces than a game allows', () {
      expect(
        setupProblem(_setup('4k3/8/8/8/8/8/PPPPPPPP/QQ2K3', turn: Side.white)),
        'White has more pieces than a game allows.',
      );
      expect(
        setupProblem(_setup('4k3/pppppppp/p7/8/8/8/8/4K3', turn: Side.white)),
        'Black has more pieces than a game allows.',
      );
      // Promoted pieces are fine while pawns are missing for them.
      expect(
        setupProblem(_setup('4k3/8/8/8/8/8/8/QQQQK3', turn: Side.white)),
        isNull,
      );
    });

    test('asks whose move it is', () {
      expect(
        setupProblem(_setup('4k3/8/8/8/8/8/8/4K3')),
        'Choose who moves next.',
      );
      expect(_setup('4k3/8/8/8/8/8/8/4K3').fen, isNull);
    });

    test('the side not to move cannot be in check', () {
      // Black is in check from the rook, but it is White to move.
      final setup = BoardSetup(
        board: Board.parseFen('4k3/8/8/8/8/8/8/4RK2'),
        turn: Side.white,
      );
      expect(
        setupProblem(setup),
        'Black is in check, so it must be Black to move.',
      );
    });
  });

  group('setupProblem, edge cases', () {
    test('kings side by side are both in check', () {
      for (final turn in Side.values) {
        expect(
          setupProblem(_setup('8/8/8/3kK3/8/8/8/8', turn: turn)),
          'Both kings are in check, which no game can reach.',
        );
      }
    });

    test('a position already over may be analysed', () {
      // Black is mated; the engine scores it without searching.
      final mate = _setup('R5k1/5ppp/8/8/8/8/8/6K1');
      expect(mate.turn, Side.black);
      expect(setupProblem(mate), isNull);
      // Stalemate.
      expect(
        setupProblem(_setup('k7/2Q5/1K6/8/8/8/8/8', turn: Side.black)),
        isNull,
      );
    });

    test('a FEN keeps only the castling its board allows', () {
      final setup = BoardSetup.parseFen('4k3/8/8/8/8/8/8/R3K3 w KQkq - 0 1')!;
      expect(setup.fen, '4k3/8/8/8/8/8/8/R3K3 w Q - 0 1');
    });

    test('a FEN drops an en passant square no pawn can use', () {
      final setup = BoardSetup.parseFen('4k3/8/8/3p4/8/8/8/4K3 w - d6 0 1')!;
      expect(setup.epSquare, isNull);
      expect(setup.fen, '4k3/8/8/3p4/8/8/8/4K3 w - - 0 1');
    });
  });

  group('the turn', () {
    test('a side in check is the side to move', () {
      final setup = _setup('4k3/8/8/8/8/8/8/4RK2');
      expect(setup.turn, Side.black);
      expect(setupProblem(setup), isNull);
    });

    test('a chosen turn survives an edit unless a check decides it', () {
      final quiet = _setup('4k3/8/8/8/8/8/8/R4K2', turn: Side.white);
      final check = quiet.withBoard(Board.parseFen('4k3/8/8/8/8/8/8/4RK2'));
      expect(check.turn, Side.black);
      final moved = quiet.withBoard(Board.parseFen('3k4/8/8/8/8/8/8/R4K2'));
      expect(moved.turn, Side.white);
    });
  });

  group('castling and en passant', () {
    test('castling is offered only with king and rook at home', () {
      expect(castlingAvailable(Board.standard).squares.toSet(), {
        Square.a1,
        Square.h1,
        Square.a8,
        Square.h8,
      });
      final moved = Board.parseFen('r3k3/8/8/8/8/8/8/R3K1R1');
      expect(castlingAvailable(moved).squares.toSet(), {Square.a1, Square.a8});
      expect(
        _setup('r3k3/8/8/8/8/8/8/R3K1R1', turn: Side.white).fen,
        'r3k3/8/8/8/8/8/8/R3K1R1 w Qq - 0 1',
      );
    });

    test('castling rights can be taken away', () {
      final setup = BoardSetup.initial.withCastling(
        SquareSet.fromSquare(Square.h1),
      );
      expect(
        setup.fen,
        'rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w K - 0 1',
      );
    });

    test('en passant only where a pawn just moved two and can be taken', () {
      final board = Board.parseFen('4k3/8/8/3pP3/8/8/8/4K3');
      expect(enPassantSquares(board, Side.white).squares.toList(), [Square.d6]);
      expect(enPassantSquares(board, Side.black), SquareSet.empty);
      expect(enPassantSquares(board, null), SquareSet.empty);
      final setup = BoardSetup.fromBoard(
        board,
        turn: Side.white,
      ).withEnPassant(Square.d6);
      expect(setup.fen, '4k3/8/8/3pP3/8/8/8/4K3 w - d6 0 1');
      // Not where no pawn passed.
      expect(setup.withEnPassant(Square.e6).epSquare, isNull);
      // Gone when the turn changes.
      expect(setup.withTurn(Side.black).epSquare, isNull);
    });
  });

  test('rotating turns the board half a circle', () {
    final rotated = rotateBoard(Board.parseFen('4k3/8/8/8/8/8/P7/4K3'));
    expect(rotated.fen, '3K4/7P/8/8/8/8/8/3k4');
    expect(rotateBoard(rotated).fen, '4k3/8/8/8/8/8/P7/4K3');
  });

  test('a FEN reads back, and a broken one does not', () {
    final setup = BoardSetup.parseFen('r3k2r/8/8/8/8/8/8/R3K2R b KQkq - 0 1')!;
    expect(setup.turn, Side.black);
    expect(setup.fen, 'r3k2r/8/8/8/8/8/8/R3K2R b KQkq - 0 1');
    expect(BoardSetup.parseFen('not a fen'), isNull);
  });
}
