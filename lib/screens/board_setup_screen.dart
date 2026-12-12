import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:chessground/chessground.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter/gestures.dart' show kTouchSlop;
import 'package:flutter/material.dart';

import '../appearance/app_theme.dart';
import '../appearance/appearance_controller.dart';
import '../appearance/board_appearance.dart';
import '../feedback/haptics.dart';
import '../model/board_setup.dart';
import '../vision/board_finder.dart' show Box;
import '../vision/picture_board.dart';
import '../widgets/safe_bottom.dart';

const setupAnalyzeKey = ValueKey('setupAnalyze');
const setupTurnPiecesKey = ValueKey('setupTurnPieces');
const setupClearKey = ValueKey('setupClear');
const setupStartKey = ValueKey('setupStart');
const setupMoreKey = ValueKey('setupMore');
const setupEraserKey = ValueKey('setupEraser');
const setupHandKey = ValueKey('setupHand');
const setupProblemKey = ValueKey('setupProblem');
const setupPictureKey = ValueKey('setupPicture');
ValueKey<Piece> setupTrayKey(Piece piece) => ValueKey(piece);

/// The ring round a square the reader was unsure of, until it is touched.
const unsureSquareColor = Color(0xFFFFB300);

/// Sets up a position, or checks one read from a picture, and pops its FEN
/// when Analyze is tapped. Nothing illegal can leave: Analyze stays off with
/// the reason above it until [setupProblem] has none.
class BoardSetupScreen extends StatefulWidget {
  const BoardSetupScreen({
    super.key,
    required this.initial,
    this.title = 'Set up position',
    this.found,
    this.picture,
    this.note,
  });

  final BoardSetup initial;
  final String title;

  /// What the reader found; its unsure squares are marked.
  final PictureBoard? found;

  /// The picture the board was read from, shown cropped to the board. The
  /// screen owns it and disposes it once it is gone: a route still paints
  /// while it animates out.
  final ui.Image? picture;

  /// A sentence above the board (no board found, say).
  final String? note;

  @override
  State<BoardSetupScreen> createState() => _BoardSetupScreenState();
}

/// What a touch on the board does: move pieces, put one down, or erase.
sealed class _Brush {
  const _Brush();
}

class _Hand extends _Brush {
  const _Hand();
}

class _Eraser extends _Brush {
  const _Eraser();
}

class _Put extends _Brush {
  const _Put(this.piece);
  final Piece piece;
}

class _BoardSetupScreenState extends State<BoardSetupScreen> {
  late BoardSetup _setup = widget.initial;
  late SquareSet _unsure = widget.found?.unsure ?? SquareSet.empty;
  Side _orientation = Side.white;
  _Brush _brush = const _Hand();

  /// The piece a tap picked up with the hand, waiting for its new square.
  Square? _selected;

  /// Whether the touch under way takes the chosen piece off (it began on
  /// one) or puts it down; null until its first square.
  bool? _strokeErases;

  /// Where the touch under way began, to tell a tap from a drag.
  Offset? _downAt;

  @override
  void dispose() {
    widget.picture?.dispose();
    super.dispose();
  }

  void _edit(Board board, Iterable<Square> touched) {
    setState(() {
      _setup = _setup.withBoard(board);
      _selected = null;
      for (final square in touched) {
        _unsure = _unsure.withoutSquare(square);
      }
    });
  }

  void _setBrush(_Brush brush) {
    Haptics.tap();
    setState(() {
      _brush = brush;
      _selected = null;
    });
  }

  /// A touch with a piece or the eraser, square by square as it moves. A
  /// touch that begins on the chosen piece takes that piece off wherever
  /// it goes; any other puts it down.
  void _onEditedSquare(Square square) {
    final board = _setup.board;
    switch (_brush) {
      case _Put(:final piece):
        final erases = _strokeErases ??= board.pieceAt(square) == piece;
        if (erases) {
          if (board.pieceAt(square) != piece) return;
          _edit(board.removePieceAt(square), [square]);
        } else {
          if (board.pieceAt(square) == piece) return;
          _edit(board.setPieceAt(square, piece), [square]);
        }
      case _Eraser():
        if (board.pieceAt(square) == null) return;
        _edit(board.removePieceAt(square), [square]);
      case _Hand():
        return;
    }
  }

  void _onDropped(Square? origin, Square destination, Piece piece) {
    // A tap on a piece drops it where it was: the tap picks it up instead.
    if (origin == destination) return;
    var board = _setup.board;
    // Moving onto a piece of the same colour does nothing, as with a tap:
    // only the other side's pieces can be taken.
    if (origin != null && board.pieceAt(destination)?.color == piece.color) {
      return;
    }
    if (origin != null) board = board.removePieceAt(origin);
    _edit(board.setPieceAt(destination, piece), [?origin, destination]);
  }

  /// A tap with the hand: pick a piece up, then tap where it goes.
  void _onHandTap(Square square) {
    final board = _setup.board;
    final selected = _selected;
    final moving = selected == null ? null : board.pieceAt(selected);
    final target = board.pieceAt(square);
    if (selected == null ||
        moving == null ||
        selected == square ||
        (target != null && target.color == moving.color)) {
      // Pick the tapped piece up, put the held one back, or switch.
      setState(
        () => _selected = selected == square || target == null ? null : square,
      );
      return;
    }
    Haptics.tap();
    _edit(board.removePieceAt(selected).setPieceAt(square, moving), [
      selected,
      square,
    ]);
  }

  Square? _squareAt(Offset position, double size) {
    final col = (position.dx / (size / 8)).floor();
    final row = (position.dy / (size / 8)).floor();
    if (col < 0 || col > 7 || row < 0 || row > 7) return null;
    final white = _orientation == Side.white;
    final file = white ? col : 7 - col;
    final rank = white ? 7 - row : row;
    return Square(rank * 8 + file);
  }

  void _turnPieces() {
    Haptics.tap();
    setState(() {
      _setup = _setup.rotated();
      _selected = null;
      _unsure = SquareSet.fromSquares(
        _unsure.squares.map((s) => Square(63 - s)),
      );
    });
  }

  void _reset(BoardSetup setup) {
    Haptics.step();
    setState(() {
      _setup = setup;
      _selected = null;
      _unsure = SquareSet.empty;
    });
  }

  @override
  Widget build(BuildContext context) {
    final settings = boardSettingsFor(AppearanceScope.of(context));
    final problem = setupProblem(_setup);
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        actions: [
          IconButton(
            icon: const Icon(Icons.swap_vert),
            tooltip: 'Flip board',
            onPressed: () => setState(() {
              _orientation = _orientation.opposite;
              _selected = null;
            }),
          ),
        ],
      ),
      body: Padding(
        padding: withSafeBottom(context, EdgeInsets.zero),
        child: Column(
          children: [
            if (widget.picture != null || widget.note != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: _header(),
              ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) =>
                    _boardAndControls(settings, problem, constraints),
              ),
            ),
          ],
        ),
      ),
    );
  }

  static const _trayHeight = 48.0;
  static const _trayGap = 4.0;
  static const _controlsHeight = 284.0;

  /// The board takes what the trays and controls leave, up to the full
  /// width. Everything else has a fixed height, so the board never jumps.
  /// On a phone too short for a usable board the page scrolls instead.
  Widget _boardAndControls(
    ChessboardSettings settings,
    String? problem,
    BoxConstraints constraints,
  ) {
    final room =
        constraints.maxHeight - 2 * (_trayHeight + _trayGap) - _controlsHeight;
    final smallest = math.min(constraints.maxWidth, 240.0);
    final slot = math.max(room, smallest);
    final column = Column(
      children: [
        _tray(settings, _orientation.opposite),
        const SizedBox(height: _trayGap),
        SizedBox(
          height: slot,
          child: Center(
            child: _board(settings, math.min(constraints.maxWidth, slot)),
          ),
        ),
        const SizedBox(height: _trayGap),
        _tray(settings, _orientation),
        SizedBox(
          height: _controlsHeight,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _modeRow(),
                const SizedBox(height: 4),
                _turnRow(),
                const SizedBox(height: 8),
                _actions(),
                _problemLine(problem),
                _analyzeButton(),
              ],
            ),
          ),
        ),
      ],
    );
    // A scroll view would compete with drags on the board, so it is only
    // there when the board would otherwise be too small to use.
    return room >= smallest ? column : SingleChildScrollView(child: column);
  }

  Widget _board(ChessboardSettings settings, double size) {
    final selected = _selected;
    return Listener(
      onPointerDown: (event) {
        _strokeErases = null;
        _downAt = event.localPosition;
      },
      onPointerUp: (event) {
        final down = _downAt;
        _downAt = null;
        if (_brush is! _Hand || down == null) return;
        if ((event.localPosition - down).distance > kTouchSlop) return;
        final square = _squareAt(event.localPosition, size);
        if (square != null) _onHandTap(square);
      },
      child: ChessboardEditor(
        size: size,
        orientation: _orientation,
        pieces: {
          for (final (square, piece) in _setup.board.pieces) square: piece,
        },
        settings: settings,
        pointerMode: _brush is _Hand
            ? EditorPointerMode.drag
            : EditorPointerMode.edit,
        squareHighlights: {
          for (final square in _unsure.squares) square: const _UnsureRing(),
          // A null-aware key here crashes the debug compiler's widget
          // location tracking, so this stays a plain if.
          // ignore: use_null_aware_elements
          if (selected != null)
            selected: SquareHighlight(details: settings.colorScheme.selected),
        },
        onEditedSquare: _onEditedSquare,
        onDroppedPiece: _onDropped,
        // A piece dragged off the board goes back to its square: Move only
        // moves, and Erase is how a piece is taken off.
      ),
    );
  }

  /// "3 squares to check" beside the picture, which a tap enlarges.
  Widget _header() {
    final picture = widget.picture;
    final found = widget.found;
    final theme = Theme.of(context);
    final count = _unsure.size;
    final String message;
    if (widget.note != null) {
      message = widget.note!;
    } else if (count > 0) {
      message = count == 1 ? '1 square to check' : '$count squares to check';
    } else {
      message = 'Check the position against the picture.';
    }
    return Row(
      children: [
        if (picture != null && found != null) ...[
          GestureDetector(
            key: setupPictureKey,
            onTap: () => _showPicture(picture, found.box),
            child: _Crop(picture: picture, box: found.box, size: 56),
          ),
          const SizedBox(width: 12),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  if (widget.note == null && count > 0) ...[
                    Container(
                      width: 10,
                      height: 10,
                      decoration: const BoxDecoration(
                        color: unsureSquareColor,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  Expanded(
                    child: Text(
                      message,
                      style: widget.note == null
                          ? theme.textTheme.titleSmall
                          : theme.textTheme.bodyMedium,
                    ),
                  ),
                ],
              ),
              if (found != null)
                TextButton(
                  key: setupTurnPiecesKey,
                  onPressed: _turnPieces,
                  style: TextButton.styleFrom(
                    padding: EdgeInsets.zero,
                    minimumSize: const Size(0, 36),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  // The pawns could not say which side was at the bottom.
                  child: Text(
                    found.viewedFrom == null
                        ? 'Black at the bottom? Turn the pieces round'
                        : 'Turn the pieces round',
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  void _showPicture(ui.Image picture, Box box) {
    showDialog<void>(
      context: context,
      // A copy of its own: the dialog may still be painting after this
      // screen has gone and disposed the picture.
      builder: (context) => _PictureDialog(picture: picture.clone(), box: box),
    );
  }

  /// One side's pieces on a strip of the board's light colour, so dark
  /// pieces show on a dark theme. Tap one to put it down with a touch (tap
  /// it again to go back to the hand), or drag it onto the board. The side
  /// at the far edge of the board is above it.
  Widget _tray(ChessboardSettings settings, Side side) {
    final scheme = Theme.of(context).colorScheme;
    final brush = _brush;
    return Container(
      height: _trayHeight,
      margin: const EdgeInsets.symmetric(horizontal: 8),
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: settings.colorScheme.lightSquare,
        borderRadius: BorderRadius.circular(cardRadius),
      ),
      child: Row(
        children: [
          for (final role in const [
            Role.king,
            Role.queen,
            Role.rook,
            Role.bishop,
            Role.knight,
            Role.pawn,
          ])
            () {
              final piece = Piece(color: side, role: role);
              final selected = brush is _Put && brush.piece == piece;
              final image = PieceWidget(
                piece: piece,
                size: 40,
                pieceAssets: settings.pieceAssets,
              );
              return Expanded(
                child: Tooltip(
                  message:
                      '${side == Side.white ? 'White' : 'Black'} ${role.name}',
                  child: InkResponse(
                    key: setupTrayKey(piece),
                    onTap: () =>
                        _setBrush(selected ? const _Hand() : _Put(piece)),
                    child: Container(
                      decoration: BoxDecoration(
                        color: selected ? scheme.primary : null,
                        borderRadius: BorderRadius.circular(buttonRadius),
                      ),
                      alignment: Alignment.center,
                      child: Draggable<Piece>(
                        data: piece,
                        feedback: PieceWidget(
                          piece: piece,
                          size: 48,
                          pieceAssets: settings.pieceAssets,
                        ),
                        childWhenDragging: Opacity(opacity: 0.3, child: image),
                        child: image,
                      ),
                    ),
                  ),
                ),
              );
            }(),
        ],
      ),
    );
  }

  /// Move or Erase, and a line saying what a touch does now.
  Widget _modeRow() {
    final brush = _brush;
    final String hint;
    switch (brush) {
      case _Put(:final piece):
        final name =
            '${piece.color == Side.white ? 'white' : 'black'} '
            '${piece.role.name}';
        hint =
            'Tap squares to put a $name there. Tap one again to take it '
            'off.';
      case _Eraser():
        hint = 'Tap pieces to take them off the board.';
      case _Hand() when _selected != null:
        hint = 'Tap the square it goes to.';
      case _Hand():
        hint =
            'Tap a piece, then its new square, or drag it. Pick a piece '
            'above or below the board to add it.';
    }
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SegmentedButton<Type>(
          segments: const [
            ButtonSegment(
              value: _Hand,
              icon: Icon(Icons.pan_tool_alt_outlined),
              label: Text('Move', key: setupHandKey, maxLines: 1),
            ),
            ButtonSegment(
              value: _Eraser,
              icon: Icon(Icons.delete_outline),
              label: Text('Erase', key: setupEraserKey, maxLines: 1),
            ),
          ],
          selected: {if (brush is! _Put) brush.runtimeType},
          emptySelectionAllowed: true,
          showSelectedIcon: false,
          onSelectionChanged: (picked) {
            if (picked.isEmpty) return;
            _setBrush(
              picked.single == _Eraser ? const _Eraser() : const _Hand(),
            );
          },
        ),
        const SizedBox(height: 4),
        SizedBox(
          height: 34,
          child: Text(
            hint,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }

  Widget _turnRow() {
    final turn = _setup.turn;
    Widget dot(Color fill, Color edge) => Container(
      width: 14,
      height: 14,
      decoration: BoxDecoration(
        color: fill,
        shape: BoxShape.circle,
        border: Border.all(color: edge),
      ),
    );
    return Row(
      children: [
        const Text('Next move'),
        const SizedBox(width: 12),
        Expanded(
          child: SegmentedButton<Side>(
            segments: [
              ButtonSegment(
                value: Side.white,
                icon: dot(const Color(0xFFF4F4F4), const Color(0xFF5A5A5A)),
                label: const Text('White', maxLines: 1),
              ),
              ButtonSegment(
                value: Side.black,
                icon: dot(const Color(0xFF1B1B1B), const Color(0xFF99AAAA)),
                label: const Text('Black', maxLines: 1),
              ),
            ],
            selected: {?turn},
            emptySelectionAllowed: true,
            showSelectedIcon: false,
            onSelectionChanged: (sides) {
              if (sides.isEmpty) return;
              setState(() => _setup = _setup.withTurn(sides.single));
            },
          ),
        ),
      ],
    );
  }

  /// One line of three labelled buttons, even on a narrow phone.
  Widget _actions() {
    Widget action(Key key, String label, VoidCallback onTap, int flex) =>
        Expanded(
          flex: flex,
          child: OutlinedButton(
            key: key,
            onPressed: onTap,
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(0, 36),
              padding: const EdgeInsets.symmetric(horizontal: 8),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: FittedBox(fit: BoxFit.scaleDown, child: Text(label)),
          ),
        );
    return SizedBox(
      height: 36,
      child: Row(
        children: [
          action(
            setupStartKey,
            'Start position',
            () => _reset(BoardSetup.initial),
            4,
          ),
          const SizedBox(width: 8),
          action(setupClearKey, 'Clear', () => _reset(BoardSetup.empty), 3),
          const SizedBox(width: 8),
          action(setupMoreKey, 'Castling', _showMore, 3),
        ],
      ),
    );
  }

  /// Why Analyze is off; the same height when it is not, so nothing jumps.
  Widget _problemLine(String? problem) {
    final color = Theme.of(context).colorScheme.error;
    return SizedBox(
      height: 36,
      child: Row(
        children: [
          if (problem != null) ...[
            Icon(Icons.error_outline, size: 16, color: color),
            const SizedBox(width: 8),
          ],
          Expanded(
            child: Text(
              problem ?? '',
              key: setupProblemKey,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: color),
            ),
          ),
        ],
      ),
    );
  }

  /// Full width and the size of the Puzzles tab's Solve.
  Widget _analyzeButton() {
    final fen = _setup.fen;
    return FilledButton(
      key: setupAnalyzeKey,
      onPressed: fen == null ? null : () => Navigator.of(context).pop(fen),
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(mainButtonHeight),
        textStyle: mainButtonText(Theme.of(context)),
      ),
      child: const Text('Analyze'),
    );
  }

  void _showMore() {
    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      builder: (context) => StatefulBuilder(
        builder: (context, setSheet) {
          void update(BoardSetup setup) {
            setState(() => _setup = setup);
            setSheet(() {});
          }

          final available = castlingAvailable(_setup.board);
          final passed = enPassantSquares(_setup.board, _setup.turn);
          final theme = Theme.of(context);
          final text = theme.textTheme;
          return Padding(
            padding: withSafeBottom(context, const EdgeInsets.all(16)),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Castling', style: text.titleMedium),
                const SizedBox(height: 4),
                Text(
                  'Only while the king and that rook are on their '
                  'starting squares.',
                  style: text.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                for (final (rook, label) in const [
                  (Square.h1, 'White, king side (O-O)'),
                  (Square.a1, 'White, queen side (O-O-O)'),
                  (Square.h8, 'Black, king side (O-O)'),
                  (Square.a8, 'Black, queen side (O-O-O)'),
                ])
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(label),
                    subtitle: available.has(rook)
                        ? null
                        : const Text('Not possible here'),
                    value: available.has(rook) && _setup.castling.has(rook),
                    onChanged: available.has(rook)
                        ? (on) => update(
                            _setup.withCastling(
                              on
                                  ? _setup.castling.withSquare(rook)
                                  : _setup.castling.withoutSquare(rook),
                            ),
                          )
                        : null,
                  ),
                const SizedBox(height: 12),
                Text('En passant', style: text.titleMedium),
                const SizedBox(height: 8),
                if (passed.isEmpty)
                  const Text('No pawn here can be taken en passant.')
                else
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final square in passed.squares)
                        FilterChip(
                          label: Text('On ${square.name}'),
                          selected: _setup.epSquare == square,
                          onSelected: (on) =>
                              update(_setup.withEnPassant(on ? square : null)),
                        ),
                    ],
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// A square the reader was unsure of: a ring, so its piece still shows.
class _UnsureRing extends SquareHighlight {
  const _UnsureRing()
    : super(details: const HighlightDetails(solidColor: Color(0x00000000)));

  @override
  Widget build(BuildContext context) => const DecoratedBox(
    decoration: BoxDecoration(
      border: Border.fromBorderSide(
        BorderSide(color: unsureSquareColor, width: 3),
      ),
    ),
  );
}

/// The board's part of the picture, larger. Owns [picture] and disposes it
/// once gone.
class _PictureDialog extends StatefulWidget {
  const _PictureDialog({required this.picture, required this.box});

  final ui.Image picture;
  final Box box;

  @override
  State<_PictureDialog> createState() => _PictureDialogState();
}

class _PictureDialogState extends State<_PictureDialog> {
  @override
  void dispose() {
    widget.picture.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Dialog(
    clipBehavior: Clip.antiAlias,
    child: LayoutBuilder(
      builder: (context, constraints) => _Crop(
        picture: widget.picture,
        box: widget.box,
        size: math.min(constraints.maxWidth, 480),
      ),
    ),
  );
}

/// The part of [picture] inside [box], as a square.
class _Crop extends StatelessWidget {
  const _Crop({required this.picture, required this.box, required this.size});

  final ui.Image picture;
  final Box box;
  final double size;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(6),
    child: CustomPaint(
      size: Size.square(size),
      painter: _CropPainter(picture, box),
    ),
  );
}

class _CropPainter extends CustomPainter {
  _CropPainter(this.picture, this.box);

  final ui.Image picture;
  final Box box;

  @override
  void paint(Canvas canvas, Size size) {
    final source =
        Rect.fromLTRB(
          box.x0.toDouble(),
          box.y0.toDouble(),
          box.x1.toDouble(),
          box.y1.toDouble(),
        ).intersect(
          Rect.fromLTWH(
            0,
            0,
            picture.width.toDouble(),
            picture.height.toDouble(),
          ),
        );
    if (source.isEmpty) return;
    canvas.drawImageRect(
      picture,
      source,
      Offset.zero & size,
      Paint()..filterQuality = FilterQuality.medium,
    );
  }

  @override
  bool shouldRepaint(_CropPainter old) =>
      old.picture != picture || old.box != box;
}
