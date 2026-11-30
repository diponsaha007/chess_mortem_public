// Generates assets/puzzles.bin from the lichess puzzle database (CC0).
//
//   curl -s https://database.lichess.org/lichess_db_puzzle.csv.zst \
//     | zstd -dc | head -n 1500001 > puzzles.csv
//   dart run scripts/build_puzzle_set.dart puzzles.csv
//
// The database is ordered by puzzle id, which is random, so its first rows
// are a fair sample of the whole. Columns: PuzzleId, FEN, Moves, Rating,
// RatingDeviation, Popularity, NbPlays, Themes, GameUrl, OpeningTags.
//
// Command-line only: no Flutter import anywhere in this file's import graph,
// so it runs under plain `dart run`.
import 'dart:io';

import 'package:chess_mortem/puzzles/puzzle.dart';
import 'package:chess_mortem/puzzles/puzzle_set.dart';

const _outputPath = 'assets/puzzles.bin';

/// How many puzzles ship: about 4.5 MB.
const _target = 100000;

/// Every theme keeps at least this many puzzles where the sample has them.
const _perTheme = 1000;

/// Only puzzles whose rating has settled and that players liked.
const _maxDeviation = 85;
const _minPopularity = 85;
const _minPlays = 1000;

/// Themes that say who played the game, or that too few puzzles have to be
/// worth a filter (a theme mask holds 63).
const _dropped = {
  'master',
  'masterVsMaster',
  'superGM',
  'equality',
  'castling',
  'collinearMove',
  'underPromotion',
  'balestraMate',
  'oneMove',
  'mateIn1',
};

void main(List<String> args) {
  if (args.length != 1) {
    stderr.writeln('usage: dart run scripts/build_puzzle_set.dart FILE.csv');
    exit(64);
  }
  final candidates = <BundledPuzzle>[];
  var rows = 0;
  for (final line in File(args.first).readAsLinesSync().skip(1)) {
    rows++;
    final f = line.split(',');
    if (f.length < 8) continue;
    if (int.parse(f[4]) > _maxDeviation) continue;
    if (int.parse(f[5]) < _minPopularity) continue;
    if (int.parse(f[6]) < _minPlays) continue;
    // A one-move fix is easy once you know something is there.
    if (f[7].split(' ').contains('oneMove')) continue;
    candidates.add(
      BundledPuzzle(
        id: f[0],
        fen: f[1],
        moves: f[2].split(' '),
        rating: int.parse(f[3]),
        themes: [
          for (final t in f[7].split(' '))
            if (t.isNotEmpty && !_dropped.contains(t)) t,
        ],
      ),
    );
  }

  // A fixed shuffle, so a rebuild from the same rows gives the same set.
  candidates.sort((a, b) => _hash(a.id).compareTo(_hash(b.id)));

  // One puzzle per position to solve: simple endgames come up again in
  // other games, under another id.
  final positions = <String>{};
  candidates.removeWhere(
    (p) => !positions.add(
      Puzzle.bundled(p).start.fen.split(' ').take(2).join(' '),
    ),
  );

  final chosen = <BundledPuzzle>{};
  // Rare themes first, so each gets its share before common ones fill up.
  final counts = <String, int>{};
  for (final p in candidates) {
    for (final t in p.themes) {
      counts[t] = (counts[t] ?? 0) + 1;
    }
  }
  final byRarity = counts.keys.toList()
    ..sort((a, b) => counts[a]!.compareTo(counts[b]!));
  for (final theme in byRarity) {
    var have = chosen.where((p) => p.themes.contains(theme)).length;
    for (final p in candidates) {
      if (have >= _perTheme) break;
      if (p.themes.contains(theme) && chosen.add(p)) have++;
    }
  }

  // Then the rest, spread over rating bands of 100 so that beginners and
  // strong players both find puzzles near their rating.
  final bands = <int, int>{};
  for (final p in chosen) {
    bands[p.rating ~/ 100] = (bands[p.rating ~/ 100] ?? 0) + 1;
  }
  const bandCap = _target ~/ 20;
  for (final p in candidates) {
    if (chosen.length >= _target) break;
    final band = p.rating ~/ 100;
    if ((bands[band] ?? 0) >= bandCap) continue;
    if (chosen.add(p)) bands[band] = (bands[band] ?? 0) + 1;
  }
  // Bands too thin to fill leave room: top up in shuffle order.
  for (final p in candidates) {
    if (chosen.length >= _target) break;
    chosen.add(p);
  }

  final puzzles = chosen.toList()..sort((a, b) => a.id.compareTo(b.id));
  final bytes = PuzzleSet.encode(puzzles);
  File(_outputPath).writeAsBytesSync(bytes);
  final decoded = PuzzleSet.decode(bytes);
  stdout.writeln(
    'read $rows rows, ${candidates.length} candidates; wrote '
    '${decoded.length} puzzles, ${decoded.themeIds.length} themes, '
    '${(bytes.length / 1e6).toStringAsFixed(2)} MB to $_outputPath',
  );
}

/// 32-bit FNV-1a of [id].
int _hash(String id) {
  var h = 0x811c9dc5;
  for (final c in id.codeUnits) {
    h = ((h ^ c) * 0x01000193) & 0xffffffff;
  }
  return h;
}
