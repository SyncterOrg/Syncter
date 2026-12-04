import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/platform/folder_access.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../connections/data/connection_service.dart';
import '../../connections/domain/connection.dart';
import '../../dashboard/domain/repository_config.dart';
import '../../folder_sync/application/folder_sync_scheduler.dart';
import '../data/folder_sync_metadata_sync_service.dart';
import '../data/sync_pair_service.dart';
import '../domain/sync_endpoint.dart';
import '../domain/sync_enums.dart';
import '../domain/sync_pair.dart';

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
      _show('Add a name and destination path.');
      return;
    }
    if (isRemoteSource) {
      if (sourceConnection == null || remoteSourcePath.isEmpty) {
        _show('Choose a source connection and path.');
        return;
      }
    } else if (localSource.isEmpty) {
      _show('Choose a local source folder.');
      return;
    }
    if (connection == null) {
      _show('Choose a backend connection for the destination.');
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
      _show(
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
      _show(
        uiErrorMessage(
          error,
          fallback: 'The sync pair could not be saved. Try again.',
        ),
      );
    }
  }

  void _show(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    return QuietPage(
      maxWidth: 720,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          QuietHeader(
            title: widget.pair == null ? 'New sync pair' : 'Edit sync pair',
            subtitle: widget.repository.name,
            onBack: () => Navigator.of(context).maybePop(),
          ),
          const SizedBox(height: 24),
          const QuietSectionLabel('Pair'),
          _LabeledField(
            label: 'Name',
            child: TextField(
              controller: _name,
              decoration: const InputDecoration(hintText: 'Documents mirror'),
            ),
          ),
          const SizedBox(height: 16),
          const QuietSectionLabel('Source'),
          DropdownButtonFormField<String>(
            initialValue: _sourceKind,
            decoration: const InputDecoration(labelText: 'Source type'),
            items: const [
              DropdownMenuItem(value: 'local', child: Text('Local folder')),
              DropdownMenuItem(value: 'remote', child: Text('Backend path')),
            ],
            onChanged: (value) {
              if (value != null) setState(() => _sourceKind = value);
            },
          ),
          const SizedBox(height: 12),
          if (_sourceKind == 'local')
            _LabeledField(
              label: 'Local folder',
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      _sourcePath ?? 'No folder selected',
                      style: context.quietBodySm,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  QuietLink(label: 'Choose', onTap: _pickSource),
                ],
              ),
            )
          else ...[
            DropdownButtonFormField<String>(
              initialValue: _sourceConnectionId,
              decoration: const InputDecoration(labelText: 'Source connection'),
              items: [
                for (final connection in _connections)
                  DropdownMenuItem(
                    value: connection.id,
                    child: Text(connection.displayName),
                  ),
              ],
              onChanged: (value) => setState(() => _sourceConnectionId = value),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _sourceRemotePath,
              decoration: const InputDecoration(
                labelText: 'Source path',
                hintText: 'path/on/backend',
              ),
            ),
          ],
          const SizedBox(height: 20),
          const QuietSectionLabel('Destination'),
          if (_loading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: LinearProgressIndicator(),
            )
          else if (_connections.isEmpty)
            const QuietEmptyState(
              title: 'No backend connection',
              body:
                  'Add a cloud or remote backend in Connections first. '
                  'The sync data path never uses Syncter cloud.',
            )
          else ...[
            DropdownButtonFormField<String>(
              initialValue: _connectionId,
              decoration: const InputDecoration(labelText: 'Connection'),
              items: [
                for (final connection in _connections)
                  DropdownMenuItem(
                    value: connection.id,
                    child: Text(connection.displayName),
                  ),
              ],
              onChanged: (value) => setState(() => _connectionId = value),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _destinationPath,
              decoration: const InputDecoration(
                labelText: 'Destination path',
                hintText: 'mirrors/documents',
                helperText: 'A prefix in backup storage. Never the backup storage path.',
              ),
            ),
          ],
          const SizedBox(height: 20),
          const QuietSectionLabel('Schedule'),
          DropdownButtonFormField<String>(
            initialValue: _scheduleType,
            decoration: const InputDecoration(labelText: 'Run when'),
            items: const [
              DropdownMenuItem(
                value: 'onChange',
                child: Text('On change + 15-minute check'),
              ),
              DropdownMenuItem(
                value: 'interval',
                child: Text('Every N minutes'),
              ),
              DropdownMenuItem(value: 'manual', child: Text('Manual only')),
            ],
            onChanged: (value) {
              if (value != null) setState(() => _scheduleType = value);
            },
          ),
          if (_scheduleType == 'interval') ...[
            const SizedBox(height: 12),
            _LabeledField(
              label: 'Interval (minutes)',
              child: TextField(
                controller: _interval,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  helperText:
                      'Minimum 1 minute; background execution may be '
                      'deferred by the operating system.',
                ),
              ),
            ),
          ],
          const SizedBox(height: 20),
          const QuietSectionLabel('Behavior'),
          DropdownButtonFormField<SyncMode>(
            initialValue: _mode,
            decoration: const InputDecoration(labelText: 'Mode'),
            items: const [
              DropdownMenuItem(value: SyncMode.copy, child: Text('Copy')),
              DropdownMenuItem(value: SyncMode.mirror, child: Text('Mirror')),
              DropdownMenuItem(value: SyncMode.move, child: Text('Move')),
              DropdownMenuItem(value: SyncMode.twoWay, child: Text('Two-way')),
            ],
            onChanged: (value) {
              if (value != null) setState(() => _mode = value);
            },
          ),
          const SizedBox(height: 6),
          Text(
            _mode == SyncMode.copy
                ? 'Copy is additive and never overwrites existing files.'
                : 'Mirror deletes destination extras. Trash is applied through a sibling '
                      'backup directory; keep it enabled for safe runs.',
            style: context.quietHint,
          ),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            title: const Text('Include source folder name'),
            subtitle: const Text(
              'Prevents flattening the folder into the destination root.',
            ),
            value: _includeSourceFolder,
            onChanged: (value) => setState(() => _includeSourceFolder = value),
          ),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            title: const Text('Keep a trash copy'),
            value: _trashEnabled,
            onChanged: (value) => setState(() => _trashEnabled = value),
          ),
          _LabeledField(
            label: 'Max deletes',
            child: TextField(
              controller: _maxDelete,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                helperText: 'Mirror safety guard. 0 means unlimited.',
              ),
            ),
          ),
          const SizedBox(height: 16),
          _LabeledField(
            label: 'Filters (one rclone rule per line)',
            child: TextField(
              controller: _filters,
              minLines: 3,
              maxLines: 6,
              decoration: const InputDecoration(
                hintText: '- .git/**\n- node_modules/**',
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            'Files and their names are encrypted before they leave this '
            'device. The key is kept safe with your Syncter password.',
            style: context.quietHint,
          ),
          const SizedBox(height: 28),
          Row(
            children: [
              FilledButton(
                onPressed: _saving ? null : _save,
                child: Text(_saving ? 'Saving…' : 'Save pair'),
              ),
              const SizedBox(width: 12),
              QuietLink(
                label: 'Cancel',
                onTap: () => Navigator.of(context).maybePop(),
              ),
            ],
          ),
          const SizedBox(height: 32),
        ],
      ),
    );
  }
}

class _LabeledField extends StatelessWidget {
  const _LabeledField({required this.label, required this.child});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [QuietFieldLabel(label), const SizedBox(height: 6), child],
      ),
    );
  }
}
