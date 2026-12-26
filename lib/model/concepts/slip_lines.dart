/// Reasons for a slip that show only when its two engine lines are read side
/// by side: the reply to the played move, and the better move's own line.
///
/// The detectors read one move at a time. Here a line is played out: a pawn
/// that falls three moves in and stays lost, a passed pawn that starts to run,
/// the queens coming off for the side that is ahead, a check that costs the
/// right to castle. Each is a reason only where the OTHER line does not do the
/// same, so each compares the two itself and needs no further test.
library;

import 'package:dartchess/dartchess.dart';

import '../material_balance.dart';
import '../move_facts.dart' show capturedSquare;
import 'board_concepts.dart' show passedPawns;
import 'concept.dart';
import 'detect_concepts.dart';

/// How the evidence of every concept found here begins.
const readFromLines = 'both lines: ';

/// What the lines behind [input], a slip, show between them.
List<Concept> slipLineConcepts(ConceptInput input) {
  if (input.isEngineMove || input.betterUci.length < 4) return const [];
  final before = input.before;
  if (!before.isLegal(input.played)) return const [];
  final after = before.play(input.played);
  final better = _Replay(before, input.betterUci);
  final reply = _Replay(after, input.replyUci);
  if (reply.plies.length < 4 || better.plies.length < 4) return const [];
  final taken = capturedSquare(before, input.played);
  final took = taken == null ? 0 : valueOf(before.board.roleAt(taken)!);
  final mover = before.turn;
  return [
    ?_pawnFalls(
      Frame.allows,
      line: reply,
      net: reply.net(mover.opposite) - took,
      otherNet: better.net(mover.opposite),
      told: input.tags.allowed.pays,
    ),
    ?_pawnFalls(
      Frame.better,
      line: better,
      net: better.net(mover),
      otherNet: took + reply.net(mover),
      told: input.tags.missed.pays,
    ),
    ?_pawnRuns(reply, better, mover.opposite),
    ?_tradesAhead(better, reply, mover),
    ?_pinnedDefender(Frame.allows, reply, start: -took),
    ?_pinnedDefender(Frame.better, better, start: 0),
    ?_losesCastling(reply, better, mover),
  ];
}

/// One ply of a line: who moved what where, and what it took.
typedef _Ply = ({
  Position before,
  NormalMove move,
  Role role,
  Square? takenOn,
  Role? taken,
  Position after,
});

class _Replay {
  _Replay(this.start, List<String> line) {
    var position = start;
    for (final uci in line) {
      final move = Move.parse(uci);
      if (move is! NormalMove || !position.isLegal(move)) break;
      final on = capturedSquare(position, move);
      final next = position.play(move);
      plies.add((
        before: position,
        move: move,
        role: position.board.roleAt(move.from)!,
        takenOn: on,
        taken: on == null ? null : position.board.roleAt(on),
        after: next,
      ));
      position = next;
    }
  }

  final Position start;
  final List<_Ply> plies = [];

  /// [side]'s captures less the other side's, in pawns, over the first
  /// [count] plies; a new queen counts as what it adds.
  int net(Side side, [int? count]) {
    var total = 0;
    for (final ply in plies.take(count ?? plies.length)) {
      var value = ply.taken == null ? 0 : valueOf(ply.taken!);
      final queened = ply.move.promotion;
      if (queened != null) value += valueOf(queened) - 1;
      total += ply.before.turn == side ? value : -value;
    }
    return total;
  }

  /// Whether the exchange that ply [i] belongs to is over after it.
  bool settledAfter(int i) =>
      i + 1 >= plies.length || plies[i + 1].taken == null;
}

/// A pawn the side to move takes within two moves of its line and keeps, where
/// the other line leaves it at least a pawn worse off. Only where the line
/// reading named nothing ([told]), which knows the bigger stories.
Concept? _pawnFalls(
  Frame frame, {
  required _Replay line,
  required int net,
  required int otherNet,
  required bool told,
}) {
  if (told || net < 1 || net > 2 || otherNet >= net) return null;
  final side = line.start.turn;
  final offset = net - line.net(side);
  for (final i in const [0, 2, 4]) {
    if (i + 3 >= line.plies.length) return null;
    final ply = line.plies[i];
    final square = ply.takenOn;
    if (ply.taken != Role.pawn || square == null) continue;
    if (line.start.board.pieceAt(square) !=
        Piece(color: side.opposite, role: Role.pawn)) {
      continue;
    }
    // Ahead at every quiet moment from here to the end of the line.
    final kept = [
      for (var j = i; j < line.plies.length; j++)
        if (line.settledAfter(j)) offset + line.net(side, j + 1),
    ].every((n) => n >= 1);
    if (!kept) return null;
    return Concept(
      ConceptKind.winMaterial,
      frame,
      object: square,
      evidence: '${readFromLines}takes the pawn on ${square.name} and keeps it',
    );
  }
  return null;
}

/// A passed pawn of [side] that runs in the reply line and is held in the
/// better one.
Concept? _pawnRuns(_Replay reply, _Replay better, Side side) {
  Square? endOf(_Replay line, Square pawn) {
    var at = pawn;
    for (final ply in line.plies.take(8)) {
      if (ply.takenOn == at && ply.before.turn != side) return null;
      if (ply.move.from == at && ply.before.turn == side) {
        if (ply.move.promotion != null || ply.takenOn != null) return null;
        at = ply.move.to;
      }
    }
    return at;
  }

  int rank(Square s) => side == Side.white ? s.rank : 7 - s.rank;
  for (final pawn in passedPawns(reply.start.board, side)) {
    final end = endOf(reply, pawn);
    if (end == null || rank(end) <= rank(pawn) || rank(end) < 5) continue;
    if (better.start.board.pieceAt(pawn) != reply.start.board.pieceAt(pawn)) {
      continue;
    }
    final held = endOf(better, pawn);
    if (held != null && rank(held) >= rank(end)) continue;
    return Concept(
      ConceptKind.passedPawn,
      Frame.allows,
      object: end,
      evidence: '${readFromLines}pushes the passed pawn to ${end.name}',
    );
  }
  return null;
}

/// The queens, or a pair of rooks, coming off at once for the side that is two
/// pawns up or more, which the played move does not bring about.
Concept? _tradesAhead(_Replay better, _Replay reply, Side mover) {
  final board = better.start.board;
  final ahead = materialFor(board, mover) - materialFor(board, mover.opposite);
  if (ahead < 2) return null;
  bool trades(_Replay line, Role role, int count) {
    final taken = {
      for (final ply in line.plies.take(count))
        if (ply.taken == role) ply.before.turn,
    };
    return taken.length == 2;
  }

  for (final role in const [Role.queen, Role.rook]) {
    if (!trades(better, role, 4) || trades(reply, role, 8)) continue;
    if (better.net(mover) < 0) continue;
    final object = better.plies
        .take(4)
        .firstWhere((p) => p.taken == role && p.before.turn == mover)
        .takenOn;
    return Concept(
      ConceptKind.tradeWhenAhead,
      Frame.better,
      object: object,
      evidence: '${readFromLines}trades ${role.name}s while $ahead ahead',
    );
  }
  return null;
}

/// A capture whose defender is tied to a piece behind it: it takes back, and
/// that piece falls to the attacker it had been shielding it from.
Concept? _pinnedDefender(Frame frame, _Replay line, {required int start}) {
  if (line.plies.length < 6) return null;
  final [take, back, falls, ...] = line.plies;
  final side = line.start.turn;
  if (take.taken == null || back.takenOn != take.move.to) return null;
  if (falls.taken == null || falls.takenOn == back.move.to) return null;
  if (valueOf(falls.taken!) < 5) return null;
  // The capture runs through the square the defender left.
  if (!between(falls.move.from, falls.move.to).has(back.move.from)) return null;
  if (start + line.net(side) < 1) return null;
  final behind = (role: falls.taken!, square: falls.move.to);
  return Concept(
    ConceptKind.exploitPin,
    frame,
    object: take.takenOn,
    evidence:
        '${readFromLines}the defender of ${take.takenOn!.name} shields '
        'the ${behind.role.name} on ${behind.square.name}',
    roles: Roles(
      by: (role: take.role, square: take.move.to),
      targets: [(role: take.taken!, square: take.takenOn!)],
      behind: behind,
      defender: (role: back.role, square: back.move.from),
    ),
  );
}

/// A check early in the reply line that [mover]'s king has to step away from,
/// giving up castling it still had; the better line keeps the king at home or
/// castles.
Concept? _losesCastling(_Replay reply, _Replay better, Side mover) {
  if (reply.start.castles.rooksPositions[mover]?.values.nonNulls.isEmpty ??
      true) {
    return null;
  }
  // Without queens the king is at home in the center.
  if (reply.start.board.queens.isEmpty) return null;
  for (final i in const [0, 2]) {
    final answer = reply.plies[i + 1];
    if (!reply.plies[i].after.isCheck || answer.role != Role.king) continue;
    if (reply.plies[i].before.board.queens.isEmpty) return null;
    final walks = better.plies.any(
      (p) =>
          p.before.turn == mover &&
          p.role == Role.king &&
          (p.move.to.file - p.move.from.file).abs() < 2,
    );
    if (walks) return null;
    return Concept(
      ConceptKind.kingExposed,
      Frame.allows,
      object: answer.move.from,
      evidence: '${readFromLines}the king must move and cannot castle',
    );
  }
  return null;
}
