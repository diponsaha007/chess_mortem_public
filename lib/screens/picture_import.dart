import 'dart:async';
import 'dart:io' show File;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:image_picker_android/image_picker_android.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';

import '../analysis/analysis_session.dart';
import '../logging/app_log.dart';
import '../model/board_setup.dart';
import '../vision/picture_reader.dart';
import 'board_setup_screen.dart';

/// Picks a picture; null when the user picks none.
typedef PicturePicker = Future<Uint8List?> Function();

/// Android's photo picker, which needs no storage permission and hands
/// over only the picture picked. The plugin copies that picture into the
/// app's cache; the copy is deleted once read, so nothing is kept.
Future<Uint8List?> pickPictureFromPhone() async {
  final platform = ImagePickerPlatform.instance;
  // The plugin uses the photo picker by default only on the newest Android.
  if (platform is ImagePickerAndroid) platform.useAndroidPhotoPicker = true;
  final picked = await ImagePicker().pickImage(source: ImageSource.gallery);
  if (picked == null) return null;
  try {
    return await picked.readAsBytes();
  } finally {
    try {
      await File(picked.path).delete();
    } catch (_) {
      // Not a file of ours, or already gone.
    }
  }
}

const readingPictureKey = ValueKey('readingPicture');

/// Reads a board off [bytes], lets the user check it, and puts the checked
/// position on [board]. The picture is read on the phone and not kept.
Future<void> openPictureOnBoard(
  BuildContext context, {
  required Uint8List bytes,
  required AnalysisSession board,
  PictureReaderFn read = PictureReading.start,
}) async {
  final reading = read(bytes);
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _ReadingDialog(reading),
  );
  final outcome = await reading.outcome;
  if (!context.mounted) {
    if (outcome is BoardFound) outcome.picture.dispose();
    return;
  }
  final BoardSetupScreen screen;
  switch (outcome) {
    case ReadCancelled():
      return;
    case NotAPicture():
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('That picture could not be opened.')),
      );
      return;
    case NoBoardFound():
      screen = const BoardSetupScreen(
        initial: BoardSetup.empty,
        title: 'Check the position',
        note:
            'No chessboard was found in that picture. '
            'Set the position up by hand.',
      );
    case BoardFound(:final board, :final picture):
      screen = BoardSetupScreen(
        initial: BoardSetup.fromBoard(board.board),
        title: 'Check the position',
        found: board,
        picture: picture,
      );
  }
  // The screen disposes the picture.
  final fen = await Navigator.of(
    context,
  ).push(MaterialPageRoute<String>(builder: (_) => screen));
  if (fen == null) return;
  AppLog.instance.info('picture', 'position checked: $fen');
  unawaited(board.loadPosition(fen));
}

/// Opens the position on screen in the set-up screen, and puts what comes
/// back on [board].
Future<void> editPosition(
  BuildContext context, {
  required AnalysisSession board,
}) async {
  final setup =
      BoardSetup.parseFen(board.current.position.fen) ?? BoardSetup.initial;
  final fen = await Navigator.of(context).push(
    MaterialPageRoute<String>(
      builder: (_) => BoardSetupScreen(initial: setup, title: 'Edit position'),
    ),
  );
  if (fen != null) unawaited(board.loadPosition(fen));
}

/// "Reading the board" while the reader works; Cancel or Back stops it. It
/// closes itself when the read ends.
class _ReadingDialog extends StatefulWidget {
  const _ReadingDialog(this.reading);

  final PictureReading reading;

  @override
  State<_ReadingDialog> createState() => _ReadingDialogState();
}

class _ReadingDialogState extends State<_ReadingDialog> {
  @override
  void initState() {
    super.initState();
    unawaited(widget.reading.outcome.then((_) => _close()));
  }

  /// Closes this dialog, never a route pushed over it since.
  void _close() {
    if (!mounted) return;
    final route = ModalRoute.of(context);
    if (route == null) return;
    if (route.isCurrent) {
      Navigator.of(context).pop();
    } else if (route.isActive) {
      Navigator.of(context).removeRoute(route);
    }
  }

  /// Removed without Cancel (a shared picture or game clears the screen):
  /// the read stops too. Harmless once it has ended.
  @override
  void dispose() {
    widget.reading.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) widget.reading.cancel();
    },
    child: AlertDialog(
      key: readingPictureKey,
      title: const Text('Reading the board'),
      content: const LinearProgressIndicator(),
      actions: [
        TextButton(
          onPressed: widget.reading.cancel,
          child: const Text('Cancel'),
        ),
      ],
    ),
  );
}
