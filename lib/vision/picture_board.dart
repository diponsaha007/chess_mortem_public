// What the board reader found in a picture, in chess terms. Pure: no Flutter,
// so it runs on the worker isolate and in plain tests.
import 'dart:typed_data';

import 'package:dartchess/dartchess.dart';

import 'board_finder.dart';
import 'board_reader.dart';
import 'tile_net.dart';

/// The longest side a picture is read at; larger ones are scaled down.
const maxPictureSide = maxDetectDim;

/// Under this, the box found does not follow a chessboard's colouring: no
/// board. Pages without one score 0.22 at most, every right read 0.5 or more.
const boardnessFloor = 0.3;

/// A square read with less confidence than this is marked for checking.
const unsureBelow = confidenceFloor;

/// A board found in a picture.
class PictureBoard {
  const PictureBoard({
    required this.board,
    required this.unsure,
    required this.viewedFrom,
    required this.reliable,
    required this.box,
  });

  /// The pieces, turned so White is at the bottom when [viewedFrom] is
  /// known; as the picture shows them otherwise.
  final Board board;

  /// Squares of [board] the reader was unsure of.
  final SquareSet unsure;

  /// The side the picture shows at the bottom, from the pawns; null when
  /// they do not settle it.
  final Side? viewedFrom;

  /// Every square sure and no other reading close: still checked by the
  /// user, but nothing is marked.
  final bool reliable;

  /// Where the board is in the picture, in its pixels.
  final Box box;
}

/// Brightness from 8-bit RGBA, as the reader wants it.
GrayImage grayFromRgba(Uint8List rgba, int width, int height) {
  final data = Float32List(width * height);
  for (var i = 0, p = 0; i < data.length; i++, p += 4) {
    data[i] = 0.299 * rgba[p] + 0.587 * rgba[p + 1] + 0.114 * rgba[p + 2];
  }
  return GrayImage(data, width, height);
}

/// Reads [image] with the network in [weights]; null when no board is found.
PictureBoard? readBoard(GrayImage image, Float32List weights) {
  final read = BoardReader(TileNet(weights)).read(image);
  if (read == null || boardness(image, read.box) < boardnessFloor) return null;
  return pictureBoardOf(read);
}

/// [read] in chess terms: squares named, and turned by the pawns.
PictureBoard pictureBoardOf(BoardRead read) {
  final viewedFrom = _viewedFrom(read.squares);
  final turned = viewedFrom == Side.black;
  var board = Board.empty;
  var unsure = SquareSet.empty;
  for (var i = 0; i < 64; i++) {
    // Index 0 is the picture's top left: a8 from White's side, h1 from
    // Black's.
    final square = turned
        ? Square.fromCoords(File(7 - i % 8), Rank(i ~/ 8))
        : Square.fromCoords(File(i % 8), Rank(7 - i ~/ 8));
    final letter = read.squares[i];
    if (letter != '1') board = board.setPieceAt(square, _pieces[letter]!);
    if (read.confidences[i] < unsureBelow) unsure = unsure.withSquare(square);
  }
  return PictureBoard(
    board: board,
    unsure: unsure,
    viewedFrom: viewedFrom,
    reliable: read.reliable,
    box: read.box,
  );
}

/// White's pawns nearer the bottom than Black's: White's side. Needs a pawn
/// of each colour.
Side? _viewedFrom(String squares) {
  double? meanRow(String pawn) {
    final rows = [
      for (var i = 0; i < 64; i++)
        if (squares[i] == pawn) i ~/ 8,
    ];
    return rows.isEmpty ? null : rows.reduce((a, b) => a + b) / rows.length;
  }

  final white = meanRow('P'), black = meanRow('p');
  if (white == null || black == null || white == black) return null;
  return white > black ? Side.white : Side.black;
}

const _pieces = {
  'K': Piece.whiteKing,
  'Q': Piece.whiteQueen,
  'R': Piece.whiteRook,
  'B': Piece.whiteBishop,
  'N': Piece.whiteKnight,
  'P': Piece.whitePawn,
  'k': Piece.blackKing,
  'q': Piece.blackQueen,
  'r': Piece.blackRook,
  'b': Piece.blackBishop,
  'n': Piece.blackKnight,
  'p': Piece.blackPawn,
};
