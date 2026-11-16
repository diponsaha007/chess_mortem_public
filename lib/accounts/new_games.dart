import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../logging/app_log.dart';
import '../model/saved_game.dart';
import 'game_lookup.dart';
import 'player_account.dart';

/// Per account, the end time of the newest game already offered and dealt
/// with, saved in UTC so a change of time zone moves nothing. A class so
/// tests can substitute one.
class SeenStore {
  const SeenStore();

  static const _key = 'new_games_seen';

  /// Unreadable storage reads as nothing seen.
  Future<Map<String, DateTime>> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final json = jsonDecode(prefs.getString(_key) ?? '{}');
      if (json is! Map) return {};
      return {
        for (final MapEntry(:key, :value) in json.entries)
          if (key is String &&
              value is String &&
              DateTime.tryParse(value) != null)
            key: DateTime.parse(value),
      };
    } catch (_) {
      return {};
    }
  }

  Future<void> save(Map<String, DateTime> marks) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _key,
        jsonEncode({
          for (final MapEntry(:key, :value) in marks.entries)
            key: value.toUtc().toIso8601String(),
        }),
      );
    } catch (_) {} // the same games are offered again next start
  }
}

/// Games the user finished since the last visit, checked when the library
/// opens. Nothing runs in the background.
class NewGames extends ChangeNotifier {
  NewGames({
    required this.lookup,
    this.store = const SeenStore(),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final GameLookup lookup;
  final SeenStore store;
  final DateTime Function() _clock;

  /// How many the library lists before "More new games".
  static const shown = 3;

  /// The most it lists after "More new games". The rest wait their turn:
  /// each game stays until it is opened, so the list refills.
  static const most = 5;

  /// An account checked for the first time offers only its latest games,
  /// and only recent ones, never its history.
  static const firstCount = 2;
  static const firstWindow = Duration(days: 3);

  /// How many of an account's latest games are asked for. Games are listed
  /// by when they started, so a long game that just ended needs some room.
  static const asked = 20;

  List<RemoteGame> _games = const [];

  /// The newest game found per account, which the seen mark moves to once
  /// all of that account's games are dealt with.
  Map<String, DateTime> _newest = const {};

  bool _checking = false;

  /// A check asked for while one was running, run when it ends.
  ({List<PlayerAccount> accounts, bool Function(SavedGame) isSaved})? _again;

  bool _disposed = false;

  /// Every game found, newest first.
  List<RemoteGame> get games => _games;

  /// Asks each account that can be looked up, one at a time. A failure is
  /// logged and that account skipped. [isSaved] leaves out games already
  /// in the library. Asked again while running, it runs once more after.
  Future<void> check(
    List<PlayerAccount> accounts, {
    required bool Function(SavedGame game) isSaved,
  }) async {
    if (_checking) {
      _again = (accounts: accounts, isSaved: isSaved);
      return;
    }
    _checking = true;
    try {
      await _check(accounts, isSaved);
    } finally {
      _checking = false;
    }
    final again = _again;
    _again = null;
    if (again != null && !_disposed) {
      await check(again.accounts, isSaved: again.isSaved);
    }
  }

  Future<void> _check(
    List<PlayerAccount> accounts,
    bool Function(SavedGame game) isSaved,
  ) async {
    final marks = await store.load();
    final found = <RemoteGame>[];
    final newest = <String, DateTime>{};
    for (final account in accounts.where((a) => a.site.canLookUp)) {
      if (_disposed) return;
      final mark = marks[account.key];
      final cutoff = mark ?? _clock().subtract(firstWindow);
      try {
        final games =
            (await lookup.recentGames(
                account,
                max: asked,
              )).where((g) => g.endedAt.isAfter(cutoff)).toList()
              ..sort((a, b) => b.endedAt.compareTo(a.endedAt));
        var offered = 0;
        for (final game in games) {
          if (mark == null && offered == firstCount) break;
          final fingerprint = game.game.fingerprint;
          if (isSaved(game.game) ||
              found.any((g) => g.game.fingerprint == fingerprint)) {
            continue;
          }
          found.add(game);
          offered++;
          final latest = newest[account.key];
          if (latest == null || game.endedAt.isAfter(latest)) {
            newest[account.key] = game.endedAt;
          }
        }
      } on LookupError catch (e) {
        AppLog.instance.warn(
          'accounts',
          'new games for ${account.site.label}: ${e.failure.name}',
        );
      }
    }
    if (_disposed) return;
    found.sort((a, b) => b.endedAt.compareTo(a.endedAt));
    _games = found;
    _newest = newest;
    notifyListeners();
  }

  /// The game with [fingerprint] was opened, from this list or anywhere
  /// else, however its PGN was worded. Once
  /// none of its account's games is left, that account's mark moves past
  /// them, so a game later deleted from the library is not offered again.
  Future<void> opened(String fingerprint) async {
    final game = _games
        .where((g) => g.game.fingerprint == fingerprint)
        .firstOrNull;
    if (game == null) return;
    final key = game.account.key;
    _games = [
      for (final g in _games)
        if (g != game) g,
    ];
    notifyListeners();
    if (_games.any((g) => g.account.key == key)) return;
    final newest = _newest[key];
    if (newest == null) return;
    final marks = await store.load();
    marks[key] = newest;
    await store.save(marks);
  }

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
