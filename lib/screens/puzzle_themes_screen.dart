import 'package:flutter/material.dart';

import '../appearance/app_theme.dart';
import '../appearance/appearance_controller.dart';
import '../puzzles/puzzle_catalog.dart';
import '../puzzles/puzzle_library.dart';
import '../puzzles/puzzle_themes.dart';
import '../widgets/tactic_picture.dart';

const clearThemesKey = ValueKey('puzzleClearThemes');
const useThemesKey = ValueKey('puzzleUseThemes');
ValueKey<String> themeKey(String id) => ValueKey('puzzleTheme:$id');
ValueKey<ThemeGroup> themeTabKey(ThemeGroup group) => ValueKey(group);

/// "1,532".
String groupedCount(int n) =>
    '$n'.replaceAllMapped(RegExp(r'(?<=\d)(?=(\d{3})+$)'), (_) => ',');

/// "7.9k" from 1,000, "14k" from 10,000.
String compactCount(int n) {
  if (n < 1000) return '$n';
  final k = n / 1000;
  return n < 9950 ? '${k.toStringAsFixed(1)}k' : '${k.round()}k';
}

/// Picks which rated puzzles come up. Every tap applies at once.
class PuzzleThemesScreen extends StatefulWidget {
  const PuzzleThemesScreen({super.key, required this.library});

  final PuzzleLibrary library;

  @override
  State<PuzzleThemesScreen> createState() => _PuzzleThemesScreenState();
}

class _PuzzleThemesScreenState extends State<PuzzleThemesScreen> {
  PuzzleLibrary get library => widget.library;

  /// The counts, and the selection and catalog they were made for.
  FilterCounts? _counts;
  String _countsFor = '';
  PuzzleCatalog? _countsCatalog;

  /// Each theme's size in the whole set, which orders the mates: they never
  /// reshuffle as the selection changes.
  FilterCounts? _sizes;

  void _count() {
    final selected = library.progress.selectedThemes;
    final key = (selected.toList()..sort()).join(',');
    final catalog = library.catalog;
    if (!identical(catalog, _countsCatalog)) {
      _sizes = catalog.counts(const {});
    } else if (key == _countsFor) {
      return;
    }
    _counts = selected.isEmpty ? _sizes : catalog.counts(selected);
    _countsFor = key;
    _countsCatalog = catalog;
  }

  /// The themes of [group] the set has: mates by length, then the patterns
  /// by size; the rest in their own order.
  List<PuzzleTheme> _themes(ThemeGroup group, Set<String> available) {
    final themes = [
      for (final t in puzzleThemes)
        if (t.group == group && available.contains(t.id)) t,
    ];
    if (group != ThemeGroup.mates) return themes;
    final patterns = [
      for (final t in themes)
        if (!t.isMateIn) t,
    ]..sort((a, b) => _sizes!.of(b.id).compareTo(_sizes!.of(a.id)));
    return [...themes.where((t) => t.isMateIn), ...patterns];
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: library,
      builder: (context, _) {
        _count();
        final available = library.catalog.availableThemes;
        final groups = {
          for (final group in ThemeGroup.values)
            group: _themes(group, available),
        }..removeWhere((_, themes) => themes.isEmpty);
        return DefaultTabController(
          // A new set of tabs needs a new controller.
          key: ValueKey(groups.length),
          length: groups.length,
          child: Scaffold(
            appBar: AppBar(
              leading: const CloseButton(),
              title: const Text('Themes'),
              actions: [
                if (library.progress.selectedThemes.isNotEmpty)
                  TextButton(
                    key: clearThemesKey,
                    onPressed: library.clearThemes,
                    child: const Text('Clear'),
                  ),
                const SizedBox(width: 8),
              ],
              bottom: groups.isEmpty ? null : _tabs(context, groups),
            ),
            body: groups.isEmpty
                ? Center(
                    child: Text(
                      library.loadingSet
                          ? 'Reading the puzzles…'
                          : 'Puzzles could not be loaded.',
                    ),
                  )
                : TabBarView(
                    children: [
                      for (final MapEntry(key: group, value: themes)
                          in groups.entries)
                        _page(context, group, themes),
                    ],
                  ),
            bottomNavigationBar: _bottom(context),
          ),
        );
      },
    );
  }

  TabBar _tabs(
    BuildContext context,
    Map<ThemeGroup, List<PuzzleTheme>> groups,
  ) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final selected = library.progress.selectedThemes;
    return TabBar(
      isScrollable: true,
      tabAlignment: TabAlignment.start,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      labelPadding: const EdgeInsets.symmetric(horizontal: 12),
      indicatorSize: TabBarIndicatorSize.tab,
      indicator: UnderlineTabIndicator(
        borderSide: BorderSide(width: 2, color: scheme.primary),
      ),
      dividerColor: scheme.onSurface.withValues(alpha: 0.1),
      unselectedLabelColor: scheme.onSurfaceVariant,
      tabs: [
        for (final MapEntry(key: group, value: themes) in groups.entries)
          Tab(
            key: themeTabKey(group),
            height: 46,
            child: Row(
              children: [
                Text(group.label),
                if (themes.where((t) => selected.contains(t.id)).length
                    case final n when n > 0) ...[
                  const SizedBox(width: 6),
                  Badge(
                    backgroundColor: scheme.primaryContainer,
                    textColor: scheme.onPrimaryContainer,
                    largeSize: 18,
                    label: Text('$n'),
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }

  Widget _page(
    BuildContext context,
    ThemeGroup group,
    List<PuzzleTheme> themes,
  ) {
    const gap = 16.0;
    final pictured = [
      for (final t in themes)
        if (tacticPictures.containsKey(t.id)) t,
    ];
    final rows = [
      for (final t in themes)
        if (!tacticPictures.containsKey(t.id)) t,
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth - 2 * gap;
        final columns = ((width + gap) / (200 + gap)).ceil().clamp(1, 6);
        final tile = (width - (columns - 1) * gap) / columns;
        final label = MediaQuery.textScalerOf(context).scale(20) + 20;
        return CustomScrollView(
          key: PageStorageKey(group),
          slivers: [
            if (pictured.isNotEmpty)
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(gap, gap, gap, 0),
                sliver: SliverGrid.builder(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    mainAxisSpacing: gap,
                    crossAxisSpacing: gap,
                    mainAxisExtent: tile / 2 + label,
                  ),
                  itemCount: pictured.length,
                  itemBuilder: (context, i) => _Tile(
                    key: themeKey(pictured[i].id),
                    theme: pictured[i],
                    count: _counts!.of(pictured[i].id),
                    selected: _isSelected(pictured[i]),
                    onTap: _onTap(pictured[i]),
                  ),
                ),
              ),
            SliverPadding(
              padding: const EdgeInsets.symmetric(vertical: gap),
              sliver: SliverList.builder(
                itemCount: rows.length,
                itemBuilder: (context, i) => _Row(
                  key: themeKey(rows[i].id),
                  theme: rows[i],
                  count: _counts!.of(rows[i].id),
                  selected: _isSelected(rows[i]),
                  onTap: _onTap(rows[i]),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  bool _isSelected(PuzzleTheme theme) =>
      library.progress.selectedThemes.contains(theme.id);

  /// Null for a theme that would leave nothing to solve.
  VoidCallback? _onTap(PuzzleTheme theme) =>
      _isSelected(theme) || _counts!.of(theme.id) > 0
      ? () => library.toggleTheme(theme.id)
      : null;

  Widget _bottom(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final n = _counts?.matching ?? 0;
    final all = library.progress.selectedThemes.isEmpty;
    return Material(
      color: scheme.surfaceContainerLow,
      shape: Border(
        top: BorderSide(color: scheme.onSurface.withValues(alpha: 0.06)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              FilledButton(
                key: useThemesKey,
                onPressed: all || n > 0 ? () => Navigator.pop(context) : null,
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, mainButtonHeight),
                  textStyle: mainButtonText(theme)?.copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                child: Text(
                  all
                      ? 'Use all puzzles'
                      : n == 0
                      ? 'No puzzles match'
                      : n == 1
                      ? 'Use 1 puzzle'
                      : 'Use ${groupedCount(n)} puzzles',
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A tactic with a picture of its idea.
class _Tile extends StatelessWidget {
  const _Tile({
    super.key,
    required this.theme,
    required this.count,
    required this.selected,
    required this.onTap,
  });

  final PuzzleTheme theme;
  final int count;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      enabled: onTap != null,
      child: Opacity(
        opacity: onTap == null ? 0.38 : 1,
        child: Material(
          color: selected ? scheme.primaryContainer : scheme.surfaceContainer,
          borderRadius: BorderRadius.circular(12),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: DecoratedBox(
              position: DecorationPosition.foreground,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: selected
                    ? Border.all(width: 2, color: scheme.primary)
                    : null,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AspectRatio(
                    aspectRatio: 2,
                    child: TacticPicture(
                      tacticPictures[theme.id]!,
                      appearance: AppearanceScope.of(context),
                    ),
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              theme.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: text.bodyMedium?.copyWith(
                                letterSpacing: 0,
                                color: selected
                                    ? scheme.onPrimaryContainer
                                    : null,
                              ),
                            ),
                          ),
                          const SizedBox(width: 4),
                          _Count(
                            count,
                            color: selected ? scheme.primary : scheme.outline,
                            size: 13,
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    super.key,
    required this.theme,
    required this.count,
    required this.selected,
    required this.onTap,
  });

  final PuzzleTheme theme;
  final int count;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Opacity(
      opacity: onTap == null ? 0.38 : 1,
      child: MergeSemantics(
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 52),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  SizedBox(
                    width: 20,
                    height: 20,
                    child: IgnorePointer(
                      child: Checkbox(
                        value: selected,
                        onChanged: onTap == null ? null : (_) {},
                        side: BorderSide(width: 2, color: scheme.outline),
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        visualDensity: VisualDensity.compact,
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Text(
                      theme.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodyLarge,
                    ),
                  ),
                  _Count(count, color: scheme.outline, size: 14),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Count extends StatelessWidget {
  const _Count(this.count, {required this.color, required this.size});

  final int count;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => Text(
    compactCount(count),
    style: TextStyle(
      fontSize: size,
      color: color,
      fontFeatures: const [FontFeature.tabularFigures()],
    ),
  );
}
