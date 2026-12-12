import 'package:dartchess/dartchess.dart';

/// A position being set up by hand or checked after reading a picture:
/// the pieces, and what a picture cannot say (whose move, castling, en
/// passant). Immutable; every edit makes a new one.
class BoardSetup {
  const BoardSetup({
    required this.board,
    this.turn,
    this.castling = SquareSet.empty,
    this.epSquare,
  });

  /// Pieces as given; castling and en passant are worked out from them.
  factory BoardSetup.fromBoard(Board board, {Side? turn}) {
    final setup = BoardSetup(board: board, turn: turn ?? forcedTurn(board));
    return setup.withCastling(castlingAvailable(board));
  }

  /// A full FEN; null for an unreadable one.
  static BoardSetup? parseFen(String fen) {
    try {
      final setup = Setup.parseFen(fen.trim());
      return BoardSetup(
        board: setup.board,
        turn: setup.turn,
        castling: setup.castlingRights.intersect(
          castlingAvailable(setup.board),
        ),
        epSquare: setup.epSquare,
      ).withEnPassant(setup.epSquare);
    } catch (_) {
      return null;
    }
  }

  static final initial = BoardSetup(
    board: Board.standard,
    turn: Side.white,
    castling: castlingAvailable(Board.standard),
  );

  static const empty = BoardSetup(board: Board.empty);

  final Board board;

  /// Whose move; null until the user says (a picture does not show it).
  final Side? turn;

  /// The rooks that may still castle, by their squares.
  final SquareSet castling;

  final Square? epSquare;

  /// The FEN to analyse, or null while [setupProblem] has something to say.
  String? get fen {
    if (setupProblem(this) != null) return null;
    final ep = epSquare?.name ?? '-';
    return '${board.fen} ${turn == Side.white ? 'w' : 'b'} '
        '${_castlingFen(board, castling)} $ep 0 1';
  }

  /// A new board: castling, en passant and a forced turn worked out again,
  /// and the chosen turn kept unless a check now decides it.
  BoardSetup withBoard(Board board) {
    final keep = castling.intersect(castlingAvailable(board));
    final turn = forcedTurn(board) ?? this.turn;
    return BoardSetup(
      board: board,
      turn: turn,
      castling: keep,
    ).withEnPassant(epSquare);
  }

  BoardSetup withTurn(Side turn) => BoardSetup(
    board: board,
    turn: turn,
    castling: castling,
  ).withEnPassant(epSquare);

  /// Only the rooks [castlingAvailable] allows are kept.
  BoardSetup withCastling(SquareSet rooks) => BoardSetup(
    board: board,
    turn: turn,
    castling: rooks.intersect(castlingAvailable(board)),
    epSquare: epSquare,
  );

  /// Kept only when it is one of [enPassantSquares].
  BoardSetup withEnPassant(Square? square) => BoardSetup(
    board: board,
    turn: turn,
    castling: castling,
    epSquare: square != null && enPassantSquares(board, turn).has(square)
        ? square
        : null,
  );

  /// The pieces turned round: the picture was taken from the other side.
  /// This corrects a misread board, so castling starts again from what the
  /// turned board allows.
  BoardSetup rotated() => BoardSetup.fromBoard(rotateBoard(board), turn: turn);
}

/// The sentence that says why this position cannot be analysed, or null when
/// it can. Nothing illegal may reach the engine.
String? setupProblem(BoardSetup setup) {
  final board = setup.board;
  for (final side in Side.values) {
    if (board.piecesOf(side, Role.king).size != 1) {
      return 'Each side needs exactly one king.';
    }
  }
  if (SquareSet.backranks.isIntersected(board.pawns)) {
    return "Pawns can't stand on the first or last rank.";
  }
  for (final side in Side.values) {
    if (!_countsPossible(board, side)) {
      return '${_name(side)} has more pieces than a game allows.';
    }
  }
  if (Side.values.every((side) => _inCheck(board, side))) {
    return 'Both kings are in check, which no game can reach.';
  }
  final turn = setup.turn;
  if (turn == null) return 'Choose who moves next.';
  try {
    Chess.fromSetup(
      Setup(
        board: board,
        turn: turn,
        castlingRights: setup.castling,
        epSquare: setup.epSquare,
        halfmoves: 0,
        fullmoves: 1,
      ),
    );
  } on PositionSetupException catch (e) {
    return switch (e.cause) {
      IllegalSetupCause.oppositeCheck =>
        '${_name(turn.opposite)} is in check, so it must be '
            '${_name(turn.opposite)} to move.',
      IllegalSetupCause.impossibleCheck =>
        "${_name(turn)}'s king is in a check no game could reach.",
      _ => 'This position is not possible in a game.',
    };
  }
  return null;
}

/// The side that must be to move: the one in check. Null when neither is,
/// or both are (which [setupProblem] reports).
Side? forcedTurn(Board board) {
  final inCheck = [
    for (final side in Side.values)
      if (_inCheck(board, side)) side,
  ];
  return inCheck.length == 1 ? inCheck.single : null;
}

/// The rooks that could still castle: each on its corner with its king on
/// e1 or e8.
SquareSet castlingAvailable(Board board) {
  var rooks = SquareSet.empty;
  for (final (side, king, corners) in [
    (Side.white, Square.e1, [Square.a1, Square.h1]),
    (Side.black, Square.e8, [Square.a8, Square.h8]),
  ]) {
    if (board.pieceAt(king) != Piece(color: side, role: Role.king)) continue;
    for (final corner in corners) {
      if (board.pieceAt(corner) == Piece(color: side, role: Role.rook)) {
        rooks = rooks.withSquare(corner);
      }
    }
  }
  return rooks;
}

/// The squares a pawn of the other side could just have passed with a
/// two-square move, where [turn] has a pawn to take it en passant.
SquareSet enPassantSquares(Board board, Side? turn) {
  if (turn == null) return SquareSet.empty;
  final mover = turn.opposite;
  // The rank the pawn landed on, the one it passed, and the one it left.
  final (landed, passed, left) = mover == Side.white
      ? (Rank.fourth, Rank.third, Rank.second)
      : (Rank.fifth, Rank.sixth, Rank.seventh);
  var squares = SquareSet.empty;
  for (final file in File.values) {
    final pawn = Square.fromCoords(file, landed);
    if (board.pieceAt(pawn) != Piece(color: mover, role: Role.pawn)) continue;
    final over = Square.fromCoords(file, passed);
    final from = Square.fromCoords(file, left);
    if (board.pieceAt(over) != null || board.pieceAt(from) != null) continue;
    final takers = [
      if (file > File.a) Square.fromCoords(File(file - 1), landed),
      if (file < File.h) Square.fromCoords(File(file + 1), landed),
    ];
    if (takers.any(
      (s) => board.pieceAt(s) == Piece(color: turn, role: Role.pawn),
    )) {
      squares = squares.withSquare(over);
    }
  }
  return squares;
}

/// [board] turned half a circle: a1 ↔ h8.
Board rotateBoard(Board board) {
  var turned = Board.empty;
  for (final (square, piece) in board.pieces) {
    turned = turned.setPieceAt(Square(63 - square), piece);
  }
  return turned;
}

bool _inCheck(Board board, Side side) {
  final king = board.kingOf(side);
  return king != null && board.attacksTo(king, side.opposite).isNotEmpty;
}

/// At most 8 pawns and 16 pieces, and no more extra queens, rooks, bishops
/// and knights than pawns that could have promoted.
bool _countsPossible(Board board, Side side) {
  int count(Role role) => board.piecesOf(side, role).size;
  final pawns = count(Role.pawn);
  if (pawns > 8 || board.bySide(side).size > 16) return false;
  int over(Role role, int start) => (count(role) - start).clamp(0, 64);
  final promoted =
      over(Role.queen, 1) +
      over(Role.rook, 2) +
      over(Role.bishop, 2) +
      over(Role.knight, 2);
  return promoted <= 8 - pawns;
}

String _castlingFen(Board board, SquareSet rooks) {
  final letters = StringBuffer();
  for (final (square, letter) in [
    (Square.h1, 'K'),
    (Square.a1, 'Q'),
    (Square.h8, 'k'),
    (Square.a8, 'q'),
  ]) {
    if (rooks.has(square)) letters.write(letter);
  }
  return letters.isEmpty ? '-' : letters.toString();
}

String _name(Side side) => side == Side.white ? 'White' : 'Black';
