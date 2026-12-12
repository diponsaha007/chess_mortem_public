// ignore_for_file: avoid_print
// Generates assets/board_reader.bin, the picture reader's network, from
// fenshot's tile classifier (MIT, github.com/scoriiu/fenshot, pinned below).
//
//   dart run scripts/build_board_reader.dart          # download and write
//   dart run scripts/build_board_reader.dart MODEL.onnx  # from a local copy
//
// The output is the network's 321,485 weights as little-endian float32, layer
// by layer in the order `lib/vision/tile_net.dart` reads them: each layer's
// weights, then its biases. The ONNX file is checked by SHA-256 first, so the
// asset can only ever be made from the pinned model.
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

const _commit = 'e7a0e28';
const _url =
    'https://raw.githubusercontent.com/scoriiu/fenshot/$_commit/'
    'packages/fenshot/model/chess-tiles-v2.onnx';
const _sha256 =
    '883f6a8e639e6d6b6399b3fda0508ad772e3c6f9cefa2e678a13f27b9fa6248d';
const _out = 'assets/board_reader.bin';

/// The tensors tile_net.dart reads, in its order, with their shapes.
const _layout = [
  [32, 1, 3, 3], [32], //
  [64, 32, 3, 3], [64], //
  [64, 64, 3, 3], [64], //
  [256, 1024], [256], //
  [13, 256], [13],
];

Future<void> main(List<String> args) async {
  final Uint8List onnx;
  if (args.isNotEmpty) {
    onnx = File(args.first).readAsBytesSync();
  } else {
    print('downloading $_url');
    final response = await http.get(Uri.parse(_url));
    if (response.statusCode != 200) {
      throw StateError('download failed: HTTP ${response.statusCode}');
    }
    onnx = response.bodyBytes;
  }
  final digest = sha256.convert(onnx).toString();
  if (digest != _sha256) {
    throw StateError('not the pinned model: SHA-256 $digest');
  }

  final tensors = _initializers(onnx);
  final out = BytesBuilder();
  var total = 0;
  for (final shape in _layout) {
    final tensor = _take(tensors, shape);
    out.add(tensor.bytes);
    total += tensor.count;
  }
  if (tensors.isNotEmpty) {
    throw StateError('tensors left over: ${tensors.map((t) => t.name)}');
  }
  File(_out).writeAsBytesSync(out.toBytes());
  print('wrote $_out: $total weights');
}

class _Tensor {
  _Tensor(this.name, this.dims, this.bytes);

  final String name;
  final List<int> dims;

  /// Little-endian float32.
  final Uint8List bytes;

  int get count => bytes.length ~/ 4;
}

/// The first tensor with [shape], in file order; a dense layer's weights
/// stored the other way round ([in, out], as a MatMul) are transposed.
_Tensor _take(List<_Tensor> tensors, List<int> shape) {
  bool same(List<int> a, List<int> b) =>
      a.length == b.length && [for (var i = 0; i < a.length; i++) a[i] == b[i]]
          .every((x) => x);
  for (final t in tensors) {
    if (same(t.dims, shape)) {
      tensors.remove(t);
      return t;
    }
  }
  if (shape.length == 2) {
    for (final t in tensors) {
      if (same(t.dims, [shape[1], shape[0]])) {
        tensors.remove(t);
        return _Tensor(t.name, shape, _transpose(t.bytes, shape[1], shape[0]));
      }
    }
  }
  throw StateError('no tensor of shape $shape');
}

Uint8List _transpose(Uint8List bytes, int rows, int cols) {
  final from = bytes.buffer.asFloat32List(bytes.offsetInBytes, rows * cols);
  final to = Float32List(rows * cols);
  for (var r = 0; r < rows; r++) {
    for (var c = 0; c < cols; c++) {
      to[c * rows + r] = from[r * cols + c];
    }
  }
  return to.buffer.asUint8List();
}

// A minimal protobuf reader: ModelProto.graph (7) → GraphProto.initializer
// (5) → TensorProto dims (1), data_type (2), name (8), raw_data (9),
// float_data (4).

List<_Tensor> _initializers(Uint8List model) {
  final graph = _fields(model)
      .where((f) => f.number == 7)
      .map((f) => f.bytes!)
      .single;
  return [
    for (final f in _fields(graph))
      if (f.number == 5) ?_tensor(f.bytes!),
  ];
}

/// A float32 tensor; null for any other type (shapes for a reshape).
_Tensor? _tensor(Uint8List bytes) {
  final dims = <int>[];
  var name = '';
  Uint8List? raw;
  var float32 = false;
  final floats = BytesBuilder();
  for (final f in _fields(bytes)) {
    switch (f.number) {
      case 1:
        if (f.bytes != null) {
          // Packed dims.
          final reader = _Reader(f.bytes!);
          while (!reader.done) {
            dims.add(reader.varint());
          }
        } else {
          dims.add(f.value!);
        }
      case 2:
        float32 = f.value == 1;
      case 4:
        floats.add(f.bytes ?? Uint8List(0));
      case 8:
        name = String.fromCharCodes(f.bytes!);
      case 9:
        raw = f.bytes;
    }
  }
  if (!float32) return null;
  return _Tensor(name, dims, Uint8List.fromList(raw ?? floats.toBytes()));
}

class _Field {
  _Field(this.number, {this.value, this.bytes});

  final int number;
  final int? value;
  final Uint8List? bytes;
}

List<_Field> _fields(Uint8List bytes) {
  final reader = _Reader(bytes);
  final fields = <_Field>[];
  while (!reader.done) {
    final key = reader.varint();
    final number = key >> 3;
    switch (key & 7) {
      case 0:
        fields.add(_Field(number, value: reader.varint()));
      case 1:
        reader.skip(8);
      case 2:
        fields.add(_Field(number, bytes: reader.bytes(reader.varint())));
      case 5:
        reader.skip(4);
      default:
        throw StateError('unknown wire type ${key & 7}');
    }
  }
  return fields;
}

class _Reader {
  _Reader(this._bytes);

  final Uint8List _bytes;
  int _at = 0;

  bool get done => _at >= _bytes.length;

  int varint() {
    var value = 0, shift = 0;
    while (true) {
      final b = _bytes[_at++];
      value |= (b & 0x7f) << shift;
      if (b < 0x80) return value;
      shift += 7;
    }
  }

  Uint8List bytes(int n) {
    final out = Uint8List.sublistView(_bytes, _at, _at + n);
    _at += n;
    return out;
  }

  void skip(int n) => _at += n;
}
