import 'package:chess_mortem/model/classification.dart';
import 'package:chess_mortem/model/eval.dart';
import 'package:chess_mortem/model/game_tree.dart';
import 'package:chess_mortem/share/annotated_pgn.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter_test/flutter_test.dart';

/// 1.e4 e5 2.Qh5 Nc6 3.Bc4 Nf6?? 4.Qxf7#, analysed by hand: two book moves,
/// then Best moves, a blunder with a better line, and mate.
GameTree _analysedGame() {
  final tree = GameTree.fromPgn(
    '[Event "Club night"]\n[Site "https://example.org/game/1"]\n'
    '[Date "2026.11.20"]\n[White "Ann Example"]\n[Black "Ben Sample"]\n'
    '[WhiteElo "1450"]\n[Termination "Ann Example won by checkmate"]\n'
    '[Result "1-0"]\n\n'
    '1. e4 e5 2. Qh5 Nc6 3. Bc4 Nf6 4. Qxf7# 1-0',
  );
  final moves = tree.mainline;
  for (final node in [tree.root, ...moves]) {
    node.eval = const EngineEval(cp: 30, bestMoveUci: null, depth: 15);
    node.classification = Classification.best;
  }
  moves[0].openingName = "C20 King's Pawn Game";
  moves[1].openingName = "C20 King's Pawn Game";
  moves[2].classification = Classification.inaccuracy;
  moves[2].eval = const EngineEval(cp: -25, bestMoveUci: null, depth: 15);
  // Before Black's 3rd move the engine wanted g6, and the line goes on.
  moves[4].eval = const EngineEval(
    cp: 30,
    bestMoveUci: 'g7g6',
    pvUci: ['g7g6', 'h5f3'],
    depth: 15,
  );
  moves[5].classification = Classification.blunder;
  moves[5].eval = const EngineEval(mateIn: 1, bestMoveUci: null, depth: 15);
  moves[6].eval = const EngineEval.checkmate(mated: Side.black, depth: 0);
  return tree;
}

String _line(GameNode node) =>
    node.isBook && node.ply == 1 ? node.openingName! : 'Line for ${node.san}.';

void main() {
  test('writes the analysis as a PGN other programs read', () {
    final pgn = annotatedPgn(
      _analysedGame(),
      coachLineFor: _line,
      appLink: 'https://example.org/app',
    );
    expect(
      pgn,
      '[Event "?"]\n'
      '[Site "?"]\n'
      '[Date "2026.11.20"]\n'
      '[Round "?"]\n'
      '[White "Ann Example"]\n'
      '[Black "Ben Sample"]\n'
      '[Result "1-0"]\n'
      '[WhiteElo "1450"]\n'
      '[ECO "C20"]\n'
      '[Opening "King\'s Pawn Game"]\n'
      '[Annotator "Chess Mortem"]\n'
      '\n'
      "1. e4 { King's Pawn Game. [%eval 0.30] } "
      'e5 { Line for e5. [%eval 0.30] } '
      '2. Qh5 \$6 { Out of book. Inaccuracy. Line for Qh5. [%eval -0.25] } '
      '2... Nc6 { Line for Nc6. [%eval 0.30] } '
      '3. Bc4 { Line for Bc4. [%eval 0.30] } '
      'Nf6 \$4 { Blunder. Line for Nf6. [%eval #1] } '
      '( 3... g6 4. Qf3 ) '
      '4. Qxf7# { Line for Qxf7#. } '
      '{ Accuracy: White ${_accuracy(Side.white)}, '
      'Black ${_accuracy(Side.black)}. '
      'Analysed with Chess Mortem: https://example.org/app } 1-0\n',
    );
  });

  test('reads back with the same moves, marks and better line', () {
    final pgn = annotatedPgn(_analysedGame(), coachLineFor: _line);
    final game = PgnGame.parsePgn(pgn);
    expect(game.moves.mainline().map((d) => d.san).toList(), [
      'e4', 'e5', 'Qh5', 'Nc6', 'Bc4', 'Nf6', 'Qxf7#', //
    ]);
    final nf6 = game.moves.mainline().elementAt(5);
    expect(nf6.nags, [4]);
    final beforeNf6 = game
        .moves
        .children
        .first
        .children
        .first
        .children
        .first
        .children
        .first
        .children
        .first;
    expect(beforeNf6.children.map((c) => c.data.san), ['Nf6', 'g6']);
    expect(game.headers['Site'], '?');
    expect(game.headers.containsKey('Termination'), isFalse);
  });

  test('the better line carries its eval once the board searched it', () {
    final tree = _analysedGame();
    final before = tree.mainline[4];
    final g6 = tree.addMove(before, Move.parse('g7g6')!);
    final qf3 = tree.addMove(g6, Move.parse('h5f3')!);
    qf3.eval = const EngineEval(cp: 40, bestMoveUci: null, depth: 15);
    final pgn = annotatedPgn(tree, coachLineFor: _line);
    expect(pgn, contains('( 3... g6 4. Qf3 { [%eval 0.40] } )'));
  });

  test('Great and Miss borrow ! and ? and say their word', () {
    final tree = _analysedGame();
    tree.mainline[2].classification = Classification.great;
    tree.mainline[5].classification = Classification.miss;
    final pgn = annotatedPgn(tree, coachLineFor: _line);
    expect(pgn, contains('2. Qh5 \$1 { Out of book. Great. Line for Qh5.'));
    expect(pgn, contains('Nf6 \$2 { Miss. Line for Nf6.'));
  });

  test('a book move gets no mark, whatever its verdict', () {
    final tree = _analysedGame();
    tree.mainline[1].classification = Classification.mistake;
    final pgn = annotatedPgn(tree, coachLineFor: _line);
    expect(pgn, contains('e5 { Line for e5. [%eval 0.30] }'));
  });
}

/// The closing comment's numbers, from the same computation the app uses.
String _accuracy(Side side) {
  final pgn = annotatedPgn(_analysedGame(), coachLineFor: _line);
  final colour = side == Side.white ? 'White' : 'Black';
  return RegExp('$colour ([0-9.]+%)').firstMatch(pgn)!.group(1)!;
}
