import 'dart:async';
import 'dart:convert';

import 'package:chess_mortem/accounts/game_lookup.dart';
import 'package:chess_mortem/accounts/new_games.dart';
import 'package:chess_mortem/accounts/player_account.dart';
import 'package:chess_mortem/model/saved_game.dart';
import 'package:chess_mortem/model/sides.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes/fake_game_lookup.dart';

String pgn(String white, String black, {String moves = '1. e4 e5 2. Nf3'}) =>
    '[White "$white"]\n[Black "$black"]\n[Result "1-0"]\n\n$moves 1-0';

const _lichess = PlayerAccount(GameSite.lichess, 'Queen_Walker_Test');
const _chessCom = PlayerAccount(GameSite.chessCom, 'Queen_Walker_Test');

void main() {
  group('PlayerAccount', () {
    test('round-trips through JSON and ignores case in its key', () {
      final account = PlayerAccount.fromJson(_lichess.toJson());
      expect(account, _lichess);
      expect(
        const PlayerAccount(GameSite.lichess, 'QUEEN_walker_test'),
        _lichess,
      );
      expect(_chessCom == _lichess, isFalse);
      expect(PlayerAccount.fromJson({'site': 'nowhere', 'name': 'x'}), isNull);
      expect(PlayerAccount.fromJson({'site': 'lichess', 'name': ' '}), isNull);
    });

    test('one account per site, the last one used first', () {
      final list = withAccount([_chessCom, _lichess], _lichess);
      expect(list, [_lichess, _chessCom]);
      expect(accountOn(list, GameSite.chessCom), _chessCom);
      expect(accountOn(list, GameSite.other), isNull);

      const other = PlayerAccount(GameSite.lichess, 'Night_Owl_Test');
      expect(withAccount(list, other), [other, _chessCom]);
      expect(onePerSite([_lichess, other, _chessCom]), [_lichess, _chessCom]);
    });

    test('a username is letters, digits, _ and -', () {
      expect(isValidUsername('Night-Owl_42'), isTrue);
      expect(isValidUsername('a'), isFalse);
      expect(isValidUsername('two words'), isFalse);
      expect(isValidUsername('../x'), isFalse);
    });

    test('any of several names finds the side', () {
      expect(
        sideOfPlayer(['nobody', ' night_owl '], white: 'A', black: 'Night_Owl'),
        Side.black,
      );
      expect(sideOfPlayer(const [], white: 'A', black: 'B'), isNull);
      expect(sideOfPlayer([''], white: '', black: 'B'), isNull);
    });
  });

  test('starting clocks read as players write them', () {
    expect(clockMinutes(180), '3');
    expect(clockMinutes(30), '½');
    expect(clockMinutes(90), '1½');
    expect(clockMinutes(20), '20s');
  });

  group('GameLookup', () {
    test('reads standard games from the first site, newest first', () async {
      late http.Request sent;
      final lookup = GameLookup(
        client: MockClient((request) async {
          sent = request;
          final lines = [
            {
              'variant': 'standard',
              'speed': 'blitz',
              'createdAt': 1000,
              'lastMoveAt': 2000,
              'clock': {'initial': 300, 'increment': 0},
              'pgn': pgn('Queen_Walker_Test', 'Rook_Example'),
            },
            {
              'variant': 'chess960',
              'createdAt': 3000,
              'lastMoveAt': 4000,
              'pgn': pgn('Queen_Walker_Test', 'Rook_Example'),
            },
            {
              'variant': 'standard',
              'speed': 'rapid',
              'createdAt': 5000,
              'lastMoveAt': 6000,
              'clock': {'initial': 600, 'increment': 5},
              'pgn': pgn('Rook_Example', 'Queen_Walker_Test'),
            },
          ];
          return http.Response(lines.map(jsonEncode).join('\n'), 200);
        }),
      );
      final games = await lookup.recentGames(_lichess, max: 5);

      expect(sent.url.host, 'lichess.org');
      expect(sent.url.path, '/api/games/user/Queen_Walker_Test');
      expect(sent.url.queryParameters['max'], '5');
      expect(sent.headers['Accept'], 'application/x-ndjson');
      expect(sent.headers['User-Agent'], contains('ChessMortem'));
      expect(games.map((g) => g.timeControl), ['Rapid 10+5', 'Blitz 5+0']);
      expect(games.first.game.white, 'Rook_Example');
      expect(games.first.endedAt, DateTime.fromMillisecondsSinceEpoch(6000));
      expect(games.first.account, _lichess);
    });

    test('walks the second site month by month', () async {
      final asked = <String>[];
      final now = DateTime.now();
      String month(DateTime d) =>
          '${d.year}/${d.month.toString().padLeft(2, '0')}';
      final thisMonth = DateTime(now.year, now.month);
      final lastMonth = DateTime(now.year, now.month - 1);
      final lookup = GameLookup(
        client: MockClient((request) async {
          asked.add(request.url.path);
          if (request.url.path.endsWith('/archives')) {
            return http.Response(
              jsonEncode({
                'archives': [
                  'https://api.chess.com/pub/player/queen_walker_test/games/${month(lastMonth)}',
                  'https://api.chess.com/pub/player/queen_walker_test/games/${month(thisMonth)}',
                ],
              }),
              200,
            );
          }
          final end = request.url.path.endsWith(month(thisMonth))
              ? thisMonth
              : lastMonth;
          return http.Response(
            jsonEncode({
              'games': [
                {
                  'rules': 'chess',
                  'time_class': 'blitz',
                  'time_control': '180+2',
                  'end_time': end.millisecondsSinceEpoch ~/ 1000 + 60,
                  'pgn': pgn('Queen_Walker_Test', 'Night_Owl_Test'),
                },
                {
                  'rules': 'crazyhouse',
                  'end_time': end.millisecondsSinceEpoch ~/ 1000 + 120,
                  'pgn': pgn('Queen_Walker_Test', 'Night_Owl_Test'),
                },
              ],
            }),
            200,
          );
        }),
      );

      final games = await lookup.recentGames(_chessCom, max: 1);
      expect(asked.first, '/pub/player/queen_walker_test/games/archives');
      expect(asked, hasLength(2), reason: 'one month was enough');
      expect(games.single.timeControl, 'Blitz 3+2');

      asked.clear();
      final both = await lookup.recentGames(_chessCom);
      expect(asked, hasLength(3));
      expect(both, hasLength(2));
      expect(both.first.endedAt.isAfter(both.last.endedAt), isTrue);
    });

    test('the next page of the first site asks until the last game', () async {
      late Uri sent;
      final lookup = GameLookup(
        client: MockClient((request) async {
          sent = request.url;
          return http.Response('', 200);
        }),
      );
      final before = DateTime.utc(2026, 11, 1, 12);
      await lookup.recentGames(_lichess, before: before);
      expect(
        sent.queryParameters['until'],
        '${before.millisecondsSinceEpoch - 1}',
      );
    });

    test(
      'the next page of the second site skips newer months and gaps',
      () async {
        final asked = <String>[];
        int end(int year, int month, int day) =>
            DateTime.utc(year, month, day).millisecondsSinceEpoch ~/ 1000;
        final lookup = GameLookup(
          client: MockClient((request) async {
            asked.add(request.url.path);
            final path = request.url.path;
            if (path.endsWith('/archives')) {
              return http.Response(
                jsonEncode({
                  'archives': [
                    for (final month in ['2025/01', '2026/10', '2026/11'])
                      'https://api.chess.com/pub/player/queen_walker_test/games/$month',
                  ],
                }),
                200,
              );
            }
            final (year, month) = path.endsWith('2026/10')
                ? (2026, 10)
                : path.endsWith('2026/11')
                ? (2026, 11)
                : (2025, 1);
            return http.Response(
              jsonEncode({
                'games': [
                  for (final day in [5, 20])
                    {
                      'rules': 'chess',
                      'end_time': end(year, month, day),
                      'pgn': pgn('Queen_Walker_Test', 'Night_Owl_Test'),
                    },
                ],
              }),
              200,
            );
          }),
        );

        final page = await lookup.recentGames(
          _chessCom,
          before: DateTime.utc(2026, 10, 20),
        );
        expect(asked, isNot(contains(endsWith('2026/11'))));
        expect(asked.last, endsWith('2025/01'), reason: 'a gap is no end');
        expect(page.map((g) => g.endedAt.toUtc()), [
          DateTime.utc(2026, 10, 5),
          DateTime.utc(2025, 1, 20),
          DateTime.utc(2025, 1, 5),
        ]);
      },
    );

    test('says why a lookup failed', () async {
      Future<LookupFailure?> failure(
        Future<http.Response> Function() reply,
      ) async {
        final lookup = GameLookup(client: MockClient((_) => reply()));
        try {
          await lookup.recentGames(_lichess);
          return null;
        } on LookupError catch (e) {
          return e.failure;
        }
      }

      expect(
        await failure(() async => http.Response('', 404)),
        LookupFailure.notFound,
      );
      expect(
        await failure(() async => http.Response('', 429)),
        LookupFailure.busy,
      );
      expect(
        await failure(() async => throw http.ClientException('no network')),
        LookupFailure.offline,
      );
      expect(
        await failure(() async => http.Response('not json', 200)),
        LookupFailure.unreadable,
      );
    });

    test('never sends a name that is not a username', () async {
      var requests = 0;
      final lookup = GameLookup(
        client: MockClient((_) async {
          requests++;
          return http.Response('', 200);
        }),
      );
      await expectLater(
        lookup.recentGames(const PlayerAccount(GameSite.lichess, '../admin')),
        throwsA(isA<LookupError>()),
      );
      expect(requests, 0);
    });
  });

  group('NewGames', () {
    final now = DateTime(2026, 11, 12, 18);

    RemoteGame game(PlayerAccount account, String opponent, Duration ago) {
      final at = now.subtract(ago);
      return RemoteGame(
        account: account,
        game: SavedGame.fromPgn(pgn(account.name, opponent))!,
        startedAt: at,
        endedAt: at,
      );
    }

    test('a new account offers only its latest recent games', () async {
      final lookup = FakeGameLookup({
        _lichess: [
          game(_lichess, 'Opponent_A', const Duration(hours: 1)),
          game(_lichess, 'Opponent_B', const Duration(days: 5)),
        ],
      });
      final newGames = NewGames(
        lookup: lookup,
        store: MemorySeenStore(),
        clock: () => now,
      );
      await newGames.check([_lichess], isSaved: (_) => false);

      expect(lookup.maxAsked, NewGames.asked);
      expect(newGames.games.map((g) => g.game.black), ['Opponent_A']);
    });

    test('later, everything since the mark that is not saved yet', () async {
      final seen = MemorySeenStore({
        _lichess.key: now.subtract(const Duration(days: 2)),
      });
      final saved = game(_lichess, 'Opponent_C', const Duration(hours: 3));
      final newGames = NewGames(
        lookup: FakeGameLookup({
          _lichess: [
            game(_lichess, 'Opponent_A', const Duration(hours: 1)),
            saved,
            game(_lichess, 'Opponent_B', const Duration(days: 3)),
          ],
        }),
        store: seen,
        clock: () => now,
      );
      await newGames.check([
        _lichess,
      ], isSaved: (g) => g.fingerprint == saved.game.fingerprint);

      expect(newGames.games.map((g) => g.game.black), ['Opponent_A']);
    });

    test('a failing account is skipped, the others still listed', () async {
      final newGames = NewGames(
        lookup: FakeGameLookup(
          {
            _chessCom: [
              game(_chessCom, 'Opponent_A', const Duration(hours: 1)),
            ],
          },
          failing: {_lichess},
        ),
        store: MemorySeenStore(),
        clock: () => now,
      );
      await newGames.check([_lichess, _chessCom], isSaved: (_) => false);
      expect(newGames.games, hasLength(1));
    });

    test('a long game that just ended counts by its end', () async {
      final long = RemoteGame(
        account: _lichess,
        game: SavedGame.fromPgn(pgn(_lichess.name, 'Opponent_C'))!,
        startedAt: now.subtract(const Duration(days: 14)),
        endedAt: now.subtract(const Duration(minutes: 30)),
      );
      final newGames = NewGames(
        lookup: FakeGameLookup({
          _lichess: [
            game(_lichess, 'Opponent_A', const Duration(hours: 1)),
            game(_lichess, 'Opponent_B', const Duration(hours: 2)),
            long,
          ],
        }),
        store: MemorySeenStore(),
        clock: () => now,
      );
      await newGames.check([_lichess], isSaved: (_) => false);

      expect(newGames.games.map((g) => g.game.black), [
        'Opponent_C',
        'Opponent_A',
      ]);
    });

    test('an account added during a check is checked after it', () async {
      final lookup = FakeGameLookup({
        _lichess: [game(_lichess, 'Opponent_A', const Duration(hours: 1))],
        _chessCom: [game(_chessCom, 'Opponent_B', const Duration(hours: 1))],
      })..hold = Completer<void>();
      final newGames = NewGames(
        lookup: lookup,
        store: MemorySeenStore(),
        clock: () => now,
      );
      final first = newGames.check([_lichess], isSaved: (_) => false);
      await Future<void>.delayed(Duration.zero);
      final second = newGames.check([
        _lichess,
        _chessCom,
      ], isSaved: (_) => false);
      lookup.hold!.complete();
      await second;
      await first;

      expect(newGames.games, hasLength(2));
    });

    test('no account left empties the list', () async {
      final newGames = NewGames(
        lookup: FakeGameLookup({
          _lichess: [game(_lichess, 'Opponent_A', const Duration(hours: 1))],
        }),
        store: MemorySeenStore(),
        clock: () => now,
      );
      await newGames.check([_lichess], isSaved: (_) => false);
      await newGames.check(const [], isSaved: (_) => false);
      expect(newGames.games, isEmpty);
    });

    test('a game opened from anywhere leaves the list', () async {
      final listed = game(_lichess, 'Opponent_A', const Duration(hours: 1));
      final newGames = NewGames(
        lookup: FakeGameLookup({
          _lichess: [listed],
        }),
        store: MemorySeenStore(),
        clock: () => now,
      );
      await newGames.check([_lichess], isSaved: (_) => false);
      await newGames.opened('not a listed game');
      expect(newGames.games, [listed]);
      await newGames.opened(listed.game.fingerprint);
      expect(newGames.games, isEmpty);
    });

    test('seen marks are kept in UTC', () async {
      SharedPreferences.setMockInitialValues({});
      const store = SeenStore();
      final mark = DateTime(2026, 11, 12, 18, 30);
      await store.save({_lichess.key: mark});
      final read = (await store.load())[_lichess.key]!;
      expect(read.isUtc, isTrue);
      expect(read.isAtSameMomentAs(mark), isTrue);
    });

    test('opening the last of an account\'s games moves its mark', () async {
      final seen = MemorySeenStore({
        _lichess.key: now.subtract(const Duration(days: 1)),
      });
      final first = game(_lichess, 'Opponent_A', const Duration(hours: 1));
      final second = game(_lichess, 'Opponent_B', const Duration(hours: 2));
      final newGames = NewGames(
        lookup: FakeGameLookup({
          _lichess: [first, second],
        }),
        store: seen,
        clock: () => now,
      );
      await newGames.check([_lichess], isSaved: (_) => false);

      await newGames.opened(second.game.fingerprint);
      expect(newGames.games, [first]);
      expect(seen.marks[_lichess.key], now.subtract(const Duration(days: 1)));

      await newGames.opened(first.game.fingerprint);
      expect(seen.marks[_lichess.key], first.endedAt);
    });

    test('an Other account is never asked', () async {
      final lookup = FakeGameLookup(const {});
      final newGames = NewGames(lookup: lookup, store: MemorySeenStore());
      await newGames.check([
        const PlayerAccount(GameSite.other, 'Walker, Q.'),
      ], isSaved: (_) => false);
      expect(lookup.maxAsked, isNull);
    });
  });
}
