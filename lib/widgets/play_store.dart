import 'package:flutter/material.dart';

import 'key_help.dart';

const _appId = 'io.github.diponsaha007.chessmortem';

/// The app's Play listing, in the Play Store app where there is one.
const playStoreAppUrl = 'market://details?id=$_appId';

/// The same listing on the web, for everywhere else.
const playStoreWebUrl = 'https://play.google.com/store/apps/details?id=$_appId';

/// The Play Store app's page for this app, or the web listing without it.
Future<void> openPlayListing(
  BuildContext context, {
  LinkLauncher launch = launchInBrowser,
}) async {
  try {
    if (await launch(Uri.parse(playStoreAppUrl))) return;
  } catch (_) {
    // No Play Store app: the web listing below.
  }
  if (!context.mounted) return;
  await openLink(context, playStoreWebUrl, launch: launch);
}
