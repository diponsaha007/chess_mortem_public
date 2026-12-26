/// Whether what a slip's line would claim is what its engine line shows.
///
/// The detectors read one move at a time, so a claim can be true of the move
/// and still mislead: a pawn "won" that is only taken back, a pin on a piece
/// that can take the pinning one, a trade nobody completes. Each test here
/// plays the claim's own line out a few moves and drops the claim when the
/// line does not bear it out. Only for the ALLOWS and BETTER lines of a slip:
/// a good move is read by what it does.
library;

import 'dart:math' show min;

import 'package:dartchess/dartchess.dart';

import '../exchange.dart';
import '../material_balance.dart';
import '../move_facts.dart' show capturedSquare, landingSquare;
import 'board_concepts.dart' show advancedPassedPawn, pinnedTo;
import 'concept.dart';
import 'detect_concepts.dart';
import 'salience.dart' show lineCaptures, lineCapturesOn;

/// Whether the line behind [c] bears it out.
bool slipClaimHolds(ConceptInput input, Concept c) {
  if (c.frame != Frame.allows && c.frame != Frame.better) return true;
  final claim = _Claim(input, c);
  final object = c.object;
  if (claim.onOwnLanding) return false;
  if (claim.comesAnyway) return false;
  switch (c.kind) {
    case ConceptKind.captureFree:
      return claim.wins(claim.valueAt(object) - 1, kept: true);
    case ConceptKind.winMaterial
        when object != null && !c.evidence.contains('comes out'):
      return claim.wins(claim.valueAt(object) - 2, kept: true);
    case ConceptKind.winMaterial:
      return claim.wins(1) && (object != null || claim.differs());
    case ConceptKind.hangingPiece || ConceptKind.ignoredThreat:
      return !claim.takenBackEvenly(object);
    case ConceptKind.fork:
      return claim.forkPays();
    case ConceptKind.evenTrade:
      return claim.trades();
    case ConceptKind.pin || ConceptKind.skewer:
      return claim.lineUpHolds();
    case ConceptKind.exploitPin:
      return claim.pinPays(object);
    case ConceptKind.stopPassedPawn:
      return object == null ||
          advancedPassedPawn(input.before.board, object, claim.other);
    case ConceptKind.passivePiece:
      return claim.passive(object);
    case ConceptKind.kingExposed:
      return claim.opensKing();
    case ConceptKind.kingActivity:
      return c.frame == Frame.better || claim.kingComesIn();
    case ConceptKind.activeSquare ||
        ConceptKind.centralControl ||
        ConceptKind.developPiece:
      return c.frame == Frame.better || claim.staysPut();
    case ConceptKind.outpost:
      return c.frame == Frame.better || !claim.takesSomething;
    case ConceptKind.discoveredAttack || ConceptKind.removeDefender:
      return claim.targetFalls(object);
    case ConceptKind.gainTempo:
      return c.frame == Frame.better || claim.gainsTime(object);
    // True of most pawn moves, and never why one was better.
    case ConceptKind.pawnChainCreate:
      return false;
    default:
      return true;
  }
}

/// Whether the line behind the tactic [c] takes one of its targets early and
/// comes out a piece or so ahead. In a decided game the engine's reading
/// counts no material, though the piece is lost all the same.
bool slipTacticCashesIn(ConceptInput input, Concept c) {
  if (c.frame != Frame.allows && c.frame != Frame.better) return false;
  final claim = _Claim(input, c);
  final later = c.evidence.contains('later in the line');
  final targets = [
    c.object,
    for (final t in c.roles?.targets ?? const <PlacedPiece>[]) t.square,
  ].nonNulls;
  return targets.any(
        (t) =>
            lineCapturesOn(claim.start, claim.line, t, plies: later ? 6 : 4) ||
            _trapping.contains(c.kind) && claim.soldOff(t),
      ) &&
      claim._settledNets().last >= 2;
}

/// Whether the reply line takes the piece [c] says is lost within its first
/// moves and still stands ahead by two pawns or more when it settles: lost,
/// though the engine puts a check or a quieter move in between.
bool slipLossCashesIn(ConceptInput input, Concept c) {
  final object = c.object;
  if (object == null || c.frame != Frame.allows) return false;
  final played = input.played;
  // A pawn that queened and is taken cost a pawn, not a queen.
  if (played is NormalMove && played.promotion != null) return false;
  final claim = _Claim(input, c);
  final taken = [
    for (final plies in const [1, 3])
      if (lineCapturesOn(claim.start, claim.line, object, plies: plies)) plies,
  ].firstOrNull;
  if (taken == null || claim.valueAt(object) < 3) return false;
  // Not when as much is taken straight back: queens traded, not one hung.
  final line = claim.line, side = claim.side;
  final net =
      _sum(lineCaptures(claim.start, line, side, plies: taken + 1)) -
      _sum(lineCaptures(claim.start, line, side.opposite, plies: taken + 1));
  // Nor when the line wins it back before it stops.
  return net - claim._tookBefore >= 2 &&
      claim.wins(2, kept: true) &&
      claim._settledNets().last >= 2;
}

/// Whether the material [c] credits the better move with is what its first
/// exchange gives: "comes out ahead" where the piece is taken back on the
/// spot, "for free" where the answer takes something elsewhere, and the line
/// has already been seen to keep it.
bool winsInExchange(ConceptInput input, Concept c) {
  if (c.kind != ConceptKind.winMaterial) return false;
  final answer = _move(input.betterUci, 1);
  final takenBack = answer is NormalMove && answer.to == c.object;
  return c.evidence.contains('comes out') == takenBack;
}

const _trapping = {ConceptKind.attackTrappedPiece, ConceptKind.trappedPiece};

/// Whether the better move takes something the line never takes back: won,
/// though the exchange on the square alone would come out even.
bool takesUnanswered(Position before, List<String> line) {
  final move = _move(line, 0);
  if (move == null || !before.isLegal(move)) return false;
  final taken = capturedSquare(before, move);
  final landing = landingSquare(before, move);
  if (taken == null || landing == null || line.length < 6) return false;
  final side = before.turn;
  return !lineCapturesOn(
        before.play(move),
        line.skip(1).toList(),
        landing,
        plies: 5,
      ) &&
      _sum(lineCaptures(before, line, side)) -
              _sum(lineCaptures(before, line, side.opposite)) >=
          valueOf(before.board.roleAt(taken)!);
}

/// One claim with its line: the better line from the position before the
/// move, or the reply line from the position after it.
class _Claim {
  _Claim(this.input, this.concept)
    : start = concept.frame == Frame.better
          ? input.before
          : input.before.play(input.played),
      line = concept.frame == Frame.better ? input.betterUci : input.replyUci;

  final ConceptInput input;
  final Concept concept;
  final Position start;
  final List<String> line;

  bool get better => concept.frame == Frame.better;
  Side get side => start.turn;
  Side get other => side.opposite;
  Move? get first => _move(line, 0);

  /// Whether this is a later tactic on the piece that took the better move's
  /// own: the line gave a piece on that square first, so it reads as nonsense.
  bool get onOwnLanding {
    final move = first;
    return better &&
        concept.object != null &&
        concept.evidence.contains('later in the line') &&
        move != null &&
        start.isLegal(move) &&
        concept.object == landingSquare(start, move);
  }

  int valueAt(Square? square) {
    final role = square == null ? null : start.board.roleAt(square);
    return role == null ? 1 : valueOf(role);
  }

  /// Whether the line's captures leave [side] at least [least] pawns ahead
  /// (never less than one), counting what the move before the line took.
  /// Read where no capture follows, so never in the middle of an exchange.
  /// With [kept] the lead must still be there where the line stops.
  bool wins(int least, {bool kept = false}) {
    if (line.length < 2) return true;
    if (better ? input.tags.missed.mates : input.tags.allowed.mates) {
      return true;
    }
    final need = least < 1 ? 1 : least;
    final nets = _settledNets();
    return kept
        ? nets.skip(nets.length < 2 ? 0 : nets.length - 2).any((n) => n >= need)
        : nets.any((net) => net >= need);
  }

  /// Whether the reply does the same quiet thing after the better move, to the
  /// same piece: not what the played move let in. What it wins may differ.
  bool get comesAnyway {
    final object = concept.object;
    if (better ||
        !concept.evidence.startsWith('the reply: ') ||
        !_quietGains.contains(concept.kind) ||
        line.isEmpty ||
        input.betterUci.length < 2 ||
        input.betterUci[1] != line.first) {
      return false;
    }
    final other = input.before.play(_move(input.betterUci, 0)!);
    return object == null ||
        other.board.pieceAt(object) == start.board.pieceAt(object);
  }

  /// Whether the same capture does not come to the same count after the better
  /// move: "lets Black win a rook for a bishop" is no reason when it loses it
  /// too.
  bool differs() {
    if (better ||
        line.isEmpty ||
        input.betterUci.length < 2 ||
        input.betterUci[1] != line.first ||
        input.tags.allowed.mates) {
      return true;
    }
    int? settled(Position from, List<String> line, int net) {
      if (line.length < 4) return null;
      var position = from;
      int? last;
      for (final uci in line) {
        final move = Move.parse(uci);
        if (move == null || !position.isLegal(move)) return null;
        final taken = capturedSquare(position, move);
        if (taken == null) last = net;
        final value = taken == null
            ? 0
            : valueOf(position.board.roleAt(taken)!);
        net += position.turn == side ? value : -value;
        if (move is NormalMove && move.promotion != null) return null;
        position = position.play(move);
      }
      return last;
    }

    final played = capturedSquare(input.before, input.played);
    final took = played == null
        ? 0
        : valueOf(input.before.board.roleAt(played)!);
    // Both counted from the position before the move.
    final here = settled(start, line, -took);
    final there = settled(input.before, input.betterUci, 0);
    return here == null || there == null || here > there;
  }

  /// [side]'s net captures at each quiet moment of the line's first moves,
  /// from its second move on, and at their end.
  List<int> _settledNets() {
    final nets = <int>[];
    var position = start;
    var net = -_tookBefore;
    for (final (ply, uci) in line.take(9).indexed) {
      final move = Move.parse(uci);
      if (move == null || !position.isLegal(move)) break;
      final taken = capturedSquare(position, move);
      if (taken == null) {
        if (ply >= 2) nets.add(net);
      } else {
        final value = valueOf(position.board.roleAt(taken)!);
        net += position.turn == side ? value : -value;
      }
      // A new queen is material too. The other side's was coming anyway.
      final queened = move is NormalMove ? move.promotion : null;
      if (queened != null && position.turn == side) net += valueOf(queened) - 1;
      position = position.play(move);
    }
    // The line may stop before the exchanges do: its last word counts too.
    return [...nets, net];
  }

  /// What the side that loses had just taken: the played move's capture for
  /// a reply, at least a pawn for a better move that takes back.
  int get _tookBefore {
    if (!better) {
      final taken = capturedSquare(input.before, input.played);
      return taken == null ? 0 : valueOf(input.before.board.roleAt(taken)!);
    }
    final previous = input.previous;
    return previous != null &&
            previous.captured &&
            lineCapturesOn(start, line, previous.to, plies: 6)
        ? 1
        : 0;
  }

  /// Whether the attacked piece on [square] takes something at once and is
  /// taken there: trapped, it sold itself for what it could get.
  bool soldOff(Square square) {
    final answer = _move(line, 1), next = _move(line, 2);
    return answer is NormalMove &&
        next is NormalMove &&
        answer.from == square &&
        next.to == answer.to;
  }

  /// Whether the piece on [square] is taken and the taker taken back, with
  /// little or nothing won there in the end: defended, not hanging.
  bool takenBackEvenly(Square? square) {
    final take = first;
    final back = _move(line, 1);
    if (square == null ||
        take is! NormalMove ||
        take.to != square ||
        back is! NormalMove ||
        back.to != square) {
      return false;
    }
    var won = 0;
    var position = start;
    for (final uci in line.take(8)) {
      final move = Move.parse(uci);
      if (move is! NormalMove || !position.isLegal(move)) break;
      if (move.to == square) {
        final role = position.board.roleAt(square);
        final value = role == null ? 0 : valueOf(role);
        won += position.turn == side ? value : -value;
      }
      position = position.play(move);
    }
    // A queen for a minor piece is lost, though not for nothing.
    final value = valueAt(square);
    return won < (value > 1 ? min(value - 1, 3) : 1);
  }

  /// Whether the forking piece is not itself taken before a forked piece is.
  bool forkPays() {
    final move = first;
    if (move == null ||
        !start.isLegal(move) ||
        concept.evidence.contains('later in the line')) {
      return true;
    }
    final landing = landingSquare(start, move);
    final targets = {
      concept.object,
      for (final t in concept.roles?.targets ?? const <PlacedPiece>[]) t.square,
    };
    var position = start.play(move);
    // The answer at once is weighed with what the fork wins for it.
    for (final (i, uci) in line.skip(1).take(5).indexed) {
      final next = Move.parse(uci);
      if (next is! NormalMove || !position.isLegal(next)) return true;
      if (position.turn == side && targets.contains(next.to)) return true;
      if (position.turn != side && next.to == landing) return i == 0;
      if (next.from == landing) return true;
      position = position.play(next);
    }
    return true;
  }

  /// Whether a capture said to be a trade is taken back; an offer is one
  /// whether or not it is taken up.
  bool trades() => !takesUnanswered(start, line);

  /// Whether a pin or a skewer binds: the piece in front cannot take the
  /// attacker, the pin was not there already, and a pawn is said to be
  /// pinned only where the line then takes it.
  bool lineUpHolds() {
    final roles = concept.roles;
    final front = roles?.targets.firstOrNull;
    final by = roles?.by;
    if (front == null || by == null) return true;
    if (!concept.evidence.contains('later in the line')) {
      final move = first;
      if (move != null && start.isLegal(move)) {
        final next = start.play(move);
        final take = NormalMove(from: front.square, to: by.square);
        // A queen that can take the pinning rook only at a loss is pinned.
        final pays =
            valueOf(front.role) <= valueOf(by.role) ||
            staticExchange(next.board, by.square, other) > 0;
        if (pays && next.isLegal(take)) return false;
        if (concept.kind == ConceptKind.pin &&
            pinnedTo(start.board, front.square) == roles?.behind?.square) {
          return false;
        }
      }
    }
    return concept.kind != ConceptKind.pin ||
        front.role != Role.pawn ||
        lineCapturesOn(start, line, front.square, plies: 6);
  }

  /// Whether what an uncovered piece hits, or what a chased defender guarded,
  /// is taken in the line. A pawn hit that way is said as the pawn won.
  bool targetFalls(Square? square) {
    if (square == null) return true;
    // What the played move took, the better move did not uncover.
    if (better && square == capturedSquare(input.before, input.played)) {
      return false;
    }
    if (concept.kind == ConceptKind.discoveredAttack
        ? start.board.roleAt(square) == Role.pawn
        : concept.evidence.contains('later in the line')) {
      return false;
    }
    // The uncovering reply takes something while the queen or a rook is hit.
    if (!better &&
        concept.kind == ConceptKind.discoveredAttack &&
        valueAt(square) >= 5 &&
        takesSomething) {
      return true;
    }
    return lineCapturesOn(start, line, square);
  }

  /// Whether the reply really gains time: a piece it newly attacks has to
  /// move at once, and the better move did not let it come with the same
  /// attack.
  bool gainsTime(Square? square) {
    final move = first;
    final answer = _move(line, 1);
    if (square == null || move == null || !start.isLegal(move)) return false;
    final role = start.board.roleAt(square);
    if (role == null || role == Role.pawn || takesSomething) return false;
    final landing = landingSquare(start, move);
    final by = landing == null ? null : start.play(move).board.roleAt(landing);
    // A pawn kicks; a piece facing its like offers a trade.
    if (by == null || by == Role.pawn || by == role) return false;
    if (start.board.attacksTo(square, side).isNotEmpty) return false;
    if (input.betterUci.length > 1 && input.betterUci[1] == line.first) {
      return false;
    }
    return answer is NormalMove &&
        answer.from == square &&
        answer.to != landing;
  }

  /// Whether hitting a pinned piece, or one whose defender is pinned, ends
  /// with it taken and not taken back for as much.
  bool pinPays(Square? square) {
    if (square == null) return true;
    if (!lineCapturesOn(start, line, square, plies: 6)) return false;
    return !takenBackEvenly(square);
  }

  /// A minor piece pushed back, on a move that neither checks nor takes.
  bool passive(Square? square) {
    if (better || square == null) return true;
    final role = start.board.roleAt(square);
    return (role == Role.knight || role == Role.bishop) &&
        !start.isCheck &&
        capturedSquare(input.before, input.played) == null;
  }

  /// A center pawn's step does not open a king still on its first square.
  bool opensKing() {
    final played = input.played;
    final before = input.before.board;
    if (better ||
        played is! NormalMove ||
        before.roleAt(played.from) != Role.pawn) {
      return true;
    }
    final king = before.kingOf(input.before.turn);
    final centerKing = king == null || king.file == 3 || king.file == 4;
    return !centerKing || played.from.file >= 5;
  }

  /// Whether the reply's king step goes forward or nearer the center.
  bool kingComesIn() {
    final move = first;
    if (move is! NormalMove) return false;
    final forward =
        (move.to.rank - move.from.rank) * (side == Side.white ? 1 : -1);
    return forward > 0 || _fromCenter(move.to) < _fromCenter(move.from);
  }

  bool get takesSomething {
    final move = first;
    return move != null &&
        start.isLegal(move) &&
        capturedSquare(start, move) != null;
  }

  /// Whether the piece the reply brings stays: the reply takes nothing, and
  /// the piece is not taken next.
  bool staysPut() {
    final move = first;
    if (move == null || !start.isLegal(move)) return true;
    if (capturedSquare(start, move) != null) return false;
    final next = _move(line, 1);
    return next is! NormalMove || next.to != landingSquare(start, move);
  }
}

/// What a reply does without winning anything by it.
const _quietGains = {
  ConceptKind.mateThreat,
  ConceptKind.pawnKick,
  ConceptKind.outpost,
  ConceptKind.activeSquare,
  ConceptKind.developPiece,
  ConceptKind.kingActivity,
  ConceptKind.passedPawn,
  ConceptKind.pawnStorm,
};

int _fromCenter(Square square) {
  int off(int i) => i < 3 ? 3 - i : (i > 4 ? i - 4 : 0);
  final file = off(square.file), rank = off(square.rank);
  return file > rank ? file : rank;
}

int _sum(List<Role> roles) => roles.fold(0, (total, r) => total + valueOf(r));

Move? _move(List<String> line, int index) =>
    line.length <= index ? null : Move.parse(line[index]);
