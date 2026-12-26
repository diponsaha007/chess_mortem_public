import 'package:chess_mortem/model/classification.dart';
import 'package:chess_mortem/model/concepts/concept.dart';
import 'package:chess_mortem/model/concepts/detect_concepts.dart';
import 'package:chess_mortem/model/concepts/ranker.dart';
import 'package:chess_mortem/model/concepts/slip_signals.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter_test/flutter_test.dart';

/// ...h6 leaves the rook on d5 to be taken; ...e6 would have kept it.
ConceptInput _hung(Classification verdict) {
  final before = Chess.fromSetup(
    Setup.parseFen('6k1/4pppp/8/3r4/8/8/5PPP/3R2K1 b - - 0 1'),
  );
  return ConceptInput(
    before: before,
    played: before.parseSan('h6')!,
    verdict: verdict,
    winPctAfter: 10,
    betterUci: const ['e7e6', 'g1f1', 'g8f8'],
    replyUci: const ['d1d5', 'g8h7', 'h2h3'],
  );
}

const _hanging = Concept(
  ConceptKind.hangingPiece,
  Frame.allows,
  object: Square.d5,
  evidence: '',
);

void main() {
  test('say what each line wins, and when', () {
    final of = SlipSignals(_hung(Classification.blunder)).of(_hanging);
    expect(
      of.keys,
      containsAll([
        'slip:lost:more:allows/material',
        'slip:missed:level:allows/material',
        'slip:wins more:reply:allows/material',
        'slip:taken:at once:allows/material',
        'slip:opens:takes:allows/hanging_piece',
        'slip:opens with:rook:allows/material',
        'slip:piece:rook:allows/hanging_piece',
        'slip:standing:losing:allows/material',
        'slip:played:quiet:allows/material',
      ]),
    );
  });

  test('are for slips only', () {
    bool signals(Classification verdict) {
      final input = _hung(verdict);
      return rankerCandidates(
        input,
        detectConcepts(input),
      ).any((c) => c.features.keys.any((k) => k.startsWith('slip:lost')));
    }

    expect(signals(Classification.blunder), isTrue);
    expect(signals(Classification.good), isFalse);
  });

  test('do without an engine line', () {
    final before = Chess.initial;
    final input = ConceptInput(
      before: before,
      played: before.parseSan('f3')!,
      verdict: Classification.mistake,
    );
    expect(
      SlipSignals(input).of(_hanging).keys,
      contains('slip:lost:level:allows/material'),
    );
  });
}
