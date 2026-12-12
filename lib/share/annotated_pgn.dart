import 'package:dartchess/dartchess.dart';

import '../model/accuracy.dart';
import '../model/classification.dart';
import '../model/game_tree.dart';

/// The headers copied from the imported game, after the standard seven. The rest (the site, its links,
/// how the game ended there) stay out: they name where it was played.
const _keptHeaders = ['WhiteElo', 'BlackElo', 'TimeControl', 'SetUp', 'FEN'];

/// The game with its analysis, as a PGN any chess program reads: each move's
/// eval as `[%eval]`, a verdict mark (NAG) and the verdict in words, the
/// coach line as the move's comment, and the better line of each mistake or
/// worse as a variation. Book moves say what they do under the opening's
/// name. [coachLineFor] writes the lines, in the voice someone else reads;
/// [appLink] closes the file after the players' accuracy.
///
/// Only the mainline is written: what-if moves are the user's own scratch
/// work, and the PGN's own variations would read as the app's.
///
/// With [moves], that line instead of the mainline (one line of a set-up
/// position), closed without accuracies: they say nothing about a few moves.
String annotatedPgn(
  GameTree tree, {
  required String Function(GameNode node) coachLineFor,
  String? appLink,
  List<GameNode>? moves,
}) {
  final mainline = moves ?? tree.mainline;
  final root = PgnNode<PgnNodeData>();
  var parent = root;
  String? lastOpening;
  var leftBook = false;
  for (final (i, node) in mainline.indexed) {
    final san = node.san;
    if (san == null) break;
    final text = <String>[];
    final opening = node.openingName;
    if (opening != null) {
      final line = coachLineFor(node);
      if (opening != lastOpening) text.add(_sentence(_withoutEco(opening)));
      // Where nothing concrete is found, the line is the name itself.
      if (line != opening && line != _withoutEco(opening)) text.add(line);
      lastOpening = opening;
    } else {
      if (lastOpening != null && !leftBook) text.add('Out of book.');
      leftBook = true;
      final classification = node.classification;
      if (classification != null) {
        if (_isMarked(classification)) text.add('${classification.label}.');
        text.add(coachLineFor(node));
      }
    }
    final comments = [
      _comment(text.join(' '), node),
      if (i == mainline.length - 1)
        _closing(tree, appLink, withAccuracy: moves == null),
    ].whereType<String>().toList();

    final child = PgnChildNode(
      PgnNodeData(
        san: san,
        nags: opening == null ? _nagsFor(node.classification) : null,
        comments: comments.isEmpty ? null : comments,
      ),
    );
    parent.children.add(child);
    if (opening == null) _addBetterLine(parent, node);
    parent = child;
  }

  return PgnGame(
    headers: _headersFor(tree, mainline),
    moves: root,
    comments: const [],
  ).makePgn();
}

/// The mistake's better line, cut where the board cuts it, as a sideline of
/// the move. Its last move carries the eval where the board searched it.
void _addBetterLine(PgnNode<PgnNodeData> parent, GameNode node) {
  final classification = node.classification;
  if (classification == null || !classification.isMistakeOrWorse) return;
  if (node.isEngineMove) return;
  final line = node.betterKeyLine;
  if (line.isEmpty) return;

  final last = _searchedEnd(node.parent!, line);
  var at = parent;
  for (final (i, san) in line.indexed) {
    final comment = i == line.length - 1 && last != null
        ? _comment('', last)
        : null;
    final child = PgnChildNode(
      PgnNodeData(san: san, comments: comment == null ? null : [comment]),
    );
    at.children.add(child);
    at = child;
  }
}

/// The node the better line [sans] reaches from [from], if the board added
/// it as a branch; null otherwise.
GameNode? _searchedEnd(GameNode from, List<String> sans) {
  var node = from;
  for (final san in sans) {
    final next = node.children.where((c) => c.san == san).firstOrNull;
    if (next == null) return null;
    node = next;
  }
  return node;
}

/// [text] with the eval of the position after [node]'s move, or null when
/// there is neither. A checkmate needs no eval: the line says it.
String? _comment(String text, GameNode node) {
  final eval = node.eval;
  final PgnEvaluation? score;
  if (eval == null || eval.isCheckmate) {
    score = null;
  } else if (eval.mateIn != null) {
    score = PgnEvaluation.mate(mate: eval.mateIn);
  } else if (eval.cp != null) {
    score = PgnEvaluation.pawns(pawns: eval.cp! / 100);
  } else {
    score = null;
  }
  if (text.isEmpty && score == null) return null;
  return PgnComment(
    text: text.isEmpty ? null : text,
    eval: score,
  ).makeComment();
}

/// The players' accuracy, as the summary scores it, then the app's name.
String _closing(GameTree tree, String? appLink, {required bool withAccuracy}) {
  final parts = <String>[];
  for (final side in withAccuracy ? Side.values : const <Side>[]) {
    final accuracy = gameAccuracy(
      accuracySamples(root: tree.root, mainline: tree.mainline, mover: side),
    );
    if (accuracy == null) continue;
    final colour = side == Side.white ? 'White' : 'Black';
    parts.add('$colour ${accuracy.toStringAsFixed(1)}%');
  }
  final accuracy = parts.isEmpty ? '' : 'Accuracy: ${parts.join(', ')}. ';
  final credit = appLink == null
      ? 'Analyzed with Chess Mortem.'
      : 'Analyzed with Chess Mortem: $appLink';
  return '$accuracy$credit';
}

/// The seven standard tags first, then the kept ones, the opening and the
/// annotator.
Map<String, String> _headersFor(GameTree tree, List<GameNode> mainline) {
  String? opening;
  for (final node in mainline) {
    if (!node.isBook) break;
    opening = node.openingName;
  }
  final eco = opening == null ? null : _ecoOf(opening);
  final name = opening == null ? null : _withoutEco(opening);
  return {
    'Event': '?',
    'Site': '?',
    'Date': tree.header('Date') ?? '????.??.??',
    'Round': '?',
    'White': tree.header('White') ?? '?',
    'Black': tree.header('Black') ?? '?',
    'Result': tree.header('Result') ?? '*',
    for (final key in _keptHeaders) key: ?tree.header(key),
    'ECO': ?eco,
    'Opening': ?name,
    'Annotator': 'Chess Mortem',
  };
}

final _ecoPrefix = RegExp(r'^([A-E]\d\d)\s+');

String? _ecoOf(String name) => _ecoPrefix.firstMatch(name)?.group(1);

/// "C50 Italian Game: Giuoco Piano" reads "Italian Game: Giuoco Piano".
String _withoutEco(String name) => name.replaceFirst(_ecoPrefix, '');

String _sentence(String text) =>
    text.endsWith('.') || text.endsWith('!') ? text : '$text.';

/// The verdicts a reader looks for, which get a mark and the word.
bool _isMarked(Classification c) => _nag(c) != null;

List<int>? _nagsFor(Classification? c) {
  final nag = c == null ? null : _nag(c);
  return nag == null ? null : [nag];
}

/// PGN's marks: $1 !, $2 ?, $3 !!, $4 ??, $6 ?!. Great and Miss have none
/// of their own, so they borrow ! and ?, and the word in the comment tells
/// them apart.
int? _nag(Classification c) => switch (c) {
  Classification.brilliant => 3,
  Classification.great => 1,
  Classification.inaccuracy => 6,
  Classification.mistake => 2,
  Classification.miss => 2,
  Classification.blunder => 4,
  Classification.best ||
  Classification.excellent ||
  Classification.good => null,
};
