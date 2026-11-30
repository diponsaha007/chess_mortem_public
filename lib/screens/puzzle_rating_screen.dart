import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../puzzles/puzzle.dart';
import '../puzzles/puzzle_library.dart';
import '../puzzles/puzzle_progress.dart';
import '../puzzles/puzzle_themes.dart';
import '../widgets/mini_board.dart';
import '../widgets/safe_bottom.dart';
import 'puzzles_screen.dart';

const puzzleLoadMoreKey = ValueKey('puzzleLoadMore');

/// How many past puzzles the screen lists at first, and adds each time.
const int attemptsPage = 30;

const puzzleChartKey = ValueKey('puzzleRatingChart');

/// The puzzle rating over the last month, and the puzzles themselves.
class PuzzleRatingScreen extends StatefulWidget {
  const PuzzleRatingScreen({
    super.key,
    required this.library,
    required this.onOpen,
  });

  final PuzzleLibrary library;

  /// Opens a past puzzle again, as practice.
  final ValueChanged<Puzzle> onOpen;

  @override
  State<PuzzleRatingScreen> createState() => _PuzzleRatingScreenState();
}

class _PuzzleRatingScreenState extends State<PuzzleRatingScreen> {
  int _shown = attemptsPage;

  PuzzleLibrary get library => widget.library;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Puzzle rating')),
      body: ListenableBuilder(
        listenable: library,
        builder: (context, _) => _list(context),
      ),
    );
  }

  Widget _list(BuildContext context) {
    final theme = Theme.of(context);
    final progress = library.progress;
    final recent = progress.recent;
    final shown = math.min(_shown, recent.length);
    final more = shown < recent.length;
    final top = <Widget>[
      _Summary(progress: progress, now: library.now),
      if (progress.ratingHistory(library.now) case final ratings
          when ratings.length > 1)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: _RatingChart(ratings, now: library.now),
        ),
      if (recent.isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
          child: Semantics(
            header: true,
            child: Text('Recent', style: theme.textTheme.titleMedium),
          ),
        ),
    ];
    return ListView.builder(
      padding: withSafeBottom(context, const EdgeInsets.only(bottom: 16)),
      itemCount: top.length + shown + (more ? 1 : 0),
      itemBuilder: (context, index) {
        if (index < top.length) return top[index];
        if (index == top.length + shown) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Center(
              child: TextButton(
                key: puzzleLoadMoreKey,
                onPressed: () => setState(() => _shown += attemptsPage),
                child: const Text('Load more'),
              ),
            ),
          );
        }
        final attempt = recent[index - top.length];
        final puzzle = library.catalog.byId(attempt.puzzleId);
        return _AttemptRow(
          attempt: attempt,
          puzzle: puzzle,
          onTap: puzzle == null ? null : () => widget.onOpen(puzzle),
        );
      },
    );
  }
}

class _Summary extends StatelessWidget {
  const _Summary({required this.progress, required this.now});

  final PuzzleProgress progress;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final week = weekText(progress, now);
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: scheme.onSurfaceVariant,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(
            '${progress.shownRating}',
            style: theme.textTheme.displayLarge?.copyWith(
              letterSpacing: -0.5,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: progress.ratedCount == 0
                  ? Text(
                      'Solve a puzzle to start your rating.',
                      textAlign: TextAlign.end,
                      style: muted,
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        if (week != null)
                          Text(
                            week,
                            style: theme.textTheme.labelLarge?.copyWith(
                              color: changeColor(
                                progress.weekChange(now),
                                scheme,
                              ),
                            ),
                          ),
                        Text(
                          '${progress.solvedCount} solved, '
                          '${progress.failedCount} failed',
                          textAlign: TextAlign.end,
                          style: muted,
                        ),
                      ],
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The axis of a rating chart: three lines a round step apart that hold
/// every rating.
({int low, int step}) ratingAxis(List<int> ratings) {
  final least = ratings.reduce(math.min);
  final most = ratings.reduce(math.max);
  for (final step in const [10, 20, 30, 50, 100, 200, 300, 500, 1000]) {
    final low = (least / step).floor() * step;
    if (low + 2 * step >= most) return (low: low, step: step);
  }
  return (low: least, step: ((most - least) / 2).ceil());
}

class _RatingChart extends StatelessWidget {
  const _RatingChart(this.ratings, {required this.now});

  /// One a day up to today, oldest first, after the rating before them.
  final List<int> ratings;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final days = ratings.length - 1;
    final today = now.toLocal();
    final first = DateTime(today.year, today.month, today.day - days + 1);
    final since = MaterialLocalizations.of(context).formatShortMonthDay(first);
    final label = theme.textTheme.bodySmall!.copyWith(
      color: scheme.outline,
      letterSpacing: 0,
    );
    return Semantics(
      label:
          'Rating since ${days == 1 ? 'today' : since}, from '
          '${ratings.first} to ${ratings.last}',
      child: ExcludeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              key: puzzleChartKey,
              width: double.infinity,
              height: 152,
              child: CustomPaint(
                painter: _ChartPainter(
                  ratings: ratings,
                  grid: scheme.onSurface.withValues(alpha: 0.1),
                  surface: scheme.surface,
                  label: label,
                  textScaler: MediaQuery.textScalerOf(context),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                _ChartPainter._left,
                4,
                _ChartPainter._right,
                4,
              ),
              child: Row(
                children: [
                  if (days > 1) Text(since, style: label),
                  const Spacer(),
                  Text('Today', style: label),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ChartPainter extends CustomPainter {
  const _ChartPainter({
    required this.ratings,
    required this.grid,
    required this.surface,
    required this.label,
    required this.textScaler,
  });

  final List<int> ratings;
  final Color grid;
  final Color surface;
  final TextStyle label;
  final TextScaler textScaler;

  /// The app icon's gold.
  static const _line = Color(0xFFEFBA4E);
  static const _left = 16.0;
  static const _right = 52.0;
  static const _top = 28.0;
  static const _height = 104.0;

  @override
  void paint(Canvas canvas, Size size) {
    final axis = ratingAxis(ratings);
    final right = size.width - _right;
    double y(int rating) =>
        _top + _height * (1 - (rating - axis.low) / (2 * axis.step));
    for (var i = 0; i <= 2; i++) {
      final value = axis.low + i * axis.step;
      canvas.drawLine(
        Offset(_left, y(value)),
        Offset(right, y(value)),
        Paint()..color = grid,
      );
      final text = TextPainter(
        text: TextSpan(text: '$value', style: label),
        textDirection: TextDirection.ltr,
        textScaler: textScaler,
      )..layout();
      text.paint(
        canvas,
        Offset(size.width - 16 - text.width, y(value) - text.height / 2),
      );
      text.dispose();
    }
    final points = [
      for (final (i, rating) in ratings.indexed)
        Offset(_left + i * (right - _left) / (ratings.length - 1), y(rating)),
    ];
    canvas.drawPath(
      Path()..addPolygon(points, false),
      Paint()
        ..color = _line
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
    canvas
      ..drawCircle(points.last, 6.5, Paint()..color = surface)
      ..drawCircle(points.last, 3.5, Paint()..color = _line);
  }

  @override
  bool shouldRepaint(_ChartPainter old) =>
      old.ratings != ratings ||
      old.grid != grid ||
      old.label != label ||
      old.textScaler != textScaler;
}

/// What a past puzzle is called: its moment in the user's game, or up to
/// two ideas.
String attemptLabel(PuzzleAttempt attempt, Puzzle? puzzle) {
  final origin = puzzle?.origin;
  if (origin != null) return '${origin.label} · vs ${origin.opponent}';
  if (attempt.opponent case final opponent?) {
    return 'From your games vs $opponent';
  }
  final themes = shownThemes(attempt.themes);
  final ideas = [
    for (final t in themes)
      if (t.id == 'mate' ||
          t.group == ThemeGroup.tactics ||
          (t.group == ThemeGroup.mates && !t.isMateIn))
        t,
  ];
  final named = ideas.isNotEmpty
      ? ideas
      : themes.where((t) => t.group == ThemeGroup.goal);
  if (named.isEmpty) return 'Puzzle';
  return named.take(2).map((t) => t.label).join(' · ');
}

class _AttemptRow extends StatelessWidget {
  const _AttemptRow({
    required this.attempt,
    required this.puzzle,
    required this.onTap,
  });

  final PuzzleAttempt attempt;

  /// Null when it is gone, or the set is still being read.
  final Puzzle? puzzle;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final ink = attempt.solved ? scheme.primary : scheme.error;
    final change = attempt.ratingChange;
    final rating = attempt.puzzleRating;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          children: [
            if (puzzle case final puzzle?)
              MiniBoard(fen: puzzle.start.fen, orientation: puzzle.solver)
            else
              const SizedBox(width: 56, height: 56),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    attemptLabel(attempt, puzzle),
                    style: theme.textTheme.bodyLarge,
                  ),
                  Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: attempt.solved ? 'Solved' : 'Failed',
                          style: TextStyle(
                            color: ink,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        TextSpan(
                          text: rating != null
                              ? ' · rated $rating'
                              : ' · from your games',
                        ),
                      ],
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            if (change != null) ...[
              const SizedBox(width: 12),
              Text(
                signed(change),
                style: theme.textTheme.bodyLarge?.copyWith(
                  color: changeColor(change, scheme),
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
