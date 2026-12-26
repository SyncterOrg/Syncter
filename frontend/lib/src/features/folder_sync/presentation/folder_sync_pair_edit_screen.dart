import 'dart:async';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../../../core/platform/folder_access.dart';
import '../../../core/platform_detection.dart';
import '../../../core/ignore/exclude_rules.dart';
import '../../../core/ignore/ignore_detection_service.dart';
import '../../../core/ignore/ignore_problem.dart';
import '../../../core/ignore/pending_ignore_ask.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../../core/widgets/tone/tone_banner.dart';
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_choice_chip.dart';
import '../../../core/widgets/tone/tone_field.dart';
import '../../../core/widgets/tone/tone_ignore_rules_card.dart';
import '../../../core/widgets/tone/tone_ignore_sheets.dart';
import '../../../core/widgets/tone/tone_illustration.dart';
import '../../../core/widgets/tone/tone_link.dart';
import '../../../core/widgets/tone/tone_progress.dart';
import '../../../core/widgets/tone/tone_section_header.dart';
import '../../../core/widgets/tone/tone_toast.dart';
import '../../../core/widgets/tone/tone_toggle_row.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../connections/data/connection_service.dart';
import '../../connections/domain/connection.dart';
import '../../dashboard/data/repository_config_service.dart';
import '../../dashboard/domain/repository_config.dart';
import '../../folder_sync/application/folder_sync_scheduler.dart';
import '../../permissions/application/ask_for_file_access.dart';
import '../../permissions/application/folder_permissions_controller.dart';
import '../../permissions/application/notification_permission_controller.dart';
import '../../sync/presentation/sync_tone_ui.dart';
import '../data/folder_sync_metadata_sync_service.dart';
import '../data/sync_pair_service.dart';
import '../domain/sync_endpoint.dart';
import '../domain/sync_enums.dart';
import '../domain/sync_pair.dart';
import '../../../core/widgets/tone/tone_pushed_header.dart';

/// Key of the Save pair button. Tests find it by key because the tone button
/// paints its label in uppercase mono.
const folderSyncSavePairKey = ValueKey<String>('folderSync.savePair');

class FolderSyncPairEditScreen extends ConsumerStatefulWidget {
  const FolderSyncPairEditScreen({
    super.key,
    required this.repository,
    this.pair,
    this.focusNeverSync = false,
  });

  final RepositoryConfig repository;
  final SyncPair? pair;

  /// Scrolls the Never sync section into view (the problems sheet's
  /// "Edit rules" link).
  final bool focusNeverSync;

  @override
  ConsumerState<FolderSyncPairEditScreen> createState() =>
      _FolderSyncPairEditScreenState();
}

class _FolderSyncPairEditScreenState
    extends ConsumerState<FolderSyncPairEditScreen> {
  final _neverSyncKey = GlobalKey();
  final _name = TextEditingController();
  final _sourceRemotePath = TextEditingController();
  final _destinationPath = TextEditingController();
  final _filters = TextEditingController();
  final _maxDelete = TextEditingController(text: '100');
  final _interval = TextEditingController(text: '30');

  List<Connection> _connections = const [];
  String? _connectionId;
  String? _sourceConnectionId;
  String? _sourcePath;
  String _sourceKind = 'local';
  SyncMode _mode = SyncMode.copy;
  bool _includeSourceFolder = true;
  bool _trashEnabled = true;
  String _scheduleType = 'onChange';
  bool _loading = true;
  bool _saving = false;
  ExcludeRules _excludeRules = const ExcludeRules.empty();

  /// The fields show one source and one destination on a connection. A pair
  /// with other sides (made elsewhere) keeps them; only the rest is edited.
  late final bool _keepSides =
      widget.pair != null &&
      ((widget.pair!.sources.length > 1 ||
              widget.pair!.destinations.length > 1) ||
          widget.pair!.destinations.any((side) => side.kind != 'remote') ||
          [
            ...widget.pair!.sources,
            ...widget.pair!.destinations,
          ].any((side) => side.kind == 'remote' && side.connectionId == null));

  @override
  void initState() {
    super.initState();
    final pair = widget.pair;
    if (pair != null) {
      _excludeRules = pair.excludeRules;
      _name.text = pair.name;
      _mode = pair.mode;
      _includeSourceFolder = pair.includeSourceFolder;
      _trashEnabled = pair.trashEnabled;
      _scheduleType = pair.scheduleType;
      _interval.text = pair.intervalMinutes.toString();
      _maxDelete.text = pair.maxDeleteCount.toString();
      _filters.text = pair.filters.join('\n');
      if (pair.sources.isNotEmpty) {
        final source = pair.sources.first;
        _sourceKind = source.kind == 'remote' ? 'remote' : 'local';
        _sourcePath =
            source.localPath ?? (source.kind == 'local' ? source.path : null);
        _sourceConnectionId = source.connectionId;
        _sourceRemotePath.text = source.kind == 'remote' ? source.path : '';
      }
      _connectionId = pair.destinations.isEmpty
          ? null
          : pair.destinations.first.connectionId;
      _destinationPath.text = pair.destinations.isEmpty
          ? ''
          : pair.destinations.first.path;
    }
    _loadConnections();
    if (widget.focusNeverSync) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final context = _neverSyncKey.currentContext;
        if (context == null) return;
        unawaited(
          Scrollable.ensureVisible(
            context,
            alignment: 0.05,
            duration: const Duration(milliseconds: 300),
            curve: Curves.easeOutCubic,
          ),
        );
      });
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _sourceRemotePath.dispose();
    _destinationPath.dispose();
    _filters.dispose();
    _maxDelete.dispose();
    _interval.dispose();
    super.dispose();
  }

  Future<void> _loadConnections() async {
    try {
      final connections = await ref
          .read(connectionServiceProvider)
          .getAllConnections();
      if (!mounted) return;
      setState(() {
        _connections = connections;
        _connectionId ??=
            widget.repository.connectionId ??
            (connections.isEmpty ? null : connections.first.id);
        _sourceConnectionId ??= _connectionId;
        _loading = false;
      });
    } on Object catch (error) {
      debugPrint('[FolderSyncPairEdit] connections failed: $error');
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  Future<void> _pickSource() async {
    if (!await askForFileAccess(ref)) {
      _showWarning(fileAccessStillOffCopy().message);
      return;
    }
    if (!mounted) return;
    final ios = !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
    final selected = ios
        ? (await ref
                  .read(folderPermissionsControllerProvider.notifier)
                  .pickFolder())
              ?.path
        : await FilePicker.getDirectoryPath(
            dialogTitle: 'Select the folder to sync',
          );
    if (selected == null || selected.trim().isEmpty || !mounted) return;
    setState(() => _sourcePath = selected);
    // macOS grants a picked folder only until the app quits; the bookmark
    // keeps scheduled and on-change syncs able to read it after a relaunch.
    unawaited(ref.read(folderAccessServiceProvider).remember(selected));
    unawaited(_askOnceForSource(selected));
  }

  /// Detects `.gitignore` / `.stignore` in the newly picked local source and
  /// asks once per unanswered type. Answers live in the
  /// form until Save pair writes them.
  Future<void> _askOnceForSource(String folder) async {
    final result = await ref.read(ignoreDetectionServiceProvider).detectPaths([
      folder,
    ]);
    final now = DateTime.now();
    final draft =
        widget.pair ??
        SyncPair(
          id: const Uuid().v4(),
          repositoryId: widget.repository.id,
          name: _name.text.trim(),
          createdAt: now,
          updatedAt: now,
        );
    var rules = _excludeRules;
    for (final type in IgnoreFileType.values) {
      if (rules.answerFor(type) != null) continue;
      final found = switch (type) {
        IgnoreFileType.gitignore => result.hasGitignore,
        IgnoreFileType.stignore => result.hasStignore,
      };
      if (!found || !mounted) continue;
      final answer = await ref
          .read(pendingIgnoreAskControllerProvider.notifier)
          .askSyncPair(pair: draft, type: type, folderPath: folder);
      rules = rules.withAnswer(type, answer);
      if (mounted) setState(() => _excludeRules = rules);
    }
  }

  Future<void> _addPath() async {
    final entry = await showAddPathFlow(
      context,
      allowPath: !kIsWeb,
      canRead: ref.read(excludePatternCheckProvider),
      pickPath: _pickPath,
    );
    if (entry == null || !mounted) return;
    setState(() => _excludeRules = _excludeRules.add(entry));
  }

  Future<String?> _pickPath(bool file) async {
    if (file) {
      final result = await FilePicker.pickFiles(dialogTitle: 'Choose a file');
      final path = result.firstOrNull?.path;
      if (path == null || path.trim().isEmpty) return null;
      // Native separators: Windows pickers return backslash paths.
      final parent = p.dirname(path);
      if (parent.isNotEmpty) {
        unawaited(ref.read(folderAccessServiceProvider).remember(parent));
      }
      return path;
    }
    final dir = await FilePicker.getDirectoryPath(
      dialogTitle: 'Choose a folder',
    );
    if (dir != null && dir.trim().isNotEmpty) {
      unawaited(ref.read(folderAccessServiceProvider).remember(dir));
    }
    return dir;
  }

  Future<void> _removeRule(int index) async {
    final removal = _excludeRules.removeAt(index);
    final removed = removal.removed;
    if (removed == null) return;
    setState(() => _excludeRules = removal.rules);
    await showUndoToast(
      context,
      message: 'Removed ${ToneIgnoreRulesCard.labelFor(removed)}',
      onCommit: () {},
      onUndo: () {
        if (mounted) setState(() => _excludeRules = removal.previous);
      },
    );
  }

  Future<void> _save() async {
    if (_saving) return;
    final name = _name.text.trim();
    final localSource = _sourcePath ?? '';
    final remoteSourcePath = _sourceRemotePath.text.trim();
    final destination = _destinationPath.text.trim();
    final connection = _connections
        .where((entry) => entry.id == _connectionId)
        .firstOrNull;
    final sourceConnection = _connections
        .where((entry) => entry.id == _sourceConnectionId)
        .firstOrNull;
    final isRemoteSource = _sourceKind == 'remote';

    if (name.isEmpty || (destination.isEmpty && !_keepSides)) {
      _showWarning('Add a name and destination path.');
      return;
    }
    if (_keepSides) return _store(name, null, null);
    if (isRemoteSource) {
      if (sourceConnection == null || remoteSourcePath.isEmpty) {
        _showWarning('Choose a source connection and path.');
        return;
      }
    } else if (localSource.isEmpty) {
      _showWarning('Choose a local source folder.');
      return;
    }
    if (connection == null) {
      _showWarning('Choose a backend connection for the destination.');
      return;
    }
    await _store(
      name,
      isRemoteSource
          ? SyncEndpoint(
              kind: 'remote',
              connectionId: sourceConnection!.id,
              remoteName: sourceConnection.id,
              path: remoteSourcePath,
            )
          : SyncEndpoint(path: localSource, localPath: localSource),
      SyncEndpoint(
        kind: 'remote',
        connectionId: connection.id,
        remoteName: connection.id,
        path: destination,
      ),
    );
  }

  /// Whether [path] on a connection is inside a backup or holds one: this
  /// backup's own path, or any other backup on the same connection.
  Future<bool> _touchesBackup(String connectionId, String path) async {
    List<String> parts(String value) => [
      for (final part in value.replaceAll(r'\', '/').split('/'))
        if (part.trim().isNotEmpty && part != '.') part.trim(),
    ];
    final target = parts(path);
    bool overlaps(String backupPath) {
      final backup = parts(backupPath);
      final shorter = math.min(backup.length, target.length);
      return backup.isNotEmpty &&
          listEquals(backup.sublist(0, shorter), target.sublist(0, shorter));
    }

    if (overlaps(widget.repository.path)) return true;
    final backups = await ref
        .read(repositoryConfigServiceProvider)
        .getRepositories();
    return backups.any(
      (backup) =>
          (backup.connectionId ?? backup.remoteName) == connectionId &&
          overlaps(backup.path),
    );
  }

  /// Saves the form. Without [source] and [destination] the pair keeps its
  /// own sides.
  Future<void> _store(
    String name,
    SyncEndpoint? source,
    SyncEndpoint? destination,
  ) async {
    setState(() => _saving = true);
    try {
      // A working tree written into the backup storage path can corrupt the
      // repository. This is a hard stop, not a dismissible warning.
      if (destination != null &&
          await _touchesBackup(destination.connectionId!, destination.path)) {
        if (mounted) setState(() => _saving = false);
        _showWarning(
          'Choose a destination outside the backup storage path. '
          'Writing a working tree there can corrupt the backup.',
        );
        return;
      }
      // The pair as it is now: a run may have ended since this page opened.
      final existing = widget.pair == null
          ? null
          : await ref.read(syncPairServiceProvider).get(widget.pair!.id) ??
                widget.pair;
      final now = DateTime.now();
      final edited =
          (existing ??
                  SyncPair(
                    id: const Uuid().v4(),
                    repositoryId: widget.repository.id,
                    name: name,
                    createdAt: now,
                    updatedAt: now,
                  ))
              .copyWith(
                name: name,
                sources: source == null ? null : [source],
                destinations: destination == null ? null : [destination],
                mode: _mode,
                includeSourceFolder: _includeSourceFolder,
                filters: _filters.text
                    .split('\n')
                    .map((line) => line.trim())
                    .where((line) => line.isNotEmpty)
                    .toList(growable: false),
                maxDeleteCount: int.tryParse(_maxDelete.text.trim()) ?? 100,
                trashEnabled: _trashEnabled,
                scheduleType: _scheduleType,
                intervalMinutes: int.tryParse(_interval.text.trim()) ?? 30,
                excludeRules: _excludeRules,
                // Encryption is required by product decision: FolderSyncRunner
                // wraps the destination in an rclone crypt remote.
                encryptionMode: existing?.encryptionMode ?? 'required',
                updatedAt: now,
              );
      final pair = existing != null && edited.startsOver(existing)
          ? edited.copyWith(needsResync: true)
          : edited;

      await ref.read(syncPairServiceProvider).save(pair);
      await ref.read(folderSyncSchedulerProvider).refresh();
      unawaited(
        ref.read(folderSyncMetadataSyncServiceProvider).sync().catchError((
          Object error,
        ) {
          debugPrint('[FolderSyncPairEdit] metadata sync failed: $error');
          return const FolderSyncMetadataSyncResult(cloudUnavailable: true);
        }),
      );
      if (!mounted) return;
      if (_scheduleType != 'manual') {
        unawaited(
          ref
              .read(notificationPermissionControllerProvider.notifier)
              .requestPermission(onlyOnce: true),
        );
      }
      Navigator.of(context).pop();
    } on Object catch (error) {
      if (!mounted) return;
      setState(() => _saving = false);
      _showError(
        uiErrorMessage(
          error,
          fallback: 'The sync pair could not be saved. Try again.',
        ),
      );
    }
  }

  void _showWarning(String message) {
    if (!mounted) return;
    showToneToast(
      context,
      message: message,
      type: ToneToastType.error,
      icon: 'triangle-alert',
    );
  }

  void _showError(String message) {
    if (!mounted) return;
    showToneToast(context, message: message, type: ToneToastType.error);
  }

  DropdownMenuItem<T> _menuItem<T>(
    BuildContext context,
    T value,
    String label,
  ) {
    return DropdownMenuItem<T>(
      value: value,
      child: Text(
        label,
        style: context.toneBody.copyWith(fontSize: 15, color: context.mono.ink),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return IgnoreAskPresenter(
      child: QuietPage(
        maxWidth: 1200,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TonePushedHeader(
              title: widget.pair == null ? 'New sync pair' : 'Edit sync pair',
              subtitle: widget.repository.name,
              onBack: () => Navigator.of(context).maybePop(),
              wideEdgeOutset: 80,
              wideSubtitleGap: 4,
            ),
            SizedBox(height: MediaQuery.sizeOf(context).width >= 760 ? 28 : 21),
            LayoutBuilder(
              builder: (context, constraints) {
                final wide = constraints.maxWidth >= 860;
                final pairFields = _buildPairFields(context, wide: wide);
                final behaviorFields = _buildBehaviorFields(
                  context,
                  wide: wide,
                );
                if (!wide) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ...pairFields,
                      const SizedBox(height: 24),
                      ...behaviorFields,
                      const SizedBox(height: 28),
                      _buildSaveButtons(),
                      const SizedBox(height: 32),
                    ],
                  );
                }
                final editing = widget.pair != null;
                final pairColumn = Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: pairFields,
                );
                final behaviorColumn = Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ...behaviorFields,
                    const SizedBox(height: 16),
                    _buildSaveButtons(),
                  ],
                );
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (editing) ...[
                      Expanded(child: behaviorColumn),
                      const SizedBox(width: 40),
                      SizedBox(width: 400, child: pairColumn),
                    ] else ...[
                      Expanded(child: pairColumn),
                      const SizedBox(width: 40),
                      SizedBox(width: 400, child: behaviorColumn),
                    ],
                  ],
                );
              },
            ),
            const SizedBox(height: 32),
          ],
        ),
      ),
    );
  }

  List<Widget> _buildPairFields(BuildContext context, {required bool wide}) {
    return [
      const ToneSectionLabel('Pair'),
      ToneField(label: 'Name', controller: _name, hint: 'Documents mirror'),
      const SizedBox(height: 16),
      if (_keepSides) ...[
        const ToneSectionLabel('Folders'),
        ToneGroupCard(
          children: [
            for (final side in widget.pair!.sources)
              SyncFactRow(label: 'Source', value: side.localPath ?? side.path),
            for (final side in widget.pair!.destinations)
              SyncFactRow(
                label: 'Destination',
                value: side.localPath ?? side.path,
              ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          'The folders of this pair cannot be changed here.',
          style: context.toneBody.copyWith(fontSize: 12, height: 17 / 12),
        ),
      ] else
        ..._buildSideFields(context),
    ];
  }

  List<Widget> _buildSideFields(BuildContext context) {
    final mono = context.mono;
    // A connection that is gone is not in the list, and is never replaced
    // without the person's choice.
    String? listed(String? id) =>
        _connections.any((connection) => connection.id == id) ? id : null;
    return [
      const ToneSectionLabel('Source'),
      Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: ToneFieldLabel('Source type'),
      ),
      DropdownButtonFormField<String>(
        initialValue: _sourceKind,
        isExpanded: true,
        decoration: toneInputDecoration(context),
        icon: QuietGlyph('chevron-down', size: 18, color: mono.muted),
        style: context.toneBody.copyWith(fontSize: 15, color: mono.ink),
        items: [
          _menuItem(context, 'local', 'Local folder'),
          _menuItem(context, 'remote', 'Backend path'),
        ],
        onChanged: (value) {
          if (value != null) setState(() => _sourceKind = value);
        },
      ),
      const SizedBox(height: 16),
      if (_sourceKind == 'local') ...[
        const SizedBox(height: 16),
        Text('LOCAL FOLDER', style: context.toneSectionLabel),
        const SizedBox(height: 10),
        SizedBox(
          height: 20,
          child: Row(
            children: [
              Expanded(
                child: Text(
                  _sourcePath ?? 'No folder selected',
                  style: context.toneBody.copyWith(
                    fontSize: 13.5,
                    color: _sourcePath == null ? mono.faint : mono.ink,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              ToneLink(
                color: context.mono.ink,
                label: 'Choose',
                padding: EdgeInsets.zero,
                onTap: _pickSource,
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
      ] else ...[
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: ToneFieldLabel('Source connection'),
        ),
        DropdownButtonFormField<String>(
          initialValue: listed(_sourceConnectionId),
          isExpanded: true,
          decoration: toneInputDecoration(context),
          icon: QuietGlyph('chevron-down', size: 18, color: mono.muted),
          style: context.toneBody.copyWith(fontSize: 15, color: mono.ink),
          items: [
            for (final connection in _connections)
              _menuItem(context, connection.id, connection.displayName),
          ],
          onChanged: (value) => setState(() => _sourceConnectionId = value),
        ),
        const SizedBox(height: 12),
        ToneField(
          label: 'Source path',
          controller: _sourceRemotePath,
          hint: 'path/on/backend',
        ),
      ],
      if (_sourceKind != 'local') const SizedBox(height: 20),
      const ToneSectionLabel('Destination'),
      if (_loading)
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 12),
          child: ToneProgressBar(indeterminate: true, role: ToneRole.device),
        )
      else if (_connections.isEmpty)
        const ToneEmptyState(
          subject: ToneIllustrationSubject.connect,
          title: 'No backend connection',
          body:
              'Add a cloud or remote backend in Connections first. '
              'The sync data path never uses Syncter cloud.',
        )
      else ...[
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: ToneFieldLabel('Connection'),
        ),
        DropdownButtonFormField<String>(
          initialValue: listed(_connectionId),
          isExpanded: true,
          decoration: toneInputDecoration(context),
          icon: QuietGlyph('chevron-down', size: 18, color: mono.muted),
          style: context.toneBody.copyWith(fontSize: 15, color: mono.ink),
          items: [
            for (final connection in _connections)
              _menuItem(context, connection.id, connection.displayName),
          ],
          onChanged: (value) => setState(() => _connectionId = value),
        ),
        const SizedBox(height: 12),
        ToneField(
          label: 'Destination path',
          controller: _destinationPath,
          hint: 'mirrors/documents',
          note: 'A prefix in backup storage. Never the backup storage path.',
        ),
      ],
    ];
  }

  Widget _neverSyncSection(BuildContext context) {
    final folder = _sourcePath ?? '';
    final query = folder.isEmpty || _sourceKind != 'local'
        ? const IgnoreDetectionQuery.folders(<String>[])
        : IgnoreDetectionQuery.folders([folder]);
    final detection = ref
        .watch(ignoreDetectionControllerProvider(query))
        .asData
        ?.value;
    final known = detection != null && !detection.isLoading;
    return Column(
      key: _neverSyncKey,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const ToneSectionLabel('Never sync'),
        ToneIgnoreRulesCard(
          entries: _excludeRules.entries,
          // Design `_rules_card`: 52 px entries on phones, 56 px only on the
          // desktop designs (the same rule the Never back up section applies).
          entryHeight: MediaQuery.sizeOf(context).width >= 760 ? 56 : 52,
          semanticPrefix: 'Never sync',
          onAddPath: _addPath,
          onRemove: _removeRule,
          showGitignore: known && detection.result.hasGitignore,
          showStignore: known && detection.result.hasStignore,
          followGitignore: _excludeRules.followGitignore ?? false,
          followStignore: _excludeRules.followStignore ?? false,
          onFollowGitignoreChanged: (value) => setState(
            () => _excludeRules = _excludeRules.withFollowGitignore(value),
          ),
          onFollowStignoreChanged: (value) => setState(
            () => _excludeRules = _excludeRules.withFollowStignore(value),
          ),
        ),
        const SizedBox(height: 16),
        ToneIgnoreRulesNote(
          onHowItWorks: () => unawaited(ToneIgnoreRulesNote.openDocs()),
        ),
        const SizedBox(height: 24),
        ..._buildAdvancedFields(context),
      ],
    );
  }

  List<Widget> _buildBehaviorFields(
    BuildContext context, {
    required bool wide,
  }) {
    final mono = context.mono;
    return [
      const ToneSectionLabel('Schedule'),
      Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: ToneFieldLabel('Run when'),
      ),
      DropdownButtonFormField<String>(
        initialValue: _scheduleType,
        isExpanded: true,
        decoration: toneInputDecoration(context),
        icon: QuietGlyph('chevron-down', size: 18, color: mono.muted),
        style: context.toneBody.copyWith(fontSize: 15, color: mono.ink),
        items: [
          _menuItem(
            context,
            'onChange',
            isPhonePlatform()
                ? 'Every 15 minutes, if the phone allows it'
                : 'On change + 15-minute check',
          ),
          _menuItem(context, 'interval', 'Every N minutes'),
          _menuItem(context, 'manual', 'Manual only'),
        ],
        onChanged: (value) {
          if (value != null) setState(() => _scheduleType = value);
        },
      ),
      if (_scheduleType == 'interval') ...[
        const SizedBox(height: 12),
        ToneField(
          label: 'Interval (minutes)',
          controller: _interval,
          keyboardType: TextInputType.number,
          note:
              'Minimum 1 minute; background execution may be '
              'deferred by the operating system.',
        ),
      ],
      const SizedBox(height: 16),
      const ToneSectionLabel('Behavior'),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final mode in SyncMode.values)
            ToneChoiceChip(
              label: _modeChipLabel(mode),
              selected: _mode == mode,
              onTap: () => setState(() => _mode = mode),
            ),
        ],
      ),
      const SizedBox(height: 8),
      Text(
        folderSyncModeNote(_mode, localSource: _sourceKind == 'local'),
        style: context.toneBody.copyWith(fontSize: 12, height: 17 / 12),
      ),
      const SizedBox(height: 9),
      ToneGroupCard(
        children: [
          ToneToggleRow(
            title: 'Include source folder name',
            subtitle:
                'Prevents flattening the folder into the destination root.',
            value: _includeSourceFolder,
            onChanged: (value) => setState(() => _includeSourceFolder = value),
          ),
          ToneToggleRow(
            title: 'Keep a trash copy',
            value: _trashEnabled,
            onChanged: (value) => setState(() => _trashEnabled = value),
          ),
        ],
      ),
      const SizedBox(height: 16),
      ToneField(
        label: 'Max deletes',
        controller: _maxDelete,
        keyboardType: TextInputType.number,
        note: 'Mirror safety guard. 0 means unlimited.',
      ),
      const SizedBox(height: 24),
      _neverSyncSection(context),
    ];
  }

  List<Widget> _buildAdvancedFields(BuildContext context) {
    return [
      ToneField(
        label: 'Filters (one rclone rule per line)',
        controller: _filters,
        minLines: 3,
        maxLines: 6,
        hint: '- .git/**\n- node_modules/**',
      ),
      const SizedBox(height: 16),
      Text(
        'Files and their names are encrypted before they leave this '
        'device. The key is kept in your vault.',
        style: context.toneBody.copyWith(fontSize: 12, height: 17 / 12),
      ),
    ];
  }

  Widget _buildSaveButtons() {
    final save = ToneButton(
      key: folderSyncSavePairKey,
      label: 'Save pair',
      loading: _saving,
      expand: true,
      onPressed: _saving ? null : _save,
    );
    final cancel = ToneButton(
      label: 'Cancel',
      kind: ToneButtonKind.secondary,
      expand: true,
      onPressed: () => Navigator.of(context).maybePop(),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        // At 320 px with 1.3x text the pair of 50 px uppercase buttons no
        // longer fits on one line, so stack them.
        if (constraints.maxWidth < 340) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [save, const SizedBox(height: 8), cancel],
          );
        }
        if (constraints.maxWidth >= 420) {
          return Row(
            children: [
              SizedBox(width: 200, child: save),
              const SizedBox(width: 16),
              SizedBox(width: 160, child: cancel),
            ],
          );
        }
        return Row(
          children: [
            Expanded(child: save),
            const SizedBox(width: 12),
            Expanded(child: cancel),
          ],
        );
      },
    );
  }
}

/// What a mode does to the files, in one sentence. The modes that remove or
/// replace files run only with the trash copy on.
String folderSyncModeNote(
  SyncMode mode, {
  required bool localSource,
}) => switch (mode) {
  SyncMode.copy => 'Copy is additive and never overwrites existing files.',
  SyncMode.mirror =>
    'Mirror makes the destination match the source: files that are only in '
        'the destination go to its trash. Keep the trash copy on.',
  SyncMode.move =>
    'Move copies files to the destination, then removes them from '
        '${localSource ? 'this device' : 'the source'}. Keep the trash copy on.',
  SyncMode.twoWay =>
    'Two-way sends new, changed and deleted files in both directions. '
        'Keep the trash copy on.',
};

String _modeChipLabel(SyncMode mode) => switch (mode) {
  SyncMode.copy => 'Copy',
  SyncMode.mirror => 'Mirror',
  SyncMode.move => 'Move',
  SyncMode.twoWay => 'Two-way',
};
