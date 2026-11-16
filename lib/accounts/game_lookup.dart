import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../model/saved_game.dart';
import 'player_account.dart';

/// One finished game found online, parsed as a library entry would be.
class RemoteGame {
  const RemoteGame({
    required this.account,
    required this.game,
    required this.startedAt,
    required this.endedAt,
    DateTime? listedAt,
    this.timeControl,
  }) : listedAt = listedAt ?? startedAt;

  /// The account it was found under.
  final PlayerAccount account;

  /// The PGN and the facts a card shows. Its id is not a library id.
  final SavedGame game;
  final DateTime startedAt;
  final DateTime endedAt;

  /// The time its site lists games by, newest first: the start on one site,
  /// the end on the other. Pages are cut on it.
  final DateTime listedAt;

  /// "Blitz 5+0", when known.
  final String? timeControl;

  String get pgn => game.pgn;
}

enum LookupFailure {
  notFound('No player by that name.'),
  busy('Too many requests. Try again in a minute.'),
  offline('Could not reach the site. Check your connection.'),
  unreadable('The site sent something unexpected. Try again later.');

  const LookupFailure(this.message);

  final String message;
}

class LookupError implements Exception {
  const LookupError(this.failure);

  final LookupFailure failure;

  @override
  String toString() => 'LookupError(${failure.name})';
}

/// Reads an account's recent finished games over the sites' public APIs.
/// Requests go one at a time, as both sites ask.
class GameLookup {
  GameLookup({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  static const _timeout = Duration(seconds: 20);
  static const _headers = {
    'User-Agent':
        'ChessMortem (+https://github.com/diponsaha007/chess_mortem_public)',
  };

  /// How many monthly archives are read for one page once games are found,
  /// and at most when none are.
  static const archiveMonths = 3;
  static const maxArchiveMonths = 12;

  /// The newest standard games of [account], at most [max], newest first by
  /// [RemoteGame.listedAt]. With [before], only games listed before it: the
  /// next page.
  Future<List<RemoteGame>> recentGames(
    PlayerAccount account, {
    int max = 20,
    DateTime? before,
  }) async {
    if (!account.site.canLookUp || !isValidUsername(account.name)) {
      throw const LookupError(LookupFailure.notFound);
    }
    final games = switch (account.site) {
      GameSite.lichess => await _lichess(account, max, before),
      GameSite.chessCom => await _chessCom(account, max, before),
      GameSite.other => const <RemoteGame>[],
    };
    games.sort((a, b) => b.listedAt.compareTo(a.listedAt));
    return games.take(max).toList();
  }

  void dispose() => _client.close();

  Future<List<RemoteGame>> _lichess(
    PlayerAccount account,
    int max,
    DateTime? before,
  ) async {
    final uri = Uri.https('lichess.org', '/api/games/user/${account.name}', {
      'max': '$max',
      'pgnInJson': 'true',
      'perfType': 'ultraBullet,bullet,blitz,rapid,classical,correspondence',
      if (before != null) 'until': '${before.millisecondsSinceEpoch - 1}',
    });
    final body = await _get(uri, accept: 'application/x-ndjson');
    final games = <RemoteGame>[];
    for (final line in const LineSplitter().convert(body)) {
      if (line.trim().isEmpty) continue;
      final json = _decode(line);
      if (json is! Map || json['variant'] != 'standard') continue;
      final pgn = json['pgn'];
      final started = _millis(json['createdAt']);
      final ended = _millis(json['lastMoveAt']) ?? started;
      if (pgn is! String || started == null || ended == null) continue;
      final game = SavedGame.fromPgn(pgn);
      if (game == null) continue;
      games.add(
        RemoteGame(
          account: account,
          game: game,
          startedAt: started,
          endedAt: ended,
          timeControl: _lichessClock(json),
        ),
      );
    }
    return games;
  }

  Future<List<RemoteGame>> _chessCom(
    PlayerAccount account,
    int max,
    DateTime? before,
  ) async {
    final name = account.name.toLowerCase();
    final index = _decode(
      await _get(
        Uri.https('api.chess.com', '/pub/player/$name/games/archives'),
      ),
    );
    final archives = index is Map ? index['archives'] : null;
    if (archives is! List) throw const LookupError(LookupFailure.unreadable);

    // Archives are monthly, by the month a game ended, in UTC, and listed
    // only for months with games: a long break costs nothing.
    final games = <RemoteGame>[];
    var read = 0;
    for (final url in archives.whereType<String>().toList().reversed) {
      final month = _archiveMonth(url);
      if (month == null) continue;
      if (before != null && !month.isBefore(before)) continue;
      final uri = Uri.tryParse(url);
      if (uri == null || uri.host != 'api.chess.com') continue;
      final page = _decode(await _get(uri));
      read++;
      final list = page is Map ? page['games'] : null;
      if (list is List) {
        for (final json in list) {
          final game = _chessComGame(account, json);
          if (game == null) continue;
          if (before != null && !game.listedAt.isBefore(before)) continue;
          games.add(game);
        }
      }
      if (games.length >= max ||
          (games.isNotEmpty && read >= archiveMonths) ||
          read >= maxArchiveMonths) {
        break;
      }
    }
    return games;
  }

  static RemoteGame? _chessComGame(PlayerAccount account, Object? json) {
    if (json is! Map || json['rules'] != 'chess') return null;
    final pgn = json['pgn'];
    final ended = _seconds(json['end_time']);
    if (pgn is! String || ended == null) return null;
    final game = SavedGame.fromPgn(pgn);
    if (game == null) return null;
    return RemoteGame(
      account: account,
      game: game,
      startedAt: _seconds(json['start_time']) ?? ended,
      endedAt: ended,
      listedAt: ended,
      timeControl: _chessComClock(json),
    );
  }

  Future<String> _get(Uri uri, {String accept = 'application/json'}) async {
    final http.Response response;
    try {
      response = await _client
          .get(uri, headers: {..._headers, 'Accept': accept})
          .timeout(_timeout);
    } on Exception {
      // A timeout, no network, a failed handshake.
      throw const LookupError(LookupFailure.offline);
    }
    switch (response.statusCode) {
      case 200:
        return utf8.decode(response.bodyBytes);
      case 404 || 410:
        throw const LookupError(LookupFailure.notFound);
      case 429:
        throw const LookupError(LookupFailure.busy);
      default:
        throw const LookupError(LookupFailure.unreadable);
    }
  }

  static Object? _decode(String text) {
    try {
      return jsonDecode(text);
    } on FormatException {
      throw const LookupError(LookupFailure.unreadable);
    }
  }

  static DateTime? _millis(Object? value) =>
      value is int ? DateTime.fromMillisecondsSinceEpoch(value) : null;

  static DateTime? _seconds(Object? value) =>
      value is int ? DateTime.fromMillisecondsSinceEpoch(value * 1000) : null;

  /// `…/games/2026/10` → the start of October 2026, UTC.
  static DateTime? _archiveMonth(String url) {
    final parts = Uri.tryParse(url)?.pathSegments ?? const [];
    if (parts.length < 2) return null;
    final year = int.tryParse(parts[parts.length - 2]);
    final month = int.tryParse(parts.last);
    if (year == null || month == null) return null;
    return DateTime.utc(year, month);
  }
}

const _speeds = {
  'ultraBullet': 'UltraBullet',
  'bullet': 'Bullet',
  'blitz': 'Blitz',
  'rapid': 'Rapid',
  'classical': 'Classical',
  'correspondence': 'Correspondence',
  'daily': 'Daily',
};

String? _lichessClock(Map json) {
  final speed = _speeds[json['speed']];
  final clock = json['clock'];
  if (clock is! Map) return speed;
  final initial = clock['initial'];
  final increment = clock['increment'];
  if (initial is! int || increment is! int) return speed;
  final time = '${clockMinutes(initial)}+$increment';
  return speed == null ? time : '$speed $time';
}

String? _chessComClock(Map json) {
  final speed = _speeds[json['time_class']];
  final control = json['time_control'];
  if (control is! String || control.contains('/')) return speed;
  final parts = control.split('+');
  final base = int.tryParse(parts.first);
  if (base == null) return speed;
  final increment = parts.length > 1 ? int.tryParse(parts[1]) ?? 0 : 0;
  final time = '${clockMinutes(base)}+$increment';
  return speed == null ? time : '$speed $time';
}

/// A starting clock in minutes the way players write it: 180 → "3",
/// 30 → "½", 90 → "1½".
String clockMinutes(int seconds) {
  final whole = seconds ~/ 60;
  final fraction = const {0: '', 15: '¼', 30: '½', 45: '¾'}[seconds % 60];
  if (fraction == null) return '${seconds}s';
  if (whole == 0) return fraction.isEmpty ? '0' : fraction;
  return '$whole$fraction';
}
