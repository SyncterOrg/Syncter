import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../core/platform/browser_restore_directory.dart';
import '../../../core/platform/folder_display.dart';
import '../../../core/platform/extracted_file_actions.dart';
import '../../../core/platform/repository_capabilities.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/transfer_formatters.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/error_view.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../backup/presentation/backup_screen.dart';
import '../../dashboard/application/repository_browser_controller.dart';
import '../../dashboard/application/snapshot_version_controller.dart';
import '../../dashboard/data/activity_ledger_service.dart';
import '../../dashboard/presentation/activity_screen.dart';
import '../../dashboard/data/repository_config_service.dart';
import '../../dashboard/domain/extract_progress.dart';
import '../../dashboard/domain/repository_config.dart';
import '../../dashboard/domain/snapshot_summary.dart';
import '../../snapshot_browser/presentation/snapshot_browser_screen.dart';
import '../application/restore_controller.dart';

enum _RestoreAction { restore, downloadZip, exportZip }

class RestoreScreen extends ConsumerStatefulWidget {
  final RepositoryConfig? repository;
  final String? initialSnapshotId;

  const RestoreScreen({super.key, this.repository, this.initialSnapshotId});

  @override
  ConsumerState<RestoreScreen> createState() => _RestoreScreenState();
}

class _RestoreScreenState extends ConsumerState<RestoreScreen> {
  final _formKey = GlobalKey<FormState>();
  final _destController = TextEditingController();
  final _passwordController = TextEditingController();

  String? _selectedSnapshotId;
  SnapshotSummary? _selectedSnapshot;
  bool _obscurePassword = true;
  String _overwrite = 'if-changed';
  bool _dryRun = false;
  bool _deleteNotInVersion = false;
  bool _sparse = false;
  bool _showAdvanced = false;
  final _destinationKey = GlobalKey();
  bool _repositoryResolved = false;
  RepositoryConfig? _resolvedRepository;
  String? _browserRestoreDirectoryToken;
  String? _browserRestoreDirectoryLabel;
  _RestoreAction? _activeAction;
  bool _initialSnapshotApplied = false;

  Object? _operationError;
  String? _operationErrorMessage;
  String _operationErrorTitle = 'Recovery failed';
  VoidCallback? _retryAction;

  RestoreUiCapabilities get _restoreUi => RepositoryCapabilities.restoreUiFor(
    _resolvedRepository ?? widget.repository,
  );

  bool get _usesBrowserDownloadMode => _restoreUi.usesBrowserDownloadMode;

  bool get _usesDirectRestoreMode => _restoreUi.supportsDirectBrowserRestore;

  bool get _usesNativeZipExportMode => _restoreUi.supportsNativeZipExport;

  bool get _usesNativeRestore =>
      !_usesBrowserDownloadMode && !_usesDirectRestoreMode;

  bool get _hasOperationFailure =>
      _operationError != null || _operationErrorMessage != null;

  @override
  void initState() {
    super.initState();
    _prefillPassword();
  }

  Future<void> _prefillPassword() async {
    try {
      var repository = widget.repository;
      repository ??= await ref
          .read(repositoryConfigServiceProvider)
          .getSelectedRepository();
      if (repository != null) {
        await ref
            .read(repositoryConfigServiceProvider)
            .setSelectedRepositoryId(repository.id);
      }
      if (!mounted) return;

      setState(() {
        _resolvedRepository = repository;
        _repositoryResolved = true;
        if (_passwordController.text.isEmpty && repository != null) {
          _passwordController.text = repository.password;
        }
      });
      if (repository != null) {
        // Refresh once on entry so a restore point created elsewhere (for
        // example by the backup screen) is present when this screen opens.
        ref.invalidate(repositorySnapshotsProvider(repository));
      }
    } catch (error) {
      if (!mounted) return;
      setState(() => _repositoryResolved = true);
      _showFailure(
        title: "Couldn't load this backup",
        error: error,
        retry: _prefillPassword,
      );
    }
  }

  Future<RepositoryConfig?> _getActiveRepository() async {
    if (_resolvedRepository != null) return _resolvedRepository;
    final repository =
        widget.repository ??
        await ref.read(repositoryConfigServiceProvider).getSelectedRepository();
    if (mounted) {
      setState(() {
        _resolvedRepository = repository;
        _repositoryResolved = true;
      });
    }
    return repository;
  }

  void _clearFailure() {
    if (!_hasOperationFailure && _retryAction == null) return;
    setState(() {
      _operationError = null;
      _operationErrorMessage = null;
      _retryAction = null;
    });
  }

  void _showFailure({
    required String title,
    Object? error,
    String? message,
    VoidCallback? retry,
  }) {
    if (!mounted) return;
    if (error != null && isCancelledError(error)) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(
          content: Text('Cancelled. Files already restored stay in place.'),
        ),
      );
      return;
    }
    setState(() {
      _operationErrorTitle = title;
      _operationError = error;
      _operationErrorMessage = message;
      _retryAction = retry;
    });
  }

  void _showValidationMessage(String message) {
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(SnackBar(content: Text(message)));
  }

  void _refreshRestorePoints() {
    final repository = _resolvedRepository;
    if (repository == null) return;
    ref.invalidate(repositorySnapshotsProvider(repository));
  }

  Future<void> _changeRepository() async {
    List<RepositoryConfig> repositories;
    try {
      repositories = await ref.read(repositoriesProvider.future);
    } catch (error) {
      _showFailure(
        title: 'Backups unavailable',
        error: error,
        retry: _changeRepository,
      );
      return;
    }
    if (!mounted) return;

    final usable = repositories
        .where(RepositoryCapabilities.canUseRepository)
        .toList();
    if (usable.isEmpty) {
      await showModalBottomSheet<void>(
        context: context,
        // Above the floating tab bar, not inside the tab navigator.
        useRootNavigator: true,
        useSafeArea: true,
        showDragHandle: true,
        builder: (sheetContext) => Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
          child: QuietEmptyState(
            title: 'No backups available',
            body:
                'Create or connect a backup before recovering files. '
                'Local backups in the standalone web build must be opened in the native app.',
            action: QuietLink(
              label: 'Close',
              onTap: () => Navigator.of(sheetContext).pop(),
            ),
          ),
        ),
      );
      return;
    }

    final chosen = await showModalBottomSheet<RepositoryConfig>(
      context: context,
      // Above the floating tab bar, not inside the tab navigator.
      useRootNavigator: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheetContext) => _RepositoryPickerSheet(
        repositories: usable,
        selectedId: _resolvedRepository?.id,
      ),
    );
    if (chosen == null || !mounted) return;

    try {
      await ref
          .read(repositoryConfigServiceProvider)
          .setSelectedRepositoryId(chosen.id);
    } catch (error) {
      _showFailure(
        title: "Couldn't switch backup",
        error: error,
        retry: _changeRepository,
      );
      return;
    }
    if (!mounted) return;

    setState(() {
      _resolvedRepository = chosen;
      _repositoryResolved = true;
      _passwordController.text = chosen.password;
      _selectedSnapshotId = null;
      _selectedSnapshot = null;
      _operationError = null;
      _operationErrorMessage = null;
      _retryAction = null;
    });
    ref.invalidate(repositorySnapshotsProvider(chosen));
  }

  /// Form errors don't scroll themselves into view; the destination is the
  /// field most likely to be missing.
  void _revealDestinationError() {
    final target = _destinationKey.currentContext;
    if (target == null) return;
    unawaited(
      Scrollable.ensureVisible(
        target,
        duration: const Duration(milliseconds: 250),
        alignment: 0.2,
      ),
    );
  }

  Future<void> _pickDest() async {
    final dir = await FilePicker.getDirectoryPath(
      dialogTitle: 'Choose recovery folder',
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
      _showFailure(
        title: 'Could not select a folder',
        error: error,
        retry: _pickBrowserRestoreDirectory,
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

  Future<void> _openSnapshotBrowser() async {
    if (_selectedSnapshotId == null) {
      if (!mounted) return;
      _showValidationMessage('Choose a version first.');
      return;
    }
    if (!(_formKey.currentState?.validate() ?? false)) {
      _revealDestinationError();
      return;
    }

    final repository = await _getActiveRepository();
    if (repository == null) {
      if (!mounted) return;
      _showFailure(
        title: 'Choose a backup first',
        message: 'Choose a backup before browsing a version.',
        retry: _changeRepository,
      );
      return;
    }

    try {
      await ref
          .read(repositoryConfigServiceProvider)
          .setSelectedRepositoryId(repository.id);
    } catch (error) {
      _showFailure(
        title: "Couldn't select backup",
        error: error,
        retry: _openSnapshotBrowser,
      );
      return;
    }

    if (!mounted) return;
    final snapshot = _selectedSnapshot;
    final snapshotLabel = snapshot != null
        ? formatVersionTime(context, snapshot.time)
        : _snapshotLabel(_selectedSnapshotId!);
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SnapshotBrowserScreen(
          snapshotID: _selectedSnapshotId!,
          password: _passwordController.text,
          snapshotLabel: snapshotLabel,
          repository: repository,
        ),
      ),
    );
  }

  /// "MacBook Pro 2026-11-29 0120.zip": the backup and the version's local
  /// time, not an internal snapshot id.
  String _snapshotArchiveFileName(String snapshotId) {
    final rawName = (_resolvedRepository?.name ?? '').trim();
    final name = rawName
        .replaceAll(RegExp(r'[^A-Za-z0-9 _.-]+'), '-')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    final base = name.isEmpty ? 'Syncter' : name;
    final time = _selectedSnapshot?.time.toLocal();
    if (time == null) {
      final trimmed = snapshotId.trim();
      final shortId = trimmed.length > 8 ? trimmed.substring(0, 8) : trimmed;
      return '$base $shortId.zip';
    }
    String two(int v) => v.toString().padLeft(2, '0');
    return '$base ${time.year}-${two(time.month)}-${two(time.day)} '
        '${two(time.hour)}${two(time.minute)}.zip';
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
    if (!(_formKey.currentState?.validate() ?? false)) {
      _revealDestinationError();
      return null;
    }
    if (_selectedSnapshotId == null || _selectedSnapshot == null) {
      _showValidationMessage('Choose a version first.');
      return null;
    }

    final repository = await _getActiveRepository();
    if (repository == null) {
      _showFailure(
        title: 'Choose a backup first',
        message: 'Choose a backup before recovering files.',
        retry: _changeRepository,
      );
      return null;
    }
    if (!RepositoryCapabilities.canRunRestore(repository)) {
      _showFailure(
        title: 'Recovery is not available',
        message: RepositoryCapabilities.unsupportedMutationReason,
        retry: _changeRepository,
      );
      return null;
    }

    try {
      await ref
          .read(repositoryConfigServiceProvider)
          .setSelectedRepositoryId(repository.id);
    } catch (error) {
      _showFailure(
        title: "Couldn't select backup",
        error: error,
        retry: _submit,
      );
      return null;
    }
    return repository;
  }

  Future<void> _downloadSnapshotArchive() async {
    if (_activeAction != null) return;
    _clearFailure();
    final repository = await _prepareRestoreOperation();
    if (repository == null || !mounted) {
      return;
    }

    final snapshot = _selectedSnapshot!;
    final progressController = ref.read(
      extractProgressControllerProvider.notifier,
    );
    setState(() => _activeAction = _RestoreAction.downloadZip);
    progressController.startPolling();
    try {
      final result = await ref
          .read(restoreControllerProvider.notifier)
          .downloadSnapshotArchive(snapshot.id, _passwordController.text);
      final localPath = (result['local_path'] as String?)?.trim() ?? '';
      final archiveName =
          (result['archive_name'] as String?)?.trim() ?? 'version.zip';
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
    } catch (error) {
      _showFailure(
        title: 'Download failed',
        error: error,
        retry: _downloadSnapshotArchive,
      );
    } finally {
      progressController.stopPolling();
      if (mounted) {
        setState(() => _activeAction = null);
      }
    }
  }

  Future<void> _exportSnapshotArchive() async {
    if (_activeAction != null) return;
    _clearFailure();
    final repository = await _prepareRestoreOperation();
    if (repository == null || !mounted) {
      return;
    }

    final destinationDir = _destController.text.trim();
    if (destinationDir.isEmpty) {
      _showValidationMessage('Choose a destination folder first.');
      return;
    }

    final outputPath = p.join(
      destinationDir,
      _snapshotArchiveFileName(_selectedSnapshotId!),
    );
    final confirmed = await _confirmArchiveExport(outputPath);
    if (!confirmed || !mounted) {
      return;
    }

    final progressController = ref.read(
      extractProgressControllerProvider.notifier,
    );
    setState(() => _activeAction = _RestoreAction.exportZip);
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
        SnackBar(content: Text('Saved version archive to $savedPath.')),
      );
    } catch (error) {
      _showFailure(
        title: 'Export failed',
        error: error,
        retry: _exportSnapshotArchive,
      );
    } finally {
      progressController.stopPolling();
      if (mounted) {
        setState(() => _activeAction = null);
      }
    }
  }

  Future<bool> _confirmArchiveExport(String outputPath) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final cs = Theme.of(dialogContext).colorScheme;
        return AlertDialog(
          title: const Text('Export this version?'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SelectableText(
                outputPath,
                style: context.codeTextStyle(
                  Theme.of(dialogContext).textTheme.bodySmall,
                  color: dialogContext.quietInk,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                'If a file with this name already exists, it may be overwritten.',
                style: dialogContext.quietBodySm,
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              style: FilledButton.styleFrom(
                backgroundColor: cs.error,
                foregroundColor: cs.onError,
                minimumSize: const Size(0, 48),
              ),
              child: const Text('Export anyway'),
            ),
          ],
        );
      },
    );
    return confirmed == true;
  }

  Future<void> _submit() async {
    if (_activeAction != null) return;
    _clearFailure();
    final repository = await _prepareRestoreOperation();
    if (repository == null || !mounted) {
      return;
    }
    final snapshot = _selectedSnapshot;
    if (snapshot == null) return;

    if (_usesBrowserDownloadMode && !_usesDirectRestoreMode) {
      await _downloadSnapshotArchive();
      return;
    }

    if (_usesDirectRestoreMode) {
      final directoryToken = (_browserRestoreDirectoryToken ?? '').trim();
      if (directoryToken.isEmpty) {
        _showValidationMessage('Choose a recovery folder first.');
        return;
      }

      final selectedFolder = _browserRestoreDirectoryLabel?.trim() ?? '';
      final confirmation = await _confirmRestore(
        repository: repository,
        snapshot: snapshot,
        baseDestination: selectedFolder.isEmpty
            ? 'Selected folder'
            : selectedFolder,
        isDirectBrowser: true,
      );
      if (confirmation == null || !mounted) return;
      await _runDirectRestore(
        snapshot: snapshot,
        directoryToken: directoryToken,
        confirmation: confirmation,
      );
      return;
    }

    final baseDestination = _destController.text.trim();
    if (baseDestination.isEmpty) {
      _showValidationMessage('Choose a destination folder first.');
      return;
    }

    final confirmation = await _confirmRestore(
      repository: repository,
      snapshot: snapshot,
      baseDestination: baseDestination,
      isDirectBrowser: false,
    );
    if (confirmation == null || !mounted) return;
    await _runNativeRestore(snapshot: snapshot, confirmation: confirmation);
  }

  void _recordRestore({
    required String status,
    required String title,
    required String detail,
  }) {
    final repository = _resolvedRepository;
    if (repository == null) return;
    unawaited(
      ref
          .read(activityLedgerServiceProvider)
          .record(
            repositoryId: repository.id,
            kind: 'recovery',
            status: status,
            title: title,
            detail: detail,
          )
          .catchError((Object error) {
            debugPrint('[RestoreScreen] activity ledger skipped: $error');
          }),
    );
    ref.invalidate(activityFeedProvider(repository));
  }

  Future<_RestoreConfirmation?> _confirmRestore({
    required RepositoryConfig repository,
    required SnapshotSummary snapshot,
    required String baseDestination,
    required bool isDirectBrowser,
  }) {
    final createdAt = DateTime.now();
    return showModalBottomSheet<_RestoreConfirmation>(
      context: context,
      // Above the floating tab bar, not inside the tab navigator.
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => RestoreConfirmationSheet(
        repository: repository,
        snapshot: snapshot,
        baseDestination: baseDestination,
        isDirectBrowser: isDirectBrowser,
        createdAt: createdAt,
        deleteNotInVersion: _deleteNotInVersion,
      ),
    );
  }

  Future<void> _runNativeRestore({
    required SnapshotSummary snapshot,
    required _RestoreConfirmation confirmation,
  }) async {
    final progressController = ref.read(
      extractProgressControllerProvider.notifier,
    );
    setState(() => _activeAction = _RestoreAction.restore);
    progressController.startPolling();
    try {
      await ref
          .read(restoreControllerProvider.notifier)
          .performRestore(
            snapshot.id,
            confirmation.destinationPath,
            _passwordController.text,
            overwrite: _overwrite,
            dryRun: _dryRun,
            delete: _deleteNotInVersion,
            confirmDelete: _deleteNotInVersion,
            sparse: _sparse,
          );
      final restoreState = ref.read(restoreControllerProvider);
      if (restoreState.hasError) {
        _recordRestore(
          status: 'error',
          title: 'Recovery failed',
          detail: friendlyFolderPath(confirmation.destinationPath),
        );
        _showFailure(
          title: 'Recovery failed',
          error: restoreState.error,
          retry: _submit,
        );
        return;
      }
      if (!mounted) return;
      _recordRestore(
        status: _dryRun ? 'info' : 'success',
        title: _dryRun ? 'Recovery dry run' : 'Recovery completed',
        detail: friendlyFolderPath(confirmation.destinationPath),
      );
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _dryRun
                ? 'Dry run completed. No files were written.'
                : 'Files recovered to ${friendlyFolderPath(confirmation.destinationPath)}.',
          ),
        ),
      );
      Navigator.of(context).pop();
    } catch (error) {
      _recordRestore(
        status: 'error',
        title: 'Recovery failed',
        detail: friendlyFolderPath(confirmation.destinationPath),
      );
      _showFailure(title: 'Recovery failed', error: error, retry: _submit);
    } finally {
      progressController.stopPolling();
      if (mounted) {
        setState(() => _activeAction = null);
      }
    }
  }

  Future<void> _runDirectRestore({
    required SnapshotSummary snapshot,
    required String directoryToken,
    required _RestoreConfirmation confirmation,
  }) async {
    final progressController = ref.read(
      extractProgressControllerProvider.notifier,
    );
    setState(() => _activeAction = _RestoreAction.restore);
    progressController.startPolling();
    try {
      await ref
          .read(restoreControllerProvider.notifier)
          .restoreToDirectory(
            snapshotId: snapshot.id,
            password: _passwordController.text,
            directoryHandleToken: directoryToken,
            destPath: confirmation.subpath,
          );
      if (!mounted) return;
      _recordRestore(
        status: 'success',
        title: 'Recovery completed',
        detail: friendlyFolderPath(confirmation.destinationPath),
      );
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Files recovered to ${friendlyFolderPath(confirmation.destinationPath)}.',
          ),
        ),
      );
      Navigator.of(context).pop();
    } catch (error) {
      _recordRestore(
        status: 'error',
        title: 'Recovery failed',
        detail: friendlyFolderPath(confirmation.destinationPath),
      );
      _showFailure(title: 'Recovery failed', error: error, retry: _submit);
    } finally {
      progressController.stopPolling();
      if (mounted) {
        setState(() => _activeAction = null);
      }
    }
  }

  Future<void> _openBackupForNewRestorePoint() async {
    final repository = _resolvedRepository;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => BackupScreen(repository: repository)),
    );
    if (!mounted || repository == null) return;
    _refreshRestorePoints();
  }

  Future<void> _openVersionPicker(List<SnapshotSummary> snapshots) async {
    if (snapshots.isEmpty) return;
    final selectedId = await showModalBottomSheet<String>(
      context: context,
      // Above the floating tab bar, not inside the tab navigator.
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _RestorePointPickerSheet(
        snapshots: snapshots,
        selectedId: _selectedSnapshotId,
      ),
    );
    if (selectedId == null || !mounted) return;

    SnapshotSummary? chosen;
    for (final snapshot in snapshots) {
      if (snapshot.id == selectedId) {
        chosen = snapshot;
        break;
      }
    }
    final chosenSnapshot = chosen;
    if (chosenSnapshot == null) return;
    setState(() {
      _selectedSnapshotId = chosenSnapshot.id;
      _selectedSnapshot = chosenSnapshot;
      _operationError = null;
      _operationErrorMessage = null;
      _retryAction = null;
    });
  }

  void _applyInitialSnapshot(List<SnapshotSummary> snapshots) {
    if (snapshots.isEmpty) return;
    final wanted = widget.initialSnapshotId;
    if (_initialSnapshotApplied || wanted == null || wanted.isEmpty) {
      // Nothing asked for: start from the latest version (newest first).
      if (_selectedSnapshotId == null) {
        _initialSnapshotApplied = true;
        _selectedSnapshotId = snapshots.first.id;
        _selectedSnapshot = snapshots.first;
      }
      return;
    }
    _initialSnapshotApplied = true;

    SnapshotSummary? chosen;
    for (final snapshot in snapshots) {
      if (snapshot.id == wanted) {
        chosen = snapshot;
        break;
      }
    }
    if (chosen == null) {
      for (final snapshot in snapshots) {
        if (snapshot.id.startsWith(wanted) || wanted.startsWith(snapshot.id)) {
          chosen = snapshot;
          break;
        }
      }
    }
    final chosenSnapshot = chosen;
    if (chosenSnapshot == null) return;
    _selectedSnapshotId = chosenSnapshot.id;
    _selectedSnapshot = chosenSnapshot;
    _operationError = null;
    _operationErrorMessage = null;
    _retryAction = null;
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

  Future<void> _openVersionPickerFromProvider() async {
    final repository = _resolvedRepository;
    if (repository == null) return;
    try {
      ref.invalidate(repositorySnapshotsProvider(repository));
      final snapshots = await ref.read(
        repositorySnapshotsProvider(repository).future,
      );
      if (!mounted) return;
      await _openVersionPicker(snapshots);
    } catch (error) {
      _showFailure(
        title: "Couldn't load versions",
        error: error,
        retry: _openVersionPickerFromProvider,
      );
    }
  }

  Widget _buildRestorePointsSection({
    required AsyncValue<List<SnapshotSummary>>? snapshotsAsync,
    required bool isLoading,
  }) {
    final header = Row(
      children: [
        const Expanded(child: QuietSectionLabel('Version')),
        QuietLink(
          label: 'Refresh',
          onTap: isLoading || _resolvedRepository == null
              ? null
              : _refreshRestorePoints,
        ),
      ],
    );

    if (!_repositoryResolved) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header,
          const SizedBox(height: 4),
          const _LoadingRestorePoints(),
        ],
      );
    }
    final repository = _resolvedRepository;
    if (repository == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header,
          QuietEmptyState(
            title: 'Choose a backup first',
            body: 'Choose a backup to see its versions.',
            action: QuietLink(
              label: 'Choose a backup',
              onTap: _changeRepository,
            ),
          ),
        ],
      );
    }

    final latestSnapshots = snapshotsAsync?.asData?.value;
    final selected = _selectedSnapshot;
    final latestId = latestSnapshots != null && latestSnapshots.isNotEmpty
        ? latestSnapshots.first.id
        : null;
    final selectedRow = selected == null
        ? null
        : _buildRestorePointRow(
            selected,
            isLatest: latestId == selected.id,
            onChoose: isLoading ? null : _openVersionPickerFromProvider,
          );

    if (snapshotsAsync == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header,
          const SizedBox(height: 4),
          selectedRow ?? const _LoadingRestorePoints(),
        ],
      );
    }

    final body = snapshotsAsync.when<Widget>(
      data: (snapshots) {
        if (snapshots.isEmpty) {
          return selectedRow ??
              QuietEmptyState(
                title: 'No versions yet',
                body: 'Run a backup to create your first version.',
                action: QuietLink(
                  label: 'Run a backup',
                  onTap: _openBackupForNewRestorePoint,
                ),
              );
        }
        if (selectedRow != null) return selectedRow;
        return QuietRow(
          title: 'Choose a version',
          subtitle: 'Newest first.',
          trailing: QuietLink(
            label: 'Choose',
            onTap: isLoading ? null : () => _openVersionPicker(snapshots),
          ),
          onTap: isLoading ? null : () => _openVersionPicker(snapshots),
          trailingChevron: false,
        );
      },
      loading: () => selectedRow ?? const _LoadingRestorePoints(),
      error: (error, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (selectedRow != null) ...[selectedRow, const SizedBox(height: 12)],
          ErrorView(
            title: "Couldn't load versions",
            error: error,
            retryLabel: 'Try again',
            onRetry: _refreshRestorePoints,
          ),
        ],
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [header, const SizedBox(height: 4), body],
    );
  }

  Widget _buildRestorePointRow(
    SnapshotSummary snapshot, {
    required bool isLatest,
    required VoidCallback? onChoose,
  }) {
    final meta = <String>[
      if (isLatest) 'Latest',
      _formatRelative(snapshot.time),
      ...snapshot.tags,
    ];
    return QuietRow(
      title: _formatRestorePointDateTime(snapshot.time),
      subtitle: meta.join(' · '),
      trailing: QuietLink(label: 'Change', onTap: onChoose),
      onTap: onChoose,
      trailingChevron: false,
    );
  }

  Widget _buildDestinationSection(bool isLoading, String archiveName) {
    if (_usesBrowserDownloadMode && !_usesDirectRestoreMode) {
      return const SizedBox.shrink();
    }

    if (_usesDirectRestoreMode) {
      final selectedLabel = _browserRestoreDirectoryLabel?.trim() ?? '';
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          QuietRow(
            title: 'Recovery folder',
            subtitle: selectedLabel.isEmpty
                ? 'No folder selected'
                : selectedLabel,
            trailing: QuietLink(
              label: selectedLabel.isEmpty ? 'Choose' : 'Change',
              onTap: isLoading ? null : _pickBrowserRestoreDirectory,
            ),
            onTap: isLoading ? null : _pickBrowserRestoreDirectory,
            trailingChevron: false,
          ),
          if (selectedLabel.isNotEmpty)
            Align(
              alignment: Alignment.centerLeft,
              child: QuietLink(
                label: 'Clear selection',
                onTap: isLoading ? null : _clearBrowserRestoreDirectory,
              ),
            ),
          const SizedBox(height: 8),
          Text(
            'Existing files at the destination may be overwritten.',
            style: context.quietBodySm,
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_pickOnlyDestination)
          FormField<String>(
            key: _destinationKey,
            validator: (_) => _destController.text.trim().isEmpty
                ? 'Choose a folder to recover into.'
                : null,
            builder: (field) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                QuietRow(
                  title: 'Recover into',
                  subtitle: _destController.text.trim().isEmpty
                      ? 'No folder chosen'
                      : friendlyFolderPath(_destController.text),
                  trailing: QuietLink(
                    label: _destController.text.trim().isEmpty
                        ? 'Choose'
                        : 'Change',
                    onTap: isLoading
                        ? null
                        : () async {
                            await _pickDest();
                            field.didChange(_destController.text);
                          },
                  ),
                  onTap: isLoading
                      ? null
                      : () async {
                          await _pickDest();
                          field.didChange(_destController.text);
                        },
                  trailingChevron: false,
                ),
                if (field.hasError)
                  Text(
                    field.errorText!,
                    style: context.quietBodySm.copyWith(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
              ],
            ),
          )
        else ...[
          QuietFieldLabel('Destination folder'),
          const SizedBox(height: 8),
          TextFormField(
            key: _destinationKey,
            controller: _destController,
            enabled: !isLoading,
            validator: (value) {
              if (value == null || value.trim().isEmpty) {
                return 'Choose a folder to recover into.';
              }
              return null;
            },
            decoration: InputDecoration(
              hintText: 'Choose a folder',
              suffixIcon: IconButton(
                tooltip: 'Choose folder',
                icon: QuietIcon('folder', size: 18, color: context.quietMuted),
                onPressed: isLoading ? null : _pickDest,
              ),
            ),
          ),
        ],
        const SizedBox(height: 8),
        Text(
          'Existing files at the destination may be overwritten.',
          style: context.quietBodySm,
        ),
        if (_usesNativeZipExportMode) ...[
          const SizedBox(height: 8),
          QuietRow(
            title: 'Export this version instead',
            subtitle: archiveName,
            trailing: QuietLink(
              label: 'Export',
              onTap: isLoading ? null : _exportSnapshotArchive,
            ),
            onTap: isLoading ? null : _exportSnapshotArchive,
            trailingChevron: false,
          ),
        ],
      ],
    );
  }

  Widget _buildRestoreOptions(bool isLoading) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        QuietRow(
          title: 'Advanced options',
          subtitle: _advancedSummary,
          trailing: QuietIcon(
            _showAdvanced ? 'chevron-up' : 'chevron-down',
            size: 16,
            color: context.quietMuted,
          ),
          trailingChevron: false,
          onTap: () => setState(() => _showAdvanced = !_showAdvanced),
        ),
        if (_showAdvanced) ...[
          const SizedBox(height: 8),
          DropdownButtonFormField<String>(
            initialValue: _overwrite,
            decoration: const InputDecoration(
              labelText: 'If a file already exists',
            ),
            items: const [
              DropdownMenuItem(
                value: 'if-changed',
                child: Text('Overwrite if changed'),
              ),
              DropdownMenuItem(
                value: 'if-newer',
                child: Text('Overwrite if newer'),
              ),
              DropdownMenuItem(
                value: 'always',
                child: Text('Always overwrite'),
              ),
              DropdownMenuItem(value: 'never', child: Text('Never overwrite')),
            ],
            onChanged: isLoading
                ? null
                : (value) {
                    if (value != null) setState(() => _overwrite = value);
                  },
          ),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            title: const Text('Dry run'),
            subtitle: const Text(
              'Report what would change without writing files.',
            ),
            value: _dryRun,
            onChanged: isLoading
                ? null
                : (value) => setState(() => _dryRun = value),
          ),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            title: const Text('Preserve sparse files'),
            value: _sparse,
            onChanged: isLoading
                ? null
                : (value) => setState(() => _sparse = value),
          ),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            title: const Text('Delete files not in this version'),
            subtitle: const Text(
              'Only use inside a dedicated recovery folder. This cannot be undone.',
            ),
            value: _deleteNotInVersion,
            onChanged: isLoading
                ? null
                : (value) => setState(() => _deleteNotInVersion = value),
          ),
        ],
      ],
    );
  }

  /// One line naming whatever differs from the safe defaults.
  String get _advancedSummary {
    final parts = <String>[
      if (_overwrite != 'if-changed')
        switch (_overwrite) {
          'if-newer' => 'Overwrite if newer',
          'always' => 'Always overwrite',
          'never' => 'Never overwrite',
          _ => _overwrite,
        },
      if (_dryRun) 'Dry run',
      if (_sparse) 'Sparse files',
      if (_deleteNotInVersion) 'Deletes extra files',
    ];
    return parts.isEmpty ? 'Overwrite changed files' : parts.join(' · ');
  }

  /// Phones have no paths to type; the system picker is the only way in.
  bool get _pickOnlyDestination =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.android);

  Widget _buildPasswordField(bool isLoading) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        QuietFieldLabel('Backup password'),
        const SizedBox(height: 8),
        TextFormField(
          controller: _passwordController,
          obscureText: _obscurePassword,
          enabled: !isLoading,
          decoration: InputDecoration(
            suffixIcon: IconButton(
              tooltip: _obscurePassword ? 'Show password' : 'Hide password',
              icon: QuietGlyph('eye', size: 18, color: context.quietMuted),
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
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(restoreControllerProvider);
    final progress = ref.watch(extractProgressControllerProvider);
    final transferSpeed = ref.watch(extractTransferSpeedProvider);
    final isLoading = state.isLoading;
    final currentAction = _currentAction();
    final repository = _resolvedRepository;
    final snapshotsAsync = repository == null
        ? null
        : ref.watch(repositorySnapshotsProvider(repository));
    final snapshots = snapshotsAsync?.asData?.value;
    if (snapshots != null) _applyInitialSnapshot(snapshots);
    final downloadOnly = _usesBrowserDownloadMode && !_usesDirectRestoreMode;
    final archiveName = _selectedSnapshotId == null
        ? 'version.zip'
        : _snapshotArchiveFileName(_selectedSnapshotId!);

    return QuietPage(
      maxWidth: 560,
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            QuietHeader(
              title: 'Recover',
              subtitle: repository?.name ?? 'Choose a backup first',
              onBack: () => Navigator.of(context).maybePop(),
              // "Other backup", not a second "Change" beside the version's,
              // and only when there is another backup to pick.
              actions: [
                if (repository == null ||
                    (ref.watch(repositoriesProvider).value?.length ?? 0) > 1)
                  QuietLink(
                    label: repository == null
                        ? 'Choose a backup'
                        : 'Other backup',
                    onTap: isLoading ? null : _changeRepository,
                  ),
              ],
            ),
            const SizedBox(height: 32),
            _buildRestorePointsSection(
              snapshotsAsync: snapshotsAsync,
              isLoading: isLoading,
            ),
            if (_usesBrowserDownloadMode) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 20,
                runSpacing: 4,
                children: [
                  if (!downloadOnly)
                    QuietLink(
                      label: 'Download this version',
                      onTap: isLoading ? null : _downloadSnapshotArchive,
                    ),
                  QuietLink(
                    label: 'Browse version files',
                    onTap: isLoading ? null : _openSnapshotBrowser,
                  ),
                ],
              ),
            ],
            if (!downloadOnly) ...[
              const SizedBox(height: 24),
              _buildDestinationSection(isLoading, archiveName),
            ],
            if (_usesNativeRestore) ...[
              const SizedBox(height: 24),
              _buildRestoreOptions(isLoading),
            ],
            // Backups created here keep their key in the vault; only ask
            // when this one has none stored.
            if ((_resolvedRepository?.password ?? '').isEmpty) ...[
              const SizedBox(height: 24),
              _buildPasswordField(isLoading),
            ],
            if (_hasOperationFailure) ...[
              const SizedBox(height: 20),
              ErrorView(
                title: _operationErrorTitle,
                error: _operationError,
                message: _operationErrorMessage,
                retryLabel: 'Try again',
                onRetry: isLoading ? null : _retryAction,
              ),
            ],
            if (isLoading) ...[
              const SizedBox(height: 20),
              _RestoreProgressPanel(
                progress: progress,
                transferSpeed: transferSpeed,
                action: currentAction,
              ),
              const SizedBox(height: 12),
              QuietLink(
                label: 'Cancel',
                onTap: () =>
                    ref.read(restoreControllerProvider.notifier).cancel(),
              ),
            ],
            const SizedBox(height: 24),
            QuietPrimaryButton(
              label: downloadOnly ? 'Download this version' : 'Review recovery',
              busy: isLoading,
              onPressed: isLoading ? null : _submit,
            ),
            const SizedBox(height: 48),
          ],
        ),
      ),
    );
  }
}

class _LoadingRestorePoints extends StatelessWidget {
  const _LoadingRestorePoints();

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Loading versions',
      container: true,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 16),
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(color: context.quietHair),
            bottom: BorderSide(color: context.quietHair),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const LinearProgressIndicator(
              minHeight: 2,
              semanticsLabel: 'Loading versions',
            ),
            const SizedBox(height: 10),
            Text('Loading versions…', style: context.quietBodySm),
          ],
        ),
      ),
    );
  }
}

class _RestorePointPickerSheet extends StatelessWidget {
  final List<SnapshotSummary> snapshots;
  final String? selectedId;

  const _RestorePointPickerSheet({
    required this.snapshots,
    required this.selectedId,
  });

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.82,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Choose a version',
                    style: context.quietTitle.copyWith(fontSize: 20),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Newest first. Times are shown in your local time zone.',
                    style: context.quietBodySm,
                  ),
                ],
              ),
            ),
            Flexible(
              child: ListView.builder(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
                shrinkWrap: true,
                itemCount: snapshots.length,
                itemBuilder: (context, index) {
                  final snapshot = snapshots[index];
                  final isLatest = index == 0;
                  final isSelected = snapshot.id == selectedId;
                  final meta = <String>[
                    if (isLatest) 'Latest',
                    _formatRelative(snapshot.time),
                    ...snapshot.tags,
                  ];
                  return QuietRow(
                    title: _formatRestorePointDateTime(snapshot.time),
                    subtitle: meta.join(' · '),
                    trailing: isSelected
                        ? Text('Selected', style: context.quietLabel)
                        : null,
                    trailingChevron: !isSelected,
                    onTap: () => Navigator.of(context).pop(snapshot.id),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RepositoryPickerSheet extends StatelessWidget {
  final List<RepositoryConfig> repositories;
  final String? selectedId;

  const _RepositoryPickerSheet({
    required this.repositories,
    required this.selectedId,
  });

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.72,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Choose a backup',
                    style: context.quietTitle.copyWith(fontSize: 20),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Recovery only reads the backup selected here.',
                    style: context.quietBodySm,
                  ),
                ],
              ),
            ),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
                itemCount: repositories.length,
                itemBuilder: (context, index) {
                  final repository = repositories[index];
                  final isSelected = repository.id == selectedId;
                  return QuietRow(
                    title: repository.name,
                    subtitle:
                        '${_backupKind(repository)} · ${_repositoryLocationLabel(repository)}',
                    trailing: isSelected
                        ? Text('Selected', style: context.quietLabel)
                        : null,
                    trailingChevron: !isSelected,
                    onTap: () => Navigator.of(context).pop(repository),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RestoreConfirmation {
  final String destinationPath;
  final String? subpath;

  const _RestoreConfirmation({required this.destinationPath, this.subpath});
}

@visibleForTesting
class RestoreConfirmationSheet extends StatefulWidget {
  final RepositoryConfig repository;
  final SnapshotSummary snapshot;
  final String baseDestination;
  final bool isDirectBrowser;
  final DateTime createdAt;
  final bool deleteNotInVersion;

  const RestoreConfirmationSheet({
    required this.repository,
    required this.snapshot,
    required this.baseDestination,
    required this.isDirectBrowser,
    required this.createdAt,
    required this.deleteNotInVersion,
  });

  @override
  State<RestoreConfirmationSheet> createState() =>
      _RestoreConfirmationSheetState();
}

class _RestoreConfirmationSheetState extends State<RestoreConfirmationSheet> {
  bool _useNewSubfolder = true;

  bool get _risky => widget.deleteNotInVersion || !_useNewSubfolder;

  String get _subfolderName =>
      'syncter-restore-${formatRestoreSubfolderStamp(widget.createdAt)}';

  String get _finalDestination {
    if (!_useNewSubfolder) return widget.baseDestination;
    if (widget.isDirectBrowser) {
      return '${widget.baseDestination} / $_subfolderName';
    }
    return buildRestoreSubfolderPath(
      widget.baseDestination,
      now: widget.createdAt,
    );
  }

  String? get _subpath =>
      widget.isDirectBrowser && _useNewSubfolder ? _subfolderName : null;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final snapshot = widget.snapshot;
    final warningText = _useNewSubfolder
        ? 'Restoring into a new subfolder leaves existing files untouched unless that subfolder already exists, in which case same-named files may be overwritten.'
        : 'Existing files at the destination may be overwritten. This recovery has no skip, merge, or keep-both option.';

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Recover this backup?',
              style: context.quietTitle.copyWith(fontSize: 20),
            ),
            const SizedBox(height: 12),
            Text(
              '${widget.repository.name} · ${_formatRestorePointDateTime(snapshot.time)}',
              style: context.quietBodySm,
            ),
            const SizedBox(height: 4),
            Text(
              friendlyFolderPath(_finalDestination),
              style: context.quietBodySm.copyWith(color: context.quietInk),
            ),
            const SizedBox(height: 16),
            Text(warningText, style: context.quietBodySm),
            if (widget.deleteNotInVersion) ...[
              const SizedBox(height: 12),
              Text(
                'Files in ${friendlyFolderPath(_finalDestination)} that are not in this version will be permanently deleted.',
                style: context.quietBodySm.copyWith(color: colorScheme.error),
              ),
            ],
            const SizedBox(height: 16),
            QuietRow(
              title: 'Recover into a new subfolder',
              subtitle: _useNewSubfolder ? 'Creates "$_subfolderName".' : null,
              trailing: Switch.adaptive(
                value: _useNewSubfolder,
                onChanged: (value) => setState(() => _useNewSubfolder = value),
              ),
              onTap: () => setState(() => _useNewSubfolder = !_useNewSubfolder),
              trailingChevron: false,
            ),
            const SizedBox(height: 24),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Cancel'),
                ),
                const SizedBox(width: 12),
                FilledButton(
                  onPressed: () => Navigator.of(context).pop(
                    _RestoreConfirmation(
                      destinationPath: _finalDestination,
                      subpath: _subpath,
                    ),
                  ),
                  // Red only when existing files can be overwritten or
                  // deleted; a new subfolder leaves everything untouched.
                  style: _risky
                      ? FilledButton.styleFrom(
                          backgroundColor: colorScheme.error,
                          foregroundColor: colorScheme.onError,
                          minimumSize: const Size(0, 48),
                        )
                      : FilledButton.styleFrom(minimumSize: const Size(0, 48)),
                  child: Text(
                    widget.deleteNotInVersion
                        ? 'Recover and delete'
                        : _useNewSubfolder
                        ? 'Recover'
                        : 'Recover anyway',
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _RestoreProgressPanel extends StatelessWidget {
  final ExtractProgress progress;
  final double transferSpeed;
  final _RestoreAction action;

  const _RestoreProgressPanel({
    required this.progress,
    required this.transferSpeed,
    required this.action,
  });

  @override
  Widget build(BuildContext context) {
    final summaryParts = <String>[];
    final progressTitle = switch (action) {
      _RestoreAction.downloadZip => 'Download progress',
      _RestoreAction.exportZip => 'Export progress',
      _RestoreAction.restore => 'Recovery progress',
    };
    final progressSemanticsLabel = switch (action) {
      _RestoreAction.downloadZip => 'Download progress',
      _RestoreAction.exportZip => 'Export progress',
      _RestoreAction.restore => 'Recovery progress',
    };
    final progressValue = progress.bytesTotal > 0 ? progress.fraction : null;
    final progressValueLabel = progress.bytesTotal > 0
        ? '${(progress.fraction * 100).round()}%'
        : 'In progress';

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
      padding: const EdgeInsets.symmetric(vertical: 16),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: context.quietHair),
          bottom: BorderSide(color: context.quietHair),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(progressTitle, style: context.quietTitleSm),
          const SizedBox(height: 6),
          Text(
            progress.bytesTotal > 0
                ? '${TransferFormatters.formatPercent(progress.fraction)} complete'
                : switch (action) {
                    _RestoreAction.downloadZip =>
                      'Preparing version archive...',
                    _RestoreAction.exportZip => 'Preparing archive export...',
                    _RestoreAction.restore => 'Preparing recovery...',
                  },
            style: context.quietBodySm,
          ),
          const SizedBox(height: 12),
          LinearProgressIndicator(
            value: progressValue,
            minHeight: 2,
            semanticsLabel: progressSemanticsLabel,
            semanticsValue: progressValueLabel,
          ),
          if (summaryParts.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(summaryParts.join(' · '), style: context.quietHint),
          ],
          if (progress.currentPath.trim().isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              'Current: ${progress.currentPath.trim()}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: context.quietHint,
            ),
          ],
        ],
      ),
    );
  }
}

String _repositoryLocationLabel(RepositoryConfig repository) {
  final path = repository.path.trim();
  if (repository.type == 'local') return path;
  final remote = repository.remoteName.trim().isNotEmpty
      ? repository.remoteName.trim()
      : repository.type;
  return path.isEmpty ? remote : '$remote:$path';
}

String _formatRestorePointDateTime(DateTime time) {
  final local = time.toLocal();
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  final hour = local.hour % 12 == 0 ? 12 : local.hour % 12;
  final minute = local.minute.toString().padLeft(2, '0');
  final period = local.hour < 12 ? 'AM' : 'PM';
  return '${months[local.month - 1]} ${local.day}, ${local.year} at '
      '$hour:$minute $period';
}

String _formatRelative(DateTime time) {
  final diff = DateTime.now().difference(time.toLocal());
  if (diff.isNegative || diff.inSeconds < 60) return 'just now';
  if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
  if (diff.inHours < 24) return '${diff.inHours}h ago';
  if (diff.inDays < 7) return '${diff.inDays}d ago';
  return '${diff.inDays ~/ 7}w ago';
}

String _backupKind(RepositoryConfig repository) {
  switch (repository.type) {
    case 'local':
      return 'This device';
    case 'google':
      return 'Google Drive';
    case 'onedrive':
      return 'OneDrive';
    case 'sftp':
    case 'smb':
    case 'webdav':
      return 'Network folder';
    case 's3':
    case 'b2':
      return 'Cloud storage';
    default:
      return 'Backup';
  }
}
