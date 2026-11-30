/// Every puzzle the app can serve: the bundled rated set, with its theme
/// filter and the pick near the user's rating, and the user's own, on their
/// repeat schedule. The two never mix. Pure Dart.
library;

import 'dart:math' as math;

import 'puzzle.dart';
import 'puzzle_progress.dart';
import 'puzzle_set.dart';
import 'puzzle_themes.dart';

/// The rating windows the pick tries in turn, in points either side of the
/// user's rating; null is any rating.
const List<int?> ratingWindows = [200, 400, 800, null];

/// A random pick, and whether every puzzle the filter matches had already
/// been tried.
class PuzzlePick {
  const PuzzlePick(this.puzzle, {this.repeat = false});

  final Puzzle puzzle;
  final bool repeat;
}

/// The filter's match count and each chip's facet count: how many puzzles
/// would match with that chip added, its own group's other picks ignored.
class FilterCounts {
  const FilterCounts(this.matching, this.byTheme);

  final int matching;
  final Map<String, int> byTheme;

  int of(String themeId) => byTheme[themeId] ?? 0;
}

class PuzzleCatalog {
  PuzzleCatalog(this.set, this.mine) {
    for (var i = 0; i < set.themeIds.length; i++) {
      final group = themeOf(set.themeIds[i])?.group;
      _groupOfBit.add(group);
      if (group != null) {
        _groupMask[group] = (_groupMask[group] ?? 0) | (1 << i);
      }
    }
  }

  final PuzzleSet set;

  /// The puzzles from the user's games, newest first.
  final List<Puzzle> mine;

  final List<ThemeGroup?> _groupOfBit = [];
  final Map<ThemeGroup, int> _groupMask = {};

  /// Every theme some bundled puzzle has.
  Set<String> get availableThemes => {
    for (final id in set.themeIds)
      if (themeOf(id) != null) id,
  };

  /// The selected themes, grouped.
  static Map<ThemeGroup, Set<String>> _grouped(Set<String> selected) {
    final groups = <ThemeGroup, Set<String>>{};
    for (final id in selected) {
      final group = themeOf(id)?.group;
      if (group != null) (groups[group] ??= {}).add(id);
    }
    return groups;
  }

  /// [selected] as one bit mask per group, over the bundled set's bits.
  Map<ThemeGroup, int> _masks(Map<ThemeGroup, Set<String>> groups) => {
    for (final e in groups.entries)
      e.key: e.value.fold(0, (mask, id) => mask | set.bitOf(id)),
  };

  FilterCounts counts(Set<String> selected) {
    final groups = _grouped(selected);
    final masks = _masks(groups);
    final byTheme = <String, int>{};
    var matching = 0;

    for (var i = 0; i < set.length; i++) {
      final mask = set.themeMaskAt(i);
      ThemeGroup? failed;
      var failures = 0;
      for (final e in masks.entries) {
        if (mask & e.value == 0) {
          failures++;
          failed = e.key;
          if (failures > 1) break;
        }
      }
      if (failures > 1) continue;
      if (failures == 0) matching++;
      // Count the puzzle for each of its themes the facet would admit: all
      // of them when it matches, else only those in the one failed group.
      var bits = mask;
      while (bits != 0) {
        final low = bits & -bits;
        final bit = low.bitLength - 1;
        bits ^= low;
        final group = _groupOfBit[bit];
        if (group == null) continue;
        if (failures == 0 || group == failed) {
          final id = set.themeIds[bit];
          byTheme[id] = (byTheme[id] ?? 0) + 1;
        }
      }
    }
    return FilterCounts(matching, byTheme);
  }

  /// The puzzles from the user's games due again, oldest due first.
  List<Puzzle> dueMine(PuzzleProgress progress, DateTime now) {
    final due =
        [
          for (final p in mine)
            if (progress.cards[p.id]?.isDue(now) ?? false) p,
        ]..sort(
          (a, b) =>
              progress.cards[a.id]!.due.compareTo(progress.cards[b.id]!.due),
        );
    return due;
  }

  /// Puzzles from the user's games never finished.
  int unattemptedMine(PuzzleProgress progress) =>
      mine.where((p) => !progress.attempted(p.id)).length;

  /// The puzzle from the user's games to solve now: the one due longest,
  /// else the newest never tried. Null when none is waiting.
  Puzzle? waitingMine(PuzzleProgress progress, DateTime now, {String? lastId}) {
    for (final p in [
      ...dueMine(progress, now),
      ...mine.where((p) => !progress.attempted(p.id)),
    ]) {
      if (p.id != lastId) return p;
    }
    return null;
  }

  /// A random bundled puzzle for [selected]: one never tried, near
  /// [PuzzleProgress.rating] (the window widening when empty), then failed
  /// ones, then solved ones as a repeat. Never [lastId]. Null when nothing
  /// matches.
  PuzzlePick? pick(
    Set<String> selected,
    PuzzleProgress progress, {
    required math.Random random,
    String? lastId,
  }) {
    final masks = _masks(_grouped(selected));
    bool matchesAt(int i) {
      final mask = set.themeMaskAt(i);
      for (final m in masks.values) {
        if (mask & m == 0) return false;
      }
      return true;
    }

    final rating = progress.shownRating;
    for (final tier in const [_Tier.fresh, _Tier.failed, _Tier.solved]) {
      for (final window in ratingWindows) {
        final pool = <int>[];
        for (var i = 0; i < set.length; i++) {
          if (window != null && (set.ratingAt(i) - rating).abs() > window) {
            continue;
          }
          if (!matchesAt(i)) continue;
          final id = set.idAt(i);
          if (id == lastId) continue;
          final result = progress.results[id];
          final inTier = switch (tier) {
            _Tier.fresh => result == null,
            _Tier.failed => result == false,
            _Tier.solved => result == true,
          };
          if (inTier) pool.add(i);
        }
        if (pool.isEmpty) continue;
        final index = pool[random.nextInt(pool.length)];
        return PuzzlePick(
          Puzzle.bundled(set.puzzleAt(index)),
          repeat: tier != _Tier.fresh,
        );
      }
    }
    return null;
  }

  /// The puzzle with [id] from either source, or null.
  Puzzle? byId(String id) {
    for (final p in mine) {
      if (p.id == id) return p;
    }
    final index = set.indexOf(id);
    return index < 0 ? null : Puzzle.bundled(set.puzzleAt(index));
  }
}

enum _Tier { fresh, failed, solved }
