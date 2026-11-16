import 'package:dartchess/dartchess.dart';

/// "White" / "Black".
String sideName(Side side) => side == Side.white ? 'White' : 'Black';

/// Which side one of [playerNames] played, matched case- and
/// whitespace-insensitively against the PGN's [white] and [black] tags. Null
/// when no name is set, or none matches a player. When both players match
/// (a game between two of the user's accounts), White.
Side? sideOfPlayer(
  Iterable<String> playerNames, {
  String? white,
  String? black,
}) {
  final wanted = {
    for (final name in playerNames)
      if (name.trim().isNotEmpty) name.trim().toLowerCase(),
  };
  if (wanted.isEmpty) return null;
  if (wanted.contains(white?.trim().toLowerCase())) return Side.white;
  if (wanted.contains(black?.trim().toLowerCase())) return Side.black;
  return null;
}
