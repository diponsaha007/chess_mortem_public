import 'package:chess_mortem/model/classification.dart';
import 'package:chess_mortem/model/concepts/board_concepts.dart';
import 'package:chess_mortem/model/concepts/concept.dart';
import 'package:chess_mortem/model/concepts/detect_concepts.dart';
import 'package:chess_mortem/model/concepts/ranker.dart';
import 'package:chess_mortem/model/concepts/salience.dart';
import 'package:chess_mortem/model/concepts/salience_weights.dart';
import 'package:chess_mortem/model/move_tags.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter_test/flutter_test.dart';

Position _fen(String fen) => Chess.fromSetup(Setup.parseFen(fen));

ConceptInput _input(
  String fen,
  String san, {
  Classification? verdict,
  PreviousMove? previous,
  List<String> betterUci = const [],
  List<String> replyUci = const [],
  MoveTags tags = MoveTags.none,
  double? winPctDrop,
  double? winPctAfter,
  int? mateBefore,
}) {
  final before = _fen(fen);
  return ConceptInput(
    before: before,
    played: before.parseSan(san)!,
    verdict: verdict,
    previous: previous,
    betterUci: betterUci,
    replyUci: replyUci,
    tags: tags,
    winPctDrop: winPctDrop,
    winPctAfter: winPctAfter,
    mateBefore: mateBefore,
  );
}

// A bishop dropped where a pawn takes it: a Blunder the reply cashes in.
final _blunder = _input(
  '4k3/8/7p/8/8/8/8/2B1K3 w - - 0 1',
  'Bg5',
  verdict: Classification.blunder,
  betterUci: ['c1d2'],
  replyUci: ['h6g5'],
  tags: const MoveTags(allowed: LineReading(won: [Role.bishop], pays: true)),
  winPctDrop: 30,
);

// g4 leaves the knight on h4 en prise, but taking it gets mated on h7; the
// engine's reply is the skewer Bb5.
final _poisoned = _input(
  'r4rk1/pp1bnpp1/1q2p1np/3pP3/3P1P1N/P1BQ2P1/1PB4P/R4RK1 w - - 4 18',
  'g4',
  verdict: Classification.blunder,
  betterUci: ['a2a4'],
  replyUci: ['d7b5', 'd3g3', 'b5f1', 'a1f1', 'g6h4', 'g3h4', 'f7f6'],
  tags: const MoveTags(
    allowed: LineReading(
      motifs: {Motif.skewer},
      won: [Role.rook],
      gave: [Role.bishop],
      pays: true,
    ),
  ),
  winPctDrop: 21.5,
);

// Taking back on d5 after exd5: a Best move.
final _recapture = _input(
  'rnbqkbnr/pp1p1ppp/8/2pp4/4P3/8/PPP2PPP/RNBQKBNR w KQkq - 0 4',
  'exd5',
  verdict: Classification.best,
  previous: (to: Square.d5, captured: true),
  replyUci: ['g8f6'],
);

void main() {
  group('frameOrder', () {
    test('a good move is read by what it does', () {
      expect(
        frameOrder(_recapture, detectConcepts(_recapture)).first,
        Frame.does,
      );
    });

    test('a punished slip by what it allows, else by what was better', () {
      expect(
        frameOrder(_blunder, detectConcepts(_blunder)).first,
        Frame.allows,
      );
      final quiet = _input(
        '4k3/8/7p/8/8/8/8/2B1K3 w - - 0 1',
        'Bb2',
        verdict: Classification.mistake,
        betterUci: ['c1d2'],
        replyUci: ['e8d7'],
      );
      expect(frameOrder(quiet, detectConcepts(quiet)).first, Frame.better);
    });
  });

  for (final (name, choose) in [
    ('table', (ConceptInput i) => chooseByTable(i, detectConcepts(i))),
    (
      'ranker',
      (ConceptInput i) => chooseRanked(i, detectConcepts(i), salienceWeights),
    ),
  ]) {
    group(name, () {
      test('names the dropped bishop as allowed', () {
        final pick = choose(_blunder);
        expect(pick.frame, Frame.allows);
        expect(pick.kind, ConceptKind.hangingPiece);
      });

      test('a piece the reply leaves alone is not called hanging', () {
        // g4 takes the pawn's guard off the knight on h4, but …Nxh4?? is
        // met by Qh7#: the engine skewers instead and takes the knight later.
        final pick = choose(_poisoned);
        expect(pick.kind, ConceptKind.skewer);
        expect(pick.frame, Frame.allows);
      });

      test('names a recapture as one', () {
        final pick = choose(_recapture);
        expect(pick.frame, Frame.does);
        expect(pick.kind, ConceptKind.recapture);
      });

      test('only ever picks a detected candidate, or a generic line', () {
        for (final input in [_blunder, _recapture]) {
          final found = detectConcepts(input);
          final pick = choose(input);
          expect(
            pick.kind == ConceptKind.genericQuality ||
                pick.kind == ConceptKind.missedWin ||
                found.any((c) => c.kind == pick.kind && c.frame == pick.frame),
            isTrue,
          );
        }
      });
    });
  }

  test('a Miss names the missed win, with the idea as its detail', () {
    final miss = _input(
      'r3k3/8/8/1N6/8/8/8/4K3 w - - 0 1',
      'Kd2',
      verdict: Classification.miss,
      betterUci: ['b5c7', 'e8d7', 'c7a8'],
      replyUci: ['e8d7'],
      tags: const MoveTags(
        missed: LineReading(motifs: {Motif.fork}, won: [Role.rook], pays: true),
      ),
    );
    final pick = chooseByTable(miss, detectConcepts(miss));
    expect(pick.kind, ConceptKind.missedWin);
    expect(pick.evidence, contains('fork'));
  });

  test('the fitted weights are in use', () {
    expect(salienceWeights, isNotEmpty);
    expect(chooseConcept(_recapture).kind, ConceptKind.recapture);
  });

  group('"for free" is free', () {
    test('not when the answer takes as much back elsewhere', () {
      // 5...Nxd5 takes the queen, but 6.Bxd8 takes Black's straight back.
      final input = _input(
        'r1bqkb1r/pppp1ppp/2n2n2/3Q2B1/4P3/8/PPP2PPP/RN2KBNR b KQkq - 4 5',
        'Be7',
        verdict: Classification.miss,
        betterUci: ['f6d5', 'g5d8', 'd5b4'],
        replyUci: ['g5f6'],
      );
      final found = detectConcepts(input);
      final taking = found.where(
        (c) =>
            (c.kind == ConceptKind.captureFree ||
                c.kind == ConceptKind.winMaterial) &&
            c.frame == Frame.better &&
            c.object == Square.d5,
      );
      expect(taking, isNotEmpty); // the square alone says it wins …
      for (final c in taking) {
        expect(passesLineTests(input, c, found), isFalse); // … not the line
      }
    });

    test('not when the square is taken back for part of it', () {
      // Bxd5 exd5 Qxd5: a knight and a pawn for the bishop, not a free knight.
      final found = detectConcepts(
        _input(
          '2r2rk1/pp1b1ppp/1q2p3/n2nP3/8/1P3B1P/PB3PP1/RN1QR1K1 w - - 1 17',
          'Bxd5',
          replyUci: ['e6d5'],
        ),
      );
      expect(found.where((c) => c.kind == ConceptKind.captureFree), isEmpty);
      expect(
        found.where(
          (c) => c.kind == ConceptKind.winMaterial && c.frame == Frame.does,
        ),
        isNotEmpty,
      );
    });
  });

  group('the engine line', () {
    const fen = '4k3/8/7p/8/8/8/8/2B1K3 w - - 0 1';

    test('touches a piece it moves, takes or attacks', () {
      final start = _fen(fen);
      expect(lineTouches(start, ['c1g5'], Square.h6), isTrue); // attacks
      expect(lineTouches(start, ['c1b2'], Square.h6), isFalse);
      expect(lineTouches(start, ['c1b2', 'h6h5'], Square.h6), isTrue); // moves
    });

    test('takes a piece only if the opponent captures it where it stands', () {
      final after = _fen('4k3/8/7p/6B1/8/8/8/4K3 b - - 1 1');
      expect(lineTakes(after, ['h6g5'], Square.g5), isTrue);
      expect(lineTakes(after, ['e8d7'], Square.g5), isFalse);
    });
  });

  group('companions', () {
    // 1.e4 e5 2.Nf3 d6: Bb5+ develops, checks and clears the way to castle.
    const bb5 =
        'rnbqkbnr/ppp2ppp/3p4/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R w KQkq - 0 3';
    // Ke8 walks into Nc7+, forking king and rook.
    const fork = 'r2k4/8/8/1N6/8/8/8/4K3 b - - 0 1';

    Companions companions(ConceptInput input, [Concept? primary]) {
      final found = detectConcepts(input);
      return companionsFor(
        input,
        primary ?? chooseConcept(input, found),
        found,
      );
    }

    test('a check by the moved piece, and the idea development pairs with', () {
      final input = _input(
        bb5,
        'Bb5+',
        verdict: Classification.good,
        betterUci: ['d2d4'],
        replyUci: ['c7c6'],
      );
      final extra = companions(input);
      expect(extra.withCheck, isTrue);
      expect(
        {chooseConcept(input).kind, extra.also?.kind},
        {ConceptKind.developPiece, ConceptKind.enableCastling},
      );
    });

    test('a discovered check is not "with check"', () {
      final input = _input('4k3/8/8/8/4N3/8/8/4RK2 w - - 0 1', 'Nc5');
      final extra = companions(
        input,
        Concept(
          ConceptKind.activeSquare,
          Frame.does,
          object: Square.c5,
          evidence: 'the knight reaches 8 squares',
        ),
      );
      expect(extra.withCheck, isFalse);
    });

    test('the reply\'s check, only for what the reply itself does', () {
      final input = _input(
        fork,
        'Ke8',
        verdict: Classification.blunder,
        betterUci: ['d8d7'],
        replyUci: ['b5c7', 'e8d7', 'c7a8'],
      );
      final found = detectConcepts(input);
      final forks = found.firstWhere(
        (c) => c.kind == ConceptKind.fork && c.frame == Frame.allows,
      );
      expect(companionsFor(input, forks, found).withCheck, isTrue);
      final read = Concept(
        ConceptKind.winMaterial,
        Frame.allows,
        evidence: 'the line: wins a rook',
      );
      expect(companionsFor(input, read, found), noCompanions);
    });

    test('the better move\'s check', () {
      final input = _input(
        bb5,
        'h3',
        verdict: Classification.mistake,
        betterUci: ['f1b5', 'c7c6'],
        replyUci: ['g8f6'],
      );
      final pick = chooseConcept(input);
      expect(pick.frame, Frame.better);
      expect(companions(input, pick).withCheck, isTrue);
    });

    test('a rook is developed; it does not fight for the centre', () {
      final input = _input('4k3/8/8/8/8/8/8/R3K3 w - - 0 1', 'Rd1');
      final found = detectConcepts(input);
      final develops = found.firstWhere(
        (c) => c.kind == ConceptKind.developPiece && c.frame == Frame.does,
      );
      expect(found.any((c) => c.kind == ConceptKind.centralControl), isTrue);
      expect(companionsFor(input, develops, found).also, isNull);
    });

    test('a line with a sentence of its own takes nothing', () {
      final input = _input(
        bb5,
        'Bb5+',
        verdict: Classification.good,
        replyUci: ['c7c6'],
      );
      final extra = companions(
        input,
        Concept(
          ConceptKind.genericQuality,
          Frame.does,
          evidence: 'the verdict alone',
        ),
      );
      expect(extra.withCheck, isFalse);
      expect(extra.also, isNull);
    });

    test('what the reply allows is never paired', () {
      final input = _input(fork, 'Ke8', replyUci: ['b5c7', 'e8d7', 'c7a8']);
      final develops = Concept(
        ConceptKind.developPiece,
        Frame.allows,
        object: Square.c7,
        evidence: 'the reply: the knight leaves b5',
      );
      final centre = Concept(
        ConceptKind.centralControl,
        Frame.allows,
        object: Square.c7,
        evidence: 'the reply: now controls d5',
      );
      expect(companionsFor(input, develops, [develops, centre]).also, isNull);
    });
  });

  group('nothing is free that the reply wins back', () {
    // Qxd3 takes a knight nothing recaptures on d3, but Nf2+ forks the
    // king and the queen: Rxf2 Bxd3.
    const fen = '8/6k1/6b1/8/4n3/3n4/3Q4/5R1K w - - 0 1';
    bool free(List<String> reply) {
      final input = _input(
        fen,
        'Qxd3',
        verdict: Classification.best,
        replyUci: reply,
      );
      final found = detectConcepts(input);
      return found.any(
        (c) =>
            c.kind == ConceptKind.captureFree &&
            c.frame == Frame.does &&
            passesLineTests(input, c, found),
      );
    }

    test('a fork that takes the queen back', () {
      expect(free(['e4f2', 'f1f2', 'g6d3']), isFalse);
    });

    test('a quiet reply leaves it free', () {
      expect(free(['g7f7']), isTrue);
    });

    test('nor what a sound sacrifice just left', () {
      final before = _fen(fen);
      final input = ConceptInput(
        before: before,
        played: before.parseSan('Qxd3')!,
        verdict: Classification.best,
        replyUci: const ['g7f7'],
        opponentBrilliant: true,
      );
      final found = detectConcepts(input);
      expect(
        found.where(
          (c) =>
              c.kind == ConceptKind.captureFree &&
              passesLineTests(input, c, found),
        ),
        isEmpty,
      );
    });
  });

  test('the better move is not praised for taking what the move took', () {
    // Bxe7 and Nxe7 both take the rook.
    final input = _input(
      '5bk1/4R3/8/3n4/8/8/8/6K1 b - - 0 1',
      'Bxe7',
      verdict: Classification.inaccuracy,
      betterUci: ['d5e7'],
      replyUci: ['g1f2'],
    );
    final found = detectConcepts(input);
    final same = found.where(
      (c) =>
          c.frame == Frame.better &&
          c.object == Square.e7 &&
          {
            ConceptKind.capture,
            ConceptKind.captureFree,
            ConceptKind.winMaterial,
          }.contains(c.kind),
    );
    expect(same, isNotEmpty);
    expect(same.where((c) => passesLineTests(input, c, found)), isEmpty);
  });

  group('an outpost', () {
    const fen = '6k1/8/1n6/8/4P3/2N5/8/6K1 w - - 0 1';
    bool outpost(List<String> reply) {
      final input = _input(
        fen,
        'Nd5',
        verdict: Classification.best,
        replyUci: reply,
      );
      final found = detectConcepts(input);
      return found.any(
        (c) =>
            c.kind == ConceptKind.outpost &&
            c.frame == Frame.does &&
            passesLineTests(input, c, found),
      );
    }

    test('holds where the knight stays', () {
      expect(outpost(['g8f7']), isTrue);
    });

    test('is not one where the reply takes the knight at once', () {
      expect(outpost(['b6d5']), isFalse);
    });
  });

  test('a mistake is read by what it allows or what was better', () {
    final input = _input(
      'rnbqkbnr/pp1p1ppp/8/2pp4/4P3/8/PPP2PPP/RNBQKBNR w KQkq - 0 4',
      'exd5',
      verdict: Classification.mistake,
      previous: (to: Square.d5, captured: true),
      betterUci: ['g1f3'],
      replyUci: ['g8f6'],
      winPctDrop: 12,
    );
    expect(chooseConcept(input).frame, isNot(Frame.does));
  });

  test('an inaccuracy is not praised for taking back', () {
    final input = _input(
      'rnbqkbnr/pp1p1ppp/8/2pp4/4P3/8/PPP2PPP/RNBQKBNR w KQkq - 0 4',
      'exd5',
      verdict: Classification.inaccuracy,
      previous: (to: Square.d5, captured: true),
      betterUci: ['g1f3'],
      replyUci: ['g8f6'],
      winPctDrop: 6,
    );
    expect(chooseConcept(input).frame, isNot(Frame.does));
  });

  group('an offer', () {
    // Rd4 leaves the rook where the pawn on c5 can take it.
    const fen = '4k3/8/8/2p5/8/8/8/3RK3 w - - 0 1';
    Concept pick(Classification verdict, {double chances = 55}) =>
        chooseConcept(
          _input(
            fen,
            'Rd4',
            verdict: verdict,
            replyUci: ['e8e7'],
            winPctAfter: chances,
          ),
        );

    test('is said on the engine\'s own move', () {
      final c = pick(Classification.best);
      expect(c.kind, ConceptKind.sacrifice);
      expect(c.object, Square.d4);
    });

    test('is not said in a lost position', () {
      expect(
        pick(Classification.best, chances: 20).kind,
        isNot(ConceptKind.sacrifice),
      );
    });

    test('is not said on a move the engine did not play', () {
      expect(pick(Classification.good).kind, isNot(ConceptKind.sacrifice));
    });
  });

  test('a mate is said over the piece that escaped to give it', () {
    // The rook on a1 is attacked by the bishop; Ra8 mates.
    final input = _input(
      '6k1/5ppp/8/8/8/2b5/8/R5K1 w - - 0 1',
      'Ra8#',
      verdict: Classification.best,
    );
    expect(chooseConcept(input).kind, ConceptKind.checkmate);
  });

  test('a discovered check is said over the knight escaping to give it', () {
    // Ne1 is attacked by the king; Nd3+ uncovers the queen on d1.
    final input = _input(
      '8/5kpp/1N3p2/Q1p5/P7/6P1/1P3P1P/3qnK2 b - - 4 43',
      'Nd3+',
      verdict: Classification.best,
      replyUci: ['f1g2', 'd1e2', 'h2h3', 'e2f2'],
    );
    expect(chooseConcept(input).kind, ConceptKind.discoveredCheck);
  });

  test('a rook taken and won straight back is a trade, not an offer', () {
    // Rg1+ Rxg1 Kxh7.
    final input = _input(
      '6k1/1pp4R/4r1n1/p5r1/3B1p2/PP2P3/5P2/2K4R b - - 0 30',
      'Rg1+',
      verdict: Classification.best,
      replyUci: ['h1g1', 'g8h7', 'c1d2', 'f4e3', 'f2e3'],
      winPctAfter: 50,
    );
    expect(chooseConcept(input).kind, isNot(ConceptKind.sacrifice));
  });

  test('a slip into a mate is read by the mate', () {
    // Ra7 leaves the back rank to Re1#.
    final before = _fen('4r1k1/5ppp/8/8/8/8/5PPP/R5K1 w - - 0 1');
    final input = ConceptInput(
      before: before,
      played: before.parseSan('Ra7')!,
      verdict: Classification.blunder,
      betterUci: const ['g2g3'],
      replyUci: const ['e8e1'],
      mateAfter: -1,
      winPctDrop: 50,
      tags: const MoveTags(
        allowed: LineReading(motifs: {Motif.mate}, pays: true),
      ),
    );
    final pick = chooseConcept(input);
    expect(pick.kind, ConceptKind.checkmate);
    expect(pick.frame, Frame.allows);
  });

  group('a better move is not praised for what the played move did too', () {
    List<Concept> savers(ConceptInput input) {
      final found = detectConcepts(input);
      return [
        for (final c in found)
          if (c.frame == Frame.better &&
              (c.kind == ConceptKind.escapeAttack ||
                  c.kind == ConceptKind.defendThreat) &&
              passesLineTests(input, c, found))
            c,
      ];
    }

    test('the same piece moved to safety', () {
      // Qe6 and Qh5 both take the queen away from Bd3.
      final input = _input(
        'rnb1k1nr/ppp2pp1/1b4qp/4P3/8/3B1N2/PP3PPP/RNBQ1RK1 b kq - 2 10',
        'Qe6',
        verdict: Classification.inaccuracy,
        betterUci: ['g6h5', 'b1c3', 'b8c6'],
        replyUci: ['b1c3', 'g8e7'],
      );
      expect(savers(input), isEmpty);
    });

    test('the attacker taken', () {
      // exd4 takes the pawn that hit the bishop on c5; Bb6 only moves it.
      final input = _input(
        'rnb1k1nr/ppp2pp1/3p1q1p/2b1p3/2BPP3/2P2N2/PP3PPP/RNBQ1RK1 b kq - 0 6',
        'exd4',
        verdict: Classification.inaccuracy,
        betterUci: ['c5b6', 'a2a4', 'a7a5'],
        replyUci: ['c3d4', 'c5b6'],
      );
      expect(savers(input), isEmpty);
    });
  });

  test('a queen that can be shielded is not called trapped', () {
    // Bg4 hits the queen on d1, which has no square, but Be2 blocks.
    final input = _input(
      'r2qk2r/ppp2ppp/2nbbn2/1B1p2N1/P6P/4P3/1PPP1PP1/RNBQK2R b KQkq - 4 8',
      'Bg4',
      verdict: Classification.good,
      betterUci: ['e8g8'],
      replyUci: ['b5e2', 'g4e2', 'd1e2'],
    );
    expect(
      chooseConcept(input).kind,
      isNot(anyOf(ConceptKind.trappedPiece, ConceptKind.attackTrappedPiece)),
    );
  });

  group('the reason a slip is read by', () {
    bool passes(ConceptInput input, ConceptKind kind, Frame frame) {
      final found = detectConcepts(input);
      return found.any(
        (c) =>
            c.kind == kind &&
            c.frame == frame &&
            passesLineTests(input, c, found),
      );
    }

    test('the better move can be castling, king takes rook as stored', () {
      final position = _fen(
        'r2qk2r/ppp2ppp/4bn2/4N3/1bBnp3/1PN5/PBP2PPP/R2QK2R w KQkq - 2 9',
      );
      expect(lineTouches(position, ['e1h1'], Square.g1), isTrue);
    });

    // Bb4 hits the knight on d6; [answer] is what the engine's line does next.
    ConceptInput attack(List<String> answer) => _input(
      '8/p7/bp1N4/b5PR/k7/4R3/5K2/8 b - - 0 43',
      'b5',
      verdict: Classification.inaccuracy,
      betterUci: ['a5b4', ...answer],
      replyUci: ['g5g6', 'a6c8', 'd6c8'],
    );

    test('the better move attacks a piece that has to move', () {
      expect(
        passes(attack(['d6e4', 'b4e7']), ConceptKind.attackPiece, Frame.better),
        isTrue,
      );
    });

    test('an attack the line ignores is no reason', () {
      expect(
        passes(
          attack(['g5g6', 'a6b7', 'g6g7']),
          ConceptKind.attackPiece,
          Frame.better,
        ),
        isFalse,
      );
    });

    test('a fork whose bishop the line takes is the reason', () {
      final input = _input(
        '1nbq1rk1/r5p1/p2b1p2/2p4Q/8/4BN2/PPP2PPP/2KR3R w - - 3 17',
        'Bxc5',
        verdict: Classification.blunder,
        betterUci: ['h5d5', 'a7f7', 'd5d6', 'd8d6', 'd1d6'],
        replyUci: ['d6f4', 'c1b1', 'a7d7', 'd1d7', 'b8d7'],
      );
      final pick = chooseConcept(input);
      expect(
        (pick.kind, pick.frame, pick.object),
        (ConceptKind.fork, Frame.better, Square.d6),
      );
    });

    test('a bishop given for two pawns is the loss', () {
      final input = _input(
        'rnbq1rk1/4n1pp/p2b1p2/2pp4/8/2NBBN2/PPPQ1PPP/2KR3R w - - 0 13',
        'Bxh7+',
        verdict: Classification.blunder,
        betterUci: ['c3d5', 'e7f5'],
        replyUci: ['g8h7', 'c3d5', 'b8c6', 'd5c3', 'e7f5', 'h1e1'],
      );
      final pick = chooseConcept(input);
      expect(
        (pick.kind, pick.frame, pick.object),
        (ConceptKind.hangingPiece, Frame.allows, Square.h7),
      );
    });

    test('a bishop won back two moves later is not left hanging', () {
      final input = _input(
        '3r3r/ppn3pp/n1k1Bp2/8/4P1P1/P3B2P/P7/R3K2R w KQ - 3 23',
        'Bd5+',
        verdict: Classification.blunder,
        betterUci: ['a1c1', 'c6d6', 'e6c4'],
        replyUci: ['c7d5', 'a1c1', 'c6d7', 'c1d1', 'a6c7', 'e4d5'],
      );
      expect(chooseConcept(input).kind, isNot(ConceptKind.hangingPiece));
    });

    test('a new queen taken at once is not a queen left hanging', () {
      final input = _input(
        '8/8/6Rp/8/P7/3K3b/1PP3pk/8 b - - 1 43',
        'g1=Q',
        verdict: Classification.miss,
        betterUci: ['h3f5', 'd3d2', 'f5g6'],
        replyUci: ['g6g1', 'h2g1', 'd3e3', 'h3d7', 'e3f4', 'd7a4'],
      );
      expect(chooseConcept(input).kind, isNot(ConceptKind.hangingPiece));
    });

    test('material nobody sees taken gives way to a pawn kicking a piece', () {
      // The reply line wins a pawn too late to be shown.
      final input = _input(
        'r5r1/1bqpbk2/p3pn1p/1pp5/3PP2P/1PP2BP1/PB2QP2/R4RK1 w - - 0 18',
        'd5',
        verdict: Classification.inaccuracy,
        betterUci: ['e4e5', 'f6h7', 'd4d5', 'b7d5'],
        replyUci: ['c5c4', 'a1d1', 'a8f8', 'b2c1', 'e7c5'],
        tags: const MoveTags(
          allowed: LineReading(won: [Role.pawn], pays: true, plies: 9),
        ),
        winPctDrop: 7,
      );
      final pick = chooseConcept(input);
      expect((pick.kind, pick.frame), (ConceptKind.pawnKick, Frame.better));
    });

    test('a rook taken for free is said over the skewer behind it', () {
      final input = _input(
        'rnb1k1nr/p2p1ppp/3B4/1pbN1N1P/4P1P1/3P1Q2/PqP5/R4KR1 b kq - 1 18',
        'Bxg1',
        verdict: Classification.miss,
        betterUci: ['b2a1', 'f1e2', 'c5g1', 'd6b8', 'g1c5'],
        replyUci: ['a1e1', 'g1b6', 'd6b4', 'e8d8'],
        tags: const MoveTags(
          missed: LineReading(
            motifs: {Motif.skewer},
            won: [Role.rook, Role.rook],
            gave: [Role.knight],
            pays: true,
          ),
        ),
      );
      final pick = chooseConcept(input);
      expect((pick.kind, pick.object), (ConceptKind.captureFree, Square.a1));
    });

    test('a passed pawn the better move takes is not stopped by it', () {
      final input = _input(
        '4k3/8/8/8/5p2/8/3B4/4K3 w - - 0 1',
        'Kf1',
        verdict: Classification.mistake,
        betterUci: ['d2f4', 'e8e7'],
        replyUci: ['e8e7'],
      );
      const stop = Concept(
        ConceptKind.stopPassedPawn,
        Frame.better,
        object: Square.f4,
        evidence: 'the better move: ',
      );
      expect(passesLineTests(input, stop, const [stop]), isFalse);
    });

    test('a slip is not read by getting out of check', () {
      final input = _input(
        '4k3/8/8/8/8/8/3p4/4K3 w - - 0 1',
        'Kd1',
        verdict: Classification.inaccuracy,
        betterUci: ['e1d2'],
        replyUci: ['e8d7'],
      );
      expect(passes(input, ConceptKind.escapeCheck, Frame.does), isFalse);
    });

    test('leaving a piece attacked is no merit of the better move', () {
      const ignored = Concept(
        ConceptKind.ignoredThreat,
        Frame.better,
        object: Square.a8,
        evidence: 'the better move: ',
      );
      expect(passesLineTests(_blunder, ignored, const [ignored]), isFalse);
    });

    test('a better capture is never read as an attack', () {
      // Bxf3 trades a knight; the pawn on g2 it hits is beside the point.
      final input = _input(
        '4k3/8/8/8/6b1/5N2/6P1/4K3 b - - 0 1',
        'Kd7',
        verdict: Classification.inaccuracy,
        betterUci: ['g4f3', 'g2f3'],
        replyUci: ['f3e5'],
      );
      expect(passes(input, ConceptKind.attackPiece, Frame.better), isFalse);
    });

    test('a missed mate is said over a tactic on the way to it', () {
      final input = _input(
        '4kb1r/pp4p1/4N3/3NK2p/2p5/1P2P1P1/P1q5/5q2 b - - 9 30',
        'Qf6+',
        verdict: Classification.inaccuracy,
        betterUci: ['f1f5', 'e5d4', 'f5e4'],
        replyUci: ['d5f6', 'g7f6', 'e5f6'],
        tags: const MoveTags(
          missed: LineReading(motifs: {Motif.mate}, pays: true),
        ),
        mateBefore: 2,
      );
      final pick = chooseConcept(input);
      expect((pick.kind, pick.frame), (ConceptKind.checkmate, Frame.better));
    });

    test('a rook left hanging is said over anything quieter', () {
      final input = _input(
        'r1b1kbr1/pp1p1p1Q/2p5/q4p2/3P4/P1P5/1P3PPP/R3KBNR b KQq - 2 14',
        'Bg7',
        verdict: Classification.blunder,
        betterUci: ['g8g6', 'e1a1', 'd7d6'],
        replyUci: ['h7g8', 'g7f8', 'f1d3'],
        tags: const MoveTags(
          allowed: LineReading(
            motifs: {Motif.hangingPiece},
            won: [Role.rook],
            hung: Role.rook,
            pays: true,
          ),
        ),
        winPctDrop: 40,
      );
      final pick = chooseConcept(input);
      expect(pick.frame, Frame.allows);
      expect(pick.object, Square.g8);
    });

    group('material with no one piece to name', () {
      // Qh3 wins the rook on d8 for the bishop.
      ConceptInput exchange(List<String> better) => _input(
        '2nr1r1k/1p1b2p1/p3p1q1/P1p1p1Bp/2P3QP/1B3P2/2P3P1/3R1RK1 w - - 0 29',
        'Qe4',
        verdict: Classification.blunder,
        betterUci: better,
        replyUci: ['g6e4', 'f3e4', 'f8f1', 'g1f1'],
        tags: const MoveTags(
          missed: LineReading(
            won: [Role.rook],
            gave: [Role.bishop],
            pays: true,
          ),
        ),
        winPctDrop: 23,
      );

      test('is said over a point about the position', () {
        final pick = chooseConcept(exchange(['g4h3', 'c8a7', 'g5d8', 'f8d8']));
        expect(
          (pick.kind, pick.frame),
          (ConceptKind.winMaterial, Frame.better),
        );
      });

      test('gives way when the line shows nothing taken', () {
        final pick = chooseConcept(exchange(['g4h3', 'c8a7']));
        expect(pick.kind, isNot(ConceptKind.winMaterial));
      });
    });

    test('a piece taken and won back is no sacrifice', () {
      // Ne4, answered by Bxe4 dxe4: a trade.
      final trade = _input(
        '4k3/8/5n2/3p4/8/3B4/8/4K3 b - - 0 1',
        'Kd7',
        verdict: Classification.inaccuracy,
        betterUci: ['f6e4', 'd3e4', 'd5e4'],
        replyUci: ['e1d2'],
      );
      const offer = Concept(
        ConceptKind.sacrifice,
        Frame.better,
        object: Square.e4,
        evidence: 'the better move: ',
      );
      expect(passesLineTests(trade, offer, const [offer]), isFalse);
    });

    test('getting out of check is no merit of the better move', () {
      // The played move got out of it too.
      final input = _input(
        '4k3/8/8/8/8/8/3p4/4K3 w - - 0 1',
        'Kd1',
        verdict: Classification.inaccuracy,
        betterUci: ['e1d2'],
        replyUci: ['e8d7'],
      );
      expect(passes(input, ConceptKind.escapeCheck, Frame.better), isFalse);
    });

    test('the better rook move is praised only for a file it reaches', () {
      ConceptInput rook(String fen, String better) => _input(
        fen,
        'Kf1',
        verdict: Classification.inaccuracy,
        betterUci: [better, 'g8f8'],
        replyUci: ['g8f8'],
      );
      const up = '6k1/5ppp/2R5/8/8/8/5PPP/6K1 w - - 0 1';
      const across = '6k1/5ppp/R7/8/8/8/5PPP/6K1 w - - 0 1';
      expect(
        passes(rook(up, 'c6c7'), ConceptKind.rookOpenFile, Frame.better),
        isFalse,
      );
      expect(
        passes(rook(across, 'a6c6'), ConceptKind.rookOpenFile, Frame.better),
        isTrue,
      );
    });

    test('a pawn alone is no chain to strike at', () {
      ConceptInput strike(String fen) => _input(
        fen,
        'Kf1',
        verdict: Classification.inaccuracy,
        betterUci: ['c2c4', 'd5c4'],
        replyUci: ['g8f8'],
      );
      const alone = '6k1/5ppp/8/3p4/8/8/2P2PPP/6K1 w - - 0 1';
      const chain = '6k1/5ppp/4p3/3p4/8/8/2P2PPP/6K1 w - - 0 1';
      expect(
        passes(strike(alone), ConceptKind.pawnChainAttack, Frame.better),
        isFalse,
      );
      expect(
        passes(strike(chain), ConceptKind.pawnChainAttack, Frame.better),
        isTrue,
      );
    });

    test('the better king move comes nearer the center to be active', () {
      ConceptInput king(String played, String better) => _input(
        '8/6k1/8/8/8/6K1/7P/8 w - - 0 1',
        played,
        verdict: Classification.inaccuracy,
        betterUci: [better, 'g7f6'],
        replyUci: ['g7f6'],
      );
      bool active(ConceptInput input) =>
          passes(input, ConceptKind.kingActivity, Frame.better);
      expect(active(king('h4', 'g3f4')), isTrue);
      expect(active(king('h4', 'g3h3')), isFalse);
      expect(active(king('Kf4', 'g3g4')), isFalse);
    });

    test('a slip with no engine line does not fail', () {
      final input = _input(
        '4k3/8/8/8/1p6/2N5/8/4K3 w - - 0 1',
        'Ne4',
        verdict: Classification.inaccuracy,
      );
      expect(() => chooseConcept(input), returnsNormally);
    });

    group('what a refit of the weights must not lose', () {
      List<String> uci(String fen, List<String> sans) {
        var position = _fen(fen);
        final moves = <String>[];
        for (final san in sans) {
          final move = position.parseSan(san)!;
          moves.add(move.uci);
          position = position.play(move);
        }
        return moves;
      }

      Concept pickOf(
        String fen,
        String san,
        Classification verdict,
        List<String> reply,
      ) {
        final line = uci(fen, [san, ...reply]);
        return chooseConcept(
          _input(
            fen,
            san,
            verdict: verdict,
            betterUci: line,
            replyUci: line.sublist(1),
          ),
        );
      }

      test('castling is castling, not the knight it defends', () {
        final pick = pickOf(
          'r1bqk2r/pp2b1np/4p1p1/2ppB3/6P1/2PBP3/PP3P1P/RN1QK2R b KQkq - 0 13',
          'O-O',
          Classification.best,
          ['Nd2', 'Bd6', 'Bxd6', 'Qxd6'],
        );
        expect(pick.kind, ConceptKind.castle);
      });

      test('a queen pinned to its king is said over what is defended', () {
        final pick = pickOf(
          'rnbq1rk1/pppp2pp/5n2/2b1QP2/P7/2N5/1PPP1PPP/R1B1KBNR b KQ - 0 6',
          'Re8',
          Classification.best,
          ['d4', 'Bxd4', 'Qe2', 'Bxc3+', 'bxc3', 'Rxe2+'],
        );
        expect((pick.kind, pick.object), (ConceptKind.pin, Square.e5));
      });

      test('a queen left to be taken is said over a trade offered', () {
        final pick = pickOf(
          'r3r1k1/pp3pbp/1qp3p1/2B5/2BP2b1/Q1n2N2/P4PPP/3R1K1R b - - 3 17',
          'Be6',
          Classification.great,
          ['Qxc3', 'Qxc5', 'dxc5', 'Bxc3', 'Bxe6', 'Rxe6'],
        );
        expect(
          (pick.kind, pick.object),
          (ConceptKind.ignoredThreat, Square.b6),
        );
      });

      test('a queen won is said over the mate threatened next', () {
        final pick = pickOf(
          '3r4/p3p3/2p2qR1/2Ppk3/3r4/7Q/P4PP1/6K1 w - - 5 37',
          'Rxf6',
          Classification.best,
          ['Kxf6', 'Qh6+', 'Kf7', 'Qh5+', 'Kf6'],
        );
        expect((pick.kind, pick.object), (ConceptKind.winMaterial, Square.f6));
      });

      test('a Brilliant names its sacrifice, not a tactic beside it', () {
        final pick = pickOf(
          '1r2r1k1/1b1n1p1p/1p1b1np1/p1p1qP2/P2p2P1/1P1PPB2/1BN2R1P/R1NQ2K1 '
              'b - - 2 20',
          'dxe3',
          Classification.brilliant,
          ['Bxe5', 'exf2+', 'Kg2', 'Bxf3+', 'Qxf3', 'Nxe5'],
        );
        expect(pick.kind, ConceptKind.sacrifice);
      });

      test('praise for a king move names the opposition', () {
        const fen = '8/pp2kpp1/3p3p/8/4P3/P7/1PP2KPP/8 w - - 1 24';
        final line = uci(fen, ['Ke3', 'Ke6']);
        final input = _input(
          fen,
          'Ke3',
          verdict: Classification.best,
          betterUci: line,
          replyUci: line.sublist(1),
        );
        final also = companionsFor(
          input,
          const Concept(ConceptKind.genericQuality, Frame.does, evidence: ''),
          detectConcepts(input),
        ).also;
        expect(also?.kind, ConceptKind.opposition);
      });
    });

    group('a slip is said by the plainest reason', () {
      Concept pickOf(
        String fen,
        String san,
        Classification verdict, {
        required String better,
        required String reply,
        LineReading allowed = LineReading.none,
        LineReading missed = LineReading.none,
      }) => chooseConcept(
        _input(
          fen,
          san,
          verdict: verdict,
          betterUci: better.split(' '),
          replyUci: reply.split(' '),
          tags: MoveTags(allowed: allowed, missed: missed),
          winPctDrop: 25,
        ),
      );

      test('a rook lost, not the pawn that falls on the way', () {
        final pick = pickOf(
          '5k2/5p1p/2b2Pp1/p1p3P1/P6P/7r/3K4/3R4 w - - 4 33',
          'Kc2',
          Classification.mistake,
          better: 'd1c1 h3h4 c1c5',
          reply: 'c6a4 c2d2 a4d1 d2d1',
          allowed: const LineReading(
            motifs: {Motif.skewer},
            won: [Role.rook, Role.pawn],
            gave: [Role.bishop],
            pays: true,
          ),
        );
        expect(
          (pick.frame, pick.kind, pick.object),
          (Frame.allows, ConceptKind.skewer, Square.d1),
        );
      });

      test('a Miss says what the chance won, where the line shows it', () {
        final pick = pickOf(
          '6k1/3q1pp1/7p/p1rr4/8/3RP1P1/3R1PP1/3Q2K1 w - - 1 36',
          'e4',
          Classification.miss,
          better: 'd3d5 c5d5 d2d5 d7d5 d1d5',
          reply: 'd5d3 d2d3 d7c6',
          missed: const LineReading(won: [Role.rook], pays: true),
        );
        expect(
          (pick.frame, pick.kind),
          (Frame.better, ConceptKind.winMaterial),
        );
      });

      test('a mate the better move would have threatened', () {
        final pick = pickOf(
          '1k1r4/pp3ppp/2r2q2/P7/1Q6/8/5PPP/R4RK1 w - - 2 25',
          'Rfd1',
          Classification.miss,
          better: 'f1b1 c6c7 a5a6 b7b6',
          reply: 'c6d6 d1b1 d8d7',
        );
        expect((pick.frame, pick.kind), (Frame.better, ConceptKind.mateThreat));
      });

      test('a block, where the king moved out of the check instead', () {
        final pick = pickOf(
          'r5k1/2R2pp1/1Qp4p/p3q3/8/1P1P3P/2P2PPK/8 w - - 6 32',
          'Kh1',
          Classification.mistake,
          better: 'g2g3 e5f5 b6e3',
          reply: 'a8f8 b6c6 e5e1',
        );
        expect(
          (pick.frame, pick.kind),
          (Frame.better, ConceptKind.escapeCheck),
        );
      });

      test('no fork by a piece that is simply taken', () {
        // Bxc6 is answered by Bxc6, and neither target falls after it.
        final pick = pickOf(
          'r2qkb1r/3bn2p/p1n3p1/2pp1pB1/B7/2PP1N2/P1P2PPP/R3QRK1 w kq - 3 14',
          'd4',
          Classification.blunder,
          better: 'a4c6 d7c6 e1e6 d8c8 e6f6',
          reply: 'f8g7 a4c6 d7c6 e1e6',
          missed: const LineReading(
            won: [Role.rook, Role.pawn],
            gave: [Role.bishop],
            pays: true,
          ),
        );
        expect(pick.kind, isNot(ConceptKind.fork));
      });
    });

    test('slips have weights of their own', () {
      expect(slipWeights, isNotEmpty);
      expect(weightsFor(_blunder), same(slipWeights));
      expect(weightsFor(_recapture), same(salienceWeights));
      expect(salienceWeights.keys.where((k) => k.startsWith('slip:')), isEmpty);
    });
  });
}
