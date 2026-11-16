import 'dart:async';

import 'package:chess_mortem/accounts/game_lookup.dart';
import 'package:chess_mortem/accounts/new_games.dart';
import 'package:chess_mortem/accounts/player_account.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Answers from [games] without a network; accounts in [failing] fail.
/// While [hold] is set, answers wait for it.
class FakeGameLookup extends GameLookup {
  FakeGameLookup(this.games, {this.failing = const {}})
    : super(client: MockClient((_) async => http.Response('', 500)));

  final Map<PlayerAccount, List<RemoteGame>> games;
  final Set<PlayerAccount> failing;
  int? maxAsked;
  final asked = <PlayerAccount>[];
  Completer<void>? hold;

  @override
  Future<List<RemoteGame>> recentGames(
    PlayerAccount account, {
    int max = 20,
    DateTime? before,
  }) async {
    maxAsked = max;
    asked.add(account);
    await hold?.future;
    if (failing.contains(account)) {
      throw const LookupError(LookupFailure.offline);
    }
    return (games[account] ?? const []).take(max).toList();
  }
}

/// Seen marks held in memory.
class MemorySeenStore extends SeenStore {
  MemorySeenStore([Map<String, DateTime>? marks]) : marks = {...?marks};

  final Map<String, DateTime> marks;

  @override
  Future<Map<String, DateTime>> load() async => {...marks};

  @override
  Future<void> save(Map<String, DateTime> marks) async {
    this.marks
      ..clear()
      ..addAll(marks);
  }
}
