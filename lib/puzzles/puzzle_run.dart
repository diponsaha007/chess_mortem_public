/// One attempt at a puzzle, as a state machine the solve screen drives.
/// Pure Dart: the screen owns the timers, this owns the rules.
library;

import 'package:dartchess/dartchess.dart';

import 'puzzle.dart';

enum RunPhase {
  /// Before the setup move.
  setup,

  /// The solver's move.
  solving,

  /// A right move; the opponent's reply comes next.
  replying,

  /// A wrong move is on the board.
  wrong,

  /// Another move is being judged by the engine (puzzles from the user's
  /// games only).
  judging,

  /// The solution is playing out.
  showing,

  solved,
  failed,
}

/// How the solver's move was judged.
enum MoveResult { right, solved, wrong, needsJudging }

/// How a solved puzzle was solved.
enum SolvedHow { clean, withHint, alternative }

/// One of the solver's moves as the solve screen shows it.
class RunStep {
  const RunStep({
    this.san,
    this.reply,
    this.found = false,
    this.wrong = false,
    this.current = false,
    this.viewPly,
  });

  /// The move, or null while it is still to be found.
  final String? san;

  /// The opponent's answer, once played.
  final String? reply;

  /// The solver found it at the first try.
  final bool found;

  /// A wrong move is on the board here.
  final bool wrong;

  /// The move being looked for.
  final bool current;

  /// [PuzzleRun.stepTo]'s step that shows it; null until it is played.
  final int? viewPly;
}

class PuzzleRun {
  PuzzleRun(this.puzzle, {this.practice = false}) {
    var position = puzzle.setupPosition;
    _line.add(position);
    for (final uci in puzzle.moves) {
      final move = _normalized(position, uci);
      if (move == null || !position.isLegal(move)) break;
      _moves.add(move);
      position = position.play(move);
      _line.add(position);
    }
  }

  final Puzzle puzzle;

  /// A Retry or a puzzle reopened from the history: never rated.
  final bool practice;

  final List<Position> _line = [];
  final List<Move> _moves = [];

  RunPhase phase = RunPhase.setup;

  /// How many of the line's moves are on the board.
  int ply = 0;

  /// The wrong or alternative move on the board, with the position after it.
  Move? offMove;
  Position? offPosition;

  /// The first wrong move or Show solution: the attempt counts as failed,
  /// whatever comes after.
  bool failedOnce = false;

  /// The solver moves, by number from 0, that had a wrong try or that the
  /// solution played.
  final Set<int> _missed = {};

  /// How many moves the solver found at the first try, a failure earlier in
  /// the line or not.
  int get found {
    final played = (finished ? lastPly : ply) ~/ 2;
    return played - _missed.where((i) => i < played).length;
  }

  /// A wrong move was already taken back at this step.
  bool get triedHere => _missed.contains(ply ~/ 2);

  void _fail() {
    _missed.add(ply ~/ 2);
    failedOnce = true;
  }

  /// Hints asked at the current step: 0, 1 (the theme) or 2 (the piece).
  int hintLevel = 0;

  /// Any hint asked during the attempt.
  bool hinted = false;

  SolvedHow? solvedHow;

  /// The finished attempt has been recorded.
  bool recorded = false;

  /// The line is playable: a damaged puzzle has fewer moves than it says.
  bool get isValid =>
      _moves.length == puzzle.moves.length && _moves.length >= 2;

  Side get solver => _line.first.turn.opposite;

  /// The solver's moves in the whole line.
  int get solverMoves => _moves.length ~/ 2;

  bool get finished => phase == RunPhase.solved || phase == RunPhase.failed;

  /// The position on the board.
  Position get position => offPosition ?? _line[ply];

  /// The move that led to [position].
  Move? get lastMove => offMove ?? (ply == 0 ? null : _moves[ply - 1]);

  /// The position before [lastMove].
  Position? get positionBeforeLast =>
      offMove != null ? _line[ply] : (ply == 0 ? null : _line[ply - 1]);

  /// The line's move at [index] and the positions around it.
  Move moveAt(int index) => _moves[index];
  Position positionAt(int index) => _line[index];
  int get length => _moves.length;

  /// The solution move the solver has to find now.
  Move? get expected =>
      phase == RunPhase.solving && ply < _moves.length ? _moves[ply] : null;

  /// The square the second hint lights up.
  Square? get hintSquare => switch (expected) {
    NormalMove(:final from) => from,
    _ => null,
  };

  void playSetup() {
    if (phase != RunPhase.setup) return;
    ply = 1;
    phase = RunPhase.solving;
  }

  /// Judges the solver's [move]. Right is the line's move, or any mate. A
  /// puzzle from the user's games asks the engine about any other move
  /// ([MoveResult.needsJudging]); a bundled one calls it wrong.
  MoveResult play(Move move) {
    if (phase != RunPhase.solving) return MoveResult.wrong;
    final position = _line[ply];
    final normalized = move is NormalMove ? position.normalizeMove(move) : move;
    final after = position.play(normalized);
    final isLine = normalized == _moves[ply];
    if (isLine || after.isCheckmate) {
      if (!isLine) {
        // A different mate: the puzzle ends on it.
        offMove = normalized;
        offPosition = after;
        return _solve();
      }
      ply++;
      if (ply >= _moves.length) return _solve();
      phase = RunPhase.replying;
      hintLevel = 0;
      return MoveResult.right;
    }
    offMove = normalized;
    offPosition = after;
    if (puzzle.isFromMyGames) {
      phase = RunPhase.judging;
      return MoveResult.needsJudging;
    }
    _fail();
    phase = RunPhase.wrong;
    return MoveResult.wrong;
  }

  /// The engine's answer for a move [play] sent to judging.
  MoveResult judged({required bool good}) {
    if (phase != RunPhase.judging) return MoveResult.wrong;
    if (good) {
      // After an earlier wrong move this still ends failed.
      solvedHow = SolvedHow.alternative;
      return _solve();
    }
    _fail();
    phase = RunPhase.wrong;
    return MoveResult.wrong;
  }

  /// The engine could not judge the move: it is taken back, nothing lost.
  void judgingFailed() {
    if (phase != RunPhase.judging) return;
    offMove = null;
    offPosition = null;
    phase = RunPhase.solving;
  }

  MoveResult _solve() {
    solvedHow ??= hinted ? SolvedHow.withHint : SolvedHow.clean;
    if (offMove != null) {
      // The puzzle ended on the solver's own move, off the line: keep it as
      // the last position to step to.
      _finalOff = offMove;
      _finalOffPosition = offPosition;
      _finishPly = ply;
    }
    phase = failedOnce ? RunPhase.failed : RunPhase.solved;
    return MoveResult.solved;
  }

  /// The opponent's reply after a right move.
  void playReply() {
    if (phase != RunPhase.replying) return;
    ply++;
    if (ply >= _moves.length) {
      _solve();
    } else {
      phase = RunPhase.solving;
    }
  }

  /// Takes back a wrong move; the attempt stays failed.
  void tryAgain() {
    if (phase != RunPhase.wrong) return;
    offMove = null;
    offPosition = null;
    phase = RunPhase.solving;
  }

  void hint() {
    if (phase != RunPhase.solving || hintLevel >= 2) return;
    hintLevel++;
    hinted = true;
  }

  /// Starts the solution from the step the solver is on.
  void showSolution() {
    if (finished || phase == RunPhase.setup) return;
    _fail();
    for (var i = ply ~/ 2; i < solverMoves; i++) {
      _missed.add(i);
    }
    offMove = null;
    offPosition = null;
    // From a right move, the reply is the solution's next step.
    phase = RunPhase.showing;
  }

  /// One move of the solution; false once it has all played.
  bool stepSolution() {
    if (phase != RunPhase.showing) return false;
    if (ply >= _moves.length) {
      phase = RunPhase.failed;
      return false;
    }
    ply++;
    if (ply >= _moves.length) phase = RunPhase.failed;
    return true;
  }

  /// Ends a Show at once, on the last move.
  void stopSolution() {
    if (phase != RunPhase.showing) return;
    ply = _moves.length;
    phase = RunPhase.failed;
  }

  Move? _finalOff;
  Position? _finalOffPosition;
  int? _finishPly;

  /// The step on the board after the end: the line's ply, or one past the
  /// finishing ply for the solver's own move off the line.
  int get viewPly =>
      offMove != null && _finishPly != null ? _finishPly! + 1 : ply;

  /// The last step after the end: the solver's own finishing move when it
  /// was off the line, else the line's last move.
  int get lastPly => _finishPly == null ? _moves.length : _finishPly! + 1;

  /// The move on the board was the solver's.
  bool get solverMovedLast =>
      lastMove != null && phase != RunPhase.setup && position.turn != solver;

  /// After the end: steps through the line, from the setup move to the last
  /// ([viewPly] numbering).
  void stepTo(int step) {
    if (!finished) return;
    final finish = _finishPly;
    if (finish != null && step > finish) {
      ply = finish;
      offMove = _finalOff;
      offPosition = _finalOffPosition;
      return;
    }
    ply = step.clamp(1, finish ?? _moves.length);
    offMove = null;
    offPosition = null;
  }

  /// The solver's moves the attempt has got to, in order, each with the
  /// opponent's reply: one box each on screen. Only moves already played or
  /// being looked for are in it, so it never tells how long the line is.
  /// After the end it holds them all.
  List<RunStep> get steps {
    final end = finished ? lastPly : ply;
    final steps = <RunStep>[];
    for (var i = 1; i < end && i < _moves.length; i += 2) {
      if (finished && _finishPly == i) break;
      steps.add(
        RunStep(
          san: _san(i),
          reply: i + 1 < end && i + 1 < _moves.length ? _san(i + 1) : null,
          found: !_missed.contains(steps.length),
          viewPly: i + 1,
        ),
      );
    }
    final off = offMove ?? _finalOff;
    final offSan = off == null
        ? null
        : _line[_finishPly ?? ply].makeSan(off).$2;
    if (_finishPly != null) {
      steps.add(
        RunStep(
          san: offSan,
          found: !_missed.contains(steps.length),
          viewPly: _finishPly! + 1,
        ),
      );
    } else if (!finished &&
        (phase == RunPhase.solving ||
            phase == RunPhase.wrong ||
            phase == RunPhase.judging ||
            steps.isEmpty)) {
      steps.add(
        RunStep(san: offSan, wrong: phase == RunPhase.wrong, current: true),
      );
    }
    return steps;
  }

  String _san(int index) => _line[index].makeSan(_moves[index]).$2;

  static Move? _normalized(Position position, String uci) {
    final move = Move.parse(uci);
    if (move is NormalMove) return position.normalizeMove(move);
    return move;
  }
}
