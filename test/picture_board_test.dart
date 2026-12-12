import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:chess_mortem/vision/board_finder.dart';
import 'package:chess_mortem/vision/board_reader.dart';
import 'package:chess_mortem/vision/picture_board.dart';
import 'package:dartchess/dartchess.dart' hide File;
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as im;

const _fixtures = 'test/fixtures/pictures';

final Float32List _weights = File(
  'assets/board_reader.bin',
).readAsBytesSync().buffer.asFloat32List();

/// Decoded and scaled as the app does, without Flutter's codec.
GrayImage _load(String path) {
  var picture = im.decodeImage(File(path).readAsBytesSync())!;
  final longest = picture.width > picture.height
      ? picture.width
      : picture.height;
  if (longest > maxPictureSide) {
    final scale = maxPictureSide / longest;
    picture = im.copyResize(
      picture,
      width: (picture.width * scale).round(),
      height: (picture.height * scale).round(),
    );
  }
  final rgba = picture
      .convert(numChannels: 4)
      .getBytes(order: im.ChannelOrder.rgba);
  return grayFromRgba(rgba, picture.width, picture.height);
}

/// 64 letters, top-left first, '1' for empty.
BoardRead _read(String squares, {double confidence = 0.99}) =>
    BoardRead(const Box(0, 0, 256, 256), squares, List.filled(64, confidence));

String _squares(String placement) => placement
    .replaceAll('/', '')
    .replaceAllMapped(RegExp(r'\d'), (m) => '1' * int.parse(m[0]!));

void main() {
  test('the weights are the network the reader expects', () {
    expect(_weights.length, 321485);
  });

  final cases =
      (jsonDecode(File('$_fixtures/pictures.json').readAsStringSync()) as List)
          .cast<Map<String, Object?>>();
  for (final c in cases) {
    test('reads ${c['file']}', () {
      final found = readBoard(_load('$_fixtures/${c['file']}'), _weights);
      expect(found, isNotNull);
      expect(found!.board.fen, c['placement']);
      expect(
        found.viewedFrom,
        c['fromBlack'] == true ? Side.black : Side.white,
      );
    });
  }

  test('a picture without a board finds none', () {
    // A page of text-like stripes on a gradient.
    const w = 600, h = 900;
    final data = Float32List(w * h);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final line = y % 40 < 12 && x > 40 && x < 40 + (y * 7) % 480;
        data[y * w + x] = line ? 30 : 200 + 40 * y / h;
      }
    }
    expect(readBoard(GrayImage(data, w, h), _weights), isNull);
  });

  group('pictureBoardOf', () {
    const start = 'rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR';

    test('names squares from White\'s side', () {
      final board = pictureBoardOf(_read(_squares(start)));
      expect(board.board.fen, start);
      expect(board.viewedFrom, Side.white);
    });

    test('turns a picture taken from Black\'s side', () {
      final turned = _squares(start).split('').reversed.join();
      final board = pictureBoardOf(_read(turned));
      expect(board.board.fen, start);
      expect(board.viewedFrom, Side.black);
    });

    test('with no pawns the side is unknown and nothing is turned', () {
      const kings = '4k3/8/8/8/8/8/8/4K2R';
      final board = pictureBoardOf(_read(_squares(kings)));
      expect(board.viewedFrom, isNull);
      expect(board.board.fen, kings);
    });

    test('marks the unsure squares on the board as named', () {
      final confidences = List.filled(64, 0.99);
      confidences[0] = 0.4; // the picture's top left
      final read = BoardRead(
        const Box(0, 0, 256, 256),
        _squares(start).split('').reversed.join(),
        confidences,
      );
      final board = pictureBoardOf(read);
      // From Black's side the top left is h1.
      expect(board.unsure.squares.toList(), [Square.h1]);
    });
  });
}
