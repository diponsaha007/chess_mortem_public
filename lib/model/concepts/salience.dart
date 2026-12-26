/// Choosing the ONE concept a coach line names, out of `detectConcepts`'
/// candidates.
///
/// 1. The verdict picks the frame order: a good move is read by what it
///    DOES, a slip by what it ALLOWS or what was BETTER.
/// 2. A priority table ranks the concepts within a frame: mate, then
///    tactics, then material, then safety, then structure, then activity.
/// 3. The engine line filters: an ALLOWS or BETTER concept about a piece
///    counts only if the line touches that piece in its first moves, and a
///    loss is ALLOWED only if the engine's own move would not lose it too.
/// 4. A learned ranker (`ranker.dart`) takes 2 and 3 as features and
///    corrects them.
/// 5. Fixed rules add the companions a reviewer says in the same breath:
///    "with check", and one paired idea of the same move ([companionsFor]).
///
/// A draw the move makes on the board (stalemate, the third repetition, too
/// little material to mate) ends the game, and a perpetual check or a
/// stalemate in a line is the whole story where it is found. The fitted
/// weights know nothing of them, so fixed rules say them ahead of 2–4.
library;

import 'package:dartchess/dartchess.dart';

import '../classification.dart';
import '../exchange.dart';
import '../material_balance.dart';
import '../move_facts.dart' show capturedSquare, landingSquare;
import 'concept.dart';
import 'detect_concepts.dart';
import 'ranker.dart';
import 'salience_weights.dart';
import 'slip_lines.dart' show readFromLines;
import 'slip_claims.dart';

/// The concept the line should name for [input]: the learned ranker's pick
/// (`ranker.dart`), or the priority table's while no weights are fitted.
Concept chooseConcept(ConceptInput input, [List<Concept>? candidates]) {
  final found = candidates ?? detectConcepts(input);
  final ended = _drawOnBoard(input, found);
  if (ended != null) return ended;
  final draw = _drawPick(input, found);
  if (draw != null) return draw;
  final dropped = _droppedPiece(input, found);
  if (dropped != null) return dropped;
  final pick = salienceWeights.isNotEmpty
      ? chooseRanked(input, found, weightsFor(input))
      : chooseByTable(input, found);
  final chosen =
      _mateFirst(input, found, pick) ??
      _tacticBehind(input, found, pick) ??
      // A piece taken is said before a tactic; a pawn taken after one.
      _gainOverPraise(input, found, pick, minimum: 3) ??
      _mateThreatFirst(input, found, pick) ??
      _tacticOverSideEffect(input, found, pick) ??
      _castlingOverSideEffect(input, found, pick) ??
      _threatIgnored(input, found, pick) ??
      _gainOverPraise(input, found, pick) ??
      _offerOverPraise(input, found, pick) ??
      pick;
  final explained = _pinnedDefender(input, found, chosen) ?? chosen;
  final reasoned = _reasonForSlip(input, found, explained) ?? explained;
  final told =
      _mateAllowed(input, found, reasoned) ??
      _reasonAtStake(input, found, reasoned) ??
      reasoned;
  return plainerReason(input, found, told) ?? told;
}

/// A slip's reason said by the plainest thing its lines show, where [pick]
/// is true but beside the point:
/// - a piece the reply simply takes, read by the tactic that follows: the
///   piece;
/// - a pawn lost while the same line wins a piece: the piece;
/// - a better move that takes something, read by its side effect: the
///   capture; for a piece taken, over a tactic too;
/// - a better move that threatens mate, or whose attack on the queen or a
///   rook the line shows to matter, read by a quiet idea: the threat;
/// - a better move that blocks the check, with nothing else to say.
Concept? plainerReason(ConceptInput input, List<Concept> found, Concept pick) {
  if (!readsAsSlip(input)) return null;
  final ranked = [
    for (final c in rankedConcepts(input, found))
      if (c.frame == pick.frame && passesLineTests(input, c, found)) c,
  ];
  if (pick.frame == Frame.allows) return _biggerLoss(input, ranked, pick);
  if (pick.frame != Frame.better) return null;
  final move = _first(input.betterUci);
  if (move == null) return null;
  final board = input.before.board;
  final quiet =
      _quiet.contains(pick.kind) ||
      _sideEffects.contains(pick.kind) ||
      _structure.contains(pick.kind) ||
      pick.evidence.contains('later in the line');

  final taken = capturedSquare(input.before, move);
  if (taken != null) {
    final piece = valueOf(board.roleAt(taken)!) >= 3;
    // Pawns doubled or isolated by the capture say more than the capture.
    final damage =
        _structure.contains(pick.kind) &&
        pick.kind != ConceptKind.pawnChainAttack;
    // Over a tactic only what the capture gains, never a trade.
    final overTactic = piece && _behindMaterial.contains(pick.kind);
    if (quiet && !damage || overTactic) {
      for (final kinds in overTactic ? _captureOrder.take(1) : _captureOrder) {
        for (final c in ranked) {
          if (c.object == taken && kinds.contains(c.kind)) return c;
        }
      }
    }
  }
  final vague = quiet || pick.kind == ConceptKind.missedWin;
  if (!vague) return null;
  for (final c in ranked) {
    if (c.kind == ConceptKind.mateThreat) return c;
  }
  if (taken == null) {
    for (final c in ranked) {
      final object = c.object;
      if ((c.kind == ConceptKind.gainTempo ||
              c.kind == ConceptKind.attackPiece) &&
          object != null &&
          _attackMatters(input, c, board.roleAt(object) ?? Role.pawn)) {
        return c;
      }
    }
  }
  // Two rooks on a file say more than the file.
  for (final c in ranked) {
    if (c.kind == ConceptKind.doubleRooks) return c;
  }
  // A pawn that chases a piece away.
  if (taken == null) {
    for (final c in ranked) {
      final object = c.object;
      if (c.kind == ConceptKind.pawnKick &&
          object != null &&
          _kickMatters(input, object)) {
        return c;
      }
    }
  }
  // Both moves take back: which piece does is what sets them apart.
  if (taken != null && taken == capturedSquare(input.before, input.played)) {
    for (final c in found) {
      if (c.frame == Frame.better && c.kind == ConceptKind.recapture) return c;
    }
  }
  if (pick.kind == ConceptKind.genericQuality) {
    for (final c in found) {
      if (c.frame == Frame.better && _blocksCheckInstead(input, c)) return c;
    }
    for (final c in found) {
      if (_savedForNow(input, c) || _pawnLeftWeak(input, c)) return c;
    }
    for (final c in found) {
      if (_betterSquare(input, c)) {
        return Concept(
          c.kind,
          c.frame,
          object: c.object,
          evidence: betterSquareEvidence,
        );
      }
    }
  }
  return null;
}

/// The piece the reply line wins, where [pick] names only a pawn: by the
/// tactic that wins it, else as the material counted.
Concept? _biggerLoss(ConceptInput input, List<Concept> ranked, Concept pick) {
  final reading = input.tags.allowed;
  final object = pick.object;
  final after = input.before.play(input.played);
  final board = after.board;
  final reply = _first(input.replyUci);
  final taken = reply == null ? null : capturedSquare(after, reply);
  if (taken != null &&
      _behindMaterial.contains(pick.kind) &&
      valueOf(board.roleAt(taken) ?? Role.pawn) >= 3) {
    for (final c in ranked) {
      if (c.kind == ConceptKind.hangingPiece && c.object == taken) return c;
    }
  }
  if (object == null ||
      board.roleAt(object) != Role.pawn ||
      !_lossKinds.contains(pick.kind) ||
      !reading.winsMaterial ||
      reading.won.every((role) => valueOf(role) < 3)) {
    return null;
  }
  for (final c in ranked) {
    final square = c.object;
    if (square != null &&
        _behindMaterial.contains(c.kind) &&
        valueOf(board.roleAt(square) ?? Role.pawn) >= 3) {
      return c;
    }
  }
  return haulOf(input, Frame.allows) == null
      ? null
      : const Concept(
          ConceptKind.winMaterial,
          Frame.allows,
          evidence: 'the line wins a piece, not only a pawn',
        );
}

/// Whether the better move's attack [c] on a [target] is a reason: the line
/// takes it (a minor piece or more), or it is a rook or the queen and the
/// attack is answered at once.
bool _attackMatters(ConceptInput input, Concept c, Role target) {
  final value = valueOf(target);
  if (value < 3) return false;
  if (lineCapturesOn(input.before, input.betterUci, c.object!, plies: 3)) {
    return true;
  }
  return value >= 5 &&
      _answered(
        input,
        Concept(
          ConceptKind.attackPiece,
          c.frame,
          object: c.object,
          evidence: c.evidence,
        ),
      );
}

/// Whether [c] takes an attacked piece to safety where the played move took
/// it to a square it soon had to leave: the difference is the square.
bool _savedForNow(ConceptInput input, Concept c) {
  final better = _first(input.betterUci);
  if (c.frame != Frame.better ||
      c.kind != ConceptKind.escapeAttack ||
      better is! NormalMove ||
      better.from != _from(input.played)) {
    return false;
  }
  final landing = _landing(input);
  final again = [
    for (final i in const [1, 3]) input.replyUci.elementAtOrNull(i),
  ];
  return again.nonNulls.any((uci) {
    final move = Move.parse(uci);
    return move is NormalMove && move.from == landing;
  });
}

/// Marks a piece both moves take out of the attack, to different squares.
const betterSquareEvidence =
    'the better move: a better square than the one played';

/// Whether [c] is an attacked piece, or a king in check, that the played move
/// moved too: neither move "saves" it over the other, the square differs.
bool _betterSquare(ConceptInput input, Concept c) {
  final better = _first(input.betterUci);
  return c.frame == Frame.better &&
      (c.kind == ConceptKind.escapeAttack ||
          c.kind == ConceptKind.escapeCheck) &&
      better is NormalMove &&
      better.from == _from(input.played);
}

/// A pawn of the mover's own that the move or its answer leaves isolated or
/// backward: a real, if small, reason where nothing else is found.
bool _pawnLeftWeak(ConceptInput input, Concept c) {
  final object = c.object;
  return c.frame == Frame.allows &&
      (c.kind == ConceptKind.isolatedPawn ||
          c.kind == ConceptKind.backwardPawn) &&
      object != null &&
      input.before.play(input.played).board.pieceAt(object) ==
          Piece(color: input.before.turn, role: Role.pawn) &&
      !lineTakes(
        input.before.play(input.played),
        input.replyUci,
        object,
        plies: 8,
      );
}

/// Whether the better move's pawn chases a piece (a minor piece or more)
/// that has to move, or is taken, in the line's next moves.
bool _kickMatters(ConceptInput input, Square target) {
  final role = input.before.board.roleAt(target);
  if (role == null || valueOf(role) < 3) return false;
  final answer = _first(input.betterUci.skip(1).toList());
  return answer is NormalMove && answer.from == target ||
      lineCapturesOn(input.before, input.betterUci, target, plies: 3);
}

/// A piece the reply takes at once, for less than it is worth, on a slip
/// whose line shows too little of a net loss for its own count: a piece given
/// for a pawn or two (Bxh7+ Kxh7), or one left to be taken in a game decided
/// already. Not a new queen taken at once: only the pawn is lost.
bool _givenAway(ConceptInput input, Concept c) {
  final played = input.played;
  final object = c.object;
  final reply = _first(input.replyUci);
  if (object == null ||
      (played is NormalMove && played.promotion != null) ||
      !readsAsSlip(input) ||
      reply is! NormalMove ||
      reply.to != object) {
    return false;
  }
  final after = input.before.play(played);
  final lost = valueOf(after.board.roleAt(object) ?? Role.pawn);
  final moved = object == _landing(input);
  if (moved && lost < 3) return false;
  // An inaccuracy only where a piece or more is gone: in a lost game even a
  // queen hardly moves the winning chances.
  final least = moved && !(input.verdict?.isMistakeOrWorse ?? false) ? 3 : 1;
  final taken = capturedSquare(input.before, played);
  final took = taken == null
      ? 0
      : valueOf(input.before.board.roleAt(taken) ?? Role.pawn);
  // Down after the answer and still down two plies on: a piece won back a
  // move later was only traded.
  bool behind(int plies) {
    // Not in the middle of an exchange: what is taken back next counts.
    final last = _first(input.replyUci.skip(plies - 1).toList());
    final next = _first(input.replyUci.skip(plies).toList());
    final open = last is NormalMove && next is NormalMove && last.to == next.to;
    final (theirs, mine) = _replyCaptures(
      input,
      plies: open ? plies + 1 : plies,
    );
    return theirs - mine - took >= least;
  }

  return behind(4) && behind(6);
}

/// Blocking a check is news only where the played move moved the king.
bool _blocksCheckInstead(ConceptInput input, Concept c) =>
    c.kind == ConceptKind.escapeCheck &&
    c.evidence.endsWith('blocks the check') &&
    input.before.board.kings.has(_from(input.played));

/// What the line behind [frame] wins and what it costs ("a rook for a
/// bishop"), when a reader sees every piece of it taken in the line's first
/// moves; null when it cannot be counted that way.
({List<Role> won, List<Role> gave})? haulOf(ConceptInput input, Frame frame) =>
    _haulWithin(input, frame, plies: 6, most: 4);

/// The same when the line gets there only after those first moves: said as
/// "later in the line", only where it is a few pieces, and only where what
/// both sides take by then adds up to it (a pawn taken may just be a trade).
({List<Role> won, List<Role> gave})? laterHaulOf(
  ConceptInput input,
  Frame frame,
) {
  const plies = 8;
  if (haulOf(input, frame) != null || _onePrize(input, frame) != null) {
    return null;
  }
  final haul = _haulWithin(input, frame, plies: plies, most: 3);
  if (haul == null) return null;
  final allows = frame == Frame.allows;
  final start = allows ? input.before.play(input.played) : input.before;
  final line = allows ? input.replyUci : input.betterUci;
  int worth(Iterable<Role> roles) => roles.fold(0, (s, r) => s + valueOf(r));
  int taken(Side side) => worth(lineCaptures(start, line, side, plies: plies));
  final before = allows ? capturedSquare(input.before, input.played) : null;
  final took = before == null ? 0 : valueOf(input.before.board.roleAt(before)!);
  final net = taken(start.turn) - taken(start.turn.opposite) - took;
  return net >= worth(haul.won) - worth(haul.gave) ? haul : null;
}

({List<Role> won, List<Role> gave})? _haulWithin(
  ConceptInput input,
  Frame frame, {
  required int plies,
  required int most,
}) {
  if (frame != Frame.allows && frame != Frame.better) return null;
  final allows = frame == Frame.allows;
  final reading = allows ? input.tags.allowed : input.tags.missed;
  // A count reached later than the captures looked at is not theirs.
  if (!reading.winsMaterial ||
      reading.plies > plies ||
      reading.won.length + reading.gave.length > most) {
    return null;
  }
  final start = allows ? input.before.play(input.played) : input.before;
  final line = allows ? input.replyUci : input.betterUci;
  final side = start.turn;
  bool seen(List<Role> pieces, Side taker) {
    final taken = lineCaptures(start, line, taker, plies: plies);
    return pieces.every(taken.remove);
  }

  return seen(reading.won, side) && seen(reading.gave, side.opposite)
      ? (won: reading.won, gave: reading.gave)
      : null;
}

/// The ranker's weights for [input].
Map<String, double> weightsFor(ConceptInput input) =>
    readsAsSlip(input) ? slipWeights : salienceWeights;

/// The reason a slip is read by, best first, where the ranker's is weaker:
/// a mate it missed ("Qff5+, forcing mate", not "skewering the knight"); then
/// the material and the tactics at stake ("Qxe5, winning a rook", not
/// "attacking the queen"); then any plain reason over the better move alone.
/// A Miss stays about the chance it let go, unless the loss has a name.
Concept? _reasonAtStake(ConceptInput input, List<Concept> found, Concept pick) {
  if (!readsAsSlip(input) || _mateKinds.contains(pick.kind)) return null;
  final reasons = [
    for (final c in rankedConcepts(input, found))
      if ((c.frame == Frame.allows || c.frame == Frame.better) &&
          passesLineTests(input, c, found))
        c,
  ];
  if (pick.frame == Frame.better && (input.mateBefore ?? 0) > 0) {
    for (final c in reasons) {
      if (c.frame == Frame.better && c.kind == ConceptKind.checkmate) return c;
    }
  }
  bool vague(Concept c) =>
      c.kind == ConceptKind.winMaterial && !namesPrize(input, c);
  bool atStake(Concept c) => _atStake.contains(c.kind) && !vague(c);
  // Something to say of its own, not "was the move".
  bool concrete(Concept c) =>
      c.kind != ConceptKind.genericQuality &&
      c.kind != ConceptKind.missedWin &&
      !vague(c) &&
      !(c.frame == Frame.allows && _vagueGains.contains(c.kind));
  final missed = pick.kind == ConceptKind.missedWin;
  if (missed) {
    // What the chance was, where the line shows it: "Better was Rxd5,
    // winning a rook", not "lets the opponent's mistake go".
    for (final c in reasons) {
      if (c.frame == Frame.better && atStake(c)) return c;
    }
    return null;
  }
  if (atStake(pick)) return null;
  for (final c in reasons) {
    if (atStake(c)) return c;
  }
  // Material the line wins, even unnamed, is more of a reason than a point
  // about the position ("fighting for the center").
  if (_quiet.contains(pick.kind) && pick.kind != ConceptKind.genericQuality) {
    for (final c in reasons) {
      final missedChance =
          input.verdict == Classification.miss && c.frame == Frame.allows;
      if (vague(c) && !missedChance && _seenTaken(input, c.frame).isNotEmpty) {
        return c;
      }
    }
  }
  if (vague(pick)) {
    // Named after all, a few moves on: "lets Black win a pawn later in the
    // line" says more than a quiet idea. A Miss is about its chance.
    if (laterHaulOf(input, pick.frame) != null &&
        !(input.verdict == Classification.miss && pick.frame == Frame.allows)) {
      return null;
    }
    if (input.verdict == Classification.miss && pick.frame == Frame.allows) {
      for (final c in reasons) {
        if (c.frame == Frame.better && concrete(c)) return c;
      }
      return const Concept(
        ConceptKind.missedWin,
        Frame.better,
        evidence: 'Miss: the win was there',
      );
    }
    // "Lets White kick the queen on e6 with a pawn" says how it is won.
    for (final c in reasons) {
      if (c.frame == pick.frame && c.kind == ConceptKind.pawnKick) return c;
    }
    // Material nobody sees taken cannot be said; material that is seen gives
    // way only to an idea that is more than a point about the position.
    final seen = _seenTaken(input, pick.frame).isNotEmpty;
    for (final c in reasons) {
      if (concrete(c) && !(seen && _quiet.contains(c.kind))) return c;
    }
    return null;
  }
  if (pick.kind != ConceptKind.genericQuality) return null;
  for (final c in reasons) {
    if (concrete(c)) return c;
  }
  // An Inaccuracy that did win something says so before saying nothing.
  if (input.verdict == Classification.inaccuracy) {
    for (final c in found) {
      if (c.frame == Frame.does &&
          c.kind == ConceptKind.captureFree &&
          passesLineTests(input, c, found)) {
        return c;
      }
    }
  }
  return null;
}

/// Whether a "wins material" line can say what it wins: the piece [c] is
/// about, or the one piece the line reading counts, seen taken.
bool namesPrize(ConceptInput input, Concept c) {
  if (c.object != null || haulOf(input, c.frame) != null) return true;
  return _onePrize(input, c.frame) != null;
}

/// The one piece the line wins for nothing, when a reader sees it taken
/// early on.
Role? _onePrize(ConceptInput input, Frame frame) {
  final reading = frame == Frame.allows
      ? input.tags.allowed
      : input.tags.missed;
  if (reading.won.length != 1 || reading.gave.isNotEmpty) return null;
  final role = reading.won.single;
  return _seenTaken(input, frame).contains(role) ? role : null;
}

/// The pieces a reader sees taken early in the line behind [frame]: with none,
/// a "wins material" line cannot be said.
List<Role> _seenTaken(ConceptInput input, Frame frame) {
  final mover = input.before.turn;
  return frame == Frame.allows
      ? lineCaptures(
          input.before.play(input.played),
          input.replyUci,
          mover.opposite,
        )
      : lineCaptures(input.before, input.betterUci, mover);
}

/// What outweighs every quieter reason: a result, a piece, or the tactic
/// that wins it.
const _atStake = {
  ..._mateKinds,
  ..._behindMaterial,
  ConceptKind.mateThreat,
  ConceptKind.hangingPiece,
  ConceptKind.winMaterial,
  ConceptKind.captureFree,
  ConceptKind.recapture,
  ConceptKind.promotion,
  ConceptKind.discoveredCheck,
};

/// A piece taken for free because its defender is pinned: the pin is why
/// it is free, so it is said ("takes the queen, whose defender is pinned").
Concept? _pinnedDefender(
  ConceptInput input,
  List<Concept> found,
  Concept pick,
) {
  if (pick.frame != Frame.does ||
      (pick.kind != ConceptKind.captureFree &&
          pick.kind != ConceptKind.winMaterial)) {
    return null;
  }
  for (final c in found) {
    if (c.frame == Frame.does &&
        c.kind == ConceptKind.exploitPin &&
        c.object == pick.object &&
        c.evidence.startsWith('the defender') &&
        passesLineTests(input, c, found)) {
      return c;
    }
  }
  return null;
}

/// A slip into a forced mate: the mate is the reason, ahead of any piece
/// the line also forks or wins on the way.
Concept? _mateAllowed(ConceptInput input, List<Concept> found, Concept pick) {
  if (pick.frame == Frame.does ||
      _mateKinds.contains(pick.kind) ||
      ((input.mateAfter ?? 0) >= 0 && !_allowsMateInOne(found))) {
    return null;
  }
  for (final c in rankedConcepts(input, found)) {
    if (c.frame == Frame.allows &&
        c.kind == ConceptKind.checkmate &&
        passesLineTests(input, c, found)) {
      return c;
    }
  }
  return null;
}

/// A named tactic of the move where the ranker would say only what it
/// escapes or defends, an offer, or the verdict alone: "gives a discovered
/// check", not "moves the knight to safety on d3".
Concept? _tacticOverSideEffect(
  ConceptInput input,
  List<Concept> found,
  Concept pick,
) {
  if (pick.frame != Frame.does) return null;
  final weak =
      _sideEffects.contains(pick.kind) ||
      pick.kind == ConceptKind.escapeCheck ||
      pick.kind == ConceptKind.genericQuality ||
      (pick.kind == ConceptKind.sacrifice &&
          input.verdict != Classification.brilliant);
  if (!weak) return null;
  for (final c in rankedConcepts(input, found)) {
    if (c.frame == Frame.does &&
        (_sharpTactics.contains(c.kind) || _pinsQueen(input, c)) &&
        // What the move itself does, not what its line does later.
        !c.evidence.startsWith('the line') &&
        // Chasing a defender only threatens to remove it.
        (c.kind != ConceptKind.removeDefender ||
            c.evidence.startsWith('takes the defender')) &&
        // A piece with no square is trapped only if it cannot be shielded
        // either: the engine's line must win it.
        (!_trapKinds.contains(c.kind) ||
            (c.object != null &&
                lineCapturesOn(
                  input.before.play(input.played),
                  input.replyUci,
                  c.object!,
                  plies: 4,
                ))) &&
        passesLineTests(input, c, found)) {
      return c;
    }
  }
  return null;
}

/// A pin on the queen, worth more than what the move defends on the way.
/// Another queen pinning it only offers a trade.
bool _pinsQueen(ConceptInput input, Concept c) =>
    c.kind == ConceptKind.pin &&
    _isQueen(input, c.object) &&
    !_isQueen(input, _landing(input));

bool _isQueen(ConceptInput input, Square? square) =>
    square != null &&
    input.before.play(input.played).board.roleAt(square) == Role.queen;

/// Castling is said as castling, not as the piece it happens to defend.
Concept? _castlingOverSideEffect(
  ConceptInput input,
  List<Concept> found,
  Concept pick,
) {
  if (pick.frame != Frame.does ||
      !_sideEffects.contains(pick.kind) ||
      _stopsMate(pick)) {
    return null;
  }
  for (final c in found) {
    if (c.frame == Frame.does && c.kind == ConceptKind.castle) return c;
  }
  return null;
}

const _trapKinds = {ConceptKind.trappedPiece, ConceptKind.attackTrappedPiece};

/// Tactics a line names over what the move merely escapes or defends.
const _sharpTactics = {
  ConceptKind.discoveredCheck,
  ConceptKind.discoveredAttack,
  ConceptKind.fork,
  ConceptKind.skewer,
  ConceptKind.trappedPiece,
  ConceptKind.attackTrappedPiece,
  ConceptKind.exploitPin,
  ConceptKind.removeDefender,
};

/// A move that mates says so, and one that keeps a forced mate says it is
/// forcing it, over anything quiet the move also does: "moves the queen to
/// safety on d7 with check" under Qd7# hides the whole story. A sacrifice
/// or a named tactic on the way stays.
Concept? _mateFirst(ConceptInput input, List<Concept> found, Concept pick) {
  if (pick.frame != Frame.does || _mateKinds.contains(pick.kind)) return null;
  final mates = input.before.play(input.played).isCheckmate;
  final forcing = (input.mateAfter ?? 0) > 0;
  if (!mates && !forcing) return null;
  final taken = capturedSquare(input.before, input.played);
  final takesPawn =
      _takingKinds.contains(pick.kind) &&
      taken != null &&
      input.before.board.roleAt(taken) == Role.pawn;
  if (!mates &&
      !takesPawn &&
      !_quiet.contains(pick.kind) &&
      !_sideEffects.contains(pick.kind) &&
      pick.kind != ConceptKind.escapeCheck &&
      pick.kind != ConceptKind.check) {
    return null;
  }
  for (final c in found) {
    if (c.frame == Frame.does && c.kind == ConceptKind.checkmate) return c;
  }
  return null;
}

/// A mate in one the move threatens (one the mover did not have already),
/// or the one it stops, over a quiet idea, an attack on something smaller,
/// or what else the move defends: "Black threatens mate on g2", not "piles
/// up on the pawn on c3"; "stops the mate on g2", not "blocks the attack on
/// the pawn on g2".
Concept? _mateThreatFirst(
  ConceptInput input,
  List<Concept> found,
  Concept pick,
) {
  if (pick.frame != Frame.does ||
      !_belowMateThreat.contains(pick.kind) ||
      _stopsMate(pick)) {
    return null;
  }
  final newThreat = mateInOneUci(input.before) == null;
  for (final c in rankedConcepts(input, found)) {
    final threat =
        newThreat &&
        c.frame == Frame.threatens &&
        c.kind == ConceptKind.mateThreat;
    if ((threat || (c.frame == Frame.does && _stopsMate(c))) &&
        passesLineTests(input, c, found)) {
      return c;
    }
  }
  return null;
}

bool _stopsMate(Concept c) =>
    c.kind == ConceptKind.defendThreat && c.evidence.startsWith('stops ');

/// What a mate in one, threatened or stopped, is said over.
const _belowMateThreat = {
  ..._quiet,
  ..._sideEffects,
  ConceptKind.attackPiece,
  ConceptKind.gainTempo,
  ConceptKind.pawnKick,
  ConceptKind.pin,
  ConceptKind.luft,
  ConceptKind.kingActivity,
};

const _mateKinds = {
  ConceptKind.checkmate,
  ConceptKind.backRankMate,
  ConceptKind.matingNet,
  ConceptKind.perpetualCheck,
};

/// A piece (a minor piece or more) the engine's move leaves to the threat
/// on purpose, where the ranker names a quiet side effect, the castling,
/// or a capture of something cheaper: leaving it is the point.
Concept? _threatIgnored(ConceptInput input, List<Concept> found, Concept pick) {
  if (pick.frame != Frame.does || !_good.contains(input.verdict)) return null;
  final taken = capturedSquare(input.before, input.played);
  final takenValue = taken == null
      ? 0
      : valueOf(input.before.board.roleAt(taken) ?? Role.pawn);
  final quiet =
      _quiet.contains(pick.kind) ||
      pick.kind == ConceptKind.castle ||
      pick.kind == ConceptKind.enableCastling ||
      pick.kind == ConceptKind.evenTrade ||
      _takingKinds.contains(pick.kind);
  if (!quiet) return null;
  final after = input.before.play(input.played);
  for (final c in rankedConcepts(input, found)) {
    final object = c.object;
    if (c.frame != Frame.does ||
        c.kind != ConceptKind.ignoredThreat ||
        object == null) {
      continue;
    }
    final value = valueOf(after.board.roleAt(object) ?? Role.pawn);
    if (value >= 3 && value > takenValue && passesLineTests(input, c, found)) {
      return c;
    }
  }
  return null;
}

/// A sound offer of a piece (Great, or the engine's own move) where the
/// ranker would only praise the move: the piece left to be taken is the
/// idea. On a Brilliant it is what earned the verdict, so it is said over
/// anything but a mate.
Concept? _offerOverPraise(
  ConceptInput input,
  List<Concept> found,
  Concept pick,
) {
  final brilliant = input.verdict == Classification.brilliant;
  if (pick.frame != Frame.does ||
      (brilliant
          ? _mateKinds.contains(pick.kind)
          : !_quiet.contains(pick.kind) ||
                (input.verdict != Classification.great &&
                    input.verdict != Classification.best))) {
    return null;
  }
  for (final c in rankedConcepts(input, found)) {
    if (c.frame == Frame.does &&
        c.kind == ConceptKind.sacrifice &&
        passesLineTests(input, c, found)) {
      return c;
    }
  }
  return null;
}

/// A slip read by what it DOES gives no reason: "Black takes back on d4"
/// under a Mistake badge. A Mistake or worse is read by what it allows or
/// what was better; an Inaccuracy only when its DOES line would praise it.
/// Nothing concrete there: the better move alone ("Stronger was Rhe8.").
Concept? _reasonForSlip(ConceptInput input, List<Concept> found, Concept pick) {
  final verdict = input.verdict;
  // What the move threatens is read as what it does: "threatens mate" under
  // an Inaccuracy badge praises it.
  if ((pick.frame != Frame.does && pick.frame != Frame.threatens) ||
      verdict == null) {
    return null;
  }
  final serious = verdict.isMistakeOrWorse;
  if (!serious &&
      !(verdict == Classification.inaccuracy &&
          (pick.frame == Frame.threatens || _praiseLike.contains(pick.kind)))) {
    return null;
  }
  if (input.openingName != null) return null;
  for (final c in rankedConcepts(input, found)) {
    if ((c.frame == Frame.allows || c.frame == Frame.better) &&
        c.kind != ConceptKind.genericQuality &&
        !(c.frame == Frame.allows && _vagueGains.contains(c.kind)) &&
        passesLineTests(input, c, found)) {
      return c;
    }
  }
  if (input.isEngineMove) return null;
  return const Concept(
    ConceptKind.genericQuality,
    Frame.better,
    evidence: 'a slip with no concrete reason: the better move',
  );
}

/// A piece (a minor piece or more) the move leaves for the reply to take,
/// on a move the verdict calls fine: in a lost position a rook can hang
/// without moving the winning chances, and the line must still say it. Not
/// for Brilliant, Great or the engine's own move, where it is a sacrifice.
Concept? _droppedPiece(ConceptInput input, List<Concept> found) {
  final verdict = input.verdict;
  if (verdict == null ||
      verdict.index >= Classification.inaccuracy.index ||
      verdict == Classification.brilliant ||
      verdict == Classification.great ||
      input.isEngineMove ||
      input.openingName != null ||
      !input.tags.allowed.winsMaterial) {
    return null;
  }
  final after = input.before.play(input.played);
  for (final c in rankedConcepts(input, found)) {
    final object = c.object;
    if (c.frame == Frame.allows &&
        c.kind == ConceptKind.hangingPiece &&
        object != null &&
        valueOf(after.board.roleAt(object) ?? Role.pawn) >= 3 &&
        lineTakes(after, input.replyUci, object, plies: 1) &&
        passesLineTests(input, c, found)) {
      return c;
    }
  }
  return null;
}

/// A capture where the ranker would only praise the move, name a quiet side
/// effect of it (the pawns it doubles, the file it opens) or say what it
/// defends or does to the pawns: what it took is the point. A piece won
/// first; then a passed pawn taken; else the plain fact of the capture or
/// the trade.
Concept? _gainOverPraise(
  ConceptInput input,
  List<Concept> found,
  Concept pick, {
  int minimum = 0,
}) {
  final threatensMate =
      pick.frame == Frame.threatens && pick.kind == ConceptKind.mateThreat;
  if (pick.frame != Frame.does && !threatensMate) return null;
  // A piece WON is said over the tactic too ("wins the knight on c3", not
  // "forks the rook on a1", nor "threatens mate on g2"); the tactic may
  // follow it as a companion.
  final overTactic =
      minimum >= 3 && (threatensMate || _tacticsBelowAGain.contains(pick.kind));
  if (!overTactic &&
      !(_quiet.contains(pick.kind) ||
          _sideEffects.contains(pick.kind) ||
          _structure.contains(pick.kind))) {
    return null;
  }
  final taken = capturedSquare(input.before, input.played);
  if (taken == null) return null;
  final role = input.before.board.roleAt(taken);
  if (role == null || valueOf(role) < minimum) return null;
  final ranked = rankedConcepts(input, found);
  for (final kinds in overTactic ? _captureOrder.take(1) : _captureOrder) {
    for (final c in ranked) {
      if (c.frame == Frame.does &&
          c.object == taken &&
          kinds.contains(c.kind) &&
          passesLineTests(input, c, found)) {
        return c;
      }
    }
  }
  return null;
}

/// The tactics a piece won outranks.
const _tacticsBelowAGain = {
  ConceptKind.fork,
  ConceptKind.pin,
  ConceptKind.skewer,
  ConceptKind.discoveredAttack,
  ConceptKind.pawnKick,
  ConceptKind.attackPiece,
  ConceptKind.gainTempo,
  ConceptKind.pileOn,
};

/// What a capture is said as, best first.
const _captureOrder = [
  {ConceptKind.captureFree, ConceptKind.winMaterial, ConceptKind.exploitPin},
  {ConceptKind.stopPassedPawn},
  {ConceptKind.recapture},
  {ConceptKind.evenTrade},
  {ConceptKind.capture},
];

/// What a capture does to the pawns: a consequence of what it took.
const _structure = {
  ConceptKind.passedPawn,
  ConceptKind.doubledPawns,
  ConceptKind.isolatedPawn,
  ConceptKind.backwardPawn,
  ConceptKind.pawnChainAttack,
  ConceptKind.pawnChainCreate,
};

/// What a capturing move also does, never its point.
const _sideEffects = {
  ConceptKind.escapeAttack,
  ConceptKind.defendHanging,
  ConceptKind.defendThreat,
};

/// The named tactic that wins the material [pick] is about, when [pick] is
/// "wins material" in ALLOWS or BETTER: one event, and the tactic says how
/// ("lets Black pin the queen on e2", not "lets Black win material").
Concept? _tacticBehind(ConceptInput input, List<Concept> found, Concept pick) {
  if (pick.kind != ConceptKind.winMaterial || pick.frame == Frame.does) {
    return null;
  }
  final allows = pick.frame == Frame.allows;
  final mover = input.before.turn;
  // The very piece the line wins, followed back to where it stood.
  final lost = allows
      ? lostPiece(
          input.before.play(input.played),
          input.replyUci,
          mover,
          input.tags.allowed,
        )
      : lostPiece(
          input.before,
          input.betterUci,
          mover.opposite,
          input.tags.missed,
        );
  if (lost == null) return null;
  for (final c in rankedConcepts(input, found)) {
    if (c.frame == pick.frame &&
        _behindMaterial.contains(c.kind) &&
        !c.evidence.contains('later in the line') &&
        c.object == lost &&
        passesLineTests(input, c, found)) {
      return c;
    }
  }
  return null;
}

/// What a line may add to its concept: "with check" when the frame's move
/// gives check with the piece it moves, and [also], one more idea of that
/// move that reads well beside it ("develops the bishop and clears the way
/// to castle"). Praise for a good move takes the move's idea as [also]
/// ("Spot on, attacking the rook on e8").
typedef Companions = ({bool withCheck, Concept? also});

const Companions noCompanions = (withCheck: false, also: null);

/// The companions of [primary], the concept chosen for [input]. Fixed rules,
/// not a second pick: every pair is one a reviewer writes as one sentence.
Companions companionsFor(
  ConceptInput input,
  Concept primary,
  List<Concept> found,
) {
  final frame = primary.frame;
  final (start, move) = switch (frame) {
    Frame.does => (input.before, input.played),
    Frame.better => (input.before, _first(input.betterUci)),
    Frame.allows => (input.before.play(input.played), _first(input.replyUci)),
    Frame.threatens => (input.before, null),
  };
  if (move == null || !start.isLegal(move) || !_aboutTheMove(primary)) {
    return noCompanions;
  }
  if (frame == Frame.better && input.isEngineMove) return noCompanions;
  if (primary.kind == ConceptKind.genericQuality) {
    return (withCheck: false, also: _praisedIdea(input, found));
  }
  final landing = landingSquare(start, move);
  final withCheck =
      landing != null &&
      start.play(move).checkers.has(landing) &&
      !_standsAlone.contains(primary.kind);

  Concept? also;
  final partners = _pairs[primary.kind];
  // A rook or queen "fighting for the centre" is not what a reviewer says.
  final role = start.board.pieceAt((move as NormalMove).from)?.role;
  final minor = role == Role.knight || role == Role.bishop || role == Role.pawn;
  // A pawn's attack is a kick, said on its own; not "moves to safety and
  // attacks".
  final pawnAttack = role == Role.pawn;
  if (frame != Frame.allows && partners != null) {
    for (final c in rankedConcepts(input, found)) {
      if (c.frame == frame &&
          partners.contains(c.kind) &&
          !(pawnAttack && c.kind == ConceptKind.attackPiece) &&
          // A fork beside a recapture forks pieces, not a pawn.
          !(c.kind == ConceptKind.fork && c.evidence.contains('pawn on')) &&
          (minor ||
              !{primary.kind, c.kind}.contains(ConceptKind.centralControl)) &&
          _aboutTheMove(c) &&
          passesLineTests(input, c, found) &&
          _answered(input, c)) {
        also = c;
        break;
      }
    }
  }
  return (withCheck: withCheck, also: also);
}

/// The ideas a reviewer joins with "and", both ways round.
const Map<ConceptKind, Set<ConceptKind>> _pairs = {
  ConceptKind.developPiece: {
    ConceptKind.enableCastling,
    ConceptKind.centralControl,
    ConceptKind.attackPiece,
  },
  ConceptKind.enableCastling: {ConceptKind.developPiece},
  ConceptKind.centralControl: {ConceptKind.developPiece},
  // "takes back on d4 and forks the knight on c3"
  ConceptKind.recapture: {ConceptKind.fork},
  ConceptKind.captureFree: {ConceptKind.fork},
  ConceptKind.winMaterial: {ConceptKind.fork},
  // "defends the pawn on b7 and attacks the knight on d6"; a pawn kicks.
  ConceptKind.defendHanging: {ConceptKind.attackPiece, ConceptKind.pawnKick},
  ConceptKind.defendThreat: {ConceptKind.attackPiece, ConceptKind.pawnKick},
  ConceptKind.escapeAttack: {ConceptKind.attackPiece},
  ConceptKind.attackPiece: {
    ConceptKind.developPiece,
    ConceptKind.defendHanging,
    ConceptKind.defendThreat,
    ConceptKind.escapeAttack,
  },
};

/// What a capture's own gain outranks.
const _quiet = {
  ConceptKind.genericQuality,
  ConceptKind.doubledPawns,
  ConceptKind.isolatedPawn,
  ConceptKind.backwardPawn,
  ConceptKind.passedPawn,
  ConceptKind.pawnChainAttack,
  ConceptKind.pawnChainCreate,
  ConceptKind.centralControl,
  ConceptKind.activeSquare,
  ConceptKind.developPiece,
  ConceptKind.pileOn,
  ConceptKind.rookOpenFile,
  ConceptKind.rookSeventh,
  ConceptKind.outpost,
};

/// The verdicts a move is praised with.
const _good = {
  Classification.brilliant,
  Classification.great,
  Classification.best,
  Classification.excellent,
};

/// What a DOES line says that reads as praise: under an Inaccuracy badge it
/// contradicts the verdict. Material won is a fact, not praise, and stays.
const _praiseLike = {
  ConceptKind.developPiece,
  ConceptKind.castle,
  ConceptKind.enableCastling,
  ConceptKind.centralControl,
  ConceptKind.activeSquare,
  ConceptKind.capture,
  ConceptKind.recapture,
  ConceptKind.evenTrade,
  ConceptKind.escapeAttack,
  ConceptKind.defendHanging,
  ConceptKind.defendThreat,
  ConceptKind.pawnKick,
  ConceptKind.attackPiece,
  ConceptKind.gainTempo,
  ConceptKind.discoveredAttack,
  ConceptKind.mateThreat,
  ConceptKind.outpost,
  ConceptKind.rookOpenFile,
  ConceptKind.rookSeventh,
  ConceptKind.pileOn,
  ConceptKind.passedPawn,
  ConceptKind.pawnChainCreate,
  ConceptKind.pin,
  ConceptKind.fork,
};

/// What the opponent's reply gains that is no reason for a slip: "lets
/// White put the queen on a more active square".
const _vagueGains = {
  ConceptKind.activeSquare,
  ConceptKind.centralControl,
  ConceptKind.developPiece,
};

/// The ideas praise may name: concrete, and checked by the board and the
/// engine line. Not the centre, development or "a more active square": true
/// of most moves, they add nothing to "Spot on".
const _praisable = {
  ConceptKind.opposition,
  ConceptKind.doubleRooks,
  ConceptKind.rookOpenFile,
  ConceptKind.rookSeventh,
  ConceptKind.attackPiece,
  ConceptKind.pin,
  ConceptKind.pawnKick,
  ConceptKind.passedPawn,
  ConceptKind.outpost,
};

/// Ideas about where a piece stands, not what it does.
const _placement = {
  ConceptKind.doubleRooks,
  ConceptKind.rookOpenFile,
  ConceptKind.rookSeventh,
  ConceptKind.outpost,
};

/// The verdicts whose praise may carry an idea.
const _praised = {
  Classification.great,
  Classification.best,
  Classification.excellent,
  Classification.good,
};

/// The idea a praised move's line names after the praise, or null: the
/// likeliest [_praisable] concept of the played move that the line tests
/// pass and, for an attack, that the reply has to answer.
Concept? _praisedIdea(ConceptInput input, List<Concept> found) {
  if (!_praised.contains(input.verdict) || input.openingName != null) {
    return null;
  }
  // Nothing the moved piece does counts if the reply takes it at once.
  final landing = _landing(input);
  final reply = _first(input.replyUci);
  if (reply is NormalMove && reply.to == landing) return null;
  // A check is the point of a checking move; the file it lands on is not.
  final checks = input.before.play(input.played).isCheck;
  final ranked = rankedConcepts(input, found);
  // An attack on the queen says more than the file a rook lands on.
  bool hitsQueen(Concept c) =>
      c.kind == ConceptKind.attackPiece && _isQueen(input, c.object);
  for (final c in [
    ...ranked.where(hitsQueen),
    ...ranked.where((c) => !hitsQueen(c)),
  ]) {
    if (checks && _placement.contains(c.kind)) continue;
    if (c.frame == Frame.does &&
        _praisable.contains(c.kind) &&
        _aboutTheMove(c) &&
        passesLineTests(input, c, found) &&
        _answered(input, c)) {
      return c;
    }
  }
  return null;
}

/// An attack is worth naming only when the reply line answers it: the
/// opponent's first move (after any checks it has to give first) moves the
/// attacked piece, takes the attacker or covers the piece, or else the
/// mover takes it next. A reply that takes a rook instead (Qc4, "attacking
/// the pawn on d4", answered by Bxe8) answers nothing. Other concepts pass.
/// The better move's attack is read the same way, in its own line.
bool _answered(ConceptInput input, Concept c) {
  final target = c.object;
  if (c.kind != ConceptKind.attackPiece || target == null) return true;
  final mover = input.before.turn;
  final better = c.frame == Frame.better;
  final move = better ? _first(input.betterUci) : input.played;
  if (move == null || !input.before.isLegal(move)) return false;
  final attacker = landingSquare(input.before, move);
  final line = better ? input.betterUci.skip(1) : input.replyUci;
  var position = input.before.play(move);
  for (final (i, uci) in line.take(3).indexed) {
    final move = Move.parse(uci);
    if (move is! NormalMove || !position.isLegal(move)) return false;
    if (move.from == target || move.to == target || move.to == attacker) {
      return true;
    }
    position = position.play(move);
    if (i.isEven) {
      // The opponent's move: an in-between check comes first, else this is
      // the answer or there is none.
      if (position.isCheck) continue;
      if (position.board.pieceAt(target)?.color != mover.opposite) return false;
      if (staticExchange(position.board, target, mover) <= 0) return true;
      final next = _first(line.skip(i + 1).toList());
      return next is NormalMove && next.to == target;
    }
  }
  return false;
}

/// Whether what [frame]'s move hits with is simply taken: a pawn that can be
/// won for nothing and that the line does lose (…d2 "kicks" the rook on e1,
/// Nxd2), or anything the line's answer takes without being taken back.
bool _hitterIsTaken(ConceptInput input, Frame frame) {
  final before = frame == Frame.allows
      ? input.before.play(input.played)
      : input.before;
  final line = switch (frame) {
    Frame.does => [input.played.uci, ...input.replyUci],
    Frame.allows => input.replyUci,
    Frame.better => input.betterUci,
    Frame.threatens => const <String>[],
  };
  final hit = _first(line);
  if (hit == null || !before.isLegal(hit)) return false;
  final on = landingSquare(before, hit);
  // From [i] on, the first capture there that is not answered in kind.
  bool lostAt(int i) {
    final take = Move.parse(line[i]);
    final back = _first(line.skip(i + 1).toList());
    return take is NormalMove &&
        take.to == on &&
        !(back is NormalMove && back.to == on);
  }

  final board = before.play(hit).board;
  if (line.length > 1 && lostAt(1)) return true;
  if (on == null ||
      board.roleAt(on) != Role.pawn ||
      staticExchange(board, on, before.turn.opposite) <= 0) {
    return false;
  }
  return [for (var i = 3; i < line.length; i += 2) i].any(lostAt);
}

/// Concepts that speak of the king already, or have a sentence of their
/// own: never "with check".
const _standsAlone = {
  ConceptKind.check,
  ConceptKind.perpetualCheck,
  ConceptKind.stalemate,
  ConceptKind.repetition,
  ConceptKind.insufficientMaterial,
  ConceptKind.checkmate,
  ConceptKind.backRankMate,
  ConceptKind.matingNet,
  ConceptKind.mateThreat,
  ConceptKind.discoveredCheck,
  ConceptKind.escapeCheck,
  ConceptKind.forcedMove,
  ConceptKind.onlyMove,
  ConceptKind.missedWin,
  ConceptKind.openingName,
  ConceptKind.genericQuality,
  ConceptKind.sacrifice,
  ConceptKind.hangingPiece,
  ConceptKind.ignoredThreat,
  ConceptKind.kingExposed,
  ConceptKind.passivePiece,
};

/// Whether [c] is about the first move of its frame (the played move, the
/// better move, the reply), not something read further down a line.
bool _aboutTheMove(Concept c) {
  final evidence = c.evidence;
  if (evidence.contains('later in the line')) return false;
  return switch (c.frame) {
    Frame.does => !evidence.startsWith('the line'),
    Frame.better => evidence.startsWith('the better move: '),
    Frame.allows => evidence.startsWith('the reply: '),
    Frame.threatens => false,
  };
}

Move? _first(List<String> pvUci) =>
    pvUci.isEmpty ? null : Move.parse(pvUci.first);

/// Every candidate, the likeliest first: the ranker's order, or the
/// priority table's while no weights are fitted.
List<Concept> rankedConcepts(ConceptInput input, List<Concept> found) {
  if (salienceWeights.isNotEmpty) {
    return rankConcepts(input, found, weightsFor(input));
  }
  final frames = frameOrder(input, found);
  int rank(Concept c) {
    final frame = frames.indexOf(c.frame);
    final kind = priority[c.frame]?.indexOf(c.kind) ?? -1;
    return (frame < 0 ? frames.length : frame) * 100 + (kind < 0 ? 99 : kind);
  }

  final order = [for (var i = 0; i < found.length; i++) i]
    ..sort((a, b) {
      final by = rank(found[a]).compareTo(rank(found[b]));
      return by != 0 ? by : a.compareTo(b);
    });
  return [for (final i in order) found[i]];
}

/// The priority table's pick; `generic_quality` when no concrete candidate
/// survives.
Concept chooseByTable(ConceptInput input, List<Concept> found) {
  if (input.verdict == Classification.miss) {
    // A reviewer's Miss line is about the missed win itself; the concrete
    // idea is the realizer's detail.
    final how = _best(input, found, Frame.better);
    return Concept(
      ConceptKind.missedWin,
      Frame.better,
      object: how?.object,
      evidence: how == null ? 'Miss' : 'Miss: ${how.kind.id}, ${how.evidence}',
    );
  }
  for (final frame in frameOrder(input, found)) {
    final pick = _best(input, found, frame);
    if (pick != null) return pick;
  }
  final frame = frameOrder(input, found).first;
  return Concept(
    ConceptKind.genericQuality,
    frame,
    evidence: 'nothing concrete to name',
  );
}

/// The frames to try for [input], most likely first.
List<Frame> frameOrder(ConceptInput input, List<Concept> found) {
  if (input.openingName != null) return const [Frame.does];
  final verdict = input.verdict;
  switch (verdict) {
    case Classification.miss:
      return const [Frame.better, Frame.allows];
    case Classification.blunder || Classification.mistake:
      // ALLOWS when the reply wins something concrete, else what was better.
      return _punished(input, found)
          ? const [Frame.allows, Frame.better]
          : const [Frame.better, Frame.allows];
    case Classification.inaccuracy:
      return _punished(input, found)
          ? const [Frame.allows, Frame.better, Frame.does]
          : const [Frame.better, Frame.does, Frame.allows];
    default:
      return const [Frame.does, Frame.threatens];
  }
}

/// The draw the move makes on the board, whatever the verdict: the game
/// ends there. A repetition the game played on past is no draw.
Concept? _drawOnBoard(ConceptInput input, List<Concept> found) {
  for (final c in found) {
    if (c.frame == Frame.does &&
        _drawsOnBoard.contains(c.kind) &&
        (c.kind != ConceptKind.repetition || input.repetitionDraws)) {
      return c;
    }
  }
  return null;
}

const _drawsOnBoard = {
  ConceptKind.stalemate,
  ConceptKind.repetition,
  ConceptKind.insufficientMaterial,
};

/// The perpetual check or stalemate in the first frame [frameOrder] tries
/// that has one.
Concept? _drawPick(ConceptInput input, List<Concept> found) {
  for (final frame in frameOrder(input, found)) {
    for (final c in found) {
      if (c.frame == frame && _drawLines.contains(c.kind)) return c;
    }
  }
  return null;
}

const _drawLines = {ConceptKind.perpetualCheck, ConceptKind.stalemate};

/// Whether the rules found a mate in one the move lets in.
bool _allowsMateInOne(List<Concept> found) => found.any(
  (c) =>
      c.kind == ConceptKind.checkmate &&
      c.frame == Frame.allows &&
      c.evidence.startsWith('mate in one'),
);

/// Whether the reply line wins something concrete: mate, material the
/// engine backs, or a draw by perpetual check or stalemate.
bool _punished(ConceptInput input, List<Concept> found) {
  final allowed = input.tags.allowed;
  if (allowed.mates || allowed.winsMaterial) return true;
  if (_allowsMateInOne(found) ||
      found.any(
        (c) => _drawLines.contains(c.kind) && c.frame == Frame.allows,
      )) {
    return true;
  }
  final mate = input.mateAfter;
  return mate != null && mate < 0;
}

/// The frame's candidates, most important first; each kind's rank is its
/// index. Kinds missing from a frame's table are never chosen in it: true,
/// but not what a reviewer says.
/// The draws are left out: fixed rules say them ahead of any table, and a
/// row here would shift the ranker's table feature for every other kind.
const Map<Frame, List<ConceptKind>> priority = {
  Frame.does: [
    ConceptKind.checkmate,
    ConceptKind.backRankMate,
    ConceptKind.perpetualCheck,
    ConceptKind.forcedMove,
    ConceptKind.promotion,
    ConceptKind.fork,
    ConceptKind.skewer,
    ConceptKind.discoveredCheck,
    ConceptKind.discoveredAttack,
    ConceptKind.attackTrappedPiece,
    ConceptKind.pin,
    ConceptKind.recapture,
    ConceptKind.captureFree,
    ConceptKind.ignoredThreat,
    ConceptKind.escapeCheck,
    ConceptKind.escapeAttack,
    ConceptKind.removeAttacker,
    ConceptKind.defendHanging,
    ConceptKind.evenTrade,
    ConceptKind.castle,
    ConceptKind.sacrifice,
    ConceptKind.exploitPin,
    ConceptKind.matingNet,
    ConceptKind.passedPawn,
    ConceptKind.pawnKick,
    ConceptKind.doubleRooks,
    ConceptKind.enableCastling,
    ConceptKind.centralControl,
    ConceptKind.developPiece,
    ConceptKind.gainTempo,
    ConceptKind.pileOn,
    ConceptKind.removeDefender,
    ConceptKind.defendThreat,
    ConceptKind.opposition,
    ConceptKind.outpost,
    ConceptKind.luft,
    ConceptKind.doubledPawns,
    ConceptKind.isolatedPawn,
    ConceptKind.gambit,
    ConceptKind.onlyMove,
    ConceptKind.openingName,
  ],
  Frame.threatens: [
    ConceptKind.mateThreat,
    ConceptKind.backRankMate,
    ConceptKind.fork,
    ConceptKind.attackTrappedPiece,
    ConceptKind.promotion,
  ],
  Frame.allows: [
    ConceptKind.checkmate,
    ConceptKind.backRankMate,
    ConceptKind.perpetualCheck,
    ConceptKind.mateThreat,
    ConceptKind.fork,
    ConceptKind.skewer,
    ConceptKind.discoveredCheck,
    ConceptKind.discoveredAttack,
    ConceptKind.attackTrappedPiece,
    ConceptKind.trappedPiece,
    ConceptKind.pin,
    ConceptKind.exploitPin,
    ConceptKind.hangingPiece,
    ConceptKind.winMaterial,
    ConceptKind.removeDefender,
    ConceptKind.ignoredThreat,
    ConceptKind.promotion,
    ConceptKind.passedPawn,
    ConceptKind.pawnKick,
    ConceptKind.kingExposed,
    ConceptKind.doubledPawns,
    ConceptKind.isolatedPawn,
    ConceptKind.backwardPawn,
    ConceptKind.outpost,
  ],
  Frame.better: [
    ConceptKind.checkmate,
    ConceptKind.backRankMate,
    ConceptKind.perpetualCheck,
    ConceptKind.fork,
    ConceptKind.skewer,
    ConceptKind.discoveredCheck,
    ConceptKind.discoveredAttack,
    ConceptKind.attackTrappedPiece,
    ConceptKind.trappedPiece,
    ConceptKind.pin,
    ConceptKind.captureFree,
    ConceptKind.winMaterial,
    ConceptKind.recapture,
    ConceptKind.promotion,
    ConceptKind.exploitPin,
    ConceptKind.removeDefender,
    ConceptKind.sacrifice,
    ConceptKind.ignoredThreat,
    ConceptKind.passedPawn,
    ConceptKind.escapeCheck,
    ConceptKind.defendHanging,
    ConceptKind.defendThreat,
    ConceptKind.pawnKick,
    ConceptKind.castle,
    ConceptKind.centralControl,
    ConceptKind.stopPassedPawn,
    ConceptKind.missedWin,
  ],
};

/// The highest-ranked candidate in [frame] that passes the line tests.
Concept? _best(ConceptInput input, List<Concept> found, Frame frame) {
  final table = priority[frame]!;
  final landing = _landing(input);
  // A minor piece leaving home is development first; the centre it eyes
  // is a side effect. A pawn's is the other way round (the table's order).
  double rank(Concept c) {
    if (c.kind == ConceptKind.developPiece &&
        c.frame == Frame.does &&
        c.object == landing &&
        table.contains(ConceptKind.centralControl)) {
      return table.indexOf(ConceptKind.centralControl) - 0.5;
    }
    return table.indexOf(c.kind).toDouble();
  }

  final ranked = [
    for (final c in found)
      if (c.frame == frame && table.contains(c.kind)) c,
  ]..sort((a, b) => rank(a).compareTo(rank(b)));
  for (final c in ranked) {
    if (passesLineTests(input, c, found)) return c;
  }
  return null;
}

/// The tactics [_tacticBehind] may name in place of "wins material": each
/// says how the piece is won. Not removing a defender or hitting a pinned
/// piece: "wins a pawn" says it plainer.
const _behindMaterial = {
  ConceptKind.fork,
  ConceptKind.pin,
  ConceptKind.skewer,
  ConceptKind.discoveredAttack,
  ConceptKind.trappedPiece,
};

/// Tactics that are only worth naming when the line cashes them in.
const _tactics = {
  ConceptKind.fork,
  ConceptKind.skewer,
  ConceptKind.discoveredAttack,
  ConceptKind.attackTrappedPiece,
  ConceptKind.exploitPin,
  ConceptKind.removeDefender,
};

/// Tactics a line may name only together with their target's square.
const _named = {..._tactics, ConceptKind.pin, ConceptKind.trappedPiece};

/// Whether the better move really brings about the quiet thing [c] says of it:
/// a rook reaches a file it was not on, a pawn strikes at pawns that guard one
/// another, a king comes nearer the center than it was and than the played
/// move brought it.
bool _betterIsNew(ConceptInput input, Concept c) {
  final move = _first(input.betterUci);
  final object = c.object;
  if (move is! NormalMove || object == null) return true;
  final board = input.before.board;
  switch (c.kind) {
    case ConceptKind.rookOpenFile:
      return board.roleAt(move.from) != Role.rook ||
          move.from.file != object.file;
    case ConceptKind.pawnChainAttack:
      final side = board.sideAt(object);
      if (side == null) return true;
      final linked = pawnAttacks(
        side,
        object,
      ).union(pawnAttacks(side.opposite, object));
      return linked.intersect(board.piecesOf(side, Role.pawn)).isNotEmpty;
    case ConceptKind.kingActivity:
      if (board.roleAt(move.from) != Role.king) return true;
      final reached = _fromCenter(move.to);
      final played = input.played;
      return reached < _fromCenter(move.from) &&
          !(played is NormalMove &&
              played.from == move.from &&
              _fromCenter(played.to) <= reached);
    default:
      return true;
  }
}

/// How far [square] is from the four center squares, file and rank counted
/// apart: d6 is nearer than c6.
int _fromCenter(Square square) {
  int off(int i) => i < 3 ? 3 - i : (i > 4 ? i - 4 : 0);
  return off(square.file) + off(square.rank);
}

/// The engine-line tests: whether the engine's lines back [c]. A concept
/// about a piece counts only if the line touches that piece, and a loss is
/// ALLOWED only if the reply line comes out ahead and the engine's own move
/// would not lose it too.
bool passesLineTests(ConceptInput input, Concept c, List<Concept> found) {
  final slip = readsAsSlip(input);
  // Seen by comparing the two lines already.
  if (c.evidence.startsWith(readFromLines)) return true;
  if (slip && !slipClaimHolds(input, c)) return false;
  // What a good move lets the opponent attack is no news.
  if (!slip && c.kind == ConceptKind.gainTempo && c.frame == Frame.allows) {
    return false;
  }
  // A piece left en prise is a sacrifice only when the verdict says so:
  // Brilliant, or an offer of a minor piece or more that the engine stands
  // behind (Great, or its own move).
  if (c.kind == ConceptKind.sacrifice &&
      c.frame == Frame.does &&
      input.verdict != Classification.brilliant &&
      !_soundOffer(input, c)) {
    return false;
  }
  if (c.kind == ConceptKind.sacrifice &&
      c.frame == Frame.better &&
      (!_givesUp(input.before, input.betterUci) ||
          _alreadyAttacked(input, c.object))) {
    return false;
  }
  if (_tactics.contains(c.kind) &&
      !_pays(input, found, c.frame) &&
      !(readsAsSlip(input) && slipTacticCashesIn(input, c))) {
    return false;
  }
  // A pawn that is simply taken drives nothing away.
  if ((c.kind == ConceptKind.pawnKick || c.kind == ConceptKind.gainTempo) &&
      _hitterIsTaken(input, c.frame)) {
    return false;
  }
  // A tactic is said only about a piece on a square: "fork two pieces" from
  // a line reading cannot be checked.
  if (_named.contains(c.kind) && c.object == null) return false;
  final before = input.before;
  final after = before.play(input.played);
  // A loss is allowed only if the reply line really comes out ahead: a
  // queen taken and won straight back was never hanging.
  if (c.frame == Frame.allows &&
      _lossKinds.contains(c.kind) &&
      !(input.tags.allowed.winsMaterial || input.tags.allowed.mates) &&
      !_givenAway(input, c) &&
      !(slip && slipLossCashesIn(input, c))) {
    return false;
  }
  // Free material is free only if the line does not take as much back
  // elsewhere at once (Nxd5, answered by Bxd8 taking the queen back).
  if ((c.kind == ConceptKind.captureFree ||
          c.kind == ConceptKind.winMaterial) &&
      c.object != null &&
      (c.frame == Frame.does || c.frame == Frame.better)) {
    final (move, answer, next) = c.frame == Frame.does
        ? (input.played.uci, input.replyUci.firstOrNull, null)
        : (
            input.betterUci.firstOrNull,
            input.betterUci.elementAtOrNull(1),
            // Unless the taking piece is itself taken there next.
            lineCapturesOn(
                  before.play(_first(input.betterUci)!),
                  input.betterUci.skip(1).toList(),
                  c.object!,
                  plies: 3,
                )
                ? null
                : input.betterUci.elementAtOrNull(2),
          );
    if (move != null &&
        answer != null &&
        _takesBack(before, move, answer, c.object!, next: next) &&
        // A slip's claim has been played out already, both sides' captures
        // counted.
        !(slip && c.frame == Frame.better && winsInExchange(input, c))) {
      return false;
    }
  }
  // Nothing is won for free when the reply line wins more back or mates,
  // or when the piece was a sound sacrifice the opponent just left.
  if ((c.kind == ConceptKind.captureFree ||
          c.kind == ConceptKind.winMaterial) &&
      c.frame == Frame.does &&
      // A pawn won is no answer to what went wrong; a piece won is a fact.
      (readsAsSlip(input) &&
              c.object != null &&
              before.board.roleAt(c.object!) == Role.pawn ||
          input.opponentBrilliant ||
          input.tags.allowed.winsMaterial ||
          input.tags.allowed.mates ||
          _winsBack(input))) {
    return false;
  }
  // "Better was Nxe7, winning the rook" when the played move took that rook
  // too says nothing about the difference.
  if (c.frame == Frame.better &&
      _takingKinds.contains(c.kind) &&
      _tookItToo(input, c)) {
    return false;
  }
  // Nor does "creating a passed pawn on f5" when the played move made the
  // same passed pawn, or "moving the queen to safety" when the played move
  // saved that queen too.
  if (c.frame == Frame.better &&
      (_playedDoesToo(c, found) &&
              !_offeredByAnother(input, c) &&
              !(slip && _takesPasser(input, c)) ||
          _savedToo(input, c, found))) {
    return false;
  }
  // "Better was Qa4, attacking the pawn on c6" is a reason only if the line
  // shows the attack mattered, and never for a capture: what it takes is.
  if (c.kind == ConceptKind.attackPiece &&
      c.frame == Frame.better &&
      (!_aboutTheMove(c) ||
          !_answered(input, c) ||
          capturedSquare(before, _first(input.betterUci)!) != null)) {
    return false;
  }
  // In check, the played move got out of it too, or it was not legal; and
  // that it did is no reason for a slip.
  if (c.kind == ConceptKind.escapeCheck &&
      (c.frame == Frame.better ||
          c.frame == Frame.does && readsAsSlip(input))) {
    return false;
  }
  // A passed pawn the better move takes is taken, not stopped, unless it was
  // about to queen.
  if (c.kind == ConceptKind.stopPassedPawn &&
      c.frame == Frame.better &&
      !(slip && _aboutToQueen(input, c.object)) &&
      c.object != null &&
      c.object == capturedSquare(before, _first(input.betterUci)!)) {
    return false;
  }
  // Leaving a piece attacked is no merit of the better move.
  if (c.kind == ConceptKind.ignoredThreat && c.frame == Frame.better) {
    return false;
  }
  // A piece the better move takes is not one it attacks or whose defender
  // it chases ("Qxf3, attacking the pinned queen on f3").
  if (c.frame == Frame.better &&
      (c.kind == ConceptKind.exploitPin ||
          c.kind == ConceptKind.removeDefender) &&
      !c.evidence.contains('the defender') &&
      c.object != null &&
      c.object == capturedSquare(before, _first(input.betterUci)!)) {
    return false;
  }
  if (c.frame == Frame.better && !_betterIsNew(input, c)) return false;
  // A mate threatened by the better move is news only where neither the
  // position nor the played move threatened one.
  if (c.kind == ConceptKind.mateThreat &&
      c.frame == Frame.better &&
      (mateInOneUci(before) != null ||
          found.any(
            (d) =>
                d.frame == Frame.threatens && d.kind == ConceptKind.mateThreat,
          ))) {
    return false;
  }
  // Nothing is forked by a piece the next move takes, unless what it forked
  // falls straight after (Nc7 Qxc7, Bxe8).
  if (c.kind == ConceptKind.fork &&
      _aboutTheMove(c) &&
      (c.frame == Frame.better || c.frame == Frame.allows)) {
    final (start, line) = c.frame == Frame.better
        ? (before, input.betterUci)
        : (after, input.replyUci);
    final fork = _first(line);
    final answer = line.length < 2 ? null : Move.parse(line[1]);
    if (fork != null &&
        answer is NormalMove &&
        answer.to == landingSquare(start, fork)) {
      final next = line.length < 3 ? null : Move.parse(line[2]);
      final forked = c.roles?.targets ?? const <PlacedPiece>[];
      final pieces = forked.where((t) => t.role != Role.pawn);
      // A pawn that falls on the way is not what the fork was for.
      final targets = [
        for (final t in pieces.isEmpty ? forked : pieces) t.square,
        if (forked.isEmpty) c.object,
      ];
      // Or a forked piece took it, and is taken in turn.
      final falls =
          next is NormalMove &&
          (targets.contains(next.to) ||
              next.to == answer.to && targets.contains(answer.from));
      if (!falls) return false;
    }
  }
  // No outpost for a piece the reply takes at once.
  if (c.kind == ConceptKind.outpost &&
      c.frame == Frame.does &&
      c.object != null &&
      lineTakes(after, input.replyUci, c.object!, plies: 1)) {
    return false;
  }
  final object = c.object;
  // A tactic further down the line counts only if its target falls.
  if (c.evidence.contains('later in the line')) {
    if (object == null) return false;
    final (start, line) = c.frame == Frame.better
        ? (before, input.betterUci)
        : (after, input.replyUci);
    if (!lineCapturesOn(start, line, object)) return false;
  }
  if (object == null) return true;
  // Shown by the line already: a pawn that queens or a tactic a few moves in,
  // and pawns left worse (or free) by an exchange the line opens with.
  final shown =
      c.kind == ConceptKind.promotion ||
      c.evidence.contains('later in the line') ||
      _exchangeLeaves(input, c);
  switch (c.frame) {
    case Frame.allows:
      if (!shown && !lineTouches(after, input.replyUci, object)) return false;
      // A piece the engine leaves alone for a quiet move was not hanging,
      // whatever the exchange count says: taking it may lose (…Nxh4??
      // Qh7#), and what the engine played instead is the point.
      if ((c.kind == ConceptKind.hangingPiece ||
              c.kind == ConceptKind.ignoredThreat) &&
          !_takenOutright(after, input.replyUci, object)) {
        return false;
      }
      // Lost to the engine's own move too: not what THIS move allowed.
      if (_lossKinds.contains(c.kind) && !input.isEngineMove) {
        final origin = object == _landing(input) ? _from(input.played) : object;
        if (lineTakes(before, input.betterUci, origin)) return false;
      }
      return true;
    case Frame.better:
      // Ignoring a threat is the line NOT dealing with that piece.
      return shown ||
          c.kind == ConceptKind.ignoredThreat ||
          lineTouches(before, input.betterUci, object);
    case Frame.does || Frame.threatens:
      return true;
  }
}

/// Whether the played move's own reading has [c] too: the same concept on
/// the same square.
bool _playedDoesToo(Concept c, List<Concept> found) =>
    c.object != null &&
    found.any(
      (d) => d.frame == Frame.does && d.kind == c.kind && d.object == c.object,
    );

/// Whether the better move takes the passed pawn [c] is about, where the
/// played move only guards its path.
bool _takesPasser(ConceptInput input, Concept c) =>
    c.kind == ConceptKind.stopPassedPawn &&
    c.object != null &&
    c.object == capturedSquare(input.before, _first(input.betterUci)!) &&
    c.object != capturedSquare(input.before, input.played);

/// Whether an enemy pawn on [square] is two steps from queening or nearer.
bool _aboutToQueen(ConceptInput input, Square? square) {
  if (square == null) return false;
  final pawn = input.before.board.pieceAt(square);
  if (pawn == null || pawn.role != Role.pawn) return false;
  if (pawn.color == input.before.turn) return false;
  return pawn.color == Side.white ? square.rank >= 5 : square.rank <= 2;
}

/// Whether what [c] credits the better move with taking, the played move took
/// too. Material with no one piece to name counts as what the move itself
/// takes, unless the played move then loses it again.
bool _tookItToo(ConceptInput input, Concept c) {
  final taken = capturedSquare(input.before, input.played);
  if (taken == null) return false;
  if (c.object != null) return c.object == taken;
  if (capturedSquare(input.before, _first(input.betterUci)!) != taken) {
    return false;
  }
  final (theirs, mine) = _replyCaptures(input, plies: 6);
  return theirs - mine < valueOf(input.before.board.roleAt(taken)!);
}

/// Whether [c] is about the pawns an exchange leaves behind: the line takes,
/// is taken back on the same square, and that is what doubled or freed them.
bool _exchangeLeaves(ConceptInput input, Concept c) {
  if (c.kind != ConceptKind.doubledPawns && c.kind != ConceptKind.passedPawn) {
    return false;
  }
  final (start, line) = c.frame == Frame.better
      ? (input.before, input.betterUci)
      : (input.before.play(input.played), input.replyUci);
  final take = _first(line);
  final back = _first(line.skip(1).toList());
  return take is NormalMove &&
      back is NormalMove &&
      take.to == back.to &&
      capturedSquare(start, take) != null;
}

/// Whether [c] is a trade the better move offers with another piece than the
/// played one: the bishop's trade, not the knight's.
bool _offeredByAnother(ConceptInput input, Concept c) {
  final better = _first(input.betterUci);
  return c.kind == ConceptKind.evenTrade &&
      better is NormalMove &&
      better.from != _from(input.played);
}

/// Whether [c] saves a piece (moves it to safety, or parries the threat to
/// it) that the played move took out of danger too: it moved that piece to
/// safety itself, or took a piece that was attacking it.
bool _savedToo(ConceptInput input, Concept c, List<Concept> found) {
  final better = _first(input.betterUci);
  final played = input.played;
  if (better is! NormalMove || played is! NormalMove) return false;
  final Square saved;
  switch (c.kind) {
    case ConceptKind.escapeAttack:
      saved = better.from;
    case ConceptKind.defendThreat when c.object != null:
      saved = c.object!;
    default:
      return false;
  }
  if (played.from == saved) {
    return found.any(
      (d) => d.frame == Frame.does && d.kind == ConceptKind.escapeAttack,
    );
  }
  final taken = capturedSquare(input.before, played);
  return taken != null &&
      input.before.board
          .attacksTo(saved, input.before.turn.opposite)
          .has(taken);
}

/// Whether the reply line's first moves take back at least what the played
/// move took, net of what the mover takes in between (Qxd3, answered by
/// Nf2+ Rxf2 Bxd3). Read from the captures themselves: in a lost position
/// the engine's line no longer counts material.
bool _winsBack(ConceptInput input) {
  final taken = capturedSquare(input.before, input.played);
  if (taken == null) return false;
  final value = valueOf(input.before.board.roleAt(taken) ?? Role.pawn);
  final (theirs, mine) = _replyCaptures(input);
  return theirs - mine >= value;
}

/// What the opponent and the mover capture, in pawns, in the reply line's
/// first [plies]: an even number, so the mover's answer is counted too.
(int, int) _replyCaptures(ConceptInput input, {int plies = 4}) {
  final after = input.before.play(input.played);
  final mover = input.before.turn;
  int sum(List<Role> roles) => roles.fold(0, (t, r) => t + valueOf(r));
  return (
    sum(lineCaptures(after, input.replyUci, mover.opposite, plies: plies)),
    sum(lineCaptures(after, input.replyUci, mover, plies: plies)),
  );
}

/// The concepts that say the move takes something.
const _takingKinds = {
  ConceptKind.capture,
  ConceptKind.captureFree,
  ConceptKind.winMaterial,
  ConceptKind.recapture,
};

/// The piece that moved, a minor piece or more, left where it can be taken
/// by a move the engine stands behind (Great, or the engine's own move),
/// whose line neither simply wins it nor trades it straight back. A piece that was en prise already is
/// an ignored threat, not an offer.
bool _soundOffer(ConceptInput input, Concept c) {
  final object = c.object;
  if (object == null) return false;
  if (input.verdict != Classification.great &&
      !(input.verdict == Classification.best && input.isEngineMove)) {
    return false;
  }
  // A move out of check is forced: what it leaves is not offered. Nor is
  // anything in a lost position, where the engine's line no longer counts
  // a piece.
  if (input.before.isCheck) return false;
  final chances = input.winPctAfter;
  if (chances != null && chances < greatFloorWinPct) return false;
  // The piece that moved, and only where the engine's line does not cash
  // it in: a piece the line simply wins is lost, not offered.
  if (object != _landing(input) ||
      input.tags.allowed.winsMaterial ||
      input.tags.allowed.mates) {
    return false;
  }
  final after = input.before.play(input.played);
  final role = after.board.roleAt(object);
  if (role == null || valueOf(role) < 3) return false;
  // Taken and the same worth taken straight back (Rg1+ Rxg1 Kxh7): a
  // trade. Won back with interest (Bf5 exf5 Rxe7) it is an offer that pays.
  if (_tradedBack(after, input.replyUci, object, valueOf(role))) return false;
  return offeredByThisMove(
    input.before,
    after,
    object,
    input.before.turn,
    input.played,
  );
}

/// Whether the first move of [pvUci] from [start] takes the piece on
/// [square] and the next takes back a piece worth exactly [value].
bool _tradedBack(Position start, List<String> pvUci, Square square, int value) {
  if (pvUci.length < 2) return false;
  final take = Move.parse(pvUci[0]);
  if (take is! NormalMove || take.to != square || !start.isLegal(take)) {
    return false;
  }
  final taken = start.play(take);
  final back = Move.parse(pvUci[1]);
  if (back is! NormalMove || !taken.isLegal(back)) return false;
  final victim = taken.board.roleAt(back.to);
  return victim != null && valueOf(victim) == value;
}

/// Whether the piece on [square] was attacked before the better move, which
/// leaves it there: lost already, not offered.
bool _alreadyAttacked(ConceptInput input, Square? square) {
  final before = input.before;
  return square != null &&
      before.board.sideAt(square) == before.turn &&
      _from(_first(input.betterUci)!) != square &&
      before.board.attacksTo(square, before.turn.opposite).isNotEmpty;
}

/// Whether the side to move in [start] is down a minor piece's worth or so
/// once its first move in [pvUci] has been answered and followed up. Ne4,
/// answered by Bxe4 dxe4, is a trade, not a sacrifice.
bool _givesUp(Position start, List<String> pvUci) {
  var position = start;
  for (final uci in pvUci.take(3)) {
    final move = Move.parse(uci);
    if (move == null || !position.isLegal(move)) return false;
    position = position.play(move);
  }
  final side = start.turn;
  int lead(Position p) =>
      side == Side.white ? materialBalance(p.board) : -materialBalance(p.board);
  return lead(start) - lead(position) >= 2;
}

/// Whether the line read in [frame] wins material or mates.
bool _pays(ConceptInput input, List<Concept> found, Frame frame) {
  final reading = switch (frame) {
    Frame.allows => input.tags.allowed,
    Frame.better => input.tags.missed,
    _ => null,
  };
  if (reading != null && (reading.winsMaterial || reading.mates)) return true;
  return found.any(
    (c) =>
        c.frame == frame &&
        (c.kind == ConceptKind.winMaterial || c.kind == ConceptKind.checkmate),
  );
}

const _lossKinds = {
  ConceptKind.hangingPiece,
  ConceptKind.winMaterial,
  ConceptKind.ignoredThreat,
};

Square? _landing(ConceptInput input) => switch (input.played) {
  NormalMove(:final to) => to,
  _ => null,
};

Square _from(Move move) => (move as NormalMove).from;

/// Whether the first [plies] moves of [pvUci] from [start] move, take or
/// attack whatever stands on [square] (following it if it moves).
bool lineTouches(
  Position start,
  List<String> pvUci,
  Square square, {
  int plies = 4,
}) {
  var position = start;
  for (final uci in pvUci.take(plies)) {
    final move = Move.parse(uci);
    if (move is! NormalMove || !position.isLegal(move)) return false;
    // Castling is written as king takes rook; the king lands elsewhere.
    if (move.from == square ||
        move.to == square ||
        landingSquare(position, move) == square) {
      return true;
    }
    position = position.play(move);
    final piece = position.board.pieceAt(move.to);
    if (piece != null &&
        attacks(piece, move.to, position.board.occupied).has(square) &&
        position.board.occupied.has(square)) {
      return true;
    }
  }
  return false;
}

/// Whether the opponent captures on [square] in the first [plies] moves of
/// [pvUci] from [start], before the piece there has moved.
bool lineTakes(
  Position start,
  List<String> pvUci,
  Square square, {
  int plies = 4,
}) {
  var position = start;
  final owner = start.board.sideAt(square);
  if (owner == null) return false;
  for (final uci in pvUci.take(plies)) {
    final move = Move.parse(uci);
    if (move is! NormalMove || !position.isLegal(move)) return false;
    if (move.from == square) return false;
    if (move.to == square && position.turn != owner) return true;
    position = position.play(move);
  }
  return false;
}

/// Whether the line from [start] takes the piece on [square] outright: its
/// owner's opponent takes it with the first move that is not a check or a
/// capture, within [plies], and the piece never moves first.
bool _takenOutright(
  Position start,
  List<String> pvUci,
  Square square, {
  int plies = 6,
}) {
  var position = start;
  final owner = start.board.sideAt(square);
  if (owner == null) return false;
  var waited = false;
  for (final (i, uci) in pvUci.take(plies).indexed) {
    final move = Move.parse(uci);
    if (move is! NormalMove || !position.isLegal(move)) return false;
    if (move.from == square) return false;
    final next = position.play(move);
    if (position.turn != owner) {
      if (move.to == square) {
        // After a pause, only where nothing takes back: that was guarded.
        final back = _first(pvUci.skip(i + 1).toList());
        return !waited || back is! NormalMove || back.to != square;
      }
      // A check has to be answered before anything is taken.
      final forcing = next.isCheck || capturedSquare(position, move) != null;
      if (!forcing && !position.isCheck) return false;
      waited = waited || !forcing;
    }
    position = next;
  }
  return false;
}

/// Whether any move in the first [plies] of [pvUci] from [start] captures
/// on [square].
bool lineCapturesOn(
  Position start,
  List<String> pvUci,
  Square square, {
  int plies = 8,
}) {
  var position = start;
  for (final uci in pvUci.take(plies)) {
    final move = Move.parse(uci);
    if (move is! NormalMove || !position.isLegal(move)) return false;
    if (move.to == square && position.board.occupied.has(square)) return true;
    position = position.play(move);
  }
  return false;
}

/// The roles [side] captures in the first [plies] moves of [pvUci] from
/// [start]: the material a reader can see being won.
List<Role> lineCaptures(
  Position start,
  List<String> pvUci,
  Side side, {
  int plies = 6,
}) {
  final taken = <Role>[];
  var position = start;
  for (final uci in pvUci.take(plies)) {
    final move = Move.parse(uci);
    if (move == null || !position.isLegal(move)) break;
    if (position.turn == side && move is NormalMove) {
      final victim = position.board.pieceAt(move.to);
      if (victim != null && victim.color != side) taken.add(victim.role);
    }
    position = position.play(move);
  }
  return taken;
}

/// Whether [answerUci], the reply to [moveUci] played in [start], captures
/// at least as much as the piece [moveUci] took on [taken], less what
/// [next] takes back on the same square (Rxf2, Rxd8+ Bxd8: the pawn is free).
bool _takesBack(
  Position start,
  String moveUci,
  String answerUci,
  Square taken, {
  String? next,
}) {
  final move = Move.parse(moveUci);
  if (move == null || !start.isLegal(move)) return false;
  final victim = start.board.pieceAt(taken);
  if (victim == null) return false;
  final after = start.play(move);
  final answer = Move.parse(answerUci);
  if (answer is! NormalMove || !after.isLegal(answer)) return false;
  final back = after.board.pieceAt(answer.to);
  // Castling is written as the king taking its own rook.
  if (back == null || back.color == after.turn) return false;
  final again = next == null ? null : Move.parse(next);
  final returned = again is NormalMove && again.to == answer.to
      ? valueOf(after.play(answer).board.roleAt(answer.to)!)
      : 0;
  return valueOf(back.role) - returned >= valueOf(victim.role);
}
