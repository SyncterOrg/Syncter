import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../core/platform/browser_restore_directory.dart';
import '../../../core/platform/extracted_file_actions.dart';
import '../../../core/platform/repository_capabilities.dart';
import '../../../core/utils/transfer_formatters.dart';
import '../../../core/theme/app_theme.dart';
import '../../dashboard/application/snapshot_version_controller.dart';
import '../../dashboard/data/repository_config_service.dart';
import '../../dashboard/domain/extract_progress.dart';
import '../../dashboard/domain/repository_config.dart';
import '../../snapshot_browser/presentation/snapshot_browser_screen.dart';
import '../application/restore_controller.dart';

enum _RestoreAction { restore, downloadZip, exportZip }

class RestoreScreen extends ConsumerStatefulWidget {
  final RepositoryConfig? repository;

  const RestoreScreen({super.key, this.repository});

  @override
  ConsumerState<RestoreScreen> createState() => _RestoreScreenState();
}

class _RestoreScreenState extends ConsumerState<RestoreScreen> {
  final _formKey = GlobalKey<FormState>();
  String? _selectedSnapshotId;
  final _destController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _obscurePassword = true;
  RepositoryConfig? _resolvedRepository;
  String? _browserRestoreDirectoryToken;
  String? _browserRestoreDirectoryLabel;
  _RestoreAction? _activeAction;

  RestoreUiCapabilities get _restoreUi => RepositoryCapabilities.restoreUiFor(
    _resolvedRepository ?? widget.repository,
  );

  bool get _usesBrowserDownloadMode => _restoreUi.usesBrowserDownloadMode;

  bool get _usesDirectRestoreMode => _restoreUi.supportsDirectBrowserRestore;

  bool get _usesNativeZipExportMode => _restoreUi.supportsNativeZipExport;

  @override
  void initState() {
    super.initState();
    _prefillPassword();
  }

  Future<void> _prefillPassword() async {
    final repository =
        widget.repository ??
        await ref.read(repositoryConfigServiceProvider).getSelectedRepository();
    if (!mounted || repository == null) return;

    setState(() {
      _resolvedRepository = repository;
      if (_passwordController.text.isEmpty) {
        _passwordController.text = repository.password;
      }
    });
    await ref
        .read(repositoryConfigServiceProvider)
        .setSelectedRepositoryId(repository.id);
    ref.invalidate(availableSnapshotsProvider);
  }

  Future<RepositoryConfig?> _getActiveRepository() async {
    if (_resolvedRepository != null) return _resolvedRepository;
    final repository =
        widget.repository ??
        await ref.read(repositoryConfigServiceProvider).getSelectedRepository();
    if (mounted && repository != null) {
      setState(() => _resolvedRepository = repository);
    }
    return repository;
  }

  Future<void> _pickDest() async {
    final dir = await FilePicker.platform.getDirectoryPath(
      dialogTitle: 'Select restore destination',
    );
    if (dir != null && mounted) setState(() => _destController.text = dir);
  }

  Future<void> _pickBrowserRestoreDirectory() async {
    final previousToken = _browserRestoreDirectoryToken;
    try {
      final selection = await pickBrowserRestoreDirectory();
      if (!mounted || selection == null) {
        return;
      }

      setState(() {
        _browserRestoreDirectoryToken = selection.token;
        _browserRestoreDirectoryLabel = selection.label;
      });
      if (previousToken != null && previousToken != selection.token) {
        releaseBrowserRestoreDirectory(previousToken);
      }
    } catch (error) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not pick a restore folder: $error')),
      );
    }
  }

  void _clearBrowserRestoreDirectory() {
    final token = _browserRestoreDirectoryToken;
    if (token != null) {
      releaseBrowserRestoreDirectory(token);
    }
    setState(() {
      _browserRestoreDirectoryToken = null;
      _browserRestoreDirectoryLabel = null;
    });
  }

  String _snapshotLabel(String snapshotId) {
    return snapshotId.length > 12
        ? '${snapshotId.substring(0, 12)}...'
        : snapshotId;
  }

  Widget _destinationPickerField(bool isLoading) {
    final cs = Theme.of(context).colorScheme;
    final appTheme = context.appTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          onTap: isLoading ? null : _pickDest,
          borderRadius: BorderRadius.circular(12),
          child: InputDecorator(
            decoration: InputDecoration(
              labelText: 'Destination Folder',
              hintText: 'Tap to choose destination…',
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              prefixIcon: const Icon(Icons.folder_open_rounded),
              suffixIcon: const Icon(Icons.drive_folder_upload_rounded),
            ),
            child: Text(
              _destController.text.trim().isEmpty
                  ? 'Tap to choose destination…'
                  : _destController.text.trim(),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: _destController.text.trim().isEmpty
                    ? cs.onSurface.withValues(alpha: appTheme.mutedLow)
                    : cs.onSurface,
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        TextFormField(
          controller: _destController,
          enabled: !isLoading,
          decoration: InputDecoration(
            labelText: 'Destination Folder (manual path)',
            hintText: '/path/to/restore/location',
            helperText: _restoreUi.destinationFieldHelperText,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
            prefixIcon: const Icon(Icons.edit_location_alt_rounded),
          ),
          validator: (value) {
            if (value == null || value.isEmpty) {
              return 'Please choose a destination';
            }
            return null;
          },
        ),
      ],
    );
  }

  Future<void> _openSnapshotBrowser() async {
    if (_selectedSnapshotId == null) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Please select a snapshot')));
      return;
    }
    if (!_formKey.currentState!.validate()) {
      return;
    }

    final repository = await _getActiveRepository();
    if (repository == null) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('No repository configured')));
      return;
    }

    await ref
        .read(repositoryConfigServiceProvider)
        .setSelectedRepositoryId(repository.id);
    ref.invalidate(availableSnapshotsProvider);

    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SnapshotBrowserScreen(
          snapshotID: _selectedSnapshotId!,
          password: _passwordController.text,
          snapshotLabel: _snapshotLabel(_selectedSnapshotId!),
          repository: repository,
        ),
      ),
    );
  }

  Widget _browserRestoreCard(bool isLoading) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Browser Restore Options',
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            _restoreUi.browserRestoreSummary,
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              OutlinedButton.icon(
                onPressed: isLoading ? null : _downloadSnapshotArchive,
                icon: const Icon(Icons.archive_rounded),
                label: const Text('Download Snapshot ZIP'),
              ),
              OutlinedButton.icon(
                onPressed: isLoading ? null : _openSnapshotBrowser,
                icon: const Icon(Icons.folder_open_rounded),
                label: const Text('Browse Snapshot Files'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _directRestoreCard(bool isLoading) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final selectedLabel = _browserRestoreDirectoryLabel?.trim() ?? '';
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Direct Folder Restore',
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Pick a local folder and Syncter will stream snapshot files straight there from the standalone web build without switching to a ZIP download.',
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 14),
          OutlinedButton.icon(
            onPressed: isLoading ? null : _pickBrowserRestoreDirectory,
            icon: const Icon(Icons.folder_open_rounded),
            label: Text(
              selectedLabel.isEmpty
                  ? 'Choose Restore Folder'
                  : 'Change Restore Folder',
            ),
          ),
          const SizedBox(height: 10),
          Text(
            selectedLabel.isEmpty
                ? 'No folder selected yet.'
                : 'Selected folder: $selectedLabel',
            style: theme.textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurface.withValues(alpha: 0.72),
            ),
          ),
          if (selectedLabel.isNotEmpty) ...[
            const SizedBox(height: 6),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: isLoading ? null : _clearBrowserRestoreDirectory,
                icon: const Icon(Icons.close_rounded),
                label: const Text('Clear Selection'),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _nativeZipExportCard(bool isLoading) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final archiveName = _selectedSnapshotId == null
        ? 'snapshot.zip'
        : _snapshotArchiveFileName(_selectedSnapshotId!);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Export Snapshot ZIP',
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Write the full snapshot as $archiveName into the selected destination folder using the same snapshot walk as restore.',
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 14),
          OutlinedButton.icon(
            onPressed: isLoading ? null : _exportSnapshotArchive,
            icon: const Icon(Icons.archive_rounded),
            label: const Text('Export ZIP To Destination Folder'),
          ),
        ],
      ),
    );
  }

  String _snapshotArchiveFileName(String snapshotId) {
    final trimmed = snapshotId.trim();
    final shortId = trimmed.isEmpty
        ? 'snapshot'
        : (trimmed.length > 12 ? trimmed.substring(0, 12) : trimmed);
    return 'snapshot-$shortId.zip';
  }

  _RestoreAction _currentAction() {
    if (_activeAction != null) {
      return _activeAction!;
    }
    if (_usesBrowserDownloadMode && !_usesDirectRestoreMode) {
      return _RestoreAction.downloadZip;
    }
    return _RestoreAction.restore;
  }

  Future<RepositoryConfig?> _prepareRestoreOperation() async {
    if (!_formKey.currentState!.validate()) {
      return null;
    }
    if (_selectedSnapshotId == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Please select a snapshot')));
      return null;
    }

    final repository = await _getActiveRepository();
    if (repository == null) {
      if (!mounted) {
        return null;
      }
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('No repository configured')));
      return null;
    }
    if (!RepositoryCapabilities.canRunRestore(repository)) {
      if (!mounted) {
        return null;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(RepositoryCapabilities.unsupportedMutationReason),
        ),
      );
      return null;
    }

    await ref
        .read(repositoryConfigServiceProvider)
        .setSelectedRepositoryId(repository.id);
    ref.invalidate(availableSnapshotsProvider);
    return repository;
  }

  Future<void> _downloadSnapshotArchive() async {
    final repository = await _prepareRestoreOperation();
    if (repository == null) {
      return;
    }

    final progressController = ref.read(
      extractProgressControllerProvider.notifier,
    );
    if (mounted) {
      setState(() => _activeAction = _RestoreAction.downloadZip);
    }
    progressController.startPolling();
    try {
      final result = await ref
          .read(restoreControllerProvider.notifier)
          .downloadSnapshotArchive(
            _selectedSnapshotId!,
            _passwordController.text,
          );
      final localPath = (result['local_path'] as String?)?.trim() ?? '';
      final archiveName =
          (result['archive_name'] as String?)?.trim() ?? 'snapshot.zip';
      final openError = localPath.isEmpty
          ? 'The browser did not receive a download URL for the archive.'
          : await downloadExtractedFile(localPath, downloadName: archiveName);
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(openError ?? 'Prepared $archiveName for download.'),
        ),
      );
    } finally {
      progressController.stopPolling();
      if (mounted) {
        setState(() => _activeAction = null);
      }
    }
  }

  Future<void> _exportSnapshotArchive() async {
    final repository = await _prepareRestoreOperation();
    if (repository == null) {
      return;
    }

    final destinationDir = _destController.text.trim();
    if (destinationDir.isEmpty) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Choose a destination folder first.')),
      );
      return;
    }

    final outputPath = p.join(
      destinationDir,
      _snapshotArchiveFileName(_selectedSnapshotId!),
    );
    final progressController = ref.read(
      extractProgressControllerProvider.notifier,
    );
    if (mounted) {
      setState(() => _activeAction = _RestoreAction.exportZip);
    }
    progressController.startPolling();
    try {
      final result = await ref
          .read(restoreControllerProvider.notifier)
          .exportSnapshotArchive(
            snapshotId: _selectedSnapshotId!,
            password: _passwordController.text,
            outputPath: outputPath,
          );
      if (!mounted) {
        return;
      }
      final savedPath = (result['local_path'] as String?)?.trim() ?? outputPath;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Saved snapshot archive to $savedPath.')),
      );
    } finally {
      progressController.stopPolling();
      if (mounted) {
        setState(() => _activeAction = null);
      }
    }
  }

  Future<void> _submit() async {
    final repository = await _prepareRestoreOperation();
    if (repository == null) {
      return;
    }
    if (!mounted) {
      return;
    }

    if (_usesBrowserDownloadMode && !_usesDirectRestoreMode) {
      await _downloadSnapshotArchive();
      return;
    }

    if (_usesDirectRestoreMode) {
      final directoryToken = (_browserRestoreDirectoryToken ?? '').trim();
      if (directoryToken.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Choose a restore folder first.')),
        );
        return;
      }

      final progressController = ref.read(
        extractProgressControllerProvider.notifier,
      );
      setState(() => _activeAction = _RestoreAction.restore);
      progressController.startPolling();
      try {
        await ref
            .read(restoreControllerProvider.notifier)
            .restoreToDirectory(
              snapshotId: _selectedSnapshotId!,
              password: _passwordController.text,
              directoryHandleToken: directoryToken,
            );
      } finally {
        progressController.stopPolling();
        if (mounted) {
          setState(() => _activeAction = null);
        }
      }

      if (mounted && ref.read(restoreControllerProvider).hasError == false) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _browserRestoreDirectoryLabel == null
                  ? 'Restore completed successfully!'
                  : 'Restore completed to ${_browserRestoreDirectoryLabel!}.',
            ),
          ),
        );
        Navigator.of(context).pop();
      }
      return;
    }

    final progressController = ref.read(
      extractProgressControllerProvider.notifier,
    );
    setState(() => _activeAction = _RestoreAction.restore);
    progressController.startPolling();
    try {
      await ref
          .read(restoreControllerProvider.notifier)
          .performRestore(
            _selectedSnapshotId!,
            _destController.text,
            _passwordController.text,
          );
    } finally {
      progressController.stopPolling();
      if (mounted) {
        setState(() => _activeAction = null);
      }
    }

    if (mounted && ref.read(restoreControllerProvider).hasError == false) {
      final cs = Theme.of(context).colorScheme;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Row(
            children: [
              Icon(Icons.check_circle, color: cs.onSurface),
              SizedBox(width: 8),
              const Text('Restore completed successfully!'),
            ],
          ),
        ),
      );
      Navigator.of(context).pop();
    }
  }

  @override
  void dispose() {
    final token = _browserRestoreDirectoryToken;
    if (token != null) {
      releaseBrowserRestoreDirectory(token);
    }
    _destController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(restoreControllerProvider);
    final progress = ref.watch(extractProgressControllerProvider);
    final transferSpeed = ref.watch(extractTransferSpeedProvider);
    final isLoading = state.isLoading;
    final currentAction = _currentAction();
    final snapshotsAsync = ref.watch(availableSnapshotsProvider);
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final appTheme = context.appTheme;

    ref.listen<AsyncValue>(restoreControllerProvider, (prev, next) {
      if (next.hasError) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error: ${next.error}'),
            backgroundColor: colorScheme.error,
          ),
        );
      }
    });

    return Scaffold(
      appBar: AppBar(title: const Text('Restore Snapshot')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(24.0),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 840),
            child: Form(
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Header
                  Container(
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: colorScheme.surfaceContainer,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.restore_rounded,
                          size: 36,
                          color: colorScheme.tertiary,
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Restore Files',
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                _resolvedRepository == null
                                    ? _usesDirectRestoreMode
                                          ? 'Select a snapshot, then either restore directly to a local folder or download a ZIP.'
                                          : _usesBrowserDownloadMode
                                          ? 'Select a snapshot to download as a ZIP or browse directly in the browser.'
                                          : 'Select a snapshot and choose where to restore.'
                                    : 'Repository: ${_resolvedRepository!.name}',
                                style: TextStyle(
                                  color: colorScheme.onSurface.withValues(
                                    alpha: appTheme.mutedMedium,
                                  ),
                                  fontSize: 13,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 24),

                  // Snapshot Selector
                  snapshotsAsync.when(
                    data: (snapshots) => DropdownButtonFormField<String>(
                      initialValue: _selectedSnapshotId,
                      decoration: InputDecoration(
                        labelText: 'Select Snapshot',
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        prefixIcon: const Icon(Icons.camera_alt_rounded),
                      ),
                      items: snapshots.map((id) {
                        return DropdownMenuItem(
                          value: id,
                          child: Text(
                            id.length > 12 ? '${id.substring(0, 12)}...' : id,
                            overflow: TextOverflow.ellipsis,
                          ),
                        );
                      }).toList(),
                      onChanged: (val) {
                        setState(() {
                          _selectedSnapshotId = val;
                        });
                      },
                    ),
                    loading: () => const Padding(
                      padding: EdgeInsets.symmetric(vertical: 8),
                      child: LinearProgressIndicator(),
                    ),
                    error: (err, stack) => Card(
                      color: appTheme.dangerSurface,
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text(
                          'Error loading snapshots: $err',
                          style: TextStyle(color: appTheme.danger),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),

                  if (_usesBrowserDownloadMode) ...[
                    _browserRestoreCard(isLoading),
                    const SizedBox(height: 16),
                  ],

                  if (_usesDirectRestoreMode) ...[
                    _directRestoreCard(isLoading),
                    const SizedBox(height: 16),
                  ] else if (!_usesBrowserDownloadMode) ...[
                    _destinationPickerField(isLoading),
                    const SizedBox(height: 16),
                    if (_usesNativeZipExportMode) ...[
                      _nativeZipExportCard(isLoading),
                      const SizedBox(height: 16),
                    ],
                  ],

                  // Password
                  TextFormField(
                    controller: _passwordController,
                    obscureText: _obscurePassword,
                    decoration: InputDecoration(
                      labelText: 'Repository Password',
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      prefixIcon: const Icon(Icons.lock_outline),
                      suffixIcon: IconButton(
                        tooltip: _obscurePassword
                            ? 'Show password'
                            : 'Hide password',
                        icon: Icon(
                          _obscurePassword
                              ? Icons.visibility_off_outlined
                              : Icons.visibility_outlined,
                        ),
                        onPressed: () {
                          setState(() {
                            _obscurePassword = !_obscurePassword;
                          });
                        },
                      ),
                    ),
                    validator: (value) {
                      if (value == null || value.isEmpty) {
                        return 'Please enter the password';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 32),

                  if (isLoading) ...[
                    _RestoreProgressCard(
                      progress: progress,
                      transferSpeed: transferSpeed,
                      action: currentAction,
                    ),
                    const SizedBox(height: 20),
                  ],

                  // Submit
                  FilledButton.icon(
                    onPressed: isLoading ? null : _submit,
                    icon: isLoading
                        ? SizedBox(
                            height: 18,
                            width: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: colorScheme.onSurface,
                            ),
                          )
                        : Icon(
                            currentAction == _RestoreAction.downloadZip ||
                                    currentAction == _RestoreAction.exportZip
                                ? Icons.archive_rounded
                                : Icons.folder_open_rounded,
                          ),
                    label: Text(
                      isLoading
                          ? switch (currentAction) {
                              _RestoreAction.downloadZip => 'Preparing ZIP...',
                              _RestoreAction.exportZip => 'Exporting ZIP...',
                              _RestoreAction.restore => 'Restoring...',
                            }
                          : (_usesBrowserDownloadMode && !_usesDirectRestoreMode
                                ? 'Download Snapshot ZIP'
                                : (_usesDirectRestoreMode
                                      ? 'Restore To Selected Folder'
                                      : 'Start Restore')),
                    ),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RestoreProgressCard extends StatelessWidget {
  final ExtractProgress progress;
  final double transferSpeed;
  final _RestoreAction action;

  const _RestoreProgressCard({
    required this.progress,
    required this.transferSpeed,
    required this.action,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final summaryParts = <String>[];

    if (progress.bytesTotal > 0) {
      summaryParts.add(
        '${TransferFormatters.formatBytes(progress.bytesWritten)} / ${TransferFormatters.formatBytes(progress.bytesTotal)}',
      );
    } else if (progress.bytesWritten > 0) {
      summaryParts.add(TransferFormatters.formatBytes(progress.bytesWritten));
    }
    if (progress.filesTotal > 0) {
      summaryParts.add(
        '${progress.filesFinished}/${progress.filesTotal} files',
      );
    }
    if (transferSpeed > 0) {
      summaryParts.add(TransferFormatters.formatRate(transferSpeed));
    }

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: cs.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            switch (action) {
              _RestoreAction.downloadZip => 'Download Progress',
              _RestoreAction.exportZip => 'Export Progress',
              _RestoreAction.restore => 'Restore Progress',
            },
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            progress.bytesTotal > 0
                ? '${TransferFormatters.formatPercent(progress.fraction)} complete'
                : switch (action) {
                    _RestoreAction.downloadZip =>
                      'Preparing snapshot archive...',
                    _RestoreAction.exportZip => 'Preparing archive export...',
                    _RestoreAction.restore => 'Preparing restore...',
                  },
            style: theme.textTheme.bodySmall?.copyWith(
              color: cs.onSurface.withValues(alpha: 0.68),
            ),
          ),
          const SizedBox(height: 12),
          LinearProgressIndicator(
            value: progress.bytesTotal > 0 ? progress.fraction : null,
            minHeight: 8,
            borderRadius: BorderRadius.circular(999),
          ),
          if (summaryParts.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              summaryParts.join(' • '),
              style: theme.textTheme.bodySmall?.copyWith(
                color: cs.onSurface.withValues(alpha: 0.72),
              ),
            ),
          ],
          if (progress.currentPath.trim().isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              'Current: ${progress.currentPath.trim()}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: cs.onSurface.withValues(alpha: 0.64),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
