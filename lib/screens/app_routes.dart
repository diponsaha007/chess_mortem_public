import 'package:flutter/material.dart';

import '../analysis/analysis_session.dart';
import '../llm/llm_config_store.dart';
import 'settings_screen.dart';

/// Settings, wired to the live [session]: depth, the Brilliant & Great
/// switch and player names apply at once. [onPlayerNamesChanged] runs when
/// the names change, after the session has them. [addAccount] opens the
/// Add account dialog straight away. [active] is false while it is a tab
/// not on screen.
SettingsScreen settingsScreen({
  required AnalysisSession session,
  required LlmConfigStore configStore,
  VoidCallback? onPlayerNamesChanged,
  bool addAccount = false,
  bool active = true,
}) => SettingsScreen(
  configStore: configStore,
  onEngineDepthChanged: (depth) => session.searchDepth = depth,
  onRanksAlternativesChanged: (on) => session.ranksAlternatives = on,
  onPlayerNamesChanged: (names) {
    session.playerNames = names;
    onPlayerNamesChanged?.call();
  },
  addAccountOnOpen: addAccount,
  active: active,
  runningEngineName: session.engine.name,
);

/// Pushes [settingsScreen].
Future<void> openSettings(
  BuildContext context, {
  required AnalysisSession session,
  required LlmConfigStore configStore,
  VoidCallback? onPlayerNamesChanged,
  bool addAccount = false,
}) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    builder: (_) => settingsScreen(
      session: session,
      configStore: configStore,
      onPlayerNamesChanged: onPlayerNamesChanged,
      addAccount: addAccount,
    ),
  ),
);
