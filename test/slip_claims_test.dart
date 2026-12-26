import 'package:chess_mortem/model/classification.dart';
import 'package:chess_mortem/model/coach_line.dart';
import 'package:chess_mortem/model/concepts/board_concepts.dart';
import 'package:chess_mortem/model/concepts/concept.dart';
import 'package:chess_mortem/model/concepts/detect_concepts.dart';
import 'package:chess_mortem/model/concepts/salience.dart';
import 'package:chess_mortem/model/concepts/slip_claims.dart';
import 'package:chess_mortem/model/move_tags.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter_test/flutter_test.dart';

Position _fen(String fen) => Chess.fromSetup(Setup.parseFen(fen));

/// A slip, with its engine lines written as moves in a row.
ConceptInput _slip(
  String fen,
  String san, {
  String better = '',
  String reply = '',
  PreviousMove? previous,
  Classification verdict = Classification.mistake,
}) {
  List<String> moves(String line) => line.isEmpty ? const [] : line.split(' ');
  final before = _fen(fen);
  return ConceptInput(
    before: before,
    played: before.parseSan(san)!,
    verdict: verdict,
    previous: previous,
    betterUci: moves(better),
    replyUci: moves(reply),
  );
}

Concept _better(
  ConceptKind kind,
  Square object, {
  Roles? roles,
  String evidence = '',
}) => Concept(
  kind,
  Frame.better,
  object: object,
  evidence: evidence,
  roles: roles,
);

Concept _allows(ConceptKind kind, Square object) =>
    Concept(kind, Frame.allows, object: object, evidence: '');

void main() {
  group('material', () {
    const fen = '4k3/8/2n5/4p3/8/5N2/7P/4K3 w - - 0 1';
    final pawn = _better(ConceptKind.captureFree, Square.e5);

    test('a pawn the line keeps is won', () {
      final input = _slip(fen, 'h3', better: 'f3e5 e8e7 e5d3');
      expect(slipClaimHolds(input, pawn), isTrue);
    });

    test('a pawn whose taker is taken is not', () {
      final input = _slip(fen, 'h3', better: 'f3e5 c6e5 h2h3');
      expect(slipClaimHolds(input, pawn), isFalse);
    });

    test('a defended rook traded off was not hanging', () {
      final rook = _allows(ConceptKind.hangingPiece, Square.d5);
      final traded = _slip(
        '4k3/7p/4p3/3r4/8/8/8/3RK3 b - - 0 1',
        'h6',
        reply: 'd1d5 e6d5',
      );
      final lost = _slip(
        '4k3/7p/8/3r4/8/8/8/3RK3 b - - 0 1',
        'h6',
        reply: 'd1d5 e8e7',
      );
      expect(slipClaimHolds(traded, rook), isFalse);
      expect(slipClaimHolds(lost, rook), isTrue);
    });

    test('a capture nobody takes back is won, though it looks even', () {
      final before = _fen('4k3/8/3p4/4n3/8/5N2/7P/4K3 w - - 0 1');
      List<String> line(String moves) => moves.split(' ');
      expect(
        takesUnanswered(before, line('f3e5 e8e7 e5f3 e7e6 h2h3 e6f5')),
        isTrue,
      );
      expect(
        takesUnanswered(before, line('f3e5 d6e5 e1d2 e8e7 h2h3 e7e6')),
        isFalse,
      );
    });

    test('a pawn taken while the rooks come off is won', () {
      // Rxf2, Rxd8 Bxd8: the rooks are traded and the pawn is gone.
      const fen = '3r1r2/4b1k1/8/8/8/8/5P2/1K1R4 b - - 0 1';
      final input = _slip(fen, 'Kg8', better: 'f8f2 d1d8 e7d8');
      final found = detectConcepts(input);
      expect(
        found.any(
          (c) =>
              c.frame == Frame.better &&
              c.kind == ConceptKind.captureFree &&
              c.object == Square.f2 &&
              passesLineTests(input, c, found),
        ),
        isTrue,
      );
    });
  });

  group('a pin', () {
    Concept pin(Role front, Square by) => _better(
      ConceptKind.pin,
      Square.c6,
      roles: Roles(
        by: (role: Role.bishop, square: by),
        targets: [(role: front, square: Square.c6)],
        behind: (role: Role.king, square: Square.e8),
      ),
    );

    test('binds a queen that can take the bishop only at a loss', () {
      final input = _slip(
        '4k3/8/2q5/8/P7/8/4B3/4K3 w - - 0 1',
        'Kf1',
        better: 'e2b5 e8e7',
      );
      expect(slipClaimHolds(input, pin(Role.queen, Square.b5)), isTrue);
    });

    test('does not bind a queen that takes it for nothing', () {
      final input = _slip(
        '4k3/8/2q5/8/8/8/4B3/4K3 w - - 0 1',
        'Kf1',
        better: 'e2b5 c6b5',
      );
      expect(slipClaimHolds(input, pin(Role.queen, Square.b5)), isFalse);
    });

    test('is news only where it is new', () {
      final fresh = _slip(
        '4k3/8/2n5/8/8/8/4B3/4K3 w - - 0 1',
        'Kf1',
        better: 'e2b5 e8e7',
      );
      final standing = _slip(
        '4k3/8/2n5/1B6/8/8/8/4K3 w - - 0 1',
        'Kf1',
        better: 'b5a4 e8e7',
      );
      expect(slipClaimHolds(fresh, pin(Role.knight, Square.b5)), isTrue);
      expect(slipClaimHolds(standing, pin(Role.knight, Square.a4)), isFalse);
    });
  });

  group('a tactic', () {
    const fen = 'r3k3/8/8/1N6/8/8/7P/4K3 w - - 0 1';
    final fork = _better(
      ConceptKind.fork,
      Square.a8,
      roles: const Roles(
        by: (role: Role.knight, square: Square.c7),
        targets: [
          (role: Role.king, square: Square.e8),
          (role: Role.rook, square: Square.a8),
        ],
      ),
    );

    test('counts in a decided game once its piece is taken', () {
      final taken = _slip(fen, 'h3', better: 'b5c7 e8d7 c7a8 d7c8');
      final left = _slip(fen, 'h3', better: 'b5c7 e8d7 c7d5 d7c6');
      expect(slipTacticCashesIn(taken, fork), isTrue);
      expect(slipTacticCashesIn(left, fork), isFalse);
    });

    test('is not told of the piece that took the better move\'s own', () {
      // Ne5 is taken there: a later tactic on e5 is about that taker.
      final input = _slip(
        '4k3/8/3b4/8/8/5N2/7P/4K3 w - - 0 1',
        'h3',
        better: 'f3e5 d6e5 h2h3',
      );
      final later = _better(
        ConceptKind.fork,
        Square.e5,
        evidence: 'later in the line: a fork',
      );
      expect(slipClaimHolds(input, later), isFalse);
    });
  });

  test('only a minor piece is put on a passive square', () {
    final knight = _slip('4k3/8/8/4n3/8/8/8/4K3 b - - 0 1', 'Ng6');
    final rook = _slip('4k3/8/8/r7/8/8/8/4K3 b - - 0 1', 'Ra6');
    expect(
      slipClaimHolds(knight, _allows(ConceptKind.passivePiece, Square.g6)),
      isTrue,
    );
    expect(
      slipClaimHolds(rook, _allows(ConceptKind.passivePiece, Square.a6)),
      isFalse,
    );
  });

  test('castling with check uncovers nothing', () {
    final before = _fen('3k4/8/8/8/8/8/8/R3K3 w Q - 0 1');
    final kinds = moveConcepts(
      before,
      before.parseSan('O-O-O+')!,
    ).map((f) => f.kind);
    expect(kinds, contains(ConceptKind.castle));
    expect(kinds, isNot(contains(ConceptKind.discoveredCheck)));
  });

  group('the better move promotes', () {
    bool promotes(String fen, String better) => detectConcepts(
      _slip(fen, 'Kb1', better: better),
    ).any((c) => c.frame == Frame.better && c.kind == ConceptKind.promotion);

    test('only where its line gets there', () {
      const fen = '7k/8/P7/8/8/8/8/K7 w - - 0 1';
      expect(promotes(fen, 'a6a7 h8g7'), isFalse);
      expect(promotes(fen, 'a6a7 h8g7 a7a8q'), isTrue);
    });

    test('even far down the line, if the new queen is not taken', () {
      const run = 'a3a4 h8g8 a4a5 g8h8 a5a6 h8g8 a6a7 g8h8 a7a8q';
      expect(promotes('7k/8/8/8/8/P7/8/K7 w - - 0 1', run), isTrue);
      expect(promotes('7k/1b6/8/8/8/P7/8/K7 w - - 0 1', '$run b7a8'), isFalse);
      const short = 'a5a6 h8g8 a6a7 g8h8 a7a8q';
      const guarded = '7k/8/8/P7/8/8/6b1/K7 w - - 0 1';
      expect(promotes(guarded, '$short g2a8'), isFalse);
    });
  });

  group('the line says', () {
    String line(ConceptInput input) =>
        coachSentence(chooseConcept(input), input);

    test('which piece should have taken back', () {
      final input = _slip(
        '4k3/8/8/8/3n4/2P2N2/8/4K3 w - - 0 1',
        'Nxd4',
        previous: (to: Square.d4, captured: true),
        better: 'c3d4 e8e7',
        reply: 'e8e7 e1d2',
      );
      expect(line(input), contains('taking back with the pawn'));
    });

    test('that the better move doubles the rooks', () {
      final input = _slip(
        '6k1/5ppp/8/8/8/8/3R1PPP/R5K1 w - - 0 1',
        'h3',
        better: 'a1d1 g8f8',
        reply: 'g8f8 a1d1',
        verdict: Classification.inaccuracy,
      );
      expect(line(input), contains('doubling the rooks on the d-file'));
    });

    test('that a piece had a square it could stay on', () {
      final input = _slip(
        'bqr1r1k1/5ppp/pn1p4/1pP1n1P1/4P3/1N6/PP1N1QBP/2R2RK1 b - - 0 29',
        'Nbc4',
        better: 'b6a4 g2h3 c8c7 c5d6 c7c1',
        reply: 'c1c3 c4d2 f2d2 d6c5 b3c5 b5b4',
        verdict: Classification.inaccuracy,
      );
      expect(line(input), contains('moving the knight to safety on a4'));
    });

    test('that a pawn is left weak, where nothing else is found', () {
      final input = _slip(
        '6k1/pp1b2bp/n1p3p1/3p1p2/3P4/1BP2NB1/PP3PPP/4K3 b - - 0 20',
        'b5',
        better: 'g7f6 g3d6 g8f7 h2h4 f6d8',
        reply: 'a2a4 b5b4 c3c4 d7e6 c4c5 e6c8',
      );
      expect(line(input), contains('backward pawn on c6'));
    });

    test('"attacking the pawn", which wins no time', () {
      final input = _slip(
        '3n3k/2r2q1p/1p2pp2/pP1p4/P2P1N2/2P4Q/6PP/4R1K1 b - - 0 29',
        'Re7',
        better: 'c7c4 e1f1 c4a4 f4h5 a4a2',
        reply: 'h3h4 e7e8 f4h5 e8f8 e1f1 f6f5',
        verdict: Classification.inaccuracy,
      );
      final attack = detectConcepts(input).firstWhere(
        (c) => c.frame == Frame.better && c.kind == ConceptKind.gainTempo,
      );
      expect(
        coachSentence(attack, input),
        endsWith('attacking the pawn on a4.'),
      );
    });
  });

  group('the played move', () {
    String line(
      String fen,
      String san, {
      String better = '',
      String reply = '',
      PreviousMove? previous,
      Classification verdict = Classification.blunder,
    }) => conceptLine(
      _slip(
        fen,
        san,
        better: better,
        reply: reply,
        previous: previous,
        verdict: verdict,
      ),
    );

    test('gives a queen for a bishop, not for nothing', () {
      expect(
        line(
          '6k1/5ppp/3b4/8/8/8/3Q1PPP/6K1 w - - 0 1',
          'Qf4',
          better: 'd2d3 g7g6 h2h3',
          reply: 'd6f4 g1f1 g7g6 f1e2 g6g5 e2f3',
        ),
        startsWith('This leaves the queen on f4 hanging.'),
      );
      expect(
        line(
          '6k1/5ppp/3b4/8/8/6P1/3Q1P1P/6K1 w - - 0 1',
          'Qf4',
          better: 'd2d3 g7g6 h2h3',
          reply: 'd6f4 g3f4 g7g6 g1f1 g8g7 f1e2',
        ),
        startsWith('This gives the queen for a bishop.'),
      );
    });

    test('drops a queen even where it is only an inaccuracy', () {
      expect(
        line(
          'r5k1/5ppp/3b4/8/8/6P1/3Q1P1P/6K1 w - - 0 1',
          'Qf4',
          better: 'd2d3 g7g6 h2h3',
          reply: 'd6f4 g3f4 g7g6 g1f1 g8g7 f1e2',
          verdict: Classification.inaccuracy,
        ),
        startsWith('This gives the queen for a bishop.'),
      );
    });

    test('is not praised for a pawn it wins', () {
      final said = line(
        '4k3/8/8/2p5/8/3B4/7R/2R1K3 w - - 0 1',
        'Rxc5',
        better: 'h2h8 e8e7 c1c5',
        reply: 'e8d7 h2h7 d7d6',
        verdict: Classification.inaccuracy,
      );
      expect(said, isNot(contains('wins the pawn')));
    });
  });

  group('the better move', () {
    test('trades queens, each taken on its own square', () {
      final input = _slip(
        'r1bqkb1r/pppp1ppp/2n2n2/3Q2B1/4P3/8/PPP2PPP/RN2KBNR b KQkq - 0 1',
        'h6',
        better: 'f6d5 g5d8 e8d8 e4d5',
        reply: 'g5f6 g7f6 g1f3',
      );
      final trade = detectConcepts(
        input,
      ).singleWhere((c) => c.evidence.contains('trades the'));
      expect(trade.kind, ConceptKind.evenTrade);
      expect(coachSentence(trade, input), contains('trading queens'));
    });

    test('puts the same attacked piece on a better square', () {
      final input = _slip(
        '6k1/5ppp/8/8/3r4/4P3/5PPP/3R2K1 b - - 0 1',
        'Rc4',
        better: 'd4a4 g1f1 g8f8',
        reply: 'd1d8',
      );
      final moved = plainerReason(
        input,
        detectConcepts(input),
        const Concept(ConceptKind.genericQuality, Frame.better, evidence: ''),
      );
      expect(moved?.evidence, betterSquareEvidence);
      expect(
        coachSentence(moved!, input),
        contains('moving the rook to a better square'),
      );
    });
  });

  test('castling out of an attack is not taking back', () {
    // Bxd5 wins a pawn; White castles, and nothing was taken back.
    final input = _slip(
      '4k3/8/4b3/3P4/8/8/6PP/4K2R b K - 0 1',
      'Kf8',
      better: 'e6d5 e1h1 e8e7 f1e1 e7d6',
      reply: 'd5e6 f8e7 e1h1',
    );
    final found = detectConcepts(input);
    final taken = found.where(
      (c) => c.frame == Frame.better && c.kind == ConceptKind.captureFree,
    );
    expect(taken.any((c) => passesLineTests(input, c, found)), isTrue);
  });

  test('pawns doubled by the exchange a reply opens with are its reason', () {
    final input = _slip(
      '4k3/pp3ppp/8/6b1/8/4N3/PPPPP3/4K3 b - - 0 1',
      'a6',
      better: 'g5e3 d2e3 e8e7 e1d2 e7e6',
      reply: 'e3f5 g7g6 f5d6',
    );
    final found = detectConcepts(input);
    final doubled = found.where(
      (c) => c.kind == ConceptKind.doubledPawns && c.frame == Frame.better,
    );
    expect(doubled, isNotEmpty);
    expect(passesLineTests(input, doubled.first, found), isTrue);
  });

  group('material won further down the line', () {
    // Black's king walks to the pawn on b4 and takes it on the seventh ply.
    const fen = '8/8/8/3k4/1P6/8/7P/6K1 w - - 0 1';
    const walk = 'd5c6 h3h4 c6b5 h4h5 b5b4';
    ConceptInput left(String reply, {List<Role> won = const [Role.pawn]}) {
      final slip = _slip(fen, 'h3', better: 'g1f2', reply: reply);
      return ConceptInput(
        before: slip.before,
        played: slip.played,
        verdict: slip.verdict,
        betterUci: slip.betterUci,
        replyUci: slip.replyUci,
        tags: MoveTags(
          allowed: LineReading(won: won, pays: true, plies: 7),
          missed: LineReading.none,
        ),
      );
    }

    test('is named, and said to come later', () {
      final input = left('d5c4 h3h4 c4b3 h4h5 b3a4 h5h6 a4b4 h6h7');
      expect(laterHaulOf(input, Frame.allows)?.won, [Role.pawn]);
      expect(
        coachSentence(
          const Concept(ConceptKind.winMaterial, Frame.allows, evidence: ''),
          input,
        ),
        'This lets Black win a pawn later in the line.',
      );
    });

    test('is not "later" when it falls in the first moves', () {
      expect(laterHaulOf(left(walk), Frame.allows), isNull);
    });

    test('is not claimed for a pawn that was only traded', () {
      // Black takes on b4 on the seventh ply, White on g5 on the eighth.
      const traded = '8/8/8/3k2p1/1P6/8/7P/6K1 w - - 0 1';
      ConceptInput line(String fen) {
        final slip = _slip(
          fen,
          'h3',
          better: 'g1f2',
          reply: 'd5c4 g1g2 c4b3 g2g3 b3a4 g3g4 a4b4 g4g5',
        );
        return ConceptInput(
          before: slip.before,
          played: slip.played,
          replyUci: slip.replyUci,
          verdict: slip.verdict,
          tags: const MoveTags(
            allowed: LineReading(won: [Role.pawn], pays: true, plies: 7),
            missed: LineReading.none,
          ),
        );
      }

      expect(laterHaulOf(line(fen), Frame.allows), isNotNull);
      expect(laterHaulOf(line(traded), Frame.allows), isNull);
    });
  });

  test('an inaccuracy is not praised for what it threatens', () {
    final input = _slip(
      '7k/8/2P3pp/8/8/8/6PP/3R2K1 w - - 0 1',
      'c7',
      better: 'd1d8 h8g7 c6c7',
      reply: 'h8g7 d1c1 g7f6',
      verdict: Classification.inaccuracy,
    );
    expect(chooseConcept(input).frame, isNot(Frame.threatens));
  });
}
