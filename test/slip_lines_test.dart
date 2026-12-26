import 'package:chess_mortem/model/classification.dart';
import 'package:chess_mortem/model/coach_line.dart';
import 'package:chess_mortem/model/concepts/concept.dart';
import 'package:chess_mortem/model/concepts/detect_concepts.dart';
import 'package:chess_mortem/model/concepts/salience.dart';
import 'package:chess_mortem/model/concepts/slip_claims.dart';
import 'package:chess_mortem/model/concepts/slip_lines.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter_test/flutter_test.dart';

/// A slip, with its engine lines written as moves in a row.
ConceptInput _slip(
  String fen,
  String san, {
  required String better,
  required String reply,
  Classification verdict = Classification.mistake,
  bool drawBefore = false,
  double drop = 12,
}) {
  final before = Chess.fromSetup(Setup.parseFen(fen));
  return ConceptInput(
    before: before,
    played: before.parseSan(san)!,
    verdict: verdict,
    betterUci: better.split(' '),
    replyUci: reply.split(' '),
    drawBefore: drawBefore,
    winPctDrop: drop,
  );
}

/// What the two lines show of [kind], or null.
Concept? _seen(ConceptInput input, ConceptKind kind) =>
    slipLineConcepts(input).where((c) => c.kind == kind).firstOrNull;

/// The candidates of [kind] in [frame] that a line may be built on.
List<Concept> _usable(ConceptInput input, ConceptKind kind, Frame frame) {
  final found = detectConcepts(input);
  return [
    for (final c in found)
      if (c.kind == kind &&
          c.frame == frame &&
          passesLineTests(input, c, found))
        c,
  ];
}

void main() {
  group('a pawn that falls in the line', () {
    test('is named when it stays lost and the better move keeps it', () {
      // The queen gives a check first and takes the pawn next.
      final input = _slip(
        '3qk3/p6p/8/8/8/8/7P/3QK3 b - - 0 1',
        'h6',
        better: 'd8d1 e1d1 e8d7 d1d2 d7d6 d2d3',
        reply: 'd1a4 e8e7 a4a7 e7e6 a7a6 e6e7 a6b5 e7f8',
      );
      final pawn = _seen(input, ConceptKind.winMaterial);
      expect(pawn?.frame, Frame.allows);
      expect(pawn?.object, Square.a7);
      expect(
        coachSentence(pawn!, input),
        'This lets White win the pawn on a7.',
      );
    });

    test('is not when a pawn comes back for it', () {
      final input = _slip(
        '3qk3/p6p/8/8/8/8/7P/3QK3 b - - 0 1',
        'h6',
        better: 'd8d1 e1d1 e8d7 d1d2 d7d6 d2d3',
        reply: 'd1a4 e8f8 a4a7 d8h4 e1d1 h4h2 a7a6 f8g7',
      );
      expect(_seen(input, ConceptKind.winMaterial), isNull);
    });

    test('is not when the better move loses it too', () {
      final input = _slip(
        '3qk3/p6p/8/8/8/8/7P/3QK3 b - - 0 1',
        'h6',
        better: 'e8e7 d1a4 d8d6 a4a7 e7f8 a7a8 f8g7 a8b7',
        reply: 'd1a4 e8e7 a4a7 e7e6 a7a6 e6e7 a6b5 e7f8',
      );
      expect(_seen(input, ConceptKind.winMaterial), isNull);
    });

    test('nothing is read from a line that cannot be replayed', () {
      final input = _slip(
        '3qk3/p6p/8/8/8/8/7P/3QK3 b - - 0 1',
        'h6',
        better: 'd8d1 e1d1 e8d7 d1d2 d7d6 d2d3',
        reply: 'd1a4 e8f3 a4a7 e7e6',
      );
      expect(slipLineConcepts(input), isEmpty);
    });
  });

  group('a passed pawn that runs', () {
    const fen = '8/3k4/8/P7/8/8/6K1/1r6 b - - 0 1';

    test('is named by where the line takes it', () {
      final input = _slip(
        fen,
        'Ke6',
        better: 'b1a1 g2f3 a1a5 f3e4',
        reply: 'a5a6 b1a1 a6a7 e6d6 g2f3 d6c7',
      );
      final runner = _seen(input, ConceptKind.passedPawn);
      expect(runner?.object, Square.a7);
      expect(
        coachSentence(runner!, input),
        'This lets White push the passed pawn to a7.',
      );
    });

    test('is no news when it runs after the better move too', () {
      final input = _slip(
        fen,
        'Ke6',
        better: 'd7c7 a5a6 b1a1 a6a7 c7b7 g2f3',
        reply: 'a5a6 b1a1 a6a7 e6d6 g2f3 d6c7',
      );
      expect(_seen(input, ConceptKind.passedPawn), isNull);
    });

    test('is not named when the line takes it', () {
      final input = _slip(
        fen,
        'Ke6',
        better: 'b1a1 g2f3 a1a5 f3e4',
        reply: 'a5a6 b1a1 a6a7 a1a7 g2f3 a7a3',
      );
      expect(_seen(input, ConceptKind.passedPawn), isNull);
    });
  });

  group('trading while ahead', () {
    // White is a rook up.
    const fen = '3qk3/6pp/8/8/8/8/6PP/R2QK3 w - - 0 1';

    test('names the pair that comes off', () {
      final input = _slip(
        fen,
        'h3',
        better: 'd1d8 e8d8 e1e2 d8e7 a1a7 e7f6',
        reply: 'd8e7 e1f2 e7f6 f2g1 f6b2 a1a8',
      );
      final trade = _seen(input, ConceptKind.tradeWhenAhead);
      expect(
        coachSentence(trade!, input),
        'Better was Qxd8+, trading queens while ahead.',
      );
    });

    test('is nothing the played move brings about too', () {
      final input = _slip(
        fen,
        'h3',
        better: 'd1d8 e8d8 e1e2 d8e7 a1a7 e7f6',
        reply: 'd8d1 a1d1 e8e7 e1e2 e7e6 d1d3',
      );
      expect(_seen(input, ConceptKind.tradeWhenAhead), isNull);
    });
  });

  group('a defender that shields a rook', () {
    test('does not really defend', () {
      // The knight takes back on c4, and the rook behind it falls.
      final input = _slip(
        '3r2k1/8/8/4n3/2P5/8/3N2PP/3R2K1 w - - 0 1',
        'h3',
        better: 'd2b3 g8f8 d1d8 f8e7',
        reply: 'e5c4 d2c4 d8d1 g1h2 g8f8 g2g3',
      );
      final pinned = _seen(input, ConceptKind.exploitPin);
      expect(pinned?.object, Square.c4);
      expect(
        coachSentence(pinned!, input),
        'This lets Black take the pawn on c4, whose defender is pinned.',
      );
    });

    test('is not what a pawn that takes back is', () {
      final input = _slip(
        '3r2k1/8/8/4n3/2P5/1P6/6PP/4R1K1 w - - 0 1',
        'h3',
        better: 'e1e5 g8f8 g1f2 f8f7',
        reply: 'e5c4 b3c4 d8d2 e1e4 g8f8 g2g3',
      );
      expect(_seen(input, ConceptKind.exploitPin), isNull);
    });
  });

  group('a check that costs castling', () {
    const fen = 'r1bqk2r/ppp2ppp/8/8/8/8/PPP2PPP/R1BQK2R b KQkq - 0 1';

    test('is said when the king has to step away', () {
      final input = _slip(
        fen,
        'b6',
        better: 'd8d1 e1d1 c8e6 c1e3 e8g8 h1e1',
        reply: 'd1f3 h7h6 f3e4 e8f8 e4a8 g7g6',
      );
      final king = _seen(input, ConceptKind.kingExposed);
      expect(
        coachSentence(king!, input),
        'This lets White give a check that costs Black the right to castle.',
      );
    });

    test('is not when the better move walks the king too', () {
      final input = _slip(
        fen,
        'b6',
        better: 'd8d1 e1d1 e8e7 c1e3 c8e6 h1e1',
        reply: 'd1f3 h7h6 f3e4 e8f8 e4a8 g7g6',
      );
      expect(_seen(input, ConceptKind.kingExposed), isNull);
    });
  });

  test('two checks that bring the position back are a perpetual', () {
    List<Concept> missed(String better) => _usable(
      _slip(
        '6k1/6p1/8/7Q/8/8/1q3PPK/8 w - - 0 1',
        'Kh3',
        better: better,
        reply: 'b2f2 h5e8 g8h7 e8h5',
        drawBefore: true,
      ),
      ConceptKind.perpetualCheck,
      Frame.better,
    );
    expect(missed('h5e8 g8h7 e8h5 h7g8'), isNotEmpty);
    expect(missed('h5e8 g8h7 e8e4 h7g8'), isEmpty);
  });

  group('a bishop pinned to a rook by a rook', () {
    List<Concept> pins(String fen) => _usable(
      _slip(fen, 'h3', better: 'd1d8 g7f6 h2h3 f6e7', reply: 'c8e6 g1h2 a8a2'),
      ConceptKind.pin,
      Frame.better,
    );

    test('is a pin when nothing guards the rook', () {
      final found = pins('r1b5/5pkp/6p1/8/8/8/P4PPP/3R2K1 w - - 0 1');
      expect(found.map((c) => c.object), contains(Square.c8));
    });

    test('is none when the rook is guarded', () {
      final found = pins('r1b5/2n2pkp/6p1/8/8/8/P4PPP/3R2K1 w - - 0 1');
      expect(found, isEmpty);
    });
  });

  test('a passed pawn about to queen can be taken', () {
    final input = _slip(
      '6k1/8/8/8/8/7P/1pK5/8 w - - 0 1',
      'h4',
      better: 'c2b2 g8g7 b2c3 g7g6',
      reply: 'b2b1q c2b1 g8g7 b1c2',
    );
    // The pawn queens here only to be taken, so it is the sentence that counts.
    const stop = Concept(
      ConceptKind.stopPassedPawn,
      Frame.better,
      object: Square.b2,
      evidence: '',
    );
    expect(
      coachSentence(stop, input),
      'Better was Kxb2, taking the passed pawn on b2.',
    );
  });

  group('gaining time', () {
    const fen = 'r1b1kb1r/ppp2ppp/2n5/8/8/8/PPP1BPPP/RNBQK2R w KQkq - 0 1';

    test('is what the reply does to a queen that must move', () {
      final input = _slip(
        fen,
        'Qd3',
        better: 'e1g1 f8d6 b1c3 e8g8',
        reply: 'c6b4 d3b3 c8e6 b3a4',
      );
      final tempo = _usable(input, ConceptKind.gainTempo, Frame.allows);
      expect(tempo.map((c) => c.object), [Square.d3]);
      expect(
        coachSentence(tempo.single, input),
        'This lets Black gain time by attacking the queen on d3.',
      );
    });

    test('is not when the attacked piece stays', () {
      final input = _slip(
        fen,
        'Qd3',
        better: 'e1g1 f8d6 b1c3 e8g8',
        reply: 'c6b4 e1g1 b4d3 e2d3',
      );
      expect(_usable(input, ConceptKind.gainTempo, Frame.allows), isEmpty);
    });

    test('is no news about a good move', () {
      final input = _slip(
        fen,
        'Qd3',
        better: 'e1g1 f8d6 b1c3 e8g8',
        reply: 'c6b4 d3b3 c8e6 b3a4',
        verdict: Classification.good,
      );
      expect(_usable(input, ConceptKind.gainTempo, Frame.allows), isEmpty);
    });
  });

  test('a quiet reply that comes after the better move too is no reason', () {
    // …d5 kicks the bishop on c4 whichever pawn White moves.
    const fen =
        'rnbqkbnr/ppp2ppp/3pp3/8/2B1P3/8/PPPP1PPP/RNBQK1NR w KQkq - 0 1';
    ConceptInput after(String better) =>
        _slip(fen, 'h3', better: better, reply: 'd6d5 e4d5 e6d5 c4b5');
    expect(
      _usable(after('a2a3 d6d5 e4d5 e6d5'), ConceptKind.pawnKick, Frame.allows),
      isEmpty,
    );
    expect(
      _usable(after('c4b3 d6d5 e4d5 e6d5'), ConceptKind.pawnKick, Frame.allows),
      isNotEmpty,
      reason: 'the better move takes the bishop out of reach',
    );
  });

  group('a pawn that attacks a rook', () {
    // …d2 attacks the rook on e1; a knight on f3 may guard the square.
    List<Concept> kicks(String knight, String better) => _usable(
      _slip(
        '6k1/5ppp/8/8/8/3p$knight/5PPP/4R1K1 b - - 0 1',
        'h6',
        better: better,
        reply: 'e1d1 g8f8 d1d3 f8e7',
      ),
      ConceptKind.pawnKick,
      Frame.better,
    );

    test('kicks it when the rook has to go', () {
      expect(kicks('4', 'd3d2 e1d1 g8f8 g1f1 f8e7 f1e2'), isNotEmpty);
    });

    test('does not when the pawn is just taken', () {
      expect(kicks('1N2', 'd3d2 f3d2 g8f8 g1f1'), isEmpty);
    });

    test('nor when the rook moves first and the pawn falls later', () {
      expect(kicks('1N2', 'd3d2 e1d1 g8f8 d1d2 f8e7 g1f1'), isEmpty);
    });
  });

  test('a trapped queen that takes a pawn and falls was still trapped', () {
    final input = _slip(
      '6k1/5ppp/8/8/8/8/qP3PPP/1NB3K1 w - - 0 1',
      'h3',
      better: 'b1c3 a2b2 c1b2 g8f8 c3e4 f8e7',
      reply: 'a2b1 g1h2 b1c1 h2g3',
    );
    Concept attack(ConceptKind kind) =>
        Concept(kind, Frame.better, object: Square.a2, evidence: '');
    expect(
      slipTacticCashesIn(input, attack(ConceptKind.attackTrappedPiece)),
      isTrue,
    );
    expect(slipTacticCashesIn(input, attack(ConceptKind.fork)), isFalse);
  });

  test('a knight taken after a check is lost', () {
    final input = _slip(
      '3q2k1/5ppp/8/8/N7/8/5PPP/6K1 w - - 0 1',
      'h3',
      better: 'a4c3 d8d2 g2g3 d2c3',
      reply: 'd8d1 g1h2 d1a4 h2g3 g7g6 g3h2',
    );
    const knight = Concept(
      ConceptKind.hangingPiece,
      Frame.allows,
      object: Square.a4,
      evidence: '',
    );
    expect(slipLossCashesIn(input, knight), isTrue);
  });

  test('a queen traded for a queen is not left hanging', () {
    final input = _slip(
      '3qk3/8/8/3Q4/8/2N5/8/4K3 w - - 0 1',
      'Nb5',
      better: 'd5d8 e8d8 e1e2 d8e7',
      reply: 'd8d5 b5c7 e8d7 c7d5 d7d6 e1d2',
    );
    const queen = Concept(
      ConceptKind.hangingPiece,
      Frame.allows,
      object: Square.d5,
      evidence: '',
    );
    expect(slipLossCashesIn(input, queen), isFalse);
  });
}
