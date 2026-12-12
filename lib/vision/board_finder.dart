// Finds a chessboard in a screenshot. A port of fenshot's detect.ts (MIT,
// SORTINO LABS S.R.L.), itself from Elucidation/tensorflow_chessbot (MIT).
import 'dart:math' as math;
import 'dart:typed_data';

/// Brightness 0-255, row by row.
class GrayImage {
  GrayImage(this.data, this.width, this.height);

  final Float32List data;
  final int width;
  final int height;
}

class Box {
  const Box(this.x0, this.y0, this.x1, this.y1);

  final int x0, y0, x1, y1;

  Box shift(int dx, int dy) => Box(x0 + dx, y0 + dy, x1 + dx, y1 + dy);
  Box scale(int by) => Box(x0 * by, y0 * by, x1 * by, y1 * by);

  bool near(Box o) =>
      (x0 - o.x0).abs() <= 1 &&
      (y0 - o.y0).abs() <= 1 &&
      (x1 - o.x1).abs() <= 1 &&
      (y1 - o.y1).abs() <= 1;

  bool same(Box o) => x0 == o.x0 && y0 == o.y0 && x1 == o.x1 && y1 == o.y1;

  @override
  String toString() => '$x0,$y0,$x1,$y1';
}

const _peakKeepRatio = 0.2;
const _minSequence = 7;
const _errPx = 5;
const _maxCandidates = 5;

/// JavaScript's Math.round: halves go up, also below zero.
int _round(double v) => (v + 0.5).floor();

double _median(List<num> values) {
  final s = [...values]..sort();
  final mid = s.length ~/ 2;
  return s.length.isOdd ? s[mid].toDouble() : (s[mid - 1] + s[mid]) / 2;
}

double _spacing(List<int> lines) =>
    _median([for (var i = 1; i < lines.length; i++) lines[i] - lines[i - 1]]);

/// Per row or column: the light-to-dark change summed, times the
/// dark-to-light change summed. A board's lines have plenty of both.
(Float64List rows, Float64List cols) _edgeResponses(GrayImage img) {
  final w = img.width, h = img.height, d = img.data;
  final rowPos = Float64List(h), rowNeg = Float64List(h);
  final colPos = Float64List(w), colNeg = Float64List(w);
  for (var y = 0; y < h; y++) {
    final up = y == 0 ? 0 : y - 1, down = y == h - 1 ? y : y + 1;
    final ky = down - up == 2 ? 0.5 : 1.0;
    final row = y * w;
    for (var x = 0; x < w; x++) {
      final gy = (d[down * w + x] - d[up * w + x]) * ky;
      if (gy > 0) {
        rowPos[y] += gy;
      } else {
        rowNeg[y] -= gy;
      }
      final left = x == 0 ? 0 : x - 1, right = x == w - 1 ? x : x + 1;
      final gx =
          (d[row + right] - d[row + left]) * (right - left == 2 ? .5 : 1);
      if (gx > 0) {
        colPos[x] += gx;
      } else {
        colNeg[x] -= gx;
      }
    }
  }
  for (var i = 0; i < h; i++) {
    rowPos[i] *= rowNeg[i];
  }
  for (var i = 0; i < w; i++) {
    colPos[i] *= colNeg[i];
  }
  return (rowPos, colPos);
}

double _maxOf(Float64List a, int from, int to) {
  var m = double.negativeInfinity;
  for (var i = from; i < to; i++) {
    if (a[i] > m) m = a[i];
  }
  return m;
}

/// Strict against the left window, not against the right, as the reference.
Float64List _suppress(Float64List a, [int win = 5]) {
  final n = a.length;
  final out = Float64List.fromList(a);
  for (var i = 0; i < n; i++) {
    final left = i == 0 ? 0.0 : _maxOf(a, math.max(0, i - win), i);
    final right = i >= n - 2 ? 0.0 : _maxOf(a, i + 1, math.min(n - 1, i + win));
    if (a[i] < left || a[i] <= right) out[i] = 0;
  }
  return out;
}

List<List<int>> _sequences(List<int> seq) {
  if (seq.length < _minSequence) return [];
  final found = <List<int>>[];
  for (var i = 0; i < seq.length - 1; i++) {
    for (var j = i + 1; j < seq.length; j++) {
      var duplicate = false;
      for (final prev in found) {
        for (var k = 0; k < prev.length - 1; k++) {
          if (seq[i] == prev[k] && seq[j] == prev[k + 1]) duplicate = true;
        }
      }
      if (duplicate) continue;
      final d = seq[j] - seq[i];
      if (d < _errPx) continue;
      final s = [seq[i], seq[j]];
      while (true) {
        final want = s.last + d;
        var best = 0;
        var bestDist = 1 << 30;
        for (var k = 0; k < seq.length; k++) {
          final dist = (seq[k] - want).abs();
          if (dist < bestDist) {
            bestDist = dist;
            best = k;
          }
        }
        if (bestDist >= _errPx) break;
        s.add(seq[best]);
      }
      if (s.length >= _minSequence) found.add(s);
    }
  }
  return found;
}

class _Candidate {
  _Candidate(this.trimmed, this.full, this.score);

  final List<int> trimmed, full;
  final double score;
}

List<_Candidate> _ranked(Float64List response) {
  final s = _suppress(response);
  final peak = _maxOf(s, 0, s.length);
  if (peak <= 0) return [];
  final at = <int, double>{
    for (var i = 0; i < s.length; i++)
      if (s[i] / peak >= _peakKeepRatio) i: s[i] / peak,
  };
  final scored = <_Candidate>[];
  for (final full in _sequences(at.keys.toList())) {
    var a = 0, b = full.length;
    if (full.length > 9) {
      while (b - a > 7) {
        if (at[full[a]]! > at[full[b - 1]]!) {
          b--;
        } else {
          a++;
        }
      }
    }
    final trimmed = full.sublist(a, b);
    var sum = 0.0;
    for (final p in trimmed) {
      sum += at[p]!;
    }
    scored.add(_Candidate(trimmed, full, sum / trimmed.length));
  }
  // Stable, as the reference's sort is and List.sort is not.
  final order = [for (var i = 0; i < scored.length; i++) i]
    ..sort((a, b) {
      final c = scored[b].score.compareTo(scored[a].score);
      return c != 0 ? c : a - b;
    });
  final unique = <_Candidate>[];
  for (final i in order) {
    final c = scored[i];
    final text = c.full.join(',');
    if (!unique.any((u) => u.full.join(',') == text)) unique.add(c);
    if (unique.length >= _maxCandidates) break;
  }
  return unique;
}

/// Signed: a box one tile off has the colours swapped and goes negative.
double _checkerScore(GrayImage img, Box b) {
  final w = b.x1 - b.x0, h = b.y1 - b.y0;
  if (w <= 0 || h <= 0) return 0;
  var score = 0.0;
  for (var ty = 0; ty < 64; ty++) {
    final sy = b.y0 + ty * h ~/ 64;
    if (sy < 0 || sy >= img.height) continue;
    for (var tx = 0; tx < 64; tx++) {
      final sx = b.x0 + tx * w ~/ 64;
      if (sx < 0 || sx >= img.width) continue;
      final px = img.data[sy * img.width + sx];
      score += ((tx >> 3) + (ty >> 3)).isEven ? px : -px;
    }
  }
  return score / 64;
}

/// [box] moved by up to a third of a tile to where the colours fit best.
Box snapBox(GrayImage img, Box box) {
  final tile = (box.x1 - box.x0) / 8;
  final radius = math.max(2, _round(tile / 3));
  var best = box;
  var bestScore = double.negativeInfinity;
  void consider(Box b) {
    final score = _checkerScore(img, b);
    if (score > bestScore) {
      bestScore = score;
      best = b;
    }
  }

  for (var dy = -radius; dy <= radius; dy += 2) {
    for (var dx = -radius; dx <= radius; dx += 2) {
      consider(box.shift(dx, dy));
    }
  }
  final centre = best;
  for (var dy = -2; dy <= 2; dy++) {
    for (var dx = -2; dx <= 2; dx++) {
      consider(centre.shift(dx, dy));
    }
  }
  return best;
}

/// The lines are clean on one axis only: a board is square, so a square
/// window slides along the other.
Box? _fromOneAxis(GrayImage img, List<_Candidate> candidates, bool xAxis) {
  Box? best;
  var bestScore = double.negativeInfinity;
  for (final c in candidates) {
    final good = c.full;
    final tile = _spacing(good);
    if (tile <= 0 || good.last <= good.first) continue;
    final pad = _round(tile);
    final extents = [(good.first, good.last)];
    for (var k = 0; k + 7 <= good.length; k++) {
      final e = (good[k] - pad, good[k + 6] + pad);
      if (!extents.any(
        (x) => (x.$1 - e.$1).abs() <= 2 && (x.$2 - e.$2).abs() <= 2,
      )) {
        extents.add(e);
      }
    }
    final limit = xAxis ? img.height : img.width;
    final step = math.max(2, _round(tile / 8));
    for (final (a, b) in extents) {
      final span = b - a;
      for (var start = -span; start <= limit; start += step) {
        final box = xAxis
            ? Box(a, start, b, start + span)
            : Box(start, a, start + span, b);
        final score = _checkerScore(img, box);
        if (score > bestScore) {
          bestScore = score;
          best = box;
        }
      }
    }
  }
  return best;
}

Box _repairParity(GrayImage img, Box box) {
  var best = box;
  var bestScore = _checkerScore(img, box);
  if (bestScore >= 0) return box;
  final tile = _round((box.x1 - box.x0) / 8);
  for (final (dx, dy) in [(tile, 0), (-tile, 0), (0, tile), (0, -tile)]) {
    final moved = box.shift(dx, dy);
    final score = _checkerScore(img, moved);
    if (score > bestScore) {
      bestScore = score;
      best = moved;
    }
  }
  return best;
}

Box? findBoard(GrayImage img) {
  if (img.width < 16 || img.height < 16) return null;
  final (rows, cols) = _edgeResponses(img);
  final ys = _ranked(rows), xs = _ranked(cols);
  if (xs.isEmpty && ys.isEmpty) return null;
  if (xs.isEmpty || ys.isEmpty) {
    final box = ys.isEmpty
        ? _fromOneAxis(img, xs, true)
        : _fromOneAxis(img, ys, false);
    return box == null ? null : _repairParity(img, box);
  }
  final lx = xs.first.trimmed, ly = ys.first.trimmed;
  final dx = _spacing(lx), dy = _spacing(ly);
  Box? best;
  var bestScore = double.negativeInfinity;
  for (var i = 0; i + 7 <= lx.length; i++) {
    for (var j = 0; j + 7 <= ly.length; j++) {
      final box = Box(
        _round(lx[i] - dx),
        _round(ly[j] - dy),
        _round(lx[i + 6] + dx),
        _round(ly[j + 6] + dy),
      );
      final score = _checkerScore(img, box);
      if (score > bestScore) {
        bestScore = score;
        best = box;
      }
    }
  }
  return best == null ? null : _repairParity(img, best);
}

double? _background(GrayImage img, double x, double y, double tw, double th) {
  final patch = math.max(1, _round(tw / 10));
  final values = <double>[];
  for (final (fx, fy) in const [
    (.16, .16),
    (.84, .16),
    (.16, .84),
    (.84, .84),
  ]) {
    final cx = _round(x + fx * tw), cy = _round(y + fy * th);
    var sum = 0.0;
    var n = 0;
    for (
      var py = math.max(0, cy - patch);
      py <= math.min(img.height - 1, cy + patch);
      py++
    ) {
      for (
        var px = math.max(0, cx - patch);
        px <= math.min(img.width - 1, cx + patch);
        px++
      ) {
        sum += img.data[py * img.width + px];
        n++;
      }
    }
    if (n > 0) values.add(sum / n);
  }
  return values.length < 2 ? null : _median(values);
}

/// How far the 64 backgrounds follow a chessboard's colouring, -1 to 1.
double boardness(GrayImage img, Box box) {
  final tw = (box.x1 - box.x0) / 8, th = (box.y1 - box.y0) / 8;
  if (tw < 6 || th < 6) return -1;
  final bg = <double>[], col = <double>[];
  for (var r = 0; r < 8; r++) {
    for (var c = 0; c < 8; c++) {
      final b = _background(img, box.x0 + c * tw, box.y0 + r * th, tw, th);
      if (b == null) continue;
      bg.add(b);
      col.add((r + c).isEven ? 1 : -1);
    }
  }
  if (bg.length < 48) return -1;
  double mean(List<double> v) => v.reduce((a, b) => a + b) / v.length;
  final mb = mean(bg), mc = mean(col);
  var cov = 0.0, vb = 0.0, vc = 0.0;
  for (var i = 0; i < bg.length; i++) {
    cov += (bg[i] - mb) * (col[i] - mc);
    vb += (bg[i] - mb) * (bg[i] - mb);
    vc += (col[i] - mc) * (col[i] - mc);
  }
  return vb > 0 && vc > 0 ? cov / math.sqrt(vb * vc) : 0;
}

GrayImage _blur(GrayImage img, int radius) {
  final w = img.width, h = img.height, d = img.data;
  final span = 2 * radius + 1;
  final tmp = Float32List(w * h), out = Float32List(w * h);
  for (var y = 0; y < h; y++) {
    final row = y * w;
    var acc = 0.0;
    for (var x = -radius; x <= radius; x++) {
      acc += d[row + x.clamp(0, w - 1)];
    }
    for (var x = 0; x < w; x++) {
      tmp[row + x] = acc / span;
      acc +=
          d[row + math.min(w - 1, x + radius + 1)] -
          d[row + math.max(0, x - radius)];
    }
  }
  for (var x = 0; x < w; x++) {
    var acc = 0.0;
    for (var y = -radius; y <= radius; y++) {
      acc += tmp[y.clamp(0, h - 1) * w + x];
    }
    for (var y = 0; y < h; y++) {
      out[y * w + x] = acc / span;
      acc +=
          tmp[math.min(h - 1, y + radius + 1) * w + x] -
          tmp[math.max(0, y - radius) * w + x];
    }
  }
  return GrayImage(out, w, h);
}

GrayImage _halve(GrayImage img) {
  final w = img.width >> 1, h = img.height >> 1, d = img.data;
  final out = Float32List(w * h);
  for (var y = 0; y < h; y++) {
    final top = 2 * y * img.width, bottom = top + img.width;
    for (var x = 0; x < w; x++) {
      out[y * w + x] =
          (d[top + 2 * x] +
              d[top + 2 * x + 1] +
              d[bottom + 2 * x] +
              d[bottom + 2 * x + 1]) /
          4;
    }
  }
  return GrayImage(out, w, h);
}

/// The second look, on blurred copies: hatched and marbled squares melt to
/// plain grey and the board's own lines win.
List<Box> findBlurred(GrayImage img, List<Box> known) {
  final found = <Box>[];
  void consider(Box b) {
    final w = b.x1 - b.x0, h = b.y1 - b.y0;
    if (w <= 0 || (w - h).abs() / w > 0.08) return;
    if (known.any(b.near) || found.any(b.near)) return;
    if (boardness(img, b) < 0.5) return;
    found.add(b);
  }

  final half = math.max(img.width, img.height) > 1000;
  final base = half ? _halve(img) : img;
  final scale = half ? 2 : 1;
  for (final radius in half ? const [0, 1, 2] : const [1, 2, 3, 4]) {
    final blurred = radius > 0 ? _blur(base, radius) : base;
    final box = findBoard(blurred);
    if (box == null) continue;
    consider(box.scale(scale));
    consider(snapBox(blurred, box).scale(scale));
  }
  return found;
}
