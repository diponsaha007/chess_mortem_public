import 'package:dartchess/dartchess.dart';
import 'package:flutter/material.dart';

import '../appearance/app_theme.dart';
import '../feedback/haptics.dart';
import '../puzzles/puzzle.dart';
import '../puzzles/puzzle_library.dart';
import '../puzzles/puzzle_progress.dart';
import '../puzzles/puzzle_themes.dart';
import '../widgets/mini_board.dart';
import '../widgets/section_heading.dart';
import 'puzzle_rating_screen.dart';
import 'puzzle_screen.dart';
import 'puzzle_themes_screen.dart';

const puzzleRatingRowKey = ValueKey('puzzleRatingRow');
const puzzleNextCardKey = ValueKey('puzzleNextCard');
const puzzleSolveKey = ValueKey('puzzleSolve');
const puzzleThemesButtonKey = ValueKey('puzzleThemesButton');
ValueKey<String> puzzleKindKey(PuzzleKind kind) =>
    ValueKey('puzzleKind-${kind.name}');
ValueKey<String> myPuzzleKey(String id) => ValueKey('myPuzzle-$id');

/// The two kinds of puzzle, never mixed.
enum PuzzleKind { rated, mine }

/// The Puzzles tab: the rating, then either the next rated puzzle on the
/// board or the puzzles from the user's games.
class PuzzlesScreen extends StatefulWidget {
  const PuzzlesScreen({
    super.key,
    required this.library,
    this.evaluate,
    this.openGame,
    this.hasGame,
    this.active = true,
  });

  final PuzzleLibrary library;

  /// The engine, for another move on a puzzle from the user's games.
  final EvaluatePosition? evaluate;
  final OpenPuzzleGameAt? openGame;

  /// Whether a game is still in the library ("Open game").
  final bool Function(String gameId)? hasGame;

  /// The tab is the one on screen.
  final bool active;

  @override
  State<PuzzlesScreen> createState() => _PuzzlesScreenState();
}

class _PuzzlesScreenState extends State<PuzzlesScreen> {
  /// The content's width on a tablet or in landscape, so the board fits.
  static const double _maxWidth = 480;

  PuzzleLibrary get library => widget.library;

  late PuzzleKind _kind = library.waitingMine() == null
      ? PuzzleKind.rated
      : PuzzleKind.mine;

  /// How many of the user's own waited when the tab was last on screen.
  late int _waiting = library.waitingMineCount;

  @override
  void didUpdateWidget(PuzzlesScreen old) {
    super.didUpdateWidget(old);
    if (widget.active == old.active) return;
    // Coming back because a game gave new puzzles shows those.
    if (widget.active && library.waitingMineCount > _waiting) {
      _kind = PuzzleKind.mine;
    }
    _waiting = library.waitingMineCount;
  }

  void _open(Puzzle puzzle, {bool practice = false}) {
    Haptics.tap();
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PuzzleScreen(
          library: library,
          puzzle: puzzle,
          practice: practice,
          evaluate: widget.evaluate,
          openGame: widget.openGame,
          hasGame: widget.hasGame,
        ),
      ),
    );
  }

  void _openRated() {
    final pick = library.nextRated();
    if (pick == null) return;
    if (pick.repeat) showRepeatNotice(context);
    _open(pick.puzzle);
  }

  void _openThemes() => Navigator.of(context).push(
    MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (_) => PuzzleThemesScreen(library: library),
    ),
  );

  void _openRating() => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => PuzzleRatingScreen(
        library: library,
        onOpen: (puzzle) => _open(puzzle, practice: true),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      bottom: false,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: _maxWidth),
          child: ListenableBuilder(
            listenable: library,
            builder: (context, _) {
              final children = [
                _title(context),
                _StatsRow(
                  progress: library.progress,
                  now: library.now,
                  onTap: _openRating,
                ),
                _KindSwitch(
                  kind: _kind,
                  waiting: library.waitingMineCount,
                  onPick: (kind) => setState(() => _kind = kind),
                ),
                if (_kind == PuzzleKind.rated) _ratedCard() else ..._mine(),
                const SizedBox(height: 16),
              ];
              // Built as they scroll in: each puzzle row draws a board.
              return ListView.builder(
                padding: EdgeInsets.zero,
                itemCount: children.length,
                itemBuilder: (context, index) => children[index],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _title(BuildContext context) => Container(
    constraints: const BoxConstraints(minHeight: 56),
    padding: const EdgeInsets.symmetric(horizontal: 16),
    alignment: Alignment.centerLeft,
    child: Semantics(
      header: true,
      child: Text('Puzzles', style: Theme.of(context).textTheme.titleLarge),
    ),
  );

  Widget _ratedCard() {
    final pick = library.nextRated();
    return _Card(
      key: puzzleNextCardKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _ThemesRow(
            library: library,
            onTap: library.setFailed || library.loadingSet ? null : _openThemes,
          ),
          if (pick == null)
            _Message(
              _ratedMessage(),
              onRetry: library.setFailed ? library.loadSet : null,
            )
          else
            _RatedPuzzle(puzzle: pick.puzzle, onSolve: _openRated),
        ],
      ),
    );
  }

  /// Why there is no rated puzzle to show.
  String _ratedMessage() {
    if (library.loadingSet) return 'Reading the puzzles…';
    if (library.setFailed) return 'Puzzles could not be loaded.';
    return 'No puzzles match these themes.';
  }

  /// The next of the user's own while one waits, then all of them by game.
  List<Widget> _mine() {
    final mine = library.mine;
    if (mine.isEmpty) {
      return const [
        _Card(
          child: _Message(
            'None yet. Analyze one of your games and its mistakes become '
            'puzzles here.',
          ),
        ),
      ];
    }
    final waiting = library.waitingMine();
    final solved = mine
        .where((p) => library.progress.cards[p.id]?.solved ?? false)
        .length;
    final rows = <Widget>[];
    String? gameId;
    for (final puzzle in mine) {
      final origin = puzzle.origin!;
      if (origin.gameId != gameId) {
        gameId = origin.gameId;
        rows.add(_GameHeading('${origin.white} vs ${origin.black}'));
      }
      rows.add(
        _MineRow(
          key: myPuzzleKey(puzzle.id),
          puzzle: puzzle,
          status: MineStatus.of(library, puzzle),
          onTap: () => _open(puzzle),
        ),
      );
    }
    return [
      if (waiting != null) ...[
        _Card(
          key: puzzleNextCardKey,
          child: _NextMine(
            puzzle: waiting,
            fresh: library.newMine,
            due: library.dueMine,
            onSolve: () => _open(waiting),
          ),
        ),
        const SizedBox(height: 8),
      ],
      SectionHeading(
        'All from your games',
        trailing: '$solved of ${mine.length} solved',
      ),
      ...rows,
    ];
  }
}

/// The rated puzzles' filter in a few words.
String filterText(PuzzleProgress progress) {
  final themes = shownThemes(progress.selectedThemes);
  return switch (themes.length) {
    0 => 'All themes',
    <= 2 => themes.map((t) => t.label).join(', '),
    final n => '$n themes',
  };
}

/// "+47 this week", or null when the rating has not moved.
String? weekText(PuzzleProgress progress, DateTime now) {
  final week = progress.weekChange(now);
  return week == 0 ? null : '${signed(week)} this week';
}

/// With a real minus sign: "+14", "−13".
String signed(int n) => n < 0 ? '−${-n}' : '+$n';

/// Up in primary, down in error.
Color changeColor(int change, ColorScheme scheme) => change > 0
    ? scheme.primary
    : change < 0
    ? scheme.error
    : scheme.onSurfaceVariant;

String toMoveText(Side side) =>
    side == Side.white ? 'White to move' : 'Black to move';

/// Where one of the user's own puzzles stands.
enum MineStatus {
  fresh('New'),
  due('Due again'),
  solved('Solved'),
  failed('Failed');

  const MineStatus(this.label);

  final String label;

  static MineStatus of(PuzzleLibrary library, Puzzle puzzle) {
    final card = library.progress.cards[puzzle.id];
    if (card == null) return fresh;
    if (card.isDue(library.now)) return due;
    return card.solved ? solved : failed;
  }

  Color color(ColorScheme scheme) => switch (this) {
    fresh || due => scheme.tertiary,
    solved => scheme.primary,
    failed => scheme.error,
  };
}

/// The rating, this week's change and how many are solved. Opens the rating.
class _StatsRow extends StatelessWidget {
  const _StatsRow({
    required this.progress,
    required this.now,
    required this.onTap,
  });

  final PuzzleProgress progress;
  final DateTime now;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final rated = progress.ratedCount;
    final week = progress.weekChange(now);
    final line = hairline(scheme);
    return InkWell(
      key: puzzleRatingRowKey,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 12, 12),
        child: Row(
          children: [
            Expanded(
              child: _Stat(label: 'Rating', value: '${progress.shownRating}'),
            ),
            Expanded(
              child: _Stat(
                label: 'This week',
                value: rated == 0
                    ? '–'
                    : week == 0
                    ? '0'
                    : signed(week),
                color: week == 0 ? null : changeColor(week, scheme),
                divider: line,
              ),
            ),
            Expanded(
              child: _Stat(
                label: 'Total solved',
                value: rated == 0 ? '–' : groupedCount(progress.solvedCount),
                divider: line,
              ),
            ),
            Icon(Icons.chevron_right, size: 20, color: scheme.outline),
          ],
        ),
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({
    required this.label,
    required this.value,
    this.color,
    this.divider,
  });

  final String label;
  final String value;
  final Color? color;
  final BorderSide? divider;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return MergeSemantics(
      child: Container(
        padding: EdgeInsets.only(left: divider == null ? 0 : 16),
        decoration: divider == null
            ? null
            : BoxDecoration(border: Border(left: divider!)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(label, maxLines: 1, style: mutedText(theme)),
            ),
            // Gives way to large text rather than overflowing.
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                value,
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w500,
                  color: color,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Rated or Your games, always in the same place.
class _KindSwitch extends StatelessWidget {
  const _KindSwitch({
    required this.kind,
    required this.waiting,
    required this.onPick,
  });

  final PuzzleKind kind;
  final int waiting;
  final ValueChanged<PuzzleKind> onPick;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      child: Material(
        color: scheme.surfaceContainerLow,
        shape: cardShape(scheme),
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: Row(
            children: [
              _option(context, PuzzleKind.rated, 'Rated'),
              const SizedBox(width: 4),
              _option(
                context,
                PuzzleKind.mine,
                waiting == 0 ? 'Your games' : 'Your games · $waiting',
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _option(BuildContext context, PuzzleKind option, String label) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final on = option == kind;
    final radius = BorderRadius.circular(8);
    return Expanded(
      child: Semantics(
        button: true,
        selected: on,
        child: Material(
          color: on
              ? scheme.surfaceContainerHighest
              : scheme.surfaceContainerHighest.withValues(alpha: 0),
          borderRadius: radius,
          child: InkWell(
            key: puzzleKindKey(option),
            borderRadius: radius,
            onTap: () => onPick(option),
            child: Container(
              constraints: const BoxConstraints(minHeight: 40),
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall?.copyWith(
                  color: on ? scheme.onSurface : scheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Material(
        color: scheme.surfaceContainerLow,
        shape: cardShape(scheme),
        clipBehavior: Clip.antiAlias,
        child: child,
      ),
    );
  }
}

/// Said in place of a puzzle.
class _Message extends StatelessWidget {
  const _Message(this.text, {this.onRetry});

  final String text;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          Expanded(
            child: Text(
              text,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          if (onRetry != null)
            TextButton(onPressed: onRetry, child: const Text('Try again')),
        ],
      ),
    );
  }
}

/// The rated filter and how many puzzles match it.
class _ThemesRow extends StatelessWidget {
  const _ThemesRow({required this.library, required this.onTap});

  final PuzzleLibrary library;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return InkWell(
      key: puzzleThemesButtonKey,
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.fromLTRB(16, 0, 12, 0),
        child: Row(
          children: [
            Icon(Icons.filter_list, size: 18, color: scheme.onSurfaceVariant),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                filterText(library.progress),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall,
              ),
            ),
            if (onTap != null) ...[
              const SizedBox(width: 8),
              Text(
                groupedCount(library.matchingRated),
                semanticsLabel: '${library.matchingRated} puzzles',
                style: mutedText(theme),
              ),
            ],
            const SizedBox(width: 8),
            Icon(Icons.chevron_right, size: 20, color: scheme.outline),
          ],
        ),
      ),
    );
  }
}

/// The next rated puzzle on a full-width board.
class _RatedPuzzle extends StatelessWidget {
  const _RatedPuzzle({required this.puzzle, required this.onSolve});

  final Puzzle puzzle;
  final VoidCallback onSolve;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final start = puzzle.start;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          button: true,
          label: 'Solve this puzzle',
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onSolve,
            child: LayoutBuilder(
              builder: (context, constraints) => MiniBoard(
                fen: start.fen,
                lastMove: start.lastMove,
                orientation: puzzle.solver,
                size: constraints.maxWidth,
                radius: 0,
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(12).copyWith(left: 16),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  toMoveText(puzzle.solver),
                  style: theme.textTheme.titleSmall?.copyWith(fontSize: 15),
                ),
              ),
              const SizedBox(width: 12),
              _SolveButton(onPressed: onSolve, minWidth: 128),
            ],
          ),
        ),
      ],
    );
  }
}

class _SolveButton extends StatelessWidget {
  const _SolveButton({required this.onPressed, this.minWidth = 0});

  final VoidCallback onPressed;
  final double minWidth;

  @override
  Widget build(BuildContext context) => FilledButton(
    key: puzzleSolveKey,
    onPressed: onPressed,
    style: FilledButton.styleFrom(
      minimumSize: Size(minWidth, mainButtonHeight),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      textStyle: mainButtonText(Theme.of(context)),
    ),
    child: const Text('Solve', maxLines: 1),
  );
}

/// The one of the user's own to solve now.
class _NextMine extends StatelessWidget {
  const _NextMine({
    required this.puzzle,
    required this.fresh,
    required this.due,
    required this.onSolve,
  });

  final Puzzle puzzle;
  final int fresh;
  final int due;
  final VoidCallback onSolve;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final origin = puzzle.origin!;
    final start = puzzle.start;
    return InkWell(
      onTap: onSolve,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final board = (constraints.maxWidth * 0.48).clamp(96.0, 180.0);
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                MiniBoard(
                  fen: start.fen,
                  lastMove: start.lastMove,
                  orientation: puzzle.solver,
                  size: board,
                  radius: 8,
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minHeight: board),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              [
                                if (fresh > 0) '$fresh new',
                                if (due > 0) '$due due again',
                              ].join(' · '),
                              style: mutedText(theme)?.copyWith(
                                color: scheme.tertiary,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              origin.label,
                              style: theme.textTheme.titleMedium?.copyWith(
                                height: 20 / 16,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '${origin.white} vs ${origin.black}',
                              style: mutedText(theme),
                            ),
                            Text(
                              toMoveText(puzzle.solver),
                              style: mutedText(theme),
                            ),
                          ],
                        ),
                        Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: _SolveButton(onPressed: onSolve),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// The game the rows below were cut from.
class _GameHeading extends StatelessWidget {
  const _GameHeading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
    child: Text(text, style: mutedText(Theme.of(context))),
  );
}

/// One of the user's own puzzles. Open at any time, due or not.
class _MineRow extends StatelessWidget {
  const _MineRow({
    super.key,
    required this.puzzle,
    required this.status,
    required this.onTap,
  });

  final Puzzle puzzle;
  final MineStatus status;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final origin = puzzle.origin!;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          children: [
            MiniBoard(
              fen: puzzle.start.fen,
              orientation: puzzle.solver,
              size: 48,
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    origin.label,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      fontSize: 15,
                      height: 20 / 15,
                    ),
                  ),
                  Text(toMoveText(puzzle.solver), style: mutedText(theme)),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Text(
              status.label,
              style: theme.textTheme.labelLarge?.copyWith(
                color: status.color(theme.colorScheme),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
