import 'dart:io';
import 'dart:typed_data';

import 'package:chess_mortem/vision/picture_board.dart' show maxPictureSide;
import 'package:chess_mortem/vision/picture_reader.dart';
import 'package:dartchess/dartchess.dart' hide File;
import 'package:flutter_test/flutter_test.dart';

/// The whole read as the app runs it: the bundled weights, Flutter's
/// decoder and the worker isolate.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Uint8List fixture(String name) =>
      File('test/fixtures/pictures/$name').readAsBytesSync();

  test('reads a board off a picture', () async {
    final outcome = await PictureReading.start(
      fixture('cburnett_brown.jpg'),
    ).outcome;
    expect(outcome, isA<BoardFound>());
    final found = outcome as BoardFound;
    expect(
      found.board.board.fen,
      'r2q1rk1/1b2bppp/p2p1n2/1pn1p1B1/4P3/1BN2N1P/PPP2PP1/R2QR1K1',
    );
    expect(found.board.viewedFrom, Side.white);
    // Scaled to at most 1600 px on the long side.
    expect(found.picture.height, lessThanOrEqualTo(maxPictureSide));
    found.picture.dispose();
  }, timeout: const Timeout(Duration(minutes: 1)));

  test('bytes that are not a picture say so', () async {
    final outcome = await PictureReading.start(
      Uint8List.fromList(List.filled(100, 7)),
    ).outcome;
    expect(outcome, isA<NotAPicture>());
  });

  test(
    'Cancel after the read has ended changes nothing',
    () async {
      final reading = PictureReading.start(fixture('cburnett_brown.jpg'));
      final outcome = await reading.outcome;
      reading.cancel();
      expect(outcome, isA<BoardFound>());
      expect(await reading.outcome, same(outcome));
      final picture = (outcome as BoardFound).picture;
      expect(picture.debugDisposed, isFalse);
      picture.dispose();
    },
    timeout: const Timeout(Duration(minutes: 1)),
  );

  test('Cancel ends the read at once', () async {
    final reading = PictureReading.start(fixture('cburnett_brown.jpg'));
    reading.cancel();
    expect(await reading.outcome, isA<ReadCancelled>());
  });
}
