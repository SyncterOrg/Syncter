import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/platform/folder_access.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../../core/widgets/tone/tone_banner.dart';
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_choice_chip.dart';
import '../../../core/widgets/tone/tone_field.dart';
import '../../../core/widgets/tone/tone_illustration.dart';
import '../../../core/widgets/tone/tone_link.dart';
import '../../../core/widgets/tone/tone_progress.dart';
import '../../../core/widgets/tone/tone_section_header.dart';
import '../../../core/widgets/tone/tone_toast.dart';
import '../../../core/widgets/tone/tone_toggle_row.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../connections/data/connection_service.dart';
import '../../connections/domain/connection.dart';
import '../../dashboard/domain/repository_config.dart';
import '../../folder_sync/application/folder_sync_scheduler.dart';
import '../data/folder_sync_metadata_sync_service.dart';
import '../data/sync_pair_service.dart';
import '../domain/sync_endpoint.dart';
import '../domain/sync_enums.dart';
import '../domain/sync_pair.dart';

/// Key of the Save pair button. Tests find it by key because the tone button
/// paints its label in uppercase mono.
const folderSyncSavePairKey = ValueKey<String>('folderSync.savePair');

class FolderSyncPairEditScreen extends ConsumerStatefulWidget {
  const FolderSyncPairEditScreen({
    super.key,
    required this.repository,
    this.pair,
  });

  final RepositoryConfig repository;
  final SyncPair? pair;

  @override
  ConsumerState<FolderSyncPairEditScreen> createState() =>
      _FolderSyncPairEditScreenState();
}

class _FolderSyncPairEditScreenState
    extends ConsumerState<FolderSyncPairEditScreen> {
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

  @override
  void initState() {
    super.initState();
    final pair = widget.pair;
    if (pair != null) {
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
    final selected = await FilePicker.getDirectoryPath(
      dialogTitle: 'Select the folder to sync',
    );
    if (selected == null || selected.trim().isEmpty) return;
    setState(() => _sourcePath = selected);
    // macOS grants a picked folder only until the app quits; the bookmark
    // keeps scheduled and on-change syncs able to read it after a relaunch.
    unawaited(ref.read(folderAccessServiceProvider).remember(selected));
  }

  Future<void> _save() async {
    if (_saving) return;
    final name = _name.text.trim();
    final localSource = (_sourcePath ?? '').trim();
    final remoteSourcePath = _sourceRemotePath.text.trim();
    final destination = _destinationPath.text.trim();
    final connection = _connections
        .where((entry) => entry.id == _connectionId)
        .firstOrNull;
    final sourceConnection = _connections
        .where((entry) => entry.id == _sourceConnectionId)
        .firstOrNull;
    final isRemoteSource = _sourceKind == 'remote';

    if (name.isEmpty || destination.isEmpty) {
      _showWarning('Add a name and destination path.');
      return;
    }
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
    // A working tree written into the backup storage path can corrupt the
    // repository. This is a hard stop, not a dismissible warning.
    String normalizePath(String value) =>
        value.trim().replaceAll(RegExp(r'/+$'), '');
    final backupPath = normalizePath(widget.repository.path);
    final destinationPath = normalizePath(destination);
    if (backupPath.isNotEmpty &&
        (destinationPath == backupPath ||
            destinationPath.startsWith('$backupPath/'))) {
      _showWarning(
        'Choose a destination outside the backup storage path. '
        'Writing a working tree there can corrupt the backup.',
      );
      return;
    }

    setState(() => _saving = true);
    try {
      final existing = widget.pair;
      final now = DateTime.now();
      final pair =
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
                sources: [
                  if (isRemoteSource)
                    SyncEndpoint(
                      kind: 'remote',
                      connectionId: sourceConnection!.id,
                      remoteName: sourceConnection.id,
                      path: remoteSourcePath,
                    )
                  else
                    SyncEndpoint(
                      kind: 'local',
                      path: localSource,
                      localPath: localSource,
                    ),
                ],
                destinations: [
                  SyncEndpoint(
                    kind: 'remote',
                    connectionId: connection.id,
                    remoteName: connection.id,
                    path: destination,
                  ),
                ],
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
                // Encryption is required by product decision: FolderSyncRunner
                // wraps the destination in an rclone crypt remote.
                encryptionMode: existing?.encryptionMode ?? 'required',
                updatedAt: now,
              );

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
    showToneToast(context, message: message, type: ToneToastType.warning);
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
    return QuietPage(
      maxWidth: 1192,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          QuietHeader(
            title: widget.pair == null ? 'New sync pair' : 'Edit sync pair',
            subtitle: widget.repository.name,
            onBack: () => Navigator.of(context).maybePop(),
          ),
          const SizedBox(height: 24),
          LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth >= 860;
              final pairFields = _buildPairFields(context, wide: wide);
              final behaviorFields = _buildBehaviorFields(context, wide: wide);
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
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: pairFields,
                    ),
                  ),
                  const SizedBox(width: 32),
                  SizedBox(
                    width: 400,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        ...behaviorFields,
                        const SizedBox(height: 28),
                        _buildSaveButtons(),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 32),
        ],
      ),
    );
  }

  List<Widget> _buildPairFields(BuildContext context, {required bool wide}) {
    final mono = context.mono;
    return [
      const ToneSectionLabel('Pair'),
      ToneField(label: 'Name', controller: _name, hint: 'Documents mirror'),
      const SizedBox(height: 20),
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
        const ToneSectionLabel('Local folder'),
        Row(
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
              onTap: _pickSource,
            ),
          ],
        ),
      ] else ...[
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: ToneFieldLabel('Source connection'),
        ),
        DropdownButtonFormField<String>(
          initialValue: _sourceConnectionId,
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
      const SizedBox(height: 20),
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
          initialValue: _connectionId,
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
      if (wide) ...[
        const SizedBox(height: 24),
        ..._buildAdvancedFields(context),
      ],
    ];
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
          _menuItem(context, 'onChange', 'On change + 15-minute check'),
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
      const SizedBox(height: 20),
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
      const SizedBox(height: 10),
      Text(
        _mode == SyncMode.copy
            ? 'Copy is additive and never overwrites existing files.'
            : 'Mirror deletes destination extras. Trash is applied through a sibling '
                  'backup directory; keep it enabled for safe runs.',
        style: context.toneBody.copyWith(fontSize: 12, height: 17 / 12),
      ),
      const SizedBox(height: 16),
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
      if (!wide) ...[
        const SizedBox(height: 24),
        ..._buildAdvancedFields(context),
      ],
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
        'device. The key is kept safe with your Syncter password.',
        style: context.toneBody.copyWith(fontSize: 12, height: 17 / 12),
      ),
    ];
  }

  Widget _buildSaveButtons() {
    final save = ToneButton(
      key: folderSyncSavePairKey,
      label: _saving ? 'Saving…' : 'Save pair',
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

String _modeChipLabel(SyncMode mode) => switch (mode) {
  SyncMode.copy => 'Copy',
  SyncMode.mirror => 'Mirror',
  SyncMode.move => 'Move',
  SyncMode.twoWay => 'Two-way',
};
