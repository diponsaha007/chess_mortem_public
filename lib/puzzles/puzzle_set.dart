import 'dart:convert';
import 'dart:io' show gzip;
import 'dart:typed_data';

/// The bundled puzzles from the generated `assets/puzzles.bin`. Pure Dart,
/// so the set's build script and the tests share it.
///
/// The file is gzip over plain text:
///
/// ```text
/// CMPZ 1
/// fork pin mateIn2 …            (the theme ids, by index)
/// id\tfen\tmoves\trating\tthemes
/// ```
///
/// `moves` are UCI, space-separated; the first is the opponent's move that
/// sets the puzzle up. `themes` are indices into the theme line, comma-
/// separated. Only the rating and the themes are decoded up front: a puzzle's
/// text is read when it is played, so a hundred thousand puzzles cost little memory.
class PuzzleSet {
  PuzzleSet._(
    this.themeIds,
    this._text,
    this._offsets,
    this._ratings,
    this._themes,
  );

  /// A set with no puzzles: what a missing or damaged asset decodes to.
  PuzzleSet.empty()
    : themeIds = const [],
      _text = Uint8List(0),
      _offsets = Int32List(0),
      _ratings = Uint16List(0),
      _themes = Int64List(0);

  static const assetPath = 'assets/puzzles.bin';
  static const _magic = 'CMPZ 1';

  /// The theme ids, in the order [themeMask]'s bits use.
  final List<String> themeIds;

  final Uint8List _text;
  final Int32List _offsets;
  final Uint16List _ratings;
  final Int64List _themes;

  int get length => _ratings.length;
  bool get isEmpty => length == 0;

  int ratingAt(int index) => _ratings[index];

  /// The puzzle's id, read from its line once and kept.
  String idAt(int index) {
    final ids = _ids ??= List<String?>.filled(length, null);
    return ids[index] ??= _readId(index);
  }

  List<String?>? _ids;

  String _readId(int index) {
    final start = _offsets[index];
    return String.fromCharCodes(
      Uint8List.sublistView(_text, start, _text.indexOf(0x09, start)),
    );
  }

  /// Bit `i` set when the puzzle has `themeIds[i]`.
  int themeMaskAt(int index) => _themes[index];

  /// The bit of [themeId], or 0 when no puzzle in the set has it.
  int bitOf(String themeId) {
    final i = themeIds.indexOf(themeId);
    return i < 0 ? 0 : 1 << i;
  }

  /// The theme ids of the puzzle at [index].
  List<String> themesAt(int index) {
    final mask = _themes[index];
    return [
      for (var i = 0; i < themeIds.length; i++)
        if (mask & (1 << i) != 0) themeIds[i],
    ];
  }

  /// The puzzle at [index], its text decoded now.
  BundledPuzzle puzzleAt(int index) {
    final start = _offsets[index];
    final line = utf8.decode(
      Uint8List.sublistView(_text, start, _text.indexOf(0x0A, start)),
    );
    final fields = line.split('\t');
    return BundledPuzzle(
      id: fields[0],
      fen: fields[1],
      moves: fields[2].split(' '),
      rating: _ratings[index],
      themes: themesAt(index),
    );
  }

  /// The index of the puzzle with [id], or -1. Ids are sorted, so this is
  /// a binary search.
  int indexOf(String id) {
    var low = 0;
    var high = length - 1;
    while (low <= high) {
      final mid = (low + high) >> 1;
      final c = idAt(mid).compareTo(id);
      if (c == 0) return mid;
      if (c < 0) {
        low = mid + 1;
      } else {
        high = mid - 1;
      }
    }
    return -1;
  }

  /// Encodes [puzzles], which must be sorted by id (build script only).
  static Uint8List encode(List<BundledPuzzle> puzzles) {
    final themeIds = <String>[
      for (final id in {for (final p in puzzles) ...p.themes}) id,
    ]..sort();
    if (themeIds.length > 63) {
      throw ArgumentError('${themeIds.length} themes; at most 63 fit a mask');
    }
    final index = {for (var i = 0; i < themeIds.length; i++) themeIds[i]: i};
    final out = StringBuffer()
      ..writeln(_magic)
      ..writeln(themeIds.join(' '));
    for (final p in puzzles) {
      out.writeln(
        '${p.id}\t${p.fen}\t${p.moves.join(' ')}\t${p.rating}\t'
        '${[for (final t in p.themes) index[t]].join(',')}',
      );
    }
    return Uint8List.fromList(gzip.encode(utf8.encode(out.toString())));
  }

  /// Reads the format. Anything malformed gives an empty set.
  factory PuzzleSet.decode(Uint8List bytes) {
    try {
      final text = Uint8List.fromList(gzip.decode(bytes));
      var at = 0;
      String nextLine() {
        final end = text.indexOf(0x0A, at);
        final line = utf8.decode(Uint8List.sublistView(text, at, end));
        at = end + 1;
        return line;
      }

      if (nextLine() != _magic) return PuzzleSet.empty();
      final themeIds = nextLine().split(' ');
      final offsets = <int>[];
      final ratings = <int>[];
      final masks = <int>[];
      while (at < text.length) {
        final end = text.indexOf(0x0A, at);
        if (end < 0) break;
        offsets.add(at);
        // The last two fields are ASCII: read them without decoding the line.
        var tab2 = end;
        var tabs = 0;
        var tab1 = end;
        for (var i = end - 1; i >= at && tabs < 2; i--) {
          if (text[i] == 0x09) {
            tabs++;
            if (tabs == 1) {
              tab2 = i;
            } else {
              tab1 = i;
            }
          }
        }
        if (tabs < 2) return PuzzleSet.empty();
        ratings.add(_parseInt(text, tab1 + 1, tab2));
        var mask = 0;
        var value = 0;
        var digits = 0;
        for (var i = tab2 + 1; i <= end; i++) {
          final c = i < end ? text[i] : 0x2C;
          if (c == 0x2C) {
            if (digits > 0) mask |= 1 << value;
            value = 0;
            digits = 0;
          } else {
            value = value * 10 + (c - 0x30);
            digits++;
          }
        }
        masks.add(mask);
        at = end + 1;
      }
      return PuzzleSet._(
        themeIds,
        text,
        Int32List.fromList(offsets),
        Uint16List.fromList(ratings),
        Int64List.fromList(masks),
      );
    } catch (_) {
      return PuzzleSet.empty();
    }
  }

  static int _parseInt(Uint8List text, int from, int to) {
    var value = 0;
    for (var i = from; i < to; i++) {
      value = value * 10 + (text[i] - 0x30);
    }
    return value;
  }
}

/// One puzzle of the bundled set.
class BundledPuzzle {
  const BundledPuzzle({
    required this.id,
    required this.fen,
    required this.moves,
    required this.rating,
    required this.themes,
  });

  final String id;

  /// The position BEFORE the setup move.
  final String fen;

  /// UCI; `moves[0]` is the opponent's setup move, then the solution, the
  /// solver's moves at odd indices.
  final List<String> moves;

  final int rating;
  final List<String> themes;
}
