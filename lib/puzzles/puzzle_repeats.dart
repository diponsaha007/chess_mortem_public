/// Keeps one copy of each puzzle cut from the user's games. Pure Dart.
library;

import 'package:dartchess/dartchess.dart';

import 'puzzle.dart';
import 'puzzle_progress.dart';

/// [puzzles] (newest game first) without the repeats:
///
/// * the same position from the same game saved twice (deleted and added
///   again, it is a new game): the newest copy stays and takes over the
///   older one's result and schedule in [progress];
/// * a puzzle that starts inside another's line in the same game: solving
///   the longer one already plays it.
List<Puzzle> withoutRepeats(List<Puzzle> puzzles, PuzzleProgress progress) {
  final kept = <String, Puzzle>{};
  for (final puzzle in puzzles) {
    final origin = puzzle.origin;
    final key = origin == null
        ? puzzle.id
        : '${origin.white}\n${origin.black}\n${origin.ply}\n'
              '${puzzle.fen}\n${puzzle.moves.firstOrNull}';
    final copy = kept.putIfAbsent(key, () => puzzle);
    if (copy.id != puzzle.id) progress.takeOver(from: puzzle.id, to: copy.id);
  }

  final inLine = <String>{};
  final starts = <Puzzle, String>{};
  for (final puzzle in kept.values) {
    final String start;
    final List<String> later;
    try {
      start = _placement(puzzle.start.fen);
      later = _laterPositions(puzzle);
    } catch (_) {
      continue; // A damaged puzzle: the solve screen says so.
    }
    final game = puzzle.origin?.gameId;
    starts[puzzle] = '$game $start';
    inLine.addAll(later.map((position) => '$game $position'));
  }
  return [
    for (final puzzle in kept.values)
      if (!inLine.contains(starts[puzzle])) puzzle,
  ];
}

/// Where the solver moves again in [puzzle]'s line, after the first move.
List<String> _laterPositions(Puzzle puzzle) {
  final positions = <String>[];
  var position = puzzle.setupPosition;
  for (final (i, uci) in puzzle.moves.indexed) {
    final parsed = Move.parse(uci);
    final move = parsed is NormalMove ? position.normalizeMove(parsed) : parsed;
    if (move == null || !position.isLegal(move)) break;
    position = position.play(move);
    if (i.isEven && i > 0) positions.add(_placement(position.fen));
  }
  return positions;
}

/// The pieces and the side to move, without the move counters.
String _placement(String fen) => fen.split(' ').take(2).join(' ');
