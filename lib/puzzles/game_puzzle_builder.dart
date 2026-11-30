/// Cuts puzzles from an analysed game: the moments it turned, where every
/// move the solver plays is the only good one.
///
/// For each Mistake, Blunder and Miss on the mainline two positions are
/// tried: before the slip (the side that slipped solves) and after it (the
/// other side solves). From there the engine's line is walked one pair of
/// moves at a time. Each solver move must be an only move (a runner-up
/// search puts it [onlyMoveThreshold] ahead of the second best), and the
/// walk stops where the point is made: mate, or material won and settled.
/// It is kept with 2 to 5 solver moves, trailing quiet moves cut, and only
/// if the later moves win at least 2 pawns more than the first one did.
library;

import 'package:dartchess/dartchess.dart';

import '../engine/engine.dart';
import '../model/classification.dart';
import '../model/eval.dart';
import '../model/game_phase.dart';
import '../model/game_tree.dart';
import '../model/material_balance.dart';
import '../model/move_tags.dart';
import 'puzzle.dart';

/// The longest puzzle, in solver moves.
const int maxPuzzleMoves = 5;

/// The shortest: a one-move fix is not a puzzle.
const int minPuzzleMoves = 2;

/// A puzzle's later moves must win this much more than its first, in pawns.
const int minLaterGain = 2;

/// Two puzzles of a game with the same first move this close together are
/// one tactic left on the board; only the first is kept.
const int repeatPlies = 8;

/// Bump when the rules change, so built games are built again.
const int builderVersion = 1;

/// One solver move of a walked line.
class _Step {
  _Step({
    required this.gap,
    required this.forced,
    required this.capture,
    required this.check,
    required this.mates,
    required this.gain,
    required this.winPct,
  });

  final double? gap;
  final bool forced;
  final bool capture;
  final bool check;
  final bool mates;
  final int gain;
  final double winPct;

  bool get unique => forced || (gap != null && gap! >= onlyMoveThreshold);
  bool get forcing => capture || check || mates;
}

enum _End { mate, mateLine, material }

class _Walk {
  _Walk(this.steps, this.line, this.end, {this.afterPv = const []});

  final List<_Step> steps;
  final List<String> line;
  final _End end;

  /// The engine's line after the walk's last solver move.
  final List<String> afterPv;

  /// The tactics of the first [kept] solver moves only, read with the one
  /// reply that settles them, so a theme never names what comes after the
  /// puzzle ends.
  LineReading readingFor(Position start, int kept) {
    final plies = 2 * kept - 1;
    final reply = plies < line.length
        ? [line[plies]]
        : afterPv.take(1).toList();
    return readLine(start: start, pvUci: [...line.take(plies), ...reply]);
  }
}

/// The puzzles in [tree], whose mainline must be analysed and classified.
/// With [userSide] known, the user's slips give both positions and the
/// opponent's give only the one after (the user to move). [cancelled] is
/// asked between searches: a game closed mid-build gives nothing.
Future<List<Puzzle>> buildGamePuzzles({
  required GameTree tree,
  required ChessEngine engine,
  required String gameId,
  required int depth,
  Side? userSide,
  bool Function()? cancelled,
}) async {
  bool stop() => cancelled?.call() ?? false;
  final mainline = tree.mainline;
  final positions = [tree.root, ...mainline];
  final division = positions.length < 2
      ? GameDivision.empty
      : divide([
          for (final node in positions.take(positions.length - 1))
            node.position.board,
        ]);
  final white = tree.header('White') ?? 'White';
  final black = tree.header('Black') ?? 'Black';

  final seen = <String>{};
  final puzzles = <Puzzle>[];
  final firstMoves = <(String, int)>[];
  for (final node in mainline) {
    final verdict = node.classification;
    if (verdict == null || !verdict.isMistakeOrWorse || node.isBook) continue;
    final slipper = node.sideThatMoved;
    final next = node.children.isEmpty ? null : node.children.first;
    final found = next != null && next.move?.uci == node.eval?.bestMoveUci;
    final sources = [
      if (userSide == null || userSide == slipper)
        (GamePuzzleSource.beforeSlip, node.parent!),
      (GamePuzzleSource.afterSlip, node),
    ];
    for (final (source, start) in sources) {
      if (start.isRoot || start.position.isGameOver) continue;
      if (!seen.add(start.position.fen)) continue;
      if (stop()) return const [];
      final walk = await _walk(start, engine, depth, stop);
      if (stop()) return const [];
      if (walk == null) continue;
      final kept = _kept(walk);
      if (kept == null) continue;
      final firstMove = walk.line.first;
      if (firstMoves.any(
        (m) => m.$1 == firstMove && (start.ply - m.$2).abs() <= repeatPlies,
      )) {
        continue;
      }
      firstMoves.add((firstMove, start.ply));
      final steps = walk.steps.take(kept).toList();
      final line = walk.line.take(2 * kept - 1).toList();
      puzzles.add(
        Puzzle(
          id: 'g:$gameId:${start.ply}',
          fen: start.parent!.position.fen,
          moves: [start.move!.uci, ...line],
          themes: _themes(
            steps: steps,
            reading: walk.readingFor(start.position, kept),
            phase: division.phaseAt(start.ply),
          ),
          origin: GamePuzzleOrigin(
            gameId: gameId,
            ply: start.ply,
            source: source,
            slipper: slipper,
            found: source == GamePuzzleSource.afterSlip && found,
            white: white,
            black: black,
            userSide: userSide,
            stepWinPcts: [for (final s in steps) s.winPct],
          ),
        ),
      );
    }
  }
  return puzzles;
}

/// The engine's line from [start] for the side to move there, or null when
/// it never makes its point inside [maxPuzzleMoves] solver moves.
Future<_Walk?> _walk(
  GameNode start,
  ChessEngine engine,
  int depth,
  bool Function() stop,
) async {
  final s = start.position;
  final solver = s.turn;
  // Positions the game already searched are read from the tree.
  GameNode? known = start;
  GameNode? childOf(GameNode? node, String uci) {
    if (node == null) return null;
    for (final child in node.children) {
      if (child.move?.uci == uci) return child;
    }
    return null;
  }

  Future<EngineEval> evalOf(GameNode? node, Position position) async =>
      node?.eval ?? await engine.evaluate(position.fen, depth: depth);

  var eval = await evalOf(known, s);
  var position = s;
  final steps = <_Step>[];
  final line = <String>[];
  for (var k = 0; k < maxPuzzleMoves; k++) {
    if (stop()) return null;
    final best = eval.bestMoveUci;
    final move = best == null ? null : Move.parse(best);
    if (best == null || move == null || !position.isLegal(move)) return null;
    final legal = legalMoveUcis(position);
    double? gap;
    if (legal.length > 1) {
      final runner = await engine.evaluateRunnerUp(
        position.fen,
        searchMoves: runnerUpMoves(position, best),
        depth: runnerUpDepthFor(eval.depth),
      );
      if (runner != null) {
        gap = winPctFor(eval, solver) - winPctFor(runner, solver);
      }
    }
    final san = position.makeSan(move).$2;
    final winPct = winPctFor(eval, solver);
    position = position.play(move);
    line.add(best);
    steps.add(
      _Step(
        gap: gap,
        forced: legal.length == 1,
        capture: san.contains('x'),
        check: position.isCheck,
        mates: position.isCheckmate,
        gain:
            materialFor(position.board, solver) - materialFor(s.board, solver),
        winPct: winPct,
      ),
    );
    if (position.isCheckmate) {
      return _Walk(steps, line, _End.mate);
    }
    if (position.isGameOver) return null;
    known = childOf(known, best);
    final after = await evalOf(known, position);
    final reading = readLine(start: s, pvUci: [...line, ...after.pvUci]);
    if (!reading.pays) return null;
    if (reading.plies <= line.length + 1) {
      return _Walk(
        steps,
        line,
        reading.mates ? _End.mateLine : _End.material,
        afterPv: after.pvUci,
      );
    }
    final reply = after.bestMoveUci;
    final replyMove = reply == null ? null : Move.parse(reply);
    if (reply == null || replyMove == null || !position.isLegal(replyMove)) {
      return null;
    }
    position = position.play(replyMove);
    line.add(reply);
    known = childOf(known, reply);
    eval = await evalOf(known, position);
  }
  return null;
}

/// How many of [walk]'s solver moves make the puzzle, or null when it is
/// not one: trailing quiet moves are cleanup, the later moves must win
/// more than the first, and every move but the last must be the only one.
int? _kept(_Walk walk) {
  var n = walk.steps.length;
  while (n > 1 && !walk.steps[n - 1].forcing) {
    n--;
  }
  if (n < minPuzzleMoves) return null;
  final last = walk.steps[n - 1];
  if (!last.mates && walk.end != _End.mate) {
    if (last.gain - walk.steps.first.gain < minLaterGain) return null;
  }
  for (var i = 0; i < n - 1; i++) {
    if (!walk.steps[i].unique) return null;
  }
  return n;
}

/// The themes the app can name for a puzzle of [steps].
List<String> _themes({
  required List<_Step> steps,
  required LineReading reading,
  required GamePhase phase,
}) {
  final n = steps.length;
  final mates = steps.last.mates;
  return [
    if (mates) ...['mate', 'mateIn${n >= 5 ? 5 : n}'],
    if (!mates) steps.last.winPct >= 90 ? 'crushing' : 'advantage',
    for (final motif in reading.motifs)
      ?switch (motif) {
        Motif.mate => null,
        Motif.backRankMate => mates ? 'backRankMate' : null,
        Motif.hangingPiece => 'hangingPiece',
        Motif.fork => 'fork',
        Motif.pin => 'pin',
        Motif.skewer => 'skewer',
        Motif.discoveredAttack => 'discoveredAttack',
        Motif.trappedPiece => 'trappedPiece',
      },
    switch (phase) {
      GamePhase.opening => 'opening',
      GamePhase.middlegame => 'middlegame',
      GamePhase.endgame => 'endgame',
    },
    n == 2 ? 'short' : (n == 3 ? 'long' : 'veryLong'),
  ];
}
