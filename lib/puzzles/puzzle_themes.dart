/// The puzzle themes the app shows, their plain names and their filter
/// groups. Pure Dart.
library;

/// A filter group: one tab of the Themes screen. Inside a group the themes
/// are alternatives (OR); across groups they narrow (AND).
enum ThemeGroup {
  tactics('Tactics'),
  mates('Mates'),
  phase('Phase'),
  goal('Goal'),
  length('Length'),
  special('Special');

  const ThemeGroup(this.label);

  final String label;
}

/// One theme: its stored id, its name on screen and its group.
class PuzzleTheme {
  const PuzzleTheme(this.id, this.label, this.group, {this.properName = false});

  final String id;
  final String label;
  final ThemeGroup group;

  /// A name kept capitalised inside a sentence ("an Arabian mate").
  final bool properName;

  /// A mate's length, not its pattern.
  bool get isMateIn => id.startsWith('mateIn');
}

/// Every theme shown, in the order each group lists them.
const List<PuzzleTheme> puzzleThemes = [
  PuzzleTheme('mate', 'Checkmate', ThemeGroup.goal),
  PuzzleTheme('crushing', 'Win decisively', ThemeGroup.goal),
  PuzzleTheme('advantage', 'Win an advantage', ThemeGroup.goal),
  PuzzleTheme('equality', 'Hold the draw', ThemeGroup.goal),
  PuzzleTheme('fork', 'Fork', ThemeGroup.tactics),
  PuzzleTheme('pin', 'Pin', ThemeGroup.tactics),
  PuzzleTheme('skewer', 'Skewer', ThemeGroup.tactics),
  PuzzleTheme('discoveredAttack', 'Discovered attack', ThemeGroup.tactics),
  PuzzleTheme('discoveredCheck', 'Discovered check', ThemeGroup.tactics),
  PuzzleTheme('doubleCheck', 'Double check', ThemeGroup.tactics),
  PuzzleTheme('hangingPiece', 'Hanging piece', ThemeGroup.tactics),
  PuzzleTheme('trappedPiece', 'Trapped piece', ThemeGroup.tactics),
  PuzzleTheme('sacrifice', 'Sacrifice', ThemeGroup.tactics),
  PuzzleTheme('deflection', 'Deflection', ThemeGroup.tactics),
  PuzzleTheme('attraction', 'Attraction', ThemeGroup.tactics),
  PuzzleTheme('clearance', 'Clearance', ThemeGroup.tactics),
  PuzzleTheme('interference', 'Interference', ThemeGroup.tactics),
  PuzzleTheme('intermezzo', 'In-between move', ThemeGroup.tactics),
  PuzzleTheme('xRayAttack', 'X-ray attack', ThemeGroup.tactics),
  PuzzleTheme('capturingDefender', 'Remove the defender', ThemeGroup.tactics),
  PuzzleTheme('quietMove', 'Quiet move', ThemeGroup.tactics),
  PuzzleTheme('defensiveMove', 'Defensive move', ThemeGroup.tactics),
  PuzzleTheme('zugzwang', 'Zugzwang', ThemeGroup.tactics),
  PuzzleTheme('exposedKing', 'Exposed king', ThemeGroup.tactics),
  PuzzleTheme('kingsideAttack', 'Kingside attack', ThemeGroup.tactics),
  PuzzleTheme('queensideAttack', 'Queenside attack', ThemeGroup.tactics),
  PuzzleTheme('attackingF2F7', 'Attack on f2/f7', ThemeGroup.tactics),
  PuzzleTheme('advancedPawn', 'Advanced pawn', ThemeGroup.tactics),
  PuzzleTheme('mateIn2', 'Mate in 2', ThemeGroup.mates),
  PuzzleTheme('mateIn3', 'Mate in 3', ThemeGroup.mates),
  PuzzleTheme('mateIn4', 'Mate in 4', ThemeGroup.mates),
  PuzzleTheme('mateIn5', 'Mate in 5 or more', ThemeGroup.mates),
  PuzzleTheme('backRankMate', 'Back-rank mate', ThemeGroup.mates),
  PuzzleTheme('smotheredMate', 'Smothered mate', ThemeGroup.mates),
  PuzzleTheme(
    'anastasiaMate',
    "Anastasia's mate",
    ThemeGroup.mates,
    properName: true,
  ),
  PuzzleTheme(
    'arabianMate',
    'Arabian mate',
    ThemeGroup.mates,
    properName: true,
  ),
  PuzzleTheme('bodenMate', "Boden's mate", ThemeGroup.mates, properName: true),
  PuzzleTheme('doubleBishopMate', 'Two-bishop mate', ThemeGroup.mates),
  PuzzleTheme('dovetailMate', 'Dovetail mate', ThemeGroup.mates),
  PuzzleTheme('hookMate', 'Hook mate', ThemeGroup.mates),
  PuzzleTheme('killBoxMate', 'Box mate', ThemeGroup.mates),
  PuzzleTheme(
    'vukovicMate',
    'Vukovic mate',
    ThemeGroup.mates,
    properName: true,
  ),
  PuzzleTheme('cornerMate', 'Corner mate', ThemeGroup.mates),
  PuzzleTheme('epauletteMate', 'Epaulette mate', ThemeGroup.mates),
  PuzzleTheme('operaMate', 'Opera mate', ThemeGroup.mates, properName: true),
  PuzzleTheme(
    'pillsburysMate',
    "Pillsbury's mate",
    ThemeGroup.mates,
    properName: true,
  ),
  PuzzleTheme(
    'morphysMate',
    "Morphy's mate",
    ThemeGroup.mates,
    properName: true,
  ),
  PuzzleTheme('triangleMate', 'Triangle mate', ThemeGroup.mates),
  PuzzleTheme('swallowstailMate', "Swallow's tail mate", ThemeGroup.mates),
  PuzzleTheme('blindSwineMate', 'Blind swine mate', ThemeGroup.mates),
  PuzzleTheme('opening', 'Opening', ThemeGroup.phase),
  PuzzleTheme('middlegame', 'Middlegame', ThemeGroup.phase),
  PuzzleTheme('endgame', 'Endgame', ThemeGroup.phase),
  PuzzleTheme('rookEndgame', 'Rook endgame', ThemeGroup.phase),
  PuzzleTheme('pawnEndgame', 'Pawn endgame', ThemeGroup.phase),
  PuzzleTheme('bishopEndgame', 'Bishop endgame', ThemeGroup.phase),
  PuzzleTheme('knightEndgame', 'Knight endgame', ThemeGroup.phase),
  PuzzleTheme('queenEndgame', 'Queen endgame', ThemeGroup.phase),
  PuzzleTheme('queenRookEndgame', 'Queen and rook endgame', ThemeGroup.phase),
  PuzzleTheme('short', '2 moves', ThemeGroup.length),
  PuzzleTheme('long', '3 moves', ThemeGroup.length),
  PuzzleTheme('veryLong', '4 moves or more', ThemeGroup.length),
  PuzzleTheme('promotion', 'Promotion', ThemeGroup.special),
  PuzzleTheme('enPassant', 'En passant', ThemeGroup.special),
];

final Map<String, PuzzleTheme> _byId = {
  for (final theme in puzzleThemes) theme.id: theme,
};

/// The theme with [id], or null for one the app does not show.
PuzzleTheme? themeOf(String id) => _byId[id];

/// The themes of [ids] the app shows, in [puzzleThemes] order.
List<PuzzleTheme> shownThemes(Iterable<String> ids) {
  final set = ids.toSet();
  return [
    for (final theme in puzzleThemes)
      if (set.contains(theme.id)) theme,
  ];
}

/// The themes to show on the solve screen, the telling ones first. How many
/// moves a puzzle has is never told: its length is left out, and a mate's
/// length waits for the [finished] puzzle. "Checkmate" gives way to which
/// mate it was.
List<PuzzleTheme> solveThemes(Iterable<String> ids, {required bool finished}) {
  final themes = [
    for (final theme in shownThemes(ids))
      if (theme.group != ThemeGroup.length && (finished || !theme.isMateIn))
        theme,
  ];
  final names = themes.any((t) => t.group == ThemeGroup.mates);
  List<PuzzleTheme> of(bool Function(PuzzleTheme) test) =>
      themes.where(test).toList();
  return [
    ...of((t) => t.group == ThemeGroup.mates && !t.isMateIn),
    ...of((t) => t.group == ThemeGroup.tactics),
    ...of((t) => t.isMateIn),
    ...of((t) => t.group == ThemeGroup.goal && !(names && t.id == 'mate')),
    ...of((t) => t.group == ThemeGroup.special),
    ...of((t) => t.group == ThemeGroup.phase),
  ];
}

/// What the first hint says: the mating pattern, else a mate, else the first
/// tactic, else the goal. Never how many moves it takes.
String hintFor(Iterable<String> themeIds) {
  final themes = solveThemes(themeIds, finished: false);
  bool has(String id) => themeIds.contains(id);
  PuzzleTheme? first(ThemeGroup group) =>
      themes.where((t) => t.group == group).firstOrNull;

  final pattern = first(ThemeGroup.mates);
  if (pattern != null) return 'Look for ${_withArticle(pattern)}';
  if (has('mate') || shownThemes(themeIds).any((t) => t.isMateIn)) {
    return 'Look for a mate';
  }
  final tactic = first(ThemeGroup.tactics);
  if (tactic != null) return 'Look for ${_withArticle(tactic)}';
  if (has('equality')) return 'Look for the move that holds the draw';
  return 'Look for a move that wins material';
}

String _withArticle(PuzzleTheme theme) {
  if (theme.id == 'capturingDefender') return 'a way to remove the defender';
  // "Anastasia's mate" takes no article.
  if (theme.properName && theme.label.contains("'s ")) return theme.label;
  final name = theme.properName ? theme.label : theme.label.toLowerCase();
  // "an X-ray attack", "an Arabian mate", "an in-between move".
  final vowel = RegExp('^[aeiouAEIOU]|^[xX]-').hasMatch(name);
  return '${vowel ? 'an' : 'a'} $name';
}
