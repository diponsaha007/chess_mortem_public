/// What to say after the first fact, or nothing: a slip has two halves, what
/// it lets happen and what was better, and a line may tell both ("This lets
/// Black win the pawn on f2. Better was O-O, castling kingside.").
///
/// Written as one step of a sequence, "given what is said, the next fact or
/// stop", so a longer note can call it again. Today it stops after two.
library;

import 'package:dartchess/dartchess.dart';

import 'board_concepts.dart' show advancedPassedPawn;
import 'concept.dart';
import 'detect_concepts.dart';
import 'ranker.dart';
import 'salience.dart';

/// The fact to say after [said], from [found]; null to stop.
Concept? nextFact(ConceptInput input, List<Concept> said, List<Concept> found) {
  if (said.length != 1 || !readsAsSlip(input)) return null;
  final first = said.single;
  final frame = switch (first.frame) {
    Frame.allows => Frame.better,
    Frame.better => Frame.allows,
    _ => null,
  };
  if (frame == null || first.kind == ConceptKind.missedWin) return null;
  // A mate, allowed or missed, says it all.
  if (first.kind == ConceptKind.checkmate ||
      first.kind == ConceptKind.backRankMate) {
    return null;
  }
  if (frame == Frame.better && input.isEngineMove) return null;
  bool fits(Concept c) =>
      c.frame == frame &&
      _worthAdding[frame]!.contains(c.kind) &&
      (c.kind != ConceptKind.winMaterial || namesPrize(input, c)) &&
      (c.kind != ConceptKind.passedPawn || _pawnRuns(input)) &&
      _savesWhatIsLost(input, first, c);
  for (final c in rankedConcepts(input, found)) {
    if (!fits(c) || !passesLineTests(input, c, found)) continue;
    final plainer = plainerReason(input, found, c);
    return plainer != null && fits(plainer) ? plainer : c;
  }
  return null;
}

/// Whether [next], when it saves a piece, saves one that [first] loses: "lets
/// Black skewer the king and the rook" is not answered by a pawn defended.
bool _savesWhatIsLost(ConceptInput input, Concept first, Concept next) {
  if (next.kind != ConceptKind.defendHanging &&
          next.kind != ConceptKind.escapeAttack ||
      !_losses.contains(first.kind)) {
    return true;
  }
  final better = Move.parse(input.betterUci.first);
  final saved = next.kind == ConceptKind.defendHanging
      ? next.object
      : better is NormalMove
      ? better.from
      : null;
  final played = input.played;
  // The piece the move played stands where it was lost, not where it was.
  final lost = {
    first.object,
    for (final t in first.roles?.targets ?? const <PlacedPiece>[]) t.square,
  };
  return saved != null && lost.contains(saved) ||
      played is NormalMove && played.from == saved && lost.contains(played.to);
}

/// Whether the reply pushes a passed pawn past the middle of the board.
bool _pawnRuns(ConceptInput input) {
  final after = input.before.play(input.played);
  if (input.replyUci.isEmpty) return false;
  final reply = Move.parse(input.replyUci.first);
  return reply is NormalMove &&
      after.isLegal(reply) &&
      advancedPassedPawn(after.play(reply).board, reply.to, after.turn);
}

const _losses = {
  ConceptKind.hangingPiece,
  ConceptKind.ignoredThreat,
  ConceptKind.winMaterial,
  ConceptKind.fork,
  ConceptKind.pin,
  ConceptKind.exploitPin,
  ConceptKind.skewer,
  ConceptKind.discoveredAttack,
  ConceptKind.discoveredCheck,
  ConceptKind.trappedPiece,
  ConceptKind.removeDefender,
};

/// What a second fact may say: an event, never a point about the position
/// ("fighting for the center"), which would only dilute the first.
const Map<Frame, Set<ConceptKind>> _worthAdding = {
  Frame.allows: {
    ..._events,
    ConceptKind.hangingPiece,
    ConceptKind.ignoredThreat,
    ConceptKind.passedPawn,
    ConceptKind.pawnStorm,
  },
  Frame.better: {
    ..._events,
    ConceptKind.captureFree,
    ConceptKind.recapture,
    ConceptKind.evenTrade,
    ConceptKind.escapeAttack,
    ConceptKind.defendHanging,
    ConceptKind.castle,
    ConceptKind.stopPassedPawn,
  },
};

const _events = {
  ConceptKind.checkmate,
  ConceptKind.backRankMate,
  ConceptKind.mateThreat,
  ConceptKind.winMaterial,
  ConceptKind.fork,
  ConceptKind.pin,
  ConceptKind.exploitPin,
  ConceptKind.skewer,
  ConceptKind.discoveredAttack,
  ConceptKind.discoveredCheck,
  ConceptKind.trappedPiece,
  ConceptKind.removeDefender,
  ConceptKind.pawnKick,
  ConceptKind.promotion,
  ConceptKind.perpetualCheck,
  ConceptKind.stalemate,
};
