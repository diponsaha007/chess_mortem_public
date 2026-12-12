// Reads a position off a screenshot: find boxes, classify each, keep the most
// confident. A port of fenshot's recognize.ts, tiles.ts and fen.ts (MIT).
import 'dart:math' as math;
import 'dart:typed_data';

import 'board_finder.dart';
import 'tile_net.dart';

const confidenceFloor = 0.7;
const maxDetectDim = 1600;

class BoardRead {
  BoardRead(this.box, this.squares, this.confidences);

  final Box box;

  /// 64 letters as the picture shows them, top-left first; '1' is empty.
  final String squares;
  final List<double> confidences;

  /// Every square sure, and no other box nearly as sure of something else.
  bool reliable = false;

  double get minConfidence => confidences.reduce(math.min);
  double get meanConfidence =>
      confidences.reduce((a, b) => a + b) / confidences.length;

  bool get plausible =>
      'K'.allMatches(squares).length == 1 &&
      'k'.allMatches(squares).length == 1;

  /// White pawns are nearer the top than black ones: Black's point of view.
  bool get fromBlack {
    double? mean(String pawn) {
      final at = [
        for (var i = 0; i < 64; i++)
          if (squares[i] == pawn) i ~/ 8,
      ];
      return at.isEmpty ? null : at.reduce((a, b) => a + b) / at.length;
    }

    final white = mean('P'), black = mean('p');
    return white != null && black != null && white < black;
  }

  String get oriented =>
      fromBlack ? squares.split('').reversed.join() : squares;

  String get placement => placementOf(oriented);
}

String placementOf(String squares) => [
  for (var r = 0; r < 8; r++) squares.substring(r * 8, r * 8 + 8),
].join('/').replaceAllMapped(RegExp('1+'), (m) => '${m[0]!.length}');

class BoardReader {
  BoardReader(this.net);

  final TileNet net;

  /// Boxes classified in the last [read].
  int classified = 0;

  BoardRead? read(GrayImage img) {
    classified = 0;
    var working = img;
    BoardRead? fallback;
    for (var pass = 0; pass < 3; pass++) {
      final r = _scan(working);
      if (r == null) break;
      if (r.plausible) return r;
      final empty =
          fallback == null || !fallback.squares.contains(RegExp('[^1]'));
      if (empty && (fallback == null || r.squares.contains(RegExp('[^1]')))) {
        fallback = r;
      }
      working = _mask(working, r.box);
    }
    return fallback;
  }

  BoardRead? _scan(GrayImage img) {
    final boxes = <Box>[];
    final corners = findBoard(img);
    if (corners != null) {
      boxes.add(corners);
      final snapped = snapBox(img, corners);
      if (!snapped.same(corners)) boxes.add(snapped);
    }
    final reads = [for (final b in boxes) classifyBox(img, b)];
    final first = _best(reads);
    if (first != null &&
        first.minConfidence >= confidenceFloor &&
        first.plausible &&
        boardness(img, first.box) >= 0.8) {
      return first..reliable = true;
    }
    reads.addAll([
      for (final b in findBlurred(img, boxes)) classifyBox(img, b),
    ]);
    final best = _best(reads);
    if (best == null) return null;
    final contested = reads.any(
      (r) =>
          r.squares != best.squares &&
          r.meanConfidence >= best.meanConfidence - 0.03,
    );
    return best..reliable = best.minConfidence >= confidenceFloor && !contested;
  }

  BoardRead? _best(List<BoardRead> reads) {
    BoardRead? best;
    for (final r in reads) {
      if (best == null || r.meanConfidence > best.meanConfidence) best = r;
    }
    return best;
  }

  BoardRead classifyBox(GrayImage img, Box box) {
    classified++;
    final board = _boardImage(img, box);
    final squares = StringBuffer();
    final confidences = <double>[];
    final tile = Float32List(1024);
    for (var r = 0; r < 8; r++) {
      for (var c = 0; c < 8; c++) {
        for (var y = 0; y < 32; y++) {
          tile.setRange(
            y * 32,
            y * 32 + 32,
            board,
            (r * 32 + y) * 256 + c * 32,
          );
        }
        final p = net.classify(tile);
        var best = 0;
        for (var i = 1; i < 13; i++) {
          if (p[i] > p[best]) best = i;
        }
        squares.write(tileLabels[best]);
        confidences.add(p[best]);
      }
    }
    return BoardRead(box, squares.toString(), confidences);
  }

  /// The box resized to 256x256, values 0-1; off the picture, its edge.
  Float32List _boardImage(GrayImage img, Box b) {
    double at(int x, int y) =>
        img.data[y.clamp(0, img.height - 1) * img.width +
            x.clamp(0, img.width - 1)];
    final out = Float32List(256 * 256);
    for (var ty = 0; ty < 256; ty++) {
      final sy = b.y0 + (ty + 0.5) * (b.y1 - b.y0) / 256 - 0.5;
      final fy = sy.floor();
      final wy = sy - fy;
      for (var tx = 0; tx < 256; tx++) {
        final sx = b.x0 + (tx + 0.5) * (b.x1 - b.x0) / 256 - 0.5;
        final fx = sx.floor();
        final wx = sx - fx;
        out[ty * 256 + tx] =
            (at(fx, fy) * (1 - wx) * (1 - wy) +
                at(fx + 1, fy) * wx * (1 - wy) +
                at(fx, fy + 1) * (1 - wx) * wy +
                at(fx + 1, fy + 1) * wx * wy) /
            255;
      }
    }
    return out;
  }

  GrayImage _mask(GrayImage img, Box b) {
    final data = Float32List.fromList(img.data);
    final x0 = math.max(0, b.x0), x1 = math.min(img.width, b.x1);
    for (var y = math.max(0, b.y0); y < math.min(img.height, b.y1); y++) {
      if (x1 > x0) data.fillRange(y * img.width + x0, y * img.width + x1, 128);
    }
    return GrayImage(data, img.width, img.height);
  }
}
