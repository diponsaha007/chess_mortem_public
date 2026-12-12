// fenshot's tile classifier (MIT) in plain Dart: three 3x3 convolutions, each
// with ReLU and a 2x2 max pool, then two dense layers.
import 'dart:math' as math;
import 'dart:typed_data';

const _sizes = [288, 32, 18432, 64, 36864, 64, 262144, 256, 3328, 13];

/// What a square's 13 numbers stand for.
const tileLabels = '1KQRBNPkqrbnp';

class TileNet {
  /// [_w]: the weights in layer order (`_sizes`), little-endian floats.
  TileNet(this._w) {
    var at = 0;
    for (final size in _sizes) {
      _at.add(at);
      at += size;
    }
    if (_w.length != at) throw ArgumentError('expected $at weights');
  }

  final Float32List _w;
  final List<int> _at = [];

  /// The 13 probabilities of one 32x32 tile (0-1, row by row).
  Float64List classify(Float32List tile) {
    var x = _pool(_conv(tile, 1, 32, 32, 0), 32, 32);
    x = _pool(_conv(x, 32, 16, 64, 2), 64, 16);
    x = _pool(_conv(x, 64, 8, 64, 4), 64, 8);
    final hidden = _dense(x, 256, 6);
    for (var i = 0; i < 256; i++) {
      if (hidden[i] < 0) hidden[i] = 0;
    }
    final out = _dense(hidden, 13, 8);
    final top = out.reduce(math.max);
    var sum = 0.0;
    for (var i = 0; i < 13; i++) {
      sum += out[i] = math.exp(out[i] - top);
    }
    for (var i = 0; i < 13; i++) {
      out[i] /= sum;
    }
    return out;
  }

  Float64List _dense(List<double> x, int n, int layer) {
    final w = _at[layer], b = _at[layer + 1];
    final out = Float64List(n);
    for (var i = 0; i < n; i++) {
      var v = _w[b + i];
      final row = w + i * x.length;
      for (var j = 0; j < x.length; j++) {
        v += _w[row + j] * x[j];
      }
      out[i] = v;
    }
    return out;
  }

  Float32List _conv(Float32List x, int inC, int s, int outC, int layer) {
    final p = s + 2, q = s ~/ 4;
    final pad = Float32List(inC * p * p);
    for (var c = 0; c < inC; c++) {
      for (var y = 0; y < s; y++) {
        final at = (c * p + y + 1) * p + 1;
        pad.setRange(at, at + s, x, (c * s + y) * s);
      }
    }
    // Three copies, each one column on, so every SIMD load is aligned.
    final rows = [for (var d = 0; d < 3; d++) Float32x4List(inC * p * q)];
    for (var d = 0; d < 3; d++) {
      for (var y = 0; y < inC * p; y++) {
        for (var i = 0; i < q; i++) {
          final o = y * p + i * 4 + d;
          rows[d][y * q + i] = Float32x4(
            pad[o],
            pad[o + 1],
            pad[o + 2],
            pad[o + 3],
          );
        }
      }
    }
    final r0 = rows[0], r1 = rows[1], r2 = rows[2];
    final out = Float32List(outC * s * s);
    final acc = Float32x4List(s * q);
    final zero = Float32x4.zero();
    for (var o = 0; o < outC; o++) {
      acc.fillRange(0, acc.length, Float32x4.splat(_w[_at[layer + 1] + o]));
      for (var c = 0; c < inC; c++) {
        final k = _at[layer] + (o * inC + c) * 9;
        for (var dy = 0; dy < 3; dy++) {
          final a = Float32x4.splat(_w[k + dy * 3]);
          final b = Float32x4.splat(_w[k + dy * 3 + 1]);
          final e = Float32x4.splat(_w[k + dy * 3 + 2]);
          final base = (c * p + dy) * q;
          for (var i = 0; i < s * q; i++) {
            final j = base + i;
            acc[i] = acc[i] + r0[j] * a + r1[j] * b + r2[j] * e;
          }
        }
      }
      for (var i = 0; i < acc.length; i++) {
        acc[i] = acc[i].max(zero);
      }
      out.setRange(o * s * s, (o + 1) * s * s, acc.buffer.asFloat32List());
    }
    return out;
  }

  Float32List _pool(Float32List x, int c, int s) {
    final h = s ~/ 2;
    final out = Float32List(c * h * h);
    for (var k = 0; k < c; k++) {
      for (var y = 0; y < h; y++) {
        for (var i = 0; i < h; i++) {
          final a = (k * s + 2 * y) * s + 2 * i;
          out[(k * h + y) * h + i] = math.max(
            math.max(x[a], x[a + 1]),
            math.max(x[a + s], x[a + s + 1]),
          );
        }
      }
    }
    return out;
  }
}
