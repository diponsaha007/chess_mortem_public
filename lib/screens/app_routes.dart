import 'package:flutter/material.dart';

import '../analysis/analysis_session.dart';
import '../llm/llm_config_store.dart';
import 'settings_screen.dart';

/// Pushes Settings, wired to the live [session]: depth, the Brilliant & Great
/// switch and player names apply at once. [onPlayerNamesChanged] runs when
/// the names change, after the session has them. [addAccount] opens the
/// Add account dialog straight away.
Future<void> openSettings(
  BuildContext context, {
  required AnalysisSession session,
  required LlmConfigStore configStore,
  VoidCallback? onPlayerNamesChanged,
  bool addAccount = false,
}) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    builder: (_) => SettingsScreen(
      configStore: configStore,
      onEngineDepthChanged: (depth) => session.searchDepth = depth,
      onRanksAlternativesChanged: (on) => session.ranksAlternatives = on,
      onPlayerNamesChanged: (names) {
        session.playerNames = names;
        onPlayerNamesChanged?.call();
      },
      addAccountOnOpen: addAccount,
      runningEngineName: session.engine.name,
    ),
  ),
);
