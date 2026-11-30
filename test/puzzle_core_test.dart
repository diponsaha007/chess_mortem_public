import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:chess_mortem/model/classification.dart';
import 'package:chess_mortem/model/eval.dart';
import 'package:chess_mortem/model/game_tree.dart';
import 'package:chess_mortem/puzzles/game_puzzle_builder.dart';
import 'package:chess_mortem/puzzles/puzzle.dart';
import 'package:chess_mortem/puzzles/puzzle_catalog.dart';
import 'package:chess_mortem/puzzles/puzzle_progress.dart';
import 'package:chess_mortem/puzzles/puzzle_run.dart';
import 'package:chess_mortem/puzzles/puzzle_set.dart';
import 'package:chess_mortem/puzzles/puzzle_themes.dart';
import 'package:dartchess/dartchess.dart' hide File;
import 'package:flutter_test/flutter_test.dart';

import 'fakes/fake_engine.dart';

/// Back-rank mate in 2 for White after Black's ...Qd7:
/// 1.Qxe8+ Qxe8 2.Rxe8#.
const mateFen = '4r1k1/5ppp/3q4/8/8/8/4QPPP/4R1K1 b - - 0 1';
const mateMoves = ['d6d7', 'e2e8', 'd7e8', 'e1e8'];

BundledPuzzle bundled(
  String id, {
  int rating = 1500,
  List<String> themes = const ['mate', 'mateIn2', 'short'],
}) => BundledPuzzle(
  id: id,
  fen: mateFen,
  moves: mateMoves,
  rating: rating,
  themes: themes,
);

PuzzleSet setOf(List<BundledPuzzle> puzzles) =>
    PuzzleSet.decode(PuzzleSet.encode(puzzles));

Puzzle mine(String id, {List<String>? themes}) => Puzzle(
  id: id,
  fen: mateFen,
  moves: mateMoves,
  themes: themes ?? const ['mate', 'mateIn2'],
  origin: const GamePuzzleOrigin(
    gameId: 'g1',
    ply: 2,
    source: GamePuzzleSource.afterSlip,
    slipper: Side.black,
    found: true,
    white: 'Ann',
    black: 'Bo',
    userSide: Side.white,
    stepWinPcts: [97, 97],
  ),
);

void main() {
  group('PuzzleSet', () {
    test('round-trips puzzles, ids found by binary search', () {
      final set = setOf([
        bundled('aaa01', rating: 900, themes: ['fork', 'short']),
        bundled('bbb02', rating: 2100),
      ]);
      expect(set.length, 2);
      expect(set.ratingAt(0), 900);
      expect(set.themesAt(0), ['fork', 'short']);
      final p = set.puzzleAt(1);
      expect(p.id, 'bbb02');
      expect(p.fen, mateFen);
      expect(p.moves, mateMoves);
      expect(p.themes, containsAll(['mate', 'mateIn2']));
      expect(set.indexOf('bbb02'), 1);
      expect(set.indexOf('zzz99'), -1);
    });

    test('damaged bytes decode to an empty set', () {
      expect(PuzzleSet.decode(Uint8List.fromList([1, 2, 3])).isEmpty, isTrue);
    });

    test('the bundled asset is large, playable and uses known themes', () {
      final set = PuzzleSet.decode(File(PuzzleSet.assetPath).readAsBytesSync());
      expect(set.length, greaterThan(50000));
      // Every theme the asset carries has a name on screen.
      expect(set.themeIds.where((id) => themeOf(id) == null), isEmpty);
      for (final i in [0, set.length ~/ 2, set.length - 1]) {
        final run = PuzzleRun(Puzzle.bundled(set.puzzleAt(i)));
        expect(run.isValid, isTrue, reason: set.idAt(i));
        expect(run.solverMoves, greaterThanOrEqualTo(2));
      }
    });
  });

  group('PuzzleRun', () {
    test('the setup move plays first; right, reply, right solves', () {
      final run = PuzzleRun(Puzzle.bundled(bundled('p1')));
      expect(run.isValid, isTrue);
      expect(run.solver, Side.white);
      run.playSetup();
      expect(run.phase, RunPhase.solving);
      expect(run.play(Move.parse('e2e8')!), MoveResult.right);
      run.playReply();
      expect(run.play(Move.parse('e1e8')!), MoveResult.solved);
      expect(run.phase, RunPhase.solved);
      expect(run.solvedHow, SolvedHow.clean);
    });

    test('a wrong move fails the attempt even if it is solved later', () {
      final run = PuzzleRun(Puzzle.bundled(bundled('p1')))..playSetup();
      expect(run.play(Move.parse('e2e4')!), MoveResult.wrong);
      expect(run.phase, RunPhase.wrong);
      run.tryAgain();
      run.play(Move.parse('e2e8')!);
      run.playReply();
      run.play(Move.parse('e1e8')!);
      expect(run.phase, RunPhase.failed);
      expect(run.solvedHow, isNotNull);
    });

    test('a hint makes it solved with a hint; the second lights a piece', () {
      final run = PuzzleRun(Puzzle.bundled(bundled('p1')))..playSetup();
      run.hint();
      run.hint();
      expect(run.hintSquare, Square.e2);
      run.play(Move.parse('e2e8')!);
      run.playReply();
      run.play(Move.parse('e1e8')!);
      expect(run.solvedHow, SolvedHow.withHint);
    });

    test('any mate is accepted at a mating step', () {
      // Two rooks: Rd8# and Ra8# both mate; the line has only Rd8.
      final puzzle = Puzzle(
        id: 'm',
        fen: '6k1/1p3ppp/8/8/8/8/5PPP/R2R2K1 b - - 0 1',
        moves: const ['b7b6', 'd1d8'],
        themes: const [],
      );
      final run = PuzzleRun(puzzle)..playSetup();
      expect(run.play(Move.parse('a1a8')!), MoveResult.solved);
      expect(run.phase, RunPhase.solved);
    });

    test('castling is the same move written either way', () {
      final puzzle = Puzzle(
        id: 'c',
        fen: 'r3k2r/8/8/8/8/8/8/R3K2R b KQkq - 0 1',
        moves: const ['a8b8', 'e1g1', 'b8a8', 'f1f8'],
        themes: const [],
      );
      final run = PuzzleRun(puzzle)..playSetup();
      // dartchess plays castling as king takes rook.
      expect(run.play(Move.parse('e1h1')!), MoveResult.right);
    });

    test('Show solution fails the attempt and plays to the end', () {
      final run = PuzzleRun(Puzzle.bundled(bundled('p1')))..playSetup();
      run.showSolution();
      expect(run.failedOnce, isTrue);
      while (run.stepSolution()) {}
      expect(run.phase, RunPhase.failed);
      expect(run.position.isCheckmate, isTrue);
      expect(run.steps.map((s) => s.san), ['Qxe8+', 'Rxe8#']);
      expect(run.steps.any((s) => s.found), isFalse);
    });

    test('a good alternative after a wrong move still ends failed', () {
      final run = PuzzleRun(mine('g'))..playSetup();
      run.play(Move.parse('e2e4')!);
      run.judged(good: false);
      run.tryAgain();
      run.play(Move.parse('e2e7')!);
      expect(run.judged(good: true), MoveResult.solved);
      expect(run.phase, RunPhase.failed);
    });

    test('an engine failure takes the move back and costs nothing', () {
      final run = PuzzleRun(mine('g'))..playSetup();
      run.play(Move.parse('e2e4')!);
      run.judgingFailed();
      expect(run.phase, RunPhase.solving);
      expect(run.failedOnce, isFalse);
      expect(run.offMove, isNull);
    });

    test('after a different mate, stepping returns to the user\'s mate', () {
      final puzzle = Puzzle(
        id: 'm',
        fen: '6k1/1p3ppp/8/8/8/8/5PPP/R2R2K1 b - - 0 1',
        moves: const ['b7b6', 'd1d8'],
        themes: const [],
      );
      final run = PuzzleRun(puzzle)..playSetup();
      run.play(Move.parse('a1a8')!);
      run.stepTo(0);
      expect(run.solverMovedLast, isFalse); // the setup move
      run.stepTo(run.lastPly);
      expect(run.lastMove, Move.parse('a1a8'));
      expect(run.position.isCheckmate, isTrue);
      expect(run.solverMovedLast, isTrue);
    });

    test('a puzzle from the games sends another move to the engine', () {
      final run = PuzzleRun(mine('g'))..playSetup();
      expect(run.play(Move.parse('e2e4')!), MoveResult.needsJudging);
      expect(run.judged(good: true), MoveResult.solved);
      expect(run.solvedHow, SolvedHow.alternative);
    });
  });

  group('the boxes', () {
    test('one at a time; what was found before a failure stays found', () {
      final run = PuzzleRun(Puzzle.bundled(bundled('p1')));
      expect(run.steps.single.san, isNull);
      run.playSetup();
      expect(run.steps.single.current, isTrue);
      run.play(Move.parse('e2e8')!);
      expect(run.steps.single.san, 'Qxe8+');
      expect(run.steps.single.reply, isNull);
      run.playReply();
      expect(run.steps.first.reply, 'Qxe8');
      expect(run.steps.last.san, isNull);

      run.play(Move.parse('e1e2')!);
      expect(run.steps.last.wrong, isTrue);
      expect(run.steps.last.san, 'Re2');
      run.tryAgain();
      run.play(Move.parse('e1e8')!);
      expect(run.steps.map((s) => s.found), [true, false]);
      expect(run.found, 1);
      // Looking back changes nothing.
      run.stepTo(run.steps.first.viewPly!);
      expect(run.steps.map((s) => s.found), [true, false]);
      expect(run.lastMove, Move.parse('e2e8'));
    });

    test('a wrong first try costs only its own move', () {
      final run = PuzzleRun(Puzzle.bundled(bundled('p1')))..playSetup();
      run.play(Move.parse('e2e4')!);
      expect(run.triedHere, isTrue);
      run.tryAgain();
      run.play(Move.parse('e2e8')!);
      run.playReply();
      expect(run.triedHere, isFalse);
      run.play(Move.parse('e1e8')!);
      expect(run.phase, RunPhase.failed);
      expect(run.found, 1);
      expect(run.steps.map((s) => s.found), [false, true]);
    });

    test('the solution\'s moves are not found', () {
      final run = PuzzleRun(Puzzle.bundled(bundled('p1')))..playSetup();
      run.play(Move.parse('e2e8')!);
      run.showSolution();
      while (run.stepSolution()) {}
      expect(run.found, 1);
      expect(run.steps.map((s) => s.found), [true, false]);
    });

    test('all are found in a clean solve, wherever the board stands', () {
      final run = PuzzleRun(Puzzle.bundled(bundled('p1')))..playSetup();
      run.play(Move.parse('e2e8')!);
      run.playReply();
      run.play(Move.parse('e1e8')!);
      run.stepTo(2);
      expect(run.steps.map((s) => s.found), [true, true]);
    });

    test('a move off the line that solves it is the last box', () {
      final run = PuzzleRun(mine('g'))..playSetup();
      run.play(Move.parse('e2e7')!);
      run.judged(good: true);
      expect(run.steps.single.san, 'Qe7');
      expect(run.steps.single.found, isTrue);
      run.stepTo(run.steps.single.viewPly!);
      expect(run.lastMove, Move.parse('e2e7'));
    });
  });

  group('PuzzleProgress', () {
    test('the first attempt is rated, later ones and practice are not', () {
      final progress = PuzzleProgress();
      final p = Puzzle.bundled(bundled('p1', rating: 1500));
      final now = DateTime.utc(2026, 11, 1);
      final first = progress.record(
        p,
        solved: true,
        hinted: false,
        practice: false,
        now: now,
      );
      expect(first.before, 1500);
      expect(first.after, 1520); // K 40, expected 0.5
      final again = progress.record(
        p,
        solved: false,
        hinted: false,
        practice: false,
        now: now,
      );
      expect(again.rated, isFalse);
      expect(progress.solvedCount, 1);
      expect(progress.recent.length, 2);
    });

    test('a hinted solve scores half; K drops to 20 once settled', () {
      expect(
        ratingChange(
          rating: 1500,
          puzzleRating: 1500,
          score: 0.5,
          ratedSoFar: 0,
        ),
        0,
      );
      expect(
        ratingChange(
          rating: 1500,
          puzzleRating: 1500,
          score: 1,
          ratedSoFar: settlingAttempts,
        ),
        10,
      );
    });

    test('puzzles from the games move through the boxes, unrated', () {
      final progress = PuzzleProgress();
      final p = mine('g');
      final now = DateTime.utc(2026, 11, 1);
      final outcome = progress.record(
        p,
        solved: true,
        hinted: false,
        practice: false,
        now: now,
      );
      expect(outcome.rated, isFalse);
      expect(progress.cards['g']!.box, 2);
      expect(progress.cards['g']!.due, now.add(const Duration(days: 3)));
      progress.record(
        p,
        solved: false,
        hinted: false,
        practice: false,
        now: now,
      );
      expect(progress.cards['g']!.box, 1);
      expect(progress.recent.first.opponent, 'Bo');
    });

    test('a repeat served before it is due leaves the box alone', () {
      final progress = PuzzleProgress();
      final p = mine('g');
      final now = DateTime.utc(2026, 11, 1);
      for (var i = 0; i < 4; i++) {
        progress.record(
          p,
          solved: true,
          hinted: false,
          practice: false,
          now: now,
        );
      }
      expect(progress.cards['g']!.box, 2);
    });

    test('survives a round trip through JSON; junk starts fresh', () {
      final progress = PuzzleProgress()
        ..selectedThemes.addAll(['fork', 'no-such-theme']);
      progress.record(
        Puzzle.bundled(bundled('p1')),
        solved: true,
        hinted: false,
        practice: false,
        now: DateTime.utc(2026),
      );
      final back = PuzzleProgress.fromJson(progress.toJson());
      expect(back.shownRating, progress.shownRating);
      expect(back.selectedThemes, {'fork'});
      expect(back.recent.single.puzzleId, 'p1');
      expect(PuzzleProgress.fromJson('junk').shownRating, startingRating);
    });
  });

  group('PuzzleCatalog', () {
    final set = setOf([
      bundled('a1', themes: ['fork', 'endgame']),
      bundled('a2', themes: ['pin', 'endgame']),
      bundled('a3', themes: ['fork', 'middlegame']),
      bundled('a4', themes: ['skewer', 'opening']),
    ]);

    test('OR inside a group, AND across groups', () {
      final catalog = PuzzleCatalog(set, const []);
      expect(catalog.counts({}).matching, 4);
      expect(catalog.counts({'fork', 'pin'}).matching, 3);
      expect(catalog.counts({'fork', 'endgame'}).matching, 1);
      expect(catalog.counts({'fork', 'pin', 'endgame'}).matching, 2);
    });

    test('facet counts ignore their own group', () {
      final counts = PuzzleCatalog(set, const []).counts({'fork'});
      // Adding Pin would give fork OR pin: a1, a2, a3; Pin's own count is 1.
      expect(counts.of('pin'), 1);
      expect(counts.of('fork'), 2);
      // Phase narrows the forks.
      expect(counts.of('endgame'), 1);
      expect(counts.of('opening'), 0);
    });

    test('the mates are one group, lengths and patterns alike', () {
      final catalog = PuzzleCatalog(
        setOf([
          bundled('m1', themes: ['mate', 'mateIn2', 'backRankMate']),
          bundled('m2', themes: ['mate', 'mateIn3']),
          bundled('m3', themes: ['mate', 'mateIn2', 'smotheredMate']),
        ]),
        const [],
      );
      expect(catalog.counts({'mateIn2'}).matching, 2);
      expect(catalog.counts({'mateIn3', 'backRankMate'}).matching, 2);
    });

    test('the filter and its counts never see the user\'s own puzzles', () {
      final catalog = PuzzleCatalog(set, [
        mine('g', themes: ['fork', 'endgame']),
      ]);
      expect(catalog.counts({}).matching, 4);
      expect(catalog.counts({}).of('fork'), 2);
    });

    test('a pick is near the rating first, widening, never the last one', () {
      final wide = setOf([
        bundled('near', rating: 1550),
        bundled('far', rating: 2400),
      ]);
      final catalog = PuzzleCatalog(wide, const []);
      final progress = PuzzleProgress();
      final random = math.Random(1);
      expect(catalog.pick({}, progress, random: random)!.puzzle.id, 'near');
      final widened = catalog.pick(
        {},
        progress,
        random: random,
        lastId: 'near',
      );
      expect(widened!.puzzle.id, 'far');
      expect(widened.repeat, isFalse);
    });

    test('a tried set gives a repeat, failed ones first', () {
      final catalog = PuzzleCatalog(
        setOf([bundled('s'), bundled('f')]),
        const [],
      );
      final progress = PuzzleProgress(results: {'s': true, 'f': false});
      final pick = catalog.pick({}, progress, random: math.Random(1));
      expect(pick!.puzzle.id, 'f');
      expect(pick.repeat, isTrue);
    });

    test('a pick is always a rated puzzle', () {
      final now = DateTime.utc(2026, 11, 10);
      final progress = PuzzleProgress(
        results: {'g': true},
        cards: {'g': ReviewCard(box: 2, due: now)},
      );
      final random = math.Random(1);
      final catalog = PuzzleCatalog(set, [mine('g')]);
      expect(
        catalog.pick({}, progress, random: random)!.puzzle.isFromMyGames,
        isFalse,
      );
      final empty = PuzzleCatalog(PuzzleSet.empty(), [mine('g')]);
      expect(empty.pick({}, progress, random: random), isNull);
    });

    test('a puzzle of theirs is named by who found the move', () {
      String label(
        GamePuzzleSource source, {
        required Side slipper,
        Side? user = Side.white,
        bool found = false,
      }) => GamePuzzleOrigin(
        gameId: 'g',
        ply: 28,
        source: source,
        slipper: slipper,
        found: found,
        white: 'Ann_Test',
        black: 'Bo_Test',
        userSide: user,
      ).label;
      const before = GamePuzzleSource.beforeSlip;
      const after = GamePuzzleSource.afterSlip;
      const w = Side.white;
      const b = Side.black;
      expect(label(before, slipper: w), 'Move 15 · You missed it');
      expect(label(before, slipper: b), 'Move 15 · Opponent missed it');
      expect(label(after, slipper: b), 'Move 15 · You missed it');
      expect(label(after, slipper: b, found: true), 'Move 15 · You found it');
      expect(label(after, slipper: w), 'Move 15 · Opponent missed it');
      expect(
        label(after, slipper: w, found: true),
        'Move 15 · Opponent found it',
      );
      // No "you" where the user's side is not known.
      expect(
        label(before, slipper: w, user: null),
        'Move 15 · White missed it',
      );
      expect(
        label(after, slipper: w, user: null, found: true),
        'Move 15 · Black found it',
      );
    });

    test('a puzzle of theirs remembers how the last attempt ended', () {
      final now = DateTime.utc(2026, 11, 10);
      final progress = PuzzleProgress();
      final puzzle = mine('g');
      void play({required bool solved, bool practice = false}) =>
          progress.record(
            puzzle,
            solved: solved,
            hinted: false,
            practice: practice,
            now: now,
          );
      ReviewCard card() => progress.cards['g']!;
      play(solved: false);
      expect(card().solved, isFalse);
      // Practice changes nothing.
      play(solved: true, practice: true);
      expect(card().solved, isFalse);
      // Solved again before it is due: solved, its schedule untouched.
      final due = card().due;
      play(solved: true);
      expect(card().solved, isTrue);
      expect((card().box, card().due), (1, due));
      final read = PuzzleProgress.fromJson(
        jsonDecode(jsonEncode(progress.toJson())),
      );
      expect(read.cards['g']!.solved, isTrue);
      // A record from before this was kept: past the first box is solved.
      expect(ReviewCard(box: 2, due: now).solved, isTrue);
      expect(ReviewCard(box: 1, due: now).solved, isFalse);
    });

    test('the user\'s own: due longest, then new', () {
      final now = DateTime.utc(2026, 11, 10);
      DateTime inDays(int n) => now.add(Duration(days: n));
      final catalog = PuzzleCatalog(set, [
        for (final id in ['new', 'due1', 'due2', 'later', 'retired']) mine(id),
      ]);
      final progress = PuzzleProgress(
        results: {
          for (final id in ['due1', 'due2', 'later', 'retired']) id: true,
        },
        cards: {
          'due1': ReviewCard(box: 2, due: inDays(-1)),
          'due2': ReviewCard(box: 2, due: inDays(-3)),
          'later': ReviewCard(box: 3, due: inDays(2)),
          'retired': ReviewCard(box: 5, due: inDays(-9)),
        },
      );
      expect(catalog.waitingMine(progress, now)!.id, 'due2');
      expect(catalog.waitingMine(progress, now, lastId: 'due2')!.id, 'due1');
      progress.cards.remove('due1');
      progress.cards.remove('due2');
      expect(catalog.waitingMine(progress, now)!.id, 'new');
      expect(catalog.waitingMine(progress, now, lastId: 'new'), isNull);
    });
  });

  group('the rating history', () {
    void solve(PuzzleProgress progress, Puzzle p, bool solved, DateTime at) =>
        progress.record(
          p,
          solved: solved,
          hinted: false,
          practice: false,
          now: at,
        );
    final today = DateTime(2026, 11, 29, 12);
    DateTime ago(int days) => DateTime(2026, 11, 29 - days, 12);
    Puzzle rated(String id) => Puzzle.bundled(bundled(id));

    test('one value a day, the rated attempts only', () {
      final progress = PuzzleProgress();
      expect(progress.ratingHistory(today), [startingRating]);
      solve(progress, rated('a'), true, ago(3));
      final first = progress.shownRating;
      solve(progress, rated('b'), true, ago(1));
      solve(progress, rated('c'), false, ago(1));
      final second = progress.shownRating;
      // Neither moves the rating.
      solve(progress, mine('g'), true, today);
      solve(progress, rated('a'), true, today);
      final expected = [1500, first, first, second, second];
      expect(progress.ratingHistory(today), expected);

      final json = progress.toJson();
      expect(PuzzleProgress.fromJson(json).ratingHistory(today), expected);
      // A record from before the days were kept.
      json.remove('days');
      expect(PuzzleProgress.fromJson(json).ratingHistory(today), expected);
    });

    test('the last month, and the week, however many were played', () {
      final progress = PuzzleProgress();
      solve(progress, rated('old'), true, ago(40));
      final before = progress.shownRating;
      for (var i = 0; i < 80; i++) {
        solve(progress, rated('p$i'), i.isEven, ago(2));
      }
      final ratings = progress.ratingHistory(today);
      expect(ratings, hasLength(chartDays + 1));
      expect(ratings.first, before);
      expect(ratings.last, progress.shownRating);
      expect(progress.weekChange(today), progress.shownRating - before);
      expect(progress.weekChange(DateTime(2026, 12, 5)), isZero);
      expect(progress.ratingHistory(DateTime(2027, 3)), hasLength(1));
    });
  });

  group('themes', () {
    test('hints name the pattern or the idea, with the right article', () {
      expect(hintFor(['fork', 'endgame']), 'Look for a fork');
      expect(hintFor(['xRayAttack']), 'Look for an x-ray attack');
      expect(hintFor(['arabianMate', 'mate']), 'Look for an Arabian mate');
      expect(hintFor(['anastasiaMate']), "Look for Anastasia's mate");
      expect(hintFor(['crushing']), 'Look for a move that wins material');
    });

    test('nothing tells how many moves a puzzle has before its end', () {
      expect(hintFor(['mate', 'mateIn2', 'sacrifice']), 'Look for a mate');
      const ids = ['mate', 'mateIn3', 'sacrifice', 'long'];
      List<String> shown({required bool finished}) => [
        for (final t in solveThemes(ids, finished: finished)) t.id,
      ];
      expect(shown(finished: false), ['sacrifice', 'mate']);
      expect(shown(finished: true), ['sacrifice', 'mateIn3']);
    });
  });

  group('buildGamePuzzles', () {
    test('a blunder into a mate in 2 gives a two-move puzzle', () async {
      final tree = GameTree.fromPgn(
        '[SetUp "1"]\n[FEN "$mateFen"]\n\n1... Qd7 2. Qxe8+ Qxe8 3. Rxe8# *',
      );
      final [slip, qxe8, recapture, mate] = tree.mainline;
      tree.root.eval = const EngineEval(cp: 0, bestMoveUci: 'd6d8', depth: 15);
      slip.classification = Classification.blunder;
      slip.eval = const EngineEval(
        mateIn: 2,
        bestMoveUci: 'e2e8',
        pvUci: ['e2e8', 'd7e8', 'e1e8'],
        depth: 15,
      );
      qxe8.eval = const EngineEval(
        mateIn: 1,
        bestMoveUci: 'd7e8',
        pvUci: ['d7e8', 'e1e8'],
        depth: 15,
      );
      recapture.eval = const EngineEval(
        mateIn: 1,
        bestMoveUci: 'e1e8',
        pvUci: ['e1e8'],
        depth: 15,
      );
      mate.eval = const EngineEval.checkmate(mated: Side.black, depth: 15);
      final engine = FakeEngine(
        runnerUpsByFen: {
          slip.position.fen: const EngineLine(cp: 0, pvUci: ['e2e4']),
        },
      );

      final puzzles = await buildGamePuzzles(
        tree: tree,
        engine: engine,
        gameId: 'g1',
        depth: 15,
        userSide: Side.black,
      );

      final puzzle = puzzles.single;
      expect(puzzle.moves, mateMoves);
      expect(puzzle.fen, tree.root.position.fen);
      expect(puzzle.themes, containsAll(['mate', 'mateIn2']));
      expect(puzzle.themes, contains('short'));
      final origin = puzzle.origin!;
      expect(origin.source, GamePuzzleSource.afterSlip);
      expect(origin.found, isTrue);
      expect(origin.label, 'Move ${origin.moveNumber} · Opponent found it');
      // The game's own evals were read: nothing searched but the runner-up.
      expect(engine.totalCalls, 0);
      expect(PuzzleRun(puzzle).isValid, isTrue);
    });

    test('a first move that is not the only one gives nothing', () async {
      final tree = GameTree.fromPgn(
        '[SetUp "1"]\n[FEN "$mateFen"]\n\n1... Qd7 2. Qxe8+ Qxe8 3. Rxe8# *',
      );
      final [slip, qxe8, recapture, _] = tree.mainline;
      slip.classification = Classification.blunder;
      slip.eval = const EngineEval(mateIn: 2, bestMoveUci: 'e2e8', depth: 15);
      qxe8.eval = const EngineEval(
        mateIn: 1,
        bestMoveUci: 'd7e8',
        pvUci: ['d7e8', 'e1e8'],
        depth: 15,
      );
      recapture.eval = const EngineEval(
        mateIn: 1,
        bestMoveUci: 'e1e8',
        depth: 15,
      );
      final engine = FakeEngine(
        // Another move mates as fast: no gap.
        runnerUpsByFen: {
          slip.position.fen: const EngineLine(mateIn: 2, pvUci: ['e1e7']),
        },
      );
      final puzzles = await buildGamePuzzles(
        tree: tree,
        engine: engine,
        gameId: 'g1',
        depth: 15,
      );
      expect(puzzles, isEmpty);
    });
  });
}
