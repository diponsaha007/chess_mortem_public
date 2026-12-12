import 'dart:async';
import 'dart:math' as math;

import 'package:chessground/chessground.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter/material.dart';

import '../appearance/app_theme.dart';
import '../appearance/appearance_controller.dart';
import '../appearance/board_appearance.dart';
import '../feedback/haptics.dart';
import '../feedback/move_sounds.dart';
import '../model/classification.dart';
import '../model/eval.dart';
import '../puzzles/puzzle.dart';
import '../puzzles/puzzle_library.dart';
import '../puzzles/puzzle_progress.dart';
import '../puzzles/puzzle_run.dart';
import '../puzzles/puzzle_themes.dart';
import '../widgets/material_bar.dart';
import '../widgets/mini_board.dart';
import '../widgets/move_list.dart' show ClassificationBadge;
import 'puzzles_screen.dart' show signed, toMoveText;

/// Searches a position for the solve screen's judge, White-perspective.
typedef EvaluatePosition = Future<EngineEval> Function(String fen);

/// Opens the game a puzzle came from, at [ply]; false when it is gone.
typedef OpenPuzzleGameAt = bool Function(String gameId, int ply);

/// How long the start position shows before the setup move.
const Duration setupDelay = Duration(milliseconds: 500);

/// One move of a reply or of the solution, as a Show plays them.
const Duration replyDelay = Duration(milliseconds: 800);

/// A drop of at most this many points from the engine's move is as good as
/// it (Excellent): another move that does that solves a puzzle from the
/// user's games.
const double alternativeSlack = 2;

const puzzleStatusKey = ValueKey('puzzleStatus');
const puzzleDeltaKey = ValueKey('puzzleDelta');
ValueKey<String> puzzleStepKey(int index) => ValueKey('puzzleStep:$index');
const puzzleThemesKey = ValueKey('puzzleThemes');
const puzzleHintKey = ValueKey('puzzleHint');
const puzzleSolutionKey = ValueKey('puzzleSolution');
const puzzleTryAgainKey = ValueKey('puzzleTryAgain');
const puzzleRetryKey = ValueKey('puzzleRetry');
const puzzleNextKey = ValueKey('puzzleNext');
const puzzleOpenGameKey = ValueKey('puzzleOpenGame');
const puzzleWrongMarkKey = ValueKey('puzzleWrongMark');
const puzzleRightMarkKey = ValueKey('puzzleRightMark');

/// Said when every puzzle the filter matches has been tried.
void showRepeatNotice(BuildContext context) =>
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'You have tried every puzzle with these themes. This one is a '
          'repeat.',
        ),
      ),
    );

/// Solves one puzzle. Next replaces it in place with the next of its kind,
/// rated or from the user's games, so back always returns to Puzzles. How
/// many moves a puzzle has is never told before it ends.
class PuzzleScreen extends StatefulWidget {
  const PuzzleScreen({
    super.key,
    required this.library,
    required this.puzzle,
    this.practice = false,
    this.evaluate,
    this.openGame,
    this.hasGame,
  });

  final PuzzleLibrary library;
  final Puzzle puzzle;

  /// Reopened from the history or retried: never rated.
  final bool practice;

  /// The engine, for another move on a puzzle from the user's games; null
  /// calls every other move wrong.
  final EvaluatePosition? evaluate;

  final OpenPuzzleGameAt? openGame;
  final bool Function(String gameId)? hasGame;

  @override
  State<PuzzleScreen> createState() => _PuzzleScreenState();
}

class _PuzzleScreenState extends State<PuzzleScreen> {
  late PuzzleRun _run;
  late final ChessboardController _board;
  Timer? _timer;
  AttemptOutcome? _outcome;
  bool _judgingFailed = false;

  Puzzle get puzzle => widget.puzzle;
  PuzzleLibrary get library => widget.library;

  @override
  void initState() {
    super.initState();
    _run = PuzzleRun(puzzle, practice: widget.practice);
    _board = ChessboardController(game: _gameData());
    _start();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _board.dispose();
    super.dispose();
  }

  void _start() {
    if (!_run.isValid) return;
    _timer = Timer(setupDelay, () {
      if (!mounted) return;
      _run.playSetup();
      _sound();
      _refresh(animate: true);
    });
  }

  GameData _gameData() {
    final position = _run.position;
    final solving = _run.phase == RunPhase.solving;
    return GameData(
      fen: position.fen,
      lastMove: _run.lastMove,
      sideToMove: position.turn,
      playerSide: solving
          ? (_run.solver == Side.white ? PlayerSide.white : PlayerSide.black)
          : PlayerSide.none,
      validMoves: solving ? makeLegalMoves(position) : const {},
      kingSquareInCheck: position.isCheck
          ? position.board.kingOf(position.turn)
          : null,
    );
  }

  void _refresh({bool animate = false}) {
    setState(() {});
    _board.updatePosition(_gameData(), animate: animate, resetPremove: true);
  }

  /// The sound of the move now on the board.
  void _sound() {
    final before = _run.positionBeforeLast;
    final move = _run.lastMove;
    if (before == null || move == null) return;
    MoveSoundsScope.read(context)?.playMove(
      after: _run.position,
      capture: before.makeSan(move).$2.contains('x'),
    );
  }

  /// The sound and the buzz of a solved puzzle or a wrong move.
  void _outcomeFeedback({required bool good}) {
    MoveSoundsScope.read(context)?.playOutcome(solved: good);
    Haptics.outcome(good: good);
  }

  void _onMove(Move move) {
    if (_run.phase != RunPhase.solving) return;
    _judgingFailed = false;
    final result = _run.play(move);
    // A solve and a wrong move have a sound of their own in its place.
    if (_run.phase != RunPhase.solved && result != MoveResult.wrong) _sound();
    switch (result) {
      case MoveResult.right:
        Haptics.tap();
        _refresh();
        _timer = Timer(replyDelay, () {
          if (!mounted) return;
          _run.playReply();
          if (_run.phase != RunPhase.solved) _sound();
          if (_run.finished) _finish();
          _refresh(animate: true);
        });
      case MoveResult.solved:
        _finish();
        _refresh();
      case MoveResult.wrong:
        _recordIfFirstFail();
        _outcomeFeedback(good: false);
        _refresh();
      case MoveResult.needsJudging:
        _refresh();
        unawaited(_judge());
    }
  }

  /// Asks the engine about a move off the line of a puzzle from the user's
  /// games: as good as the engine's (Excellent or better) solves it.
  Future<void> _judge() async {
    final evaluate = widget.evaluate;
    final after = _run.offPosition;
    final step = (_run.ply - 1) ~/ 2;
    final wins = puzzle.origin?.stepWinPcts ?? const [];
    _judgingFailed = false;
    var good = false;
    if (evaluate != null && after != null && step < wins.length) {
      try {
        final eval = await evaluate(after.fen);
        good = winPctFor(eval, _run.solver) >= wins[step] - alternativeSlack;
      } catch (_) {
        _judgingFailed = true;
      }
    }
    if (!mounted) return;
    if (_judgingFailed) {
      // The engine's failure is not the user's: the move is taken back.
      _run.judgingFailed();
      _refresh();
      return;
    }
    final result = _run.judged(good: good);
    if (result == MoveResult.solved) {
      _finish();
    } else {
      _recordIfFirstFail();
      _outcomeFeedback(good: false);
    }
    _refresh();
  }

  /// The attempt is recorded at the first wrong move: leaving after it
  /// still counts.
  void _recordIfFirstFail() {
    if (_run.recorded) return;
    _run.recorded = true;
    _outcome = library.record(
      puzzle,
      solved: false,
      hinted: _run.hinted,
      practice: _run.practice,
    );
  }

  void _finish() {
    if (_run.phase == RunPhase.solved) {
      _outcomeFeedback(good: true);
    }
    if (_run.recorded) return;
    _run.recorded = true;
    _outcome = library.record(
      puzzle,
      solved: _run.phase == RunPhase.solved,
      hinted: _run.hinted,
      practice: _run.practice,
    );
  }

  void _tryAgain() {
    _run.tryAgain();
    _refresh();
  }

  void _hint() {
    _run.hint();
    setState(() {});
  }

  void _showSolution() {
    _timer?.cancel();
    _run.showSolution();
    _recordIfFirstFail();
    _refresh();
    _stepSolution();
  }

  void _stepSolution() {
    _timer = Timer(replyDelay, () {
      if (!mounted) return;
      if (_run.stepSolution()) _sound();
      _refresh(animate: true);
      if (_run.phase == RunPhase.showing) _stepSolution();
    });
  }

  void _stopSolution() {
    _timer?.cancel();
    _run.stopSolution();
    _refresh();
  }

  /// After the end: shows the position after the solver's move at [step].
  void _view(int step) {
    if (!_run.finished || step == _run.viewPly) return;
    Haptics.tap();
    _run.stepTo(step);
    _sound();
    _refresh(animate: true);
  }

  void _replace(Puzzle next, {bool practice = false}) {
    _timer?.cancel();
    Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) => PuzzleScreen(
          library: library,
          puzzle: next,
          practice: practice,
          evaluate: widget.evaluate,
          openGame: widget.openGame,
          hasGame: widget.hasGame,
        ),
      ),
    );
  }

  void _retry() => _replace(puzzle, practice: true);

  /// The next of the user's own puzzles, or null when none is waiting.
  Puzzle? get _nextMine =>
      puzzle.isFromMyGames ? library.waitingMine(lastId: puzzle.id) : null;

  void _next() {
    if (puzzle.isFromMyGames) {
      final next = _nextMine;
      next == null ? Navigator.of(context).pop() : _replace(next);
      return;
    }
    final pick = library.nextRated(lastId: puzzle.id);
    if (pick == null) {
      Navigator.of(context).pop();
      return;
    }
    if (pick.repeat) showRepeatNotice(context);
    _replace(pick.puzzle);
  }

  double _scaled(double size) => MediaQuery.textScalerOf(context).scale(size);

  // Every part but the board has a fixed height, so the board keeps its size
  // from the first move to the end.
  double get _headerHeight => math.max(56, _scaled(46) + 10);
  double get _stepsHeight => _scaled(40) + 20;
  double get _statusHeight => _scaled(48) + 4;
  double get _themesHeight => _scaled(20) + 12;
  double get _panelHeight =>
      8 +
      _stepsHeight +
      16 +
      _statusHeight +
      8 +
      _themesHeight +
      8 +
      mainButtonHeight +
      12;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: !_run.isValid
            ? Column(
                children: [
                  const Align(
                    alignment: Alignment.centerLeft,
                    child: BackButton(),
                  ),
                  const Expanded(
                    child: Center(
                      child: Text('This puzzle could not be read.'),
                    ),
                  ),
                ],
              )
            : LayoutBuilder(
                builder: (context, constraints) {
                  if (constraints.maxWidth > constraints.maxHeight) {
                    return Row(
                      children: [
                        Expanded(child: _boardArea()),
                        SizedBox(
                          width: math.min(384, constraints.maxWidth / 2),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _header(theme),
                              Expanded(child: _panel(theme)),
                            ],
                          ),
                        ),
                      ],
                    );
                  }
                  final board = math.min(
                    constraints.maxWidth + 2 * _stripHeight,
                    constraints.maxHeight - _headerHeight - _panelHeight,
                  );
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _header(theme),
                      SizedBox(height: math.max(0, board), child: _boardArea()),
                      Expanded(child: _panel(theme)),
                    ],
                  );
                },
              ),
      ),
    );
  }

  /// Whose move it is, and what the puzzle is. Its rating says how hard it
  /// is, so that waits for the end.
  Widget _header(ThemeData theme) {
    final scheme = theme.colorScheme;
    final origin = puzzle.origin;
    final String sub;
    if (origin != null) {
      sub = '${origin.label} · vs ${origin.opponent}';
    } else {
      final kind = _run.practice ? 'Practice' : 'Rated puzzle';
      sub = _run.finished && puzzle.rating != null
          ? '$kind · ${puzzle.rating}'
          : kind;
    }
    return SizedBox(
      height: _headerHeight,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 0, 16, 0),
        child: Row(
          children: [
            const BackButton(),
            const SizedBox(width: 12),
            KingTile(side: _run.solver, size: 40),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Semantics(
                    header: true,
                    child: Text(
                      toMoveText(_run.solver),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontSize: 20,
                        height: 26 / 20,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  Text(
                    sub,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: origin != null
                          ? scheme.tertiary
                          : scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _panel(ThemeData theme) {
    final content = Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _steps(theme),
          const SizedBox(height: 16),
          _status(theme),
          const SizedBox(height: 8),
          _themes(theme),
          const Spacer(),
          SizedBox(
            height: mainButtonHeight,
            child: Row(children: _actions(theme)),
          ),
        ],
      ),
    );
    // A short landscape screen or very large text scrolls.
    return LayoutBuilder(
      builder: (context, constraints) =>
          constraints.maxHeight >= _panelHeight - 8
          ? content
          : SingleChildScrollView(
              child: SizedBox(height: _panelHeight, child: content),
            ),
    );
  }

  /// One box per move the solver has got to: the move and its reply once
  /// played. After the end a tap shows the position after that move.
  Widget _steps(ThemeData theme) {
    const gap = 8.0;
    final steps = _run.steps;
    return SizedBox(
      height: _stepsHeight,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final fits =
              (constraints.maxWidth - gap * (steps.length - 1)) / steps.length;
          final width = fits.clamp(80.0, 112.0);
          final overflows = fits < width;
          return SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            // The move being looked for is the last one.
            reverse: overflows,
            child: Row(
              children: [
                for (final (i, step) in steps.indexed) ...[
                  if (i > 0) const SizedBox(width: gap),
                  SizedBox(
                    width: width,
                    child: _StepBox(
                      key: puzzleStepKey(i),
                      number: i + 1,
                      step: step,
                      seen: _run.finished && _sees(step),
                      onTap: _run.finished && step.viewPly != null
                          ? () => _view(step.viewPly!)
                          : null,
                    ),
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }

  /// [step]'s move, or the reply to it, is the last on the board.
  bool _sees(RunStep step) =>
      _run.viewPly == step.viewPly || _run.viewPly - 1 == step.viewPly;

  /// The themes, once the puzzle is over: before, they would give it away.
  Widget _themes(ThemeData theme) {
    final scheme = theme.colorScheme;
    return SizedBox(
      key: puzzleThemesKey,
      height: _themesHeight,
      child: !_run.finished
          ? null
          : SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final t in solveThemes(puzzle.themes, finished: true))
                    Container(
                      margin: const EdgeInsets.only(right: 8),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainerHigh,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        t.label,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontSize: 13,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                ],
              ),
            ),
    );
  }

  Widget _boardArea() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = math.min(
          constraints.maxWidth,
          constraints.maxHeight - 2 * _stripHeight,
        );
        if (size <= 0) return const SizedBox.shrink();
        final hint = _run.hintLevel >= 2 ? _run.hintSquare : null;
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _materialStrip(_run.solver.opposite, size),
              SizedBox(
                width: size,
                height: size,
                child: Stack(
                  children: [
                    Chessboard(
                      controller: _board,
                      size: size,
                      orientation: _run.solver,
                      settings: boardSettingsFor(AppearanceScope.of(context)),
                      onMove: (move, {viaDragAndDrop}) => _onMove(move),
                      shapes: {
                        if (hint != null)
                          Circle(
                            color: Theme.of(context).colorScheme.inversePrimary,
                            orig: hint,
                          ),
                      },
                      onTouchedSquare: (_) {
                        if (_run.phase == RunPhase.showing) _stopSolution();
                      },
                    ),
                    ..._mark(size),
                  ],
                ),
              ),
              _materialStrip(_run.solver, size),
            ],
          ),
        );
      },
    );
  }

  static const double _stripHeight = MaterialBar.height + 2 * _stripGap;
  static const double _stripGap = 2;

  /// What [side] is ahead by, on its side of the board; the players' names
  /// too on a puzzle from the user's games.
  Widget _materialStrip(Side side, double size) => Padding(
    padding: const EdgeInsets.symmetric(vertical: _stripGap),
    child: MaterialBar(
      board: _run.position.board,
      side: side,
      name: switch (puzzle.origin) {
        final origin? => side == Side.white ? origin.white : origin.black,
        null => null,
      },
      width: size - 16,
    ),
  );

  /// Where [move] puts the moving piece: castling, played as king takes
  /// rook, lands the king on the c or g file.
  static Square _landing(Position before, NormalMove move) {
    final piece = before.board.pieceAt(move.from);
    final target = before.board.pieceAt(move.to);
    if (piece?.role == Role.king &&
        target?.role == Role.rook &&
        target?.color == piece?.color) {
      final file = move.to.file.value > move.from.file.value ? 6 : 2;
      return Square.fromCoords(File(file), move.from.rank);
    }
    return move.to;
  }

  /// A star on a right move's square, a cross on a wrong one's.
  List<Widget> _mark(double size) {
    final move = _run.lastMove;
    final before = _run.positionBeforeLast;
    if (move is! NormalMove || before == null) return const [];
    final wrong = _run.phase == RunPhase.wrong;
    // Only the solver's own moves: never the setup move or a reply.
    final right =
        _run.solverMovedLast &&
        (_run.phase == RunPhase.replying || _run.phase == RunPhase.solved);
    if (!wrong && !right) return const [];
    final square = _landing(before, move);
    final squareSize = size / 8;
    final badge = squareSize * 0.5;
    final orientation = _run.solver;
    final file = orientation == Side.white
        ? square.file.value
        : 7 - square.file.value;
    final rank = orientation == Side.white
        ? 7 - square.rank.value
        : square.rank.value;
    final left = (file * squareSize + squareSize * 0.646).clamp(
      0.0,
      size - badge,
    );
    final top = (rank * squareSize - squareSize * 0.146).clamp(
      0.0,
      size - badge,
    );
    final scheme = Theme.of(context).colorScheme;
    return [
      Positioned(
        key: wrong ? puzzleWrongMarkKey : puzzleRightMarkKey,
        left: left,
        top: top,
        width: badge,
        height: badge,
        child: wrong
            ? Container(
                decoration: BoxDecoration(
                  color: scheme.errorContainer,
                  shape: BoxShape.circle,
                ),
                child: FittedBox(
                  child: Icon(Icons.close, color: scheme.onErrorContainer),
                ),
              )
            : ClassificationBadge(
                classification: Classification.best,
                size: badge,
              ),
      ),
    ];
  }

  /// What to do, and a word more about it.
  (String, String) _statusText() {
    const orSolution = 'Try another move or see the solution';
    switch (_run.phase) {
      case RunPhase.setup:
      case RunPhase.solving:
        if (_judgingFailed) return ('Could not check that move', orSolution);
        if (_run.hintLevel > 0) {
          return _run.hintLevel == 1
              ? (hintFor(puzzle.themes), '')
              : ('Move the circled piece', '');
        }
        return (
          'Find the best move',
          _run.triedHere
              ? orSolution
              : _run.ply > 1
              ? 'Right, keep going'
              : '',
        );
      case RunPhase.replying:
        return ('Right, keep going', '');
      case RunPhase.judging:
        return ('Checking that move…', '');
      case RunPhase.wrong:
        return ('Not this one', orSolution);
      case RunPhase.showing:
        return ('Solution', 'Move ${math.max(1, _run.ply - 1)}');
      case RunPhase.solved:
        return ('Solved', _endText());
      case RunPhase.failed:
        return ('Failed', _endText());
    }
  }

  /// How the attempt went. Never how it is scored or when it comes back.
  String _endText() {
    if (_run.phase == RunPhase.solved) {
      if (_run.solvedHow == SolvedHow.alternative) return 'That works too';
      if (_run.solvedHow == SolvedHow.withHint) return 'With a hint';
    }
    final total = _run.lastPly ~/ 2;
    if (_run.phase == RunPhase.failed) {
      return '${_run.found} of $total moves found';
    }
    return switch (total) {
      1 => 'Move found',
      2 => 'Both moves found',
      _ => 'All $total moves found',
    };
  }

  Widget _status(ThemeData theme) {
    final scheme = theme.colorScheme;
    final (title, detail) = _statusText();
    final outcome = _outcome;
    final showsRating = _run.finished && outcome != null && outcome.rated;
    const figures = [FontFeature.tabularFigures()];
    return SizedBox(
      key: puzzleStatusKey,
      height: _statusHeight,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Semantics(
              liveRegion: true,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontSize: 20,
                      height: 28 / 20,
                      fontWeight: FontWeight.w500,
                      color: switch (_run.phase) {
                        RunPhase.solved => scheme.primary,
                        RunPhase.failed || RunPhase.wrong => scheme.error,
                        _ => null,
                      },
                    ),
                  ),
                  Text(
                    detail,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      letterSpacing: 0,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (showsRating) ...[
            const SizedBox(width: 12),
            Column(
              key: puzzleDeltaKey,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  '${outcome.after}',
                  style: theme.textTheme.headlineMedium?.copyWith(
                    height: 30 / 28,
                    fontWeight: FontWeight.w500,
                    fontFeatures: figures,
                  ),
                ),
                Text(
                  signed(outcome.change),
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontFeatures: figures,
                    color: outcome.change < 0 ? scheme.error : scheme.primary,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  List<Widget> _actions(ThemeData theme) {
    const size = Size(0, mainButtonHeight);
    final text = mainButtonText(theme);
    final phase = _run.phase;
    final scheme = theme.colorScheme;
    Widget solution({required bool enabled}) => Expanded(
      child: OutlinedButton(
        key: puzzleSolutionKey,
        onPressed: enabled ? _showSolution : null,
        style: OutlinedButton.styleFrom(
          minimumSize: size,
          textStyle: text,
          side: BorderSide(color: scheme.outlineVariant),
        ),
        child: const _OneLine('Solution'),
      ),
    );
    final quiet = FilledButton.styleFrom(
      minimumSize: size,
      textStyle: text,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      backgroundColor: scheme.surfaceContainerHigh,
      foregroundColor: scheme.onSurface,
    );
    final strong = FilledButton.styleFrom(minimumSize: size, textStyle: text);
    const gap = SizedBox(width: 12);
    switch (phase) {
      case RunPhase.setup:
      case RunPhase.solving:
      case RunPhase.replying:
      case RunPhase.judging:
        final live = phase == RunPhase.solving;
        return [
          Expanded(
            child: FilledButton.tonal(
              key: puzzleHintKey,
              onPressed: live && _run.hintLevel < 2 ? _hint : null,
              style: strong,
              child: _OneLine(_run.hintLevel == 1 ? 'Show the piece' : 'Hint'),
            ),
          ),
          gap,
          solution(enabled: live || phase == RunPhase.replying),
        ];
      case RunPhase.wrong:
        return [
          Expanded(
            child: FilledButton(
              key: puzzleTryAgainKey,
              onPressed: _tryAgain,
              style: strong,
              child: const _OneLine('Try again'),
            ),
          ),
          gap,
          solution(enabled: true),
        ];
      case RunPhase.showing:
        return [
          Expanded(
            child: OutlinedButton(
              onPressed: _stopSolution,
              style: OutlinedButton.styleFrom(
                minimumSize: size,
                textStyle: text,
                side: BorderSide(color: scheme.outlineVariant),
              ),
              child: const _OneLine('Stop'),
            ),
          ),
        ];
      case RunPhase.solved:
      case RunPhase.failed:
        final origin = puzzle.origin;
        final canOpen =
            origin != null &&
            widget.openGame != null &&
            (widget.hasGame?.call(origin.gameId) ?? true);
        final String next;
        if (!puzzle.isFromMyGames) {
          next = 'Next puzzle';
        } else {
          next = _nextMine == null ? 'Done' : 'Next';
        }
        return [
          IconButton.filled(
            key: puzzleRetryKey,
            tooltip: 'Retry',
            onPressed: _retry,
            style: IconButton.styleFrom(
              fixedSize: const Size.square(mainButtonHeight),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(buttonRadius),
              ),
              backgroundColor: scheme.surfaceContainerHigh,
              foregroundColor: scheme.onSurface,
            ),
            icon: const Icon(Icons.replay, size: 22),
          ),
          gap,
          if (canOpen) ...[
            FilledButton(
              key: puzzleOpenGameKey,
              onPressed: () => widget.openGame!(origin.gameId, origin.ply),
              style: quiet,
              child: const Text('Open game'),
            ),
            gap,
          ],
          Expanded(
            child: FilledButton(
              key: puzzleNextKey,
              onPressed: _next,
              style: strong,
              child: _OneLine(next),
            ),
          ),
        ];
    }
  }
}

/// One of the solver's moves: green once found, red while a wrong move is on
/// the board, grey when the solution played it.
class _StepBox extends StatelessWidget {
  const _StepBox({
    super.key,
    required this.number,
    required this.step,
    required this.seen,
    required this.onTap,
  });

  final int number;
  final RunStep step;

  /// Its position is on the board, after the end.
  final bool seen;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final done = step.viewPly != null;
    final Color fill;
    final Color ink;
    final Color replyInk;
    Color line;
    if (step.wrong) {
      fill = line = scheme.errorContainer;
      ink = replyInk = scheme.onErrorContainer;
    } else if (step.current) {
      fill = Colors.transparent;
      ink = line = replyInk = scheme.primary;
    } else if (step.found) {
      fill = line = scheme.primaryContainer;
      ink = scheme.onPrimaryContainer;
      replyInk = scheme.primary;
    } else {
      fill = line = scheme.surfaceContainerHigh;
      ink = scheme.onSurface;
      replyInk = scheme.onSurfaceVariant;
    }
    if (seen) line = step.found ? scheme.primary : scheme.onSurfaceVariant;
    final san = step.san;
    final move = theme.textTheme.titleMedium?.copyWith(
      height: 22 / 16,
      letterSpacing: 0,
      color: ink,
    );
    return Semantics(
      button: onTap != null,
      selected: seen,
      label: done ? 'Move $number, $san' : 'Move $number',
      excludeSemantics: true,
      child: Material(
        color: fill,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(width: 1.5, color: line),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(san ?? '$number', maxLines: 1, style: move),
                ),
                if (step.reply case final reply?)
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      reply,
                      maxLines: 1,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: 13,
                        height: 18 / 13,
                        letterSpacing: 0,
                        color: replyInk,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A button label that shrinks rather than wraps or overflows.
class _OneLine extends StatelessWidget {
  const _OneLine(this.text);

  final String text;

  @override
  Widget build(BuildContext context) =>
      FittedBox(fit: BoxFit.scaleDown, child: Text(text, maxLines: 1));
}
