/// Where an account's games are played. [other] is a name from pasted games:
/// it marks the user's side and is never looked up.
enum GameSite {
  lichess('Lichess'),
  chessCom('Chess.com'),
  other('Other');

  const GameSite(this.label);

  final String label;

  bool get canLookUp => this != other;
}

/// A name the user plays under, and where.
class PlayerAccount {
  const PlayerAccount(this.site, this.name);

  final GameSite site;
  final String name;

  /// Usernames are case-insensitive on both sites.
  String get key => '${site.name}:${name.trim().toLowerCase()}';

  Map<String, Object?> toJson() => {'site': site.name, 'name': name};

  static PlayerAccount? fromJson(Object? json) {
    if (json is! Map) return null;
    final site = GameSite.values.asNameMap()[json['site']];
    final name = json['name'];
    if (site == null || name is! String || name.trim().isEmpty) return null;
    return PlayerAccount(site, name.trim());
  }

  @override
  bool operator ==(Object other) => other is PlayerAccount && other.key == key;

  @override
  int get hashCode => key.hashCode;
}

/// Letters, digits, `_` and `-`, as both sites allow. Anything else cannot
/// be a username there.
bool isValidUsername(String name) =>
    RegExp(r'^[A-Za-z0-9_-]{2,30}$').hasMatch(name.trim());

/// [accounts] with [account] in front, replacing the one on its site: one
/// account per site, the last one used first.
List<PlayerAccount> withAccount(
  List<PlayerAccount> accounts,
  PlayerAccount account,
) => [account, ...accounts.where((a) => a.site != account.site)];

/// [accounts] with only the first account on each site.
List<PlayerAccount> onePerSite(Iterable<PlayerAccount> accounts) {
  final sites = <GameSite>{};
  return [
    for (final account in accounts)
      if (sites.add(account.site)) account,
  ];
}

/// The first account on [site], or null.
PlayerAccount? accountOn(List<PlayerAccount> accounts, GameSite site) {
  for (final account in accounts) {
    if (account.site == site) return account;
  }
  return null;
}
