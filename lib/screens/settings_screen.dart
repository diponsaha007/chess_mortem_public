import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../accounts/player_account.dart';
import '../appearance/appearance_controller.dart';
import '../engine/nnue_assets.dart';
import '../engine/uci_options.dart';
import '../feedback/move_sounds.dart';
import '../llm/llm_config.dart';
import '../llm/llm_config_store.dart';
import '../logging/app_log.dart';
import '../platform/share_game.dart';
import '../widgets/app_bar_parts.dart';
import '../widgets/appearance_picker.dart';
import '../widgets/info_note.dart';
import '../widgets/key_help.dart';
import '../widgets/play_store.dart';
import '../widgets/safe_bottom.dart';
import 'log_screen.dart';

const bundledEngineTileKey = ValueKey('settingsBundledEngine');
const latestEngineTileKey = ValueKey('settingsLatestEngine');
const criticalMovesSwitchKey = ValueKey('settingsCriticalMovesSwitch');
const moveSoundsSwitchKey = ValueKey('settingsMoveSoundsSwitch');
const licencesButtonKey = ValueKey('settingsLicences');
const addAccountKey = ValueKey('settingsAddAccount');
const accountNameFieldKey = ValueKey('settingsAccountNameField');
const sourceCodeTileKey = ValueKey('settingsSourceCode');
const privacyPolicyTileKey = ValueKey('settingsPrivacyPolicy');
const rateAppTileKey = ValueKey('settingsRateApp');
const shareAppTileKey = ValueKey('settingsShareApp');

/// Where the app's source is published with every release.
const sourceCodeUrl = 'https://github.com/diponsaha007/chess_mortem_public';

/// PRIVACY.md in that repo; `HEAD` follows its default branch.
const privacyPolicyUrl = '$sourceCodeUrl/blob/HEAD/PRIVACY.md';

/// What "Share Chess Mortem" sends.
const shareAppText =
    'Chess Mortem is a free chess analyzer. It reviews your games on your '
    'phone and explains, in plain English, where you played well and where '
    'you missed a win. '
    '$playStoreWebUrl';

// What each setting means, behind its ⓘ.

const _depthNote = InfoNote(
  title: 'Search depth',
  body:
      'How far ahead the engine looks. Higher is stronger but slower. '
      'Applies right away. Raising it analyzes saved games again when you '
      'reopen them.',
);

const _criticalNote = InfoNote(
  title: 'Brilliant & Great',
  body:
      'Enables Brilliant and Great moves. Makes the analysis a little slower.',
);

const _engineNote = InfoNote(
  title: 'Engine',
  body:
      'Select the engine that analyzes your games. A change takes effect '
      'when the app is restarted.',
);

const _keysNote = InfoNote(
  title: 'Longer explanations (experimental)',
  body:
      'Longer explanations are written by an AI model, so they need an API '
      'key from one of the providers listed under Add key. All of them give '
      'free keys, no card needed.\n\n'
      'Each free key has a daily limit (NVIDIA\'s is per minute). Add a few '
      'and switch when one runs out. Keys are stored encrypted on this '
      'device.\n\n'
      'Note: depending on the model, an explanation can make things up.',
);

/// Settings: the board's look, player name, analysis, engine and API keys.
/// Saves itself on every change.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.configStore,
    this.onEngineDepthChanged,
    this.onRanksAlternativesChanged,
    this.onPlayerNamesChanged,
    this.addAccountOnOpen = false,
    this.active = true,
    this.nnueAssets,
    this.runningEngineName,
    this.launchLink = launchInBrowser,
    this.launchPage = launchInApp,
    this.sharer,
  });

  final LlmConfigStore configStore;

  /// The engine running now; the selection only applies at the next start.
  final String? runningEngineName;

  /// Injectable for tests; created (and disposed) here otherwise.
  final NnueAssets? nnueAssets;

  /// Called on every save, with the saved depth.
  final ValueChanged<int>? onEngineDepthChanged;

  /// Called on every save, with the saved Brilliant & Great switch.
  final ValueChanged<bool>? onRanksAlternativesChanged;

  /// Called when a save changes the player names, with the new names.
  final ValueChanged<List<String>>? onPlayerNamesChanged;

  /// Opens the Add account dialog as soon as the settings are read.
  final bool addAccountOnOpen;

  /// False while this is a tab not on screen. Coming back reads the settings
  /// again: they may have been changed from elsewhere, and every save writes
  /// all of them.
  final bool active;

  /// Injectable for tests.
  final LinkLauncher launchLink;

  /// Opens a page to read inside the app (the privacy policy). Injectable for
  /// tests.
  final LinkLauncher launchPage;

  /// Injectable for tests; the system share sheet otherwise.
  final GameSharer? sharer;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  LlmConfig _config = LlmConfig();
  bool _loaded = false;

  /// Why the settings could not be read. Nothing is editable then: a save
  /// would overwrite the stored keys with the defaults.
  String? _loadError;

  late final NnueAssets _nets = widget.nnueAssets ?? NnueAssets();

  bool _netsReady = false;
  double? _downloadProgress;
  String? _downloadError;

  @override
  void initState() {
    super.initState();
    unawaited(
      _load().then((_) {
        if (!mounted || !_loaded) return;
        if (widget.addAccountOnOpen && _freeSites.isNotEmpty) {
          unawaited(_addAccount());
        }
      }),
    );
  }

  @override
  void didUpdateWidget(SettingsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active) unawaited(_load());
  }

  /// A read is running: nothing is editable until it answers.
  bool _loading = false;

  Future<void> _load() async {
    _loading = true;
    unawaited(_checkNets());
    try {
      final config = await widget.configStore.load();
      if (!mounted) return;
      setState(() {
        _config = config;
        _loaded = true;
        _loadError = null;
      });
    } catch (e) {
      AppLog.instance.error('settings', 'could not read settings: $e');
      if (mounted) setState(() => _loadError = '$e');
    } finally {
      _loading = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> _checkNets() async {
    try {
      final ready = await _nets.isReady;
      if (mounted) setState(() => _netsReady = ready);
    } catch (_) {} // unreadable storage: not downloaded
  }

  @override
  void dispose() {
    if (widget.nnueAssets == null) _nets.dispose();
    super.dispose();
  }

  /// The selected engine when it differs from the running one, else null.
  String? get _pendingEngineName {
    final selected = engineNameFor(useLatest: _config.useLatestEngine);
    final running = widget.runningEngineName;
    return running == null || selected == running ? null : selected;
  }

  /// Every edit is its own save.
  void _apply(LlmConfig next) {
    final nameChanged = !_sameNames(next.playerNames, _config.playerNames);
    setState(() => _config = next);
    _save(nameChanged: nameChanged);
  }

  /// Applies to the session even when storage fails: the change still holds
  /// until the app closes.
  Future<void> _save({required bool nameChanged}) async {
    final config = _config;
    try {
      await widget.configStore.save(config);
    } catch (e) {
      AppLog.instance.error('settings', 'could not save settings: $e');
    }
    widget.onEngineDepthChanged?.call(config.engineDepth);
    widget.onRanksAlternativesChanged?.call(config.ranksAlternatives);
    if (nameChanged) widget.onPlayerNamesChanged?.call(config.playerNames);
  }

  static bool _sameNames(List<String> a, List<String> b) {
    Set<String> fold(List<String> names) => {
      for (final name in names) name.trim().toLowerCase(),
    };
    return setEquals(fold(a), fold(b));
  }

  /// Sites with no account yet: one account per site.
  List<GameSite> get _freeSites => [
    for (final site in GameSite.values)
      if (accountOn(_config.accounts, site) == null) site,
  ];

  Future<void> _addAccount() async {
    final account = await showDialog<PlayerAccount>(
      context: context,
      builder: (context) => _AccountDialog(freeSites: _freeSites),
    );
    if (account == null) return; // cancelled
    _apply(_config.copyWith(accounts: withAccount(_config.accounts, account)));
  }

  void _removeAccount(PlayerAccount account) => _apply(
    _config.copyWith(
      accounts: [
        for (final a in _config.accounts)
          if (a != account) a,
      ],
    ),
  );

  /// Picking the newer engine downloads its nets first and selects it only
  /// on success.
  Future<void> _selectEngine({required bool useLatest}) async {
    if (!useLatest) {
      _apply(_config.copyWith(useLatestEngine: false));
      setState(() => _downloadError = null);
      return;
    }
    if (_netsReady) {
      _apply(_config.copyWith(useLatestEngine: true));
      return;
    }
    await _downloadNets(thenSelect: true);
  }

  /// [thenSelect] separates picking the engine from the plain Download button.
  Future<void> _downloadNets({bool thenSelect = false}) async {
    setState(() {
      _downloadProgress = 0;
      _downloadError = null;
    });
    try {
      await _nets.download(
        onProgress: (p) {
          if (mounted) setState(() => _downloadProgress = p);
        },
      );
      if (!mounted) return;
      setState(() {
        _netsReady = true;
        _downloadProgress = null;
      });
      if (!thenSelect) return;
      // The settings may have changed elsewhere while it downloaded.
      await _load();
      if (!mounted || _loadError != null) return;
      _apply(_config.copyWith(useLatestEngine: true));
    } catch (e) {
      AppLog.instance.error('nets', 'download failed: $e');
      if (!mounted) return;
      setState(() {
        _downloadProgress = null;
        _downloadError =
            '${_reasonFor(e)} Still using $bundledEngineName'
            '${showLogsScreen ? '. See Logs for details' : ''}.';
      });
    }
  }

  String _reasonFor(Object error) {
    if (error is SocketException) return 'No connection.';
    if (error is HttpException) return error.message;
    return 'The download did not finish.';
  }

  Future<void> _removeNets() async {
    try {
      await _nets.delete();
    } catch (e) {
      AppLog.instance.error('nets', 'could not delete the nets: $e');
      return;
    }
    if (!mounted) return;
    setState(() {
      _netsReady = false;
      _downloadError = null;
    });
    // The selection may never point at an engine that cannot start.
    _apply(_config.copyWith(useLatestEngine: false));
  }

  Future<void> _editKey({LlmCredential? existing}) async {
    final edited = await showDialog<LlmCredential>(
      context: context,
      builder: (context) => _KeyEditorDialog(
        existing: existing,
        isNameTaken: (name) =>
            _config.isNameTaken(name, except: existing?.name),
      ),
    );
    if (edited == null) return;

    final credentials = [..._config.credentials];
    final index = credentials.indexWhere((c) => c.name == existing?.name);
    if (index == -1) {
      credentials.add(edited);
    } else {
      credentials[index] = edited;
    }
    _apply(
      _config.copyWith(
        credentials: credentials,
        // A new or edited key becomes the active one.
        activeName: edited.name,
      ),
    );
  }

  void _deleteKey(LlmCredential credential) =>
      _apply(_config.withoutCredential(credential.name));

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Settings'),
        actions: [
          if (showLogsScreen)
            IconButton(
              tooltip: 'Logs',
              icon: const Icon(Icons.receipt_long_outlined),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const LogScreen()),
              ),
            ),
        ],
      ),
      body: _loadError != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  'Settings could not be read on this device: $_loadError',
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : !_loaded
          ? const Center(child: CircularProgressIndicator())
          : _list(context),
    );
  }

  Widget _list(BuildContext context) {
    final appearance = AppearanceScope.controllerOf(context);
    final sounds = MoveSoundsScope.maybeOf(context);
    return AbsorbPointer(
      absorbing: _loading,
      child: ListView(
        padding: withSafeBottom(context, const EdgeInsets.all(16)),
        children: [
          if (appearance != null || sounds != null)
            _Section(
              title: 'Board',
              children: [
                if (appearance != null)
                  AppearancePicker(controller: appearance),
                if (sounds != null)
                  SwitchListTile(
                    key: moveSoundsSwitchKey,
                    title: const Text('Sounds'),
                    value: sounds.enabled,
                    onChanged: sounds.setEnabled,
                  ),
              ],
            ),
          _Section(title: 'Your accounts', children: _accountRows(context)),
          _Section(title: 'Analysis', children: _analysisRows(context)),
          _Section(
            title: 'Engine',
            note: _engineNote,
            children: _engineRows(context),
          ),
          _Section(
            title: 'Explanations',
            note: _keysNote,
            children: _explanationRows(context),
          ),
          _Section(title: 'About', children: _aboutRows(context)),
        ],
      ),
    );
  }

  List<Widget> _accountRows(BuildContext context) {
    final theme = Theme.of(context);
    return [
      for (final account in _config.accounts)
        ListTile(
          leading: CircleAvatar(
            backgroundColor: theme.colorScheme.surfaceContainerHighest,
            foregroundColor: theme.colorScheme.onSurface,
            child: account.site.canLookUp
                ? Text(account.site.label.characters.first)
                : const Icon(Icons.person_outline),
          ),
          title: Text(
            account.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(account.site.label),
          trailing: IconButton(
            tooltip: 'Remove ${account.name}',
            icon: const Icon(Icons.close),
            onPressed: () => _removeAccount(account),
          ),
        ),
      if (_freeSites.isNotEmpty)
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: TextButton.icon(
              key: addAccountKey,
              onPressed: _addAccount,
              icon: const Icon(Icons.add),
              label: const Text('Add account'),
            ),
          ),
        ),
    ];
  }

  List<Widget> _analysisRows(BuildContext context) {
    final theme = Theme.of(context);
    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Expanded(child: _RowTitle('Search depth', _depthNote)),
                Text(
                  '${_config.engineDepth}',
                  style: theme.textTheme.titleMedium,
                ),
              ],
            ),
            Slider(
              value: _config.engineDepth.toDouble(),
              min: 10,
              max: 22,
              divisions: 12,
              label: '${_config.engineDepth}',
              // Saved once, when the drag ends.
              onChanged: (v) => setState(() {
                _config = _config.copyWith(engineDepth: v.round());
              }),
              onChangeEnd: (_) => _save(nameChanged: false),
            ),
          ],
        ),
      ),
      SwitchListTile(
        key: criticalMovesSwitchKey,
        title: const _RowTitle('Brilliant & Great', _criticalNote),
        value: _config.ranksAlternatives,
        onChanged: (on) => _apply(_config.copyWith(ranksAlternatives: on)),
      ),
    ];
  }

  List<Widget> _engineRows(BuildContext context) {
    final theme = Theme.of(context);
    final busy = _downloadProgress != null;
    return [
      _EngineChoice(
        key: bundledEngineTileKey,
        name: bundledEngineName,
        detail: 'Built in, works offline',
        selected: !_config.useLatestEngine,
        onTap: busy ? null : () => _selectEngine(useLatest: false),
      ),
      _EngineChoice(
        key: latestEngineTileKey,
        name: latestEngineName,
        detail: _netsReady
            ? 'Stronger, downloaded'
            : 'Stronger, 80 MB download',
        selected: _config.useLatestEngine,
        onTap: busy ? null : () => _selectEngine(useLatest: true),
        action: _netsReady
            ? TextButton(
                onPressed: busy ? null : _removeNets,
                child: const Text('Delete'),
              )
            : TextButton(
                onPressed: busy ? null : () => _downloadNets(),
                child: const Text('Download'),
              ),
      ),
      if (_downloadProgress != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              LinearProgressIndicator(value: _downloadProgress),
              const SizedBox(height: 4),
              Text(
                'Downloading… ${(_downloadProgress! * 100).round()}%',
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
        ),
      if (_downloadError != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Text(
            _downloadError!,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.error,
            ),
          ),
        ),
      if (widget.runningEngineName != null || _pendingEngineName != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (widget.runningEngineName != null)
                Text(
                  'Running now: ${widget.runningEngineName}',
                  style: theme.textTheme.bodySmall,
                ),
              if (_pendingEngineName != null)
                Text(
                  '$_pendingEngineName takes over at the next app start.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.primary,
                  ),
                ),
            ],
          ),
        ),
    ];
  }

  /// The engine is copyleft: where the app's source is, what it sends, and
  /// the page that credits the engine and the piece sets.
  List<Widget> _aboutRows(BuildContext context) {
    final theme = Theme.of(context);
    final detail = theme.textTheme.bodySmall;
    void open(String url) => openLink(context, url, launch: widget.launchLink);
    return [
      ListTile(
        key: rateAppTileKey,
        leading: const Icon(Icons.star_outline),
        title: const Text('Rate Chess Mortem'),
        subtitle: Text('On Google Play', style: detail),
        trailing: const Icon(Icons.open_in_new),
        onTap: () => openPlayListing(context, launch: widget.launchLink),
      ),
      ListTile(
        key: shareAppTileKey,
        leading: const Icon(Icons.share_outlined),
        title: const Text('Share Chess Mortem'),
        subtitle: Text('Send a friend the link', style: detail),
        onTap: _shareApp,
      ),
      ListTile(
        key: privacyPolicyTileKey,
        leading: const Icon(Icons.privacy_tip_outlined),
        title: const Text('Privacy policy'),
        subtitle: Text('Nothing is collected', style: detail),
        onTap: () =>
            openLink(context, privacyPolicyUrl, launch: widget.launchPage),
      ),
      ListTile(
        key: licencesButtonKey,
        leading: const Icon(Icons.description_outlined),
        title: const Text('Licenses'),
        onTap: () => showLicensePage(
          context: context,
          applicationName: 'Chess Mortem',
          applicationIcon: const Padding(
            padding: EdgeInsets.all(8),
            child: AppLogo(),
          ),
          applicationLegalese:
              'Copyright © 2026 Apurba Saha\n'
              'GPL-3.0 or later, with no warranty.',
        ),
      ),
      ListTile(
        key: sourceCodeTileKey,
        leading: const Icon(Icons.code),
        title: const Text('Source code'),
        subtitle: Text('Free software, GPL-3.0 or later', style: detail),
        trailing: const Icon(Icons.open_in_new),
        onTap: () => open(sourceCodeUrl),
      ),
    ];
  }

  /// The share sheet with the app's link; copied where there is none.
  Future<void> _shareApp() async {
    final messenger = ScaffoldMessenger.of(context);
    final sharer = widget.sharer ?? GameSharer();
    if (await sharer.share(
      shareAppText,
      subject: 'Chess Mortem',
      title: 'Share Chess Mortem',
    )) {
      return;
    }
    await Clipboard.setData(const ClipboardData(text: shareAppText));
    messenger.showSnackBar(const SnackBar(content: Text('Link copied')));
  }

  List<Widget> _explanationRows(BuildContext context) {
    final theme = Theme.of(context);
    return [
      if (_config.credentials.isEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Text(
            'Every move still gets a coach line. Add a free key for AI '
            'explanations.',
            style: theme.textTheme.bodyMedium,
          ),
        ),
      for (final credential in _config.credentials)
        _KeyTile(
          credential: credential,
          selected: credential.name == _config.active?.name,
          onSelected: () =>
              _apply(_config.copyWith(activeName: credential.name)),
          onEdit: () => _editKey(existing: credential),
          onDelete: () => _deleteKey(credential),
        ),
      Align(
        alignment: Alignment.centerRight,
        child: TextButton.icon(
          onPressed: () => _editKey(),
          icon: const Icon(Icons.add),
          label: const Text('Add key'),
        ),
      ),
    ];
  }
}

/// One titled card of settings.
class _Section extends StatelessWidget {
  const _Section({required this.title, required this.children, this.note});

  final String title;

  /// A note about the whole group, beside its title.
  final InfoNote? note;

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 6),
            child: Row(
              children: [
                Text(
                  title,
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: theme.colorScheme.primary,
                  ),
                ),
                if (note != null) InfoDot(note!),
              ],
            ),
          ),
          Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: children,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A setting's name with its ⓘ beside the name, not by the control.
class _RowTitle extends StatelessWidget {
  const _RowTitle(this.text, this.note);

  final String text;
  final InfoNote note;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Flexible(
          child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
        InfoDot(note),
      ],
    );
  }
}

/// One engine to pick from.
class _EngineChoice extends StatelessWidget {
  const _EngineChoice({
    super.key,
    required this.name,
    required this.detail,
    required this.selected,
    required this.onTap,
    this.action,
  });

  final String name;
  final String detail;
  final bool selected;

  /// Null (greyed out) while the nets download.
  final VoidCallback? onTap;

  /// Download/Delete for the engine's nets.
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final enabled = onTap != null;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16),
      enabled: enabled,
      onTap: onTap,
      selected: selected,
      leading: _RadioIcon(selected: selected, enabled: enabled),
      title: Text(name),
      subtitle: Text(detail, style: theme.textTheme.bodySmall),
      trailing: action,
    );
  }
}

/// A radio mark drawn as an icon: Material's [Radio] wants a `RadioGroup`
/// ancestor these list tiles do not have.
class _RadioIcon extends StatelessWidget {
  const _RadioIcon({required this.selected, this.enabled = true});

  final bool selected;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Icon(
      selected ? Icons.radio_button_checked : Icons.radio_button_unchecked,
      color: !enabled
          ? theme.disabledColor
          : selected
          ? theme.colorScheme.primary
          : theme.colorScheme.outline,
    );
  }
}

/// One saved key: its name, what it talks to, and edit/delete actions.
class _KeyTile extends StatelessWidget {
  const _KeyTile({
    required this.credential,
    required this.selected,
    required this.onSelected,
    required this.onEdit,
    required this.onDelete,
  });

  final LlmCredential credential;
  final bool selected;
  final VoidCallback onSelected;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16),
      onTap: onSelected,
      selected: selected,
      leading: _RadioIcon(selected: selected),
      title: Text(credential.name),
      subtitle: Text(
        '${credential.provider.label} · '
        '${credential.provider.presetFor(credential.model)?.label ?? credential.model}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.bodySmall,
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            icon: const Icon(Icons.edit_outlined),
            tooltip: 'Edit ${credential.name}',
            onPressed: onEdit,
          ),
          IconButton(
            icon: const Icon(Icons.delete_outline),
            tooltip: 'Delete ${credential.name}',
            onPressed: onDelete,
          ),
        ],
      ),
    );
  }
}

/// The model picker's entry for a model typed in by hand.
const _otherModel = '';

/// Add/edit one key. Returns the credential, or null if cancelled.
class _KeyEditorDialog extends StatefulWidget {
  const _KeyEditorDialog({required this.existing, required this.isNameTaken});

  final LlmCredential? existing;

  /// Asked by the form; the caller owns the list, so it owns the rule.
  final bool Function(String name) isNameTaken;

  @override
  State<_KeyEditorDialog> createState() => _KeyEditorDialogState();
}

class _KeyEditorDialogState extends State<_KeyEditorDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late final TextEditingController _apiKeyController;
  late final TextEditingController _modelController;
  late LlmProvider _provider;

  /// The picked preset's model id, or [_otherModel] for one typed in.
  late String _preset;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _provider = existing?.provider ?? LlmProvider.recommended;
    _nameController = TextEditingController(
      text: existing?.name ?? _suggestedName(_provider),
    );
    _apiKeyController = TextEditingController(text: existing?.apiKey ?? '');
    final model = existing?.model ?? _provider.defaultModel;
    final isPreset = _provider.presetFor(model) != null;
    _preset = isPreset ? model : _otherModel;
    _modelController = TextEditingController(text: isPreset ? '' : model);
  }

  @override
  void dispose() {
    _nameController.dispose();
    _apiKeyController.dispose();
    _modelController.dispose();
    super.dispose();
  }

  /// The provider's own name, so a new key needs nothing typed but the key
  /// itself. Empty when a key is already called that.
  String _suggestedName(LlmProvider provider) =>
      widget.isNameTaken(provider.label) ? '' : provider.label;

  /// Follow the provider with the model only while a preset is picked, and
  /// with the name only while it is a default. What the user typed
  /// themselves is theirs to keep.
  void _onProviderChanged(LlmProvider provider) {
    final name = _nameController.text.trim();
    final isDefaultName =
        name.isEmpty || LlmProvider.values.any((p) => p.label == name);
    setState(() {
      _provider = provider;
      if (_preset != _otherModel) _preset = provider.defaultModel;
      if (isDefaultName && widget.existing == null) {
        _nameController.text = _suggestedName(provider);
      }
    });
  }

  void _submit() {
    if (!_formKey.currentState!.validate()) return;
    Navigator.pop(
      context,
      LlmCredential(
        name: _nameController.text.trim(),
        provider: _provider,
        apiKey: _apiKeyController.text.trim(),
        model: _preset == _otherModel ? _modelController.text.trim() : _preset,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.existing == null ? 'Add key' : 'Edit key'),
      content: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<LlmProvider>(
                initialValue: _provider,
                // Or the longest label overflows a narrow phone's dialog.
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Provider'),
                items: [
                  for (final provider in LlmProvider.values)
                    DropdownMenuItem(
                      value: provider,
                      child: Text(provider.label),
                    ),
                ],
                onChanged: (provider) {
                  if (provider != null) _onProviderChanged(provider);
                },
              ),
              const SizedBox(height: 16),
              if (widget.existing == null) ...[
                KeyHelp(provider: _provider),
                const SizedBox(height: 16),
              ],
              TextFormField(
                controller: _apiKeyController,
                obscureText: true,
                decoration: const InputDecoration(labelText: 'API key'),
                validator: (value) =>
                    (value?.trim().isEmpty ?? true) ? 'Paste the key' : null,
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _nameController,
                decoration: const InputDecoration(
                  labelText: 'Name',
                  helperText: 'Your own label, e.g. "free groq"',
                ),
                validator: (value) {
                  final name = value?.trim() ?? '';
                  if (name.isEmpty) return 'Give the key a name';
                  if (widget.isNameTaken(name)) return 'That name is taken';
                  return null;
                },
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<String>(
                // A new provider brings its own list, so the field is rebuilt.
                key: ValueKey('model-${_provider.name}'),
                initialValue: _preset,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Model',
                  helperText: 'The first one is recommended',
                ),
                items: [
                  for (final preset in _provider.presets)
                    DropdownMenuItem(
                      value: preset.model,
                      child: Text(preset.label),
                    ),
                  const DropdownMenuItem(
                    value: _otherModel,
                    child: Text('Other model…'),
                  ),
                ],
                onChanged: (model) {
                  if (model != null) setState(() => _preset = model);
                },
              ),
              if (_preset == _otherModel) ...[
                const SizedBox(height: 16),
                TextFormField(
                  controller: _modelController,
                  decoration: const InputDecoration(
                    labelText: 'Model id',
                    helperText: 'As the provider lists it',
                  ),
                  validator: (value) => (value?.trim().isEmpty ?? true)
                      ? 'Type the model id'
                      : null,
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _submit, child: const Text('Done')),
      ],
    );
  }
}

/// Asks for a site and a name. Stateful so the dialog owns its controller,
/// disposed only once the dialog has animated out.
/// Offers only [freeSites]: a site that has an account is shown but off.
class _AccountDialog extends StatefulWidget {
  const _AccountDialog({required this.freeSites});

  final List<GameSite> freeSites;

  @override
  State<_AccountDialog> createState() => _AccountDialogState();
}

class _AccountDialogState extends State<_AccountDialog> {
  final _controller = TextEditingController();
  late GameSite _site = widget.freeSites.first;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _controller.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Enter a name.');
      return;
    }
    if (_site.canLookUp && !isValidUsername(name)) {
      setState(() => _error = 'Letters, digits, _ and - only.');
      return;
    }
    Navigator.pop(context, PlayerAccount(_site, name));
  }

  @override
  Widget build(BuildContext context) {
    final other = !_site.canLookUp;
    return AlertDialog(
      title: const Text('Add account'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SegmentedButton<GameSite>(
            segments: [
              for (final site in GameSite.values)
                ButtonSegment(
                  value: site,
                  label: Text(site.label),
                  enabled: widget.freeSites.contains(site),
                ),
            ],
            selected: {_site},
            showSelectedIcon: false,
            onSelectionChanged: (picked) => setState(() {
              _site = picked.single;
              _error = null;
            }),
          ),
          const SizedBox(height: 16),
          TextField(
            key: accountNameFieldKey,
            controller: _controller,
            autofocus: true,
            decoration: InputDecoration(
              labelText: other ? 'Name in your PGNs' : 'Username',
              helperText: other
                  ? 'For games you paste. Only used to find your side.'
                  : null,
              helperMaxLines: 2,
              errorText: _error,
            ),
            onSubmitted: (_) => _submit(),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _submit, child: const Text('Add')),
      ],
    );
  }
}
