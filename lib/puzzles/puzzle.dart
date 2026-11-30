import 'package:dartchess/dartchess.dart';

import 'puzzle_set.dart';

/// Where in the game a puzzle from the user's games starts.
enum GamePuzzleSource {
  /// Before a slip: the side that slipped solves, finding what it should
  /// have played.
  beforeSlip,

  /// After a slip: the other side solves, punishing it.
  afterSlip,
}

/// What a puzzle from the user's games remembers about its game.
class GamePuzzleOrigin {
  const GamePuzzleOrigin({
    required this.gameId,
    required this.ply,
    required this.source,
    required this.slipper,
    required this.found,
    required this.white,
    required this.black,
    this.userSide,
    this.stepWinPcts = const [],
  });

  /// The library entry's id.
  final String gameId;

  /// The ply of the puzzle's start position in the game's mainline.
  final int ply;

  final GamePuzzleSource source;

  /// The side whose slip made the puzzle.
  final Side slipper;

  /// The game's next move was the puzzle's first move: the shot was found.
  final bool found;

  final String white;
  final String black;

  /// The user's side in that game when it was known.
  final Side? userSide;

  /// The solver's winning chances with the engine's move, per solver move:
  /// what another move is judged against.
  final List<double> stepWinPcts;

  /// The user's opponent, or with no user the solver's opponent.
  String get opponent {
    final other = (userSide ?? solver).opposite;
    return other == Side.white ? white : black;
  }

  /// The side that has to find the move.
  Side get solver =>
      source == GamePuzzleSource.beforeSlip ? slipper : slipper.opposite;

  /// Whether the solver's side found the move in the game, as the user reads
  /// it: "Move 15 · You missed it", or by colour when their side is not known.
  String get label {
    final who = userSide == null
        ? (solver == Side.white ? 'White' : 'Black')
        : (userSide == solver ? 'You' : 'Opponent');
    return 'Move $moveNumber · $who ${found ? 'found' : 'missed'} it';
  }

  /// The move number of the solver's first move, as the game counts it.
  int get moveNumber => ply ~/ 2 + 1;

  Map<String, Object?> toJson() => {
    'game': gameId,
    'ply': ply,
    'source': source.name,
    'slipper': slipper.name,
    'found': found,
    'white': white,
    'black': black,
    if (userSide != null) 'user': userSide!.name,
    'win': [for (final w in stepWinPcts) (w * 10).round() / 10],
  };

  static GamePuzzleOrigin? fromJson(Object? json) {
    if (json is! Map) return null;
    final source = GamePuzzleSource.values.asNameMap()[json['source']];
    Side? sideOf(Object? v) =>
        v == 'white' ? Side.white : (v == 'black' ? Side.black : null);
    final slipper = sideOf(json['slipper']);
    final gameId = json['game'];
    final ply = json['ply'];
    if (source == null || slipper == null || gameId is! String || ply is! int) {
      return null;
    }
    return GamePuzzleOrigin(
      gameId: gameId,
      ply: ply,
      source: source,
      slipper: slipper,
      found: json['found'] == true,
      white: json['white'] is String ? json['white'] as String : 'White',
      black: json['black'] is String ? json['black'] as String : 'Black',
      userSide: sideOf(json['user']),
      stepWinPcts: json['win'] is List
          ? [
              for (final w in json['win'] as List)
                if (w is num) w.toDouble(),
            ]
          : const [],
    );
  }
}

/// A puzzle to solve: the bundled set's or one cut from the user's games.
///
/// [fen] is the position BEFORE the setup move [moves]`[0]`, the opponent's
/// move the board plays first; the solver's moves are at odd indices, the
/// opponent's replies at even ones. Moves are UCI, castling either way
/// round (king two squares, or king takes rook).
class Puzzle {
  const Puzzle({
    required this.id,
    required this.fen,
    required this.moves,
    required this.themes,
    this.rating,
    this.origin,
  });

  factory Puzzle.bundled(BundledPuzzle p) => Puzzle(
    id: p.id,
    fen: p.fen,
    moves: p.moves,
    themes: p.themes,
    rating: p.rating,
  );

  final String id;
  final String fen;
  final List<String> moves;
  final List<String> themes;

  /// The bundled set's rating. Null for a puzzle from the user's games: its
  /// difficulty is unknown, so it never moves the puzzle rating.
  final int? rating;

  /// Set for a puzzle from the user's games.
  final GamePuzzleOrigin? origin;

  bool get isFromMyGames => origin != null;

  /// The position before the setup move.
  Position get setupPosition => Chess.fromSetup(Setup.parseFen(fen));

  /// The side that solves: the one to move after the setup move.
  Side get solver => setupPosition.turn.opposite;

  /// The position to solve, with the setup move played, and that move. A
  /// damaged puzzle gives the position it has.
  ({String fen, Move? lastMove}) get start {
    final before = setupPosition;
    final move = moves.isEmpty ? null : Move.parse(moves.first);
    if (move is! NormalMove) return (fen: fen, lastMove: null);
    final played = before.normalizeMove(move);
    if (!before.isLegal(played)) return (fen: fen, lastMove: null);
    return (fen: before.play(played).fen, lastMove: played);
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'fen': fen,
    'moves': moves,
    'themes': themes,
    if (rating != null) 'rating': rating,
    if (origin != null) 'origin': origin!.toJson(),
  };

  static Puzzle? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final fen = json['fen'];
    final moves = json['moves'];
    final themes = json['themes'];
    if (id is! String || fen is! String || moves is! List || themes is! List) {
      return null;
    }
    final rating = json['rating'];
    return Puzzle(
      id: id,
      fen: fen,
      moves: [for (final m in moves) '$m'],
      themes: [for (final t in themes) '$t'],
      rating: rating is int ? rating : null,
      origin: GamePuzzleOrigin.fromJson(json['origin']),
    );
  }
}
