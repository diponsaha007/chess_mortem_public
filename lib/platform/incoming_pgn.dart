import 'package:flutter/services.dart';

/// What is handed to the app from outside: a PGN shared as text from another
/// app or a `.pgn` file opened with it, or a picture shared to it. The
/// Android side is `MainActivity.kt`; on a platform without one, nothing
/// ever arrives.
class IncomingPgn {
  IncomingPgn([MethodChannel? channel])
    : _channel = channel ?? const MethodChannel('chess_mortem/incoming');

  final MethodChannel _channel;

  /// Starts listening and delivers what the app was LAUNCHED with, if any.
  /// [onPgn] gets raw text: it may not be a PGN at all. [onPicture] gets the
  /// path of a shared picture's copy in the cache, empty when it could not be
  /// read; the receiver deletes it.
  Future<void> listen(
    void Function(String text) onPgn, {
    void Function(String path)? onPicture,
  }) async {
    void hand(Object? incoming) {
      if (incoming is String) {
        onPgn(incoming);
      } else if (incoming is Map && incoming['picture'] is String) {
        onPicture?.call(incoming['picture'] as String);
      }
    }

    _channel.setMethodCallHandler((call) async {
      if (call.method == 'incoming') hand(call.arguments);
    });
    try {
      hand(await _channel.invokeMethod<Object>('takePending'));
    } on PlatformException {
      // Nothing to deliver.
    } on MissingPluginException {
      // Not Android: no share target here.
    }
  }

  void stop() => _channel.setMethodCallHandler(null);
}
