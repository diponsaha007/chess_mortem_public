import 'package:chess_mortem/model/classification.dart';
import 'package:chess_mortem/model/coach_flavor.dart' show maxFlavoredLength;
import 'package:chess_mortem/model/coach_line.dart';
import 'package:chess_mortem/model/concepts/concept.dart';
import 'package:chess_mortem/model/concepts/detect_concepts.dart';
import 'package:chess_mortem/model/concepts/next_fact.dart';
import 'package:chess_mortem/model/concepts/salience.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter_test/flutter_test.dart';

ConceptInput _move(
  String fen,
  String san, {
  required String better,
  required String reply,
  Classification verdict = Classification.blunder,
}) {
  final before = Chess.fromSetup(Setup.parseFen(fen));
  return ConceptInput(
    before: before,
    played: before.parseSan(san)!,
    verdict: verdict,
    betterUci: better.split(' '),
    replyUci: reply.split(' '),
  );
}

Concept? _next(ConceptInput input, Concept first) =>
    nextFact(input, [first], detectConcepts(input));

const _hangingRook = Concept(
  ConceptKind.hangingPiece,
  Frame.allows,
  object: Square.d5,
  evidence: '',
);

void main() {
  // The rook on d5 is attacked; ...h6 leaves it, ...e6 or ...Rd8 saves it.
  const rook = '6k1/4pppp/8/3r4/8/8/5PPP/3R2K1 b - - 0 1';
  ConceptInput left(String better, {Classification? verdict}) => _move(
    rook,
    'h6',
    better: better,
    reply: 'd1d5 g8h7 h2h3',
    verdict: verdict ?? Classification.blunder,
  );

  test('a slip tells what it allows, then what was better', () {
    final line = conceptLine(left('e7e6 g1f1'));
    expect(line, startsWith('This leaves the rook on d5 hanging. Better was '));
  });

  test('the piece already named is "it"', () {
    final input = left('e7e6 g1f1');
    expect(
      coachSentence(
        _hangingRook,
        input,
        next: const Concept(
          ConceptKind.defendHanging,
          Frame.better,
          object: Square.d5,
          evidence: 'defends the rook',
        ),
      ),
      'This leaves the rook on d5 hanging. Better was e6, defending it.',
    );
  });

  test('what the move allows comes first, whichever was chosen', () {
    final input = left('d5d1');
    const better = Concept(
      ConceptKind.winMaterial,
      Frame.better,
      object: Square.d1,
      evidence: '',
    );
    expect(
      coachSentence(better, input, next: _hangingRook),
      startsWith('This leaves the rook on d5 hanging. Better was Rxd1'),
    );
  });

  test('two halves too long for the bar are said only in full', () {
    final input = left('d5d8 d1d8');
    const first = Concept(
      ConceptKind.skewer,
      Frame.allows,
      object: Square.d5,
      evidence: '',
      roles: Roles(
        targets: [
          (role: Role.rook, square: Square.d5),
          (role: Role.pawn, square: Square.e7),
        ],
      ),
    );
    const next = Concept(
      ConceptKind.escapeAttack,
      Frame.better,
      object: Square.d8,
      evidence: '',
    );
    final bar = coachSentence(first, input, next: next);
    final page = coachSentence(first, input, next: next, full: true);
    expect(bar.length, lessThanOrEqualTo(maxFlavoredLength));
    expect(bar, isNot(contains('Rd8')));
    expect(page, startsWith(bar));
    expect(page, contains('Rd8'));
  });

  group('there is nothing to add', () {
    test('to a mate', () {
      const mate = Concept(ConceptKind.checkmate, Frame.allows, evidence: '');
      expect(_next(left('e7e6 g1f1'), mate), isNull);
    });

    test('to a good move', () {
      final input = left('e7e6 g1f1', verdict: Classification.good);
      expect(_next(input, _hangingRook), isNull);
    });

    test('after two facts', () {
      final input = left('e7e6 g1f1');
      final found = detectConcepts(input);
      final second = nextFact(input, [_hangingRook], found);
      expect(second, isNotNull);
      expect(nextFact(input, [_hangingRook, second!], found), isNull);
    });

    test('when the better move saves something else', () {
      const other = Concept(
        ConceptKind.hangingPiece,
        Frame.allows,
        object: Square.a7,
        evidence: '',
      );
      final next = _next(left('e7e6 g1f1'), other);
      expect(next?.kind, isNot(ConceptKind.defendHanging));
    });

    test('but a point about the position', () {
      // Nf3 only develops.
      final input = _move(
        'rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2',
        'Ke2',
        better: 'g1f3 b8c6',
        reply: 'g8f6 b1c3',
      );
      const exposed = Concept(
        ConceptKind.kingExposed,
        Frame.allows,
        evidence: '',
      );
      expect(_next(input, exposed), isNull);
    });
  });

  test('the choice of the first fact does not change', () {
    final input = left('e7e6 g1f1');
    final found = detectConcepts(input);
    expect(chooseConcept(input, found).object, Square.d5);
  });
}
