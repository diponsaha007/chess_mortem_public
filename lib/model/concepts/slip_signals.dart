/// What a slip's two engine lines say about each reason it could be read by:
/// how much each line wins, when the piece is taken, how the line opens, and
/// how the game stands. Features for the ranker's slip weights only; they
/// rank reasons, and never make one true.
library;

import 'package:dartchess/dartchess.dart';

import '../material_balance.dart';
import '../move_facts.dart' show capturedSquare;
import 'concept.dart';
import 'detect_concepts.dart';

class SlipSignals {
  SlipSignals(this.input) : _after = input.before.play(input.played) {
    _reply = _read(_after, input.replyUci);
    _better = _read(input.before, input.betterUci);
    final taken = capturedSquare(input.before, input.played);
    final took = taken == null ? 0 : valueOf(input.before.board.roleAt(taken)!);
    _lost = _reply.net - took;
    _played = taken != null
        ? 'takes'
        : _after.isCheck
        ? 'checks'
        : 'quiet';
  }

  final ConceptInput input;
  final Position _after;
  late final _Line _reply, _better;

  /// What the played move costs, its own capture counted.
  late final int _lost;
  late final String _played;

  Map<String, double> of(Concept c) {
    final better = c.frame == Frame.better;
    final line = better ? _better : _reply;
    final group = '${c.frame.name}/${_groupOf(c.kind)}';
    final kind = '${c.frame.name}/${c.kind.id}';
    final object = c.object;
    final role = object == null
        ? null
        : (better ? input.before : _after).board.roleAt(object);
    final more = _lost == _better.net
        ? 'same'
        : _lost > _better.net
        ? 'reply'
        : 'better';
    return {
      'slip:lost:${_size(_lost)}:$group': 1,
      'slip:missed:${_size(_better.net)}:$group': 1,
      'slip:wins more:$more:$group': 1,
      if (object != null) ...{
        'slip:taken:${_when(line.taken[object])}:$group': 1,
        'slip:reached:${_when(line.reached[object])}:$group': 1,
        'slip:reached:${_when(line.reached[object])}:$kind': 1,
      },
      'slip:opens:${line.opens}:$kind': 1,
      if (line.by case final by?) 'slip:opens with:${by.name}:$group': 1,
      if (role != null) 'slip:piece:${role.name}:$kind': 1,
      'slip:standing:$_standing:$group': 1,
      'slip:played:$_played:$group': 1,
      'slip:phase:${input.phase.name}:$group': 1,
    };
  }

  /// How the mover stands after the move, by winning chances.
  String get _standing => switch (input.winPctAfter) {
    null => 'unknown',
    < 20 => 'losing',
    < 45 => 'worse',
    < 55 => 'level',
    < 80 => 'better',
    _ => 'winning',
  };
}

/// One engine line, from the side that plays it.
typedef _Line = ({
  /// Material won, in pawns, when the line was last quiet.
  int net,

  /// The ply something is first taken on a square.
  Map<Square, int> taken,

  /// The ply a piece first comes to or leaves a square.
  Map<Square, int> reached,

  /// How the first move acts, and the piece that makes it.
  String opens,
  Role? by,
});

_Line _read(Position start, List<String> line) {
  var position = start;
  var net = 0, settled = 0;
  final takenAt = <Square, int>{}, reached = <Square, int>{};
  var opens = 'none';
  Role? by;
  for (final (ply, uci) in line.take(9).indexed) {
    final move = Move.parse(uci);
    if (move is! NormalMove || !position.isLegal(move)) break;
    final taken = capturedSquare(position, move);
    if (taken == null) {
      settled = net;
    } else {
      takenAt.putIfAbsent(taken, () => ply);
      final value = valueOf(position.board.roleAt(taken)!);
      net += position.turn == start.turn ? value : -value;
    }
    reached
      ..putIfAbsent(move.from, () => ply)
      ..putIfAbsent(move.to, () => ply);
    final next = position.play(move);
    if (ply == 0) {
      by = position.board.roleAt(move.from);
      opens = taken != null
          ? 'takes'
          : next.isCheck
          ? 'checks'
          : 'quiet';
    }
    position = next;
  }
  return (net: settled, taken: takenAt, reached: reached, opens: opens, by: by);
}

String _size(int pawns) => switch (pawns) {
  < 0 => 'behind',
  0 => 'level',
  1 => 'pawn',
  2 => 'two pawns',
  < 5 => 'piece',
  _ => 'more',
};

String _when(int? ply) => switch (ply) {
  null => 'never',
  0 => 'at once',
  < 3 => 'next',
  < 6 => 'soon',
  _ => 'late',
};

/// What a kind is about, coarsely: single kinds are too rare to learn from.
String _groupOf(ConceptKind kind) => switch (kind) {
  ConceptKind.genericQuality || ConceptKind.missedWin => 'generic',
  ConceptKind.checkmate || ConceptKind.mateThreat => 'mate',
  ConceptKind.winMaterial ||
  ConceptKind.captureFree ||
  ConceptKind.hangingPiece ||
  ConceptKind.promotion => 'material',
  ConceptKind.capture ||
  ConceptKind.recapture ||
  ConceptKind.evenTrade => 'trade',
  ConceptKind.fork ||
  ConceptKind.pin ||
  ConceptKind.skewer ||
  ConceptKind.exploitPin ||
  ConceptKind.discoveredAttack ||
  ConceptKind.removeDefender ||
  ConceptKind.trappedPiece => 'tactic',
  ConceptKind.attackPiece ||
  ConceptKind.gainTempo ||
  ConceptKind.pawnKick => 'attack',
  ConceptKind.defendHanging ||
  ConceptKind.escapeAttack ||
  ConceptKind.escapeCheck => 'defence',
  ConceptKind.doubledPawns ||
  ConceptKind.passedPawn ||
  ConceptKind.isolatedPawn ||
  ConceptKind.pawnChainAttack => 'pawns',
  _ => 'position',
};
