import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../logging/app_log.dart';
import 'game_puzzle_builder.dart';
import 'puzzle.dart';
import 'puzzle_catalog.dart';
import 'puzzle_progress.dart';
import 'puzzle_repeats.dart';
import 'puzzle_set.dart';

/// Keeps the puzzle files: the user's record and the puzzles cut from their
/// games. Files, written beside the real one and renamed over it, like the
/// analysis files. A class so tests can point it at a temporary folder.
class PuzzleStore {
  PuzzleStore({Future<Directory> Function()? directory})
    : _directory = directory ?? _defaultDirectory;

  final Future<Directory> Function() _directory;

  static Future<Directory> _defaultDirectory() async {
    final support = await getApplicationSupportDirectory();
    return Directory('${support.path}/puzzles');
  }

  /// The file's JSON, or null when there is none. Throws when it exists
  /// but cannot be read, so a damaged record is never saved over.
  Future<Object?> read(String name) async {
    final file = File('${(await _directory()).path}/$name.json');
    if (!await file.exists()) return null;
    return jsonDecode(await file.readAsString());
  }

  Future<void> write(String name, Object? json) async {
    final directory = await _directory();
    await directory.create(recursive: true);
    final file = File('${directory.path}/$name.json');
    final scratch = File('${file.path}.tmp');
    await scratch.writeAsString(jsonEncode(json), flush: true);
    await scratch.rename(file.path);
  }
}

/// What one game's build gave, for the board's snackbar.
class GamePuzzleBuild {
  const GamePuzzleBuild(this.gameId, this.puzzles);

  final String gameId;
  final List<Puzzle> puzzles;
}

/// The puzzles section's state: the bundled set (decoded off the main
/// isolate), the user's own puzzles and their record. Screens listen to it.
class PuzzleLibrary extends ChangeNotifier {
  PuzzleLibrary({
    PuzzleStore? store,
    Future<Uint8List> Function()? loadSet,
    @visibleForTesting PuzzleSet? set,
    DateTime Function()? clock,
    math.Random? random,
  }) : _store = store ?? PuzzleStore(),
       _loadSet = loadSet,
       _set = set,
       _clock = clock ?? DateTime.now,
       _random = random ?? math.Random();

  final PuzzleStore _store;
  final Future<Uint8List> Function()? _loadSet;
  final DateTime Function() _clock;
  final math.Random _random;

  PuzzleSet? _set;
  bool _setFailed = false;
  List<Puzzle> _mine = [];
  Map<String, int> _builtGames = {};
  PuzzleProgress progress = PuzzleProgress();
  PuzzleCatalog? _catalog;

  /// The last build that gave puzzles; the board shows a snackbar for it.
  final ValueNotifier<GamePuzzleBuild?> lastBuild = ValueNotifier(null);

  DateTime get now => _clock();

  /// The bundled set is still being read.
  bool get loadingSet => _set == null && !_setFailed;

  /// The bundled set could not be read: only the user's own puzzles work.
  bool get setFailed => _setFailed;

  List<Puzzle> get mine => _mine;

  PuzzleCatalog get catalog =>
      _catalog ??= PuzzleCatalog(_set ?? PuzzleSet.empty(), _mine);

  /// Reads the user's files; the bundled set follows in the background.
  Future<void> load() async {
    progress = PuzzleProgress.fromJson(await _readOrKeep('progress'));
    final mine = await _readOrKeep('mine');
    if (mine is Map) {
      final puzzles = mine['puzzles'];
      final built = mine['built'];
      _mine = puzzles is List
          ? [for (final p in puzzles) ?Puzzle.fromJson(p)]
          : [];
      _builtGames = built is Map
          ? {
              for (final e in built.entries)
                if (e.value is int) '${e.key}': e.value as int,
            }
          : {};
    }
    final stored = _mine.length;
    _mine = withoutRepeats(_mine, progress);
    if (_mine.length != stored) {
      unawaited(_saveMine());
      _saveProgress();
    }
    _catalog = null;
    notifyListeners();
    if (_set == null) unawaited(loadSet());
  }

  /// Files that exist but could not be read: never written over, so the
  /// record is still there for a later build that can read it.
  final Set<String> _unreadable = {};

  Future<Object?> _readOrKeep(String name) async {
    try {
      return await _store.read(name);
    } catch (e) {
      _unreadable.add(name);
      AppLog.instance.error('puzzles', 'could not read $name: $e');
      return null;
    }
  }

  /// Decodes the bundled set on another isolate. Also the screen's Try
  /// again.
  Future<void> loadSet() async {
    final loader = _loadSet;
    if (loader == null) {
      _setFailed = true;
      notifyListeners();
      return;
    }
    _setFailed = false;
    notifyListeners();
    try {
      final bytes = await loader();
      final set = await Isolate.run(() => PuzzleSet.decode(bytes));
      if (set.isEmpty) throw const FormatException('no puzzles in the file');
      _set = set;
      AppLog.instance.info('puzzles', 'read ${set.length} puzzles');
    } catch (e) {
      _setFailed = true;
      AppLog.instance.error('puzzles', 'could not read the puzzles: $e');
    }
    _catalog = null;
    _nextRated = null;
    _matchingRated = null;
    notifyListeners();
  }

  /// Whether [gameId] was built by the current rules.
  bool isBuilt(String gameId) => (_builtGames[gameId] ?? 0) >= builderVersion;

  /// Replaces [gameId]'s puzzles with [puzzles], newest game first. Those of
  /// a game that was deleted and added again keep their record.
  Future<void> addGamePuzzles(String gameId, List<Puzzle> puzzles) async {
    _mine = withoutRepeats([
      ...puzzles,
      for (final p in _mine)
        if (p.origin?.gameId != gameId) p,
    ], progress);
    _builtGames[gameId] = builderVersion;
    _catalog = null;
    final fresh = [
      for (final p in _mine)
        if (p.origin?.gameId == gameId && !progress.attempted(p.id)) p,
    ];
    AppLog.instance.info(
      'puzzles',
      'game $gameId gave ${puzzles.length} puzzles, ${fresh.length} to solve',
    );
    if (fresh.isNotEmpty) lastBuild.value = GamePuzzleBuild(gameId, fresh);
    notifyListeners();
    _saveProgress();
    await _saveMine();
  }

  int? _matchingRated;

  /// How many rated puzzles the theme filter leaves.
  int get matchingRated =>
      _matchingRated ??= catalog.counts(progress.selectedThemes).matching;

  PuzzlePick? _nextRated;

  /// The rated puzzle to solve next. Kept until it is tried or the filter
  /// changes, so the one on the Puzzles screen stays put. [lastId] is the
  /// puzzle just played, never served twice running.
  PuzzlePick? nextRated({String? lastId}) {
    if (_nextRated == null || _nextRated!.puzzle.id == lastId) {
      _nextRated = catalog.pick(
        progress.selectedThemes,
        progress,
        random: _random,
        lastId: lastId,
      );
    }
    return _nextRated;
  }

  /// The puzzle from the user's games waiting longest, or null.
  Puzzle? waitingMine({String? lastId}) =>
      catalog.waitingMine(progress, now, lastId: lastId);

  AttemptOutcome record(
    Puzzle puzzle, {
    required bool solved,
    required bool hinted,
    required bool practice,
  }) {
    final outcome = progress.record(
      puzzle,
      solved: solved,
      hinted: hinted,
      practice: practice,
      now: now,
    );
    // The next one is picked near the rating as it is now.
    if (outcome.rated || _nextRated?.puzzle.id == puzzle.id) _nextRated = null;
    notifyListeners();
    _saveProgress();
    return outcome;
  }

  void toggleTheme(String id) {
    final selected = progress.selectedThemes;
    if (!selected.remove(id)) selected.add(id);
    _nextRated = null;
    _matchingRated = null;
    notifyListeners();
    _saveProgress();
  }

  void clearThemes() {
    if (progress.selectedThemes.isEmpty) return;
    progress.selectedThemes.clear();
    _nextRated = null;
    _matchingRated = null;
    notifyListeners();
    _saveProgress();
  }

  /// Puzzles from the user's games never tried, and those due again.
  int get newMine => catalog.unattemptedMine(progress);
  int get dueMine => catalog.dueMine(progress, now).length;

  /// Both: the tab's badge.
  int get waitingMineCount => newMine + dueMine;

  Future<void> _saves = Future.value();

  void _saveProgress() {
    if (_unreadable.contains('progress')) return;
    _enqueue(() => _store.write('progress', progress.toJson()));
  }

  Future<void> _saveMine() {
    if (_unreadable.contains('mine')) return Future.value();
    final json = {
      'version': 1,
      'built': _builtGames,
      'puzzles': [for (final p in _mine) p.toJson()],
    };
    return _enqueue(() => _store.write('mine', json));
  }

  /// Writes one at a time, in order; a failed write is logged, not thrown.
  Future<void> _enqueue(Future<void> Function() write) => _saves = _saves.then(
    (_) => write().catchError((Object e) {
      AppLog.instance.error('puzzles', 'could not save: $e');
    }),
  );

  /// Waits for pending writes (tests).
  @visibleForTesting
  Future<void> flush() => _saves;

  @override
  void dispose() {
    lastBuild.dispose();
    super.dispose();
  }
}
