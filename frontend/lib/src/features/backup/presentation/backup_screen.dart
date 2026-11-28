import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/ffi/repository.dart';
import '../../../core/platform/folder_access.dart';
import '../../sync/data/sync_policy_service.dart';
import '../domain/backup_plan.dart';
import '../../../core/ffi/selected_repository_session.dart';
import '../../../core/platform/repository_capabilities.dart';
import '../../../core/platform/browser_upload_picker.dart';
import '../../../core/platform/browser_upload_registry.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/error_view.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../dashboard/application/repository_browser_controller.dart';
import '../../dashboard/data/repository_config_service.dart';
import '../../dashboard/domain/repository_config.dart';
import '../../settings/data/backup_defaults_service.dart';
import '../application/backup_queue_controller.dart';
import 'backup_queue_panel.dart';

class BackupScreen extends ConsumerStatefulWidget {
  final RepositoryConfig? repository;

  const BackupScreen({super.key, this.repository});

  @override
  ConsumerState<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends ConsumerState<BackupScreen> {
  final _formKey = GlobalKey<FormState>();
  final _sourceFieldKey = GlobalKey<FormFieldState<int>>();
  final _passwordController = TextEditingController();
  final _includePatternController = TextEditingController();
  final _excludePatternController = TextEditingController();
  final _excludeIfPresentController = TextEditingController();
  final _excludeLargerThanController = TextEditingController();
  final _tagController = TextEditingController();

  final List<String> _sources = [];
  final List<BrowserUploadFile> _browserUploadFiles = [];
  final List<String> _includePatterns = [];
  final List<String> _excludePatterns = [];
  final List<String> _excludePaths = [];
  final List<String> _excludeIfPresent = [];
  final List<String> _selectedTags = [];
  final Set<String> _availableTags = <String>{};

  bool _obscurePassword = true;
  bool _skipIfUnchanged = true;
  bool _dryRun = false;
  bool _oneFileSystem = false;
  bool _caseInsensitiveMatch = false;
  bool _useFsSnapshot = false;
  String _compression = kBackupCompressionAuto;
  bool _loadingTags = false;
  bool _submitting = false;
  bool _showSourceRequirement = false;
  bool _showAdvanced = false;
  bool _repositoryResolved = false;
  RepositoryConfig? _resolvedRepository;
  String? _lastQueuedJobId;
  String? _retryingJobId;

  Object? _operationError;
  String? _operationErrorMessage;
  String _operationErrorTitle = 'Backup could not be queued';
  String _retryLabel = 'Try again';
  VoidCallback? _retryAction;

  static final RegExp _sizeValuePattern = RegExp(
    r'^\d+(?:\.\d+)?\s*(?:[kKmMgGtTpP]i?[bB]?|[bB])?$',
  );

  BackupUiCapabilities get _backupUi => RepositoryCapabilities.backupUiFor(
    _resolvedRepository ?? widget.repository,
  );

  bool get _usesBrowserUploadMode => _backupUi.usesBrowserUploadMode;

  int get _selectedSourceCount =>
      _usesBrowserUploadMode ? _browserUploadFiles.length : _sources.length;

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
      if (!mounted) return;

      setState(() {
        _resolvedRepository = repository;
        _repositoryResolved = true;
        if (_passwordController.text.isEmpty && repository != null) {
          _passwordController.text = repository.password;
        }
      });
      if (repository == null) return;

      await ref
          .read(repositoryConfigServiceProvider)
          .setSelectedRepositoryId(repository.id);
      await _applyRepositoryDefaults(repository);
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

  Future<void> _applyRepositoryDefaults(RepositoryConfig repository) async {
    try {
      final resolvedCompression = await ref
          .read(backupDefaultsServiceProvider)
          .resolveCompressionForRepository(repository);
      if (mounted) {
        setState(() => _compression = resolvedCompression);
      }
    } catch (_) {
      // Compression defaults are optional; keep the current value on failure.
    }
    await _prefillPlanFolders(repository);
    await _loadTagSuggestions(repository.password);
  }

  /// Starts from the location's saved plan so a one-time run needs no picking.
  Future<void> _prefillPlanFolders(RepositoryConfig repository) async {
    if (_usesBrowserUploadMode || _sources.isNotEmpty) return;
    try {
      final policy = await ref
          .read(syncPolicyServiceProvider)
          .getPolicy(repository.id);
      if (mounted && _sources.isEmpty && hasBackupPlan(policy)) {
        setState(() => _sources.addAll(policy.syncSources));
      }
    } catch (_) {
      // The plan is a convenience; an empty list still works.
    }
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
                'Create or connect a backup before starting. '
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
      builder: (_) => _RepositoryPickerSheet(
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
      _availableTags.clear();
      _operationError = null;
      _operationErrorMessage = null;
      _retryAction = null;
    });
    await _applyRepositoryDefaults(chosen);
  }

  void _showFailure({
    required String title,
    Object? error,
    String? message,
    VoidCallback? retry,
    String retryLabel = 'Try again',
  }) {
    if (!mounted) return;
    setState(() {
      _operationErrorTitle = title;
      _operationError = error;
      _operationErrorMessage = message;
      _retryLabel = retryLabel;
      _retryAction = retry;
    });
  }

  void _clearFailure() {
    if (_operationError == null &&
        _operationErrorMessage == null &&
        _retryAction == null) {
      return;
    }
    setState(() {
      _operationError = null;
      _operationErrorMessage = null;
      _retryAction = null;
    });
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

  @override
  void dispose() {
    releaseBrowserUploadFiles(
      _browserUploadFiles
          .map((file) => file.browserFileToken)
          .where((token) => token.trim().isNotEmpty),
    );
    _passwordController.dispose();
    _includePatternController.dispose();
    _excludePatternController.dispose();
    _excludeIfPresentController.dispose();
    _excludeLargerThanController.dispose();
    _tagController.dispose();
    super.dispose();
  }

  Future<void> _addSource() async {
    if (_usesBrowserUploadMode) {
      await _addBrowserUploadFiles();
      return;
    }

    final dir = await FilePicker.getDirectoryPath(
      dialogTitle: 'Select folder to include in the backup',
    );
    if (dir != null && mounted) {
      final target = _resolvedRepository ?? widget.repository;
      final problem = target == null
          ? null
          : sourceOverlapProblem(
              dir,
              backupPath: target.path,
              backupType: target.type,
            );
      if (problem != null) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(problem)));
        return;
      }
      setState(() => _showSourceRequirement = false);
      _addUniqueValue(_sources, dir);
      unawaited(ref.read(folderAccessServiceProvider).remember(dir));
    }
  }

  Future<void> _addBrowserUploadFiles() async {
    final files = await pickBrowserUploadFiles();
    if (!mounted || files.isEmpty) return;
    _addBrowserUploadSelections(files);
  }

  Future<void> _addBrowserUploadFolder() async {
    final files = await pickBrowserUploadDirectory();
    if (!mounted || files.isEmpty) return;
    _addBrowserUploadSelections(files);
  }

  void _addBrowserUploadSelections(List<BrowserUploadFile> files) {
    setState(() {
      _showSourceRequirement = false;
      for (final file in files) {
        final displayPath = file.relativePath.trim().isEmpty
            ? file.name
            : file.relativePath.trim();
        _browserUploadFiles.add(file);
        _sources.add(displayPath);
      }
    });
    _sourceFieldKey.currentState?.didChange(_selectedSourceCount);
  }

  Future<void> _addExcludeFolder() async {
    if (_usesBrowserUploadMode) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_backupUi.excludeFolderUnavailableReason)),
      );
      return;
    }

    final dir = await FilePicker.getDirectoryPath(
      dialogTitle: 'Select folder to exclude from the backup',
    );
    if (dir != null && mounted) {
      _addUniqueValue(_excludePaths, dir);
    }
  }

  Future<void> _addExcludeFiles() async {
    final result = await FilePicker.pickFiles(
      dialogTitle: 'Select files to exclude from the backup',
    );
    if (result.isEmpty || !mounted) return;
    for (final file in result) {
      final value = _usesBrowserUploadMode ? file.name : file.path;
      if (value == null || value.trim().isEmpty) continue;
      _addUniqueValue(_excludePaths, value, callSetState: false);
    }
    setState(() {});
  }

  Future<void> _loadTagSuggestions(String password) async {
    final effectivePassword = password.trim();
    if (effectivePassword.isEmpty || _loadingTags) return;

    setState(() => _loadingTags = true);
    try {
      final repoConfig = await _getActiveRepository();
      if (repoConfig == null) return;
      final session = await ref
          .read(selectedRepositorySessionFacadeProvider)
          .connectRepository(repoConfig);
      final repo = session.ffiRepository;

      final snapshotIds = await repo.listSnapshots();
      final foundTags = <String>{};
      for (final snapshotId in snapshotIds) {
        try {
          final result = await repo.getSnapshot(snapshotId, effectivePassword);
          final snapshot = Map<String, dynamic>.from(
            result['data'] as Map? ?? result,
          );
          for (final tag in List<String>.from(
            snapshot['tags'] as List? ?? const [],
          )) {
            final value = tag.trim();
            if (value.isNotEmpty) foundTags.add(value);
          }
        } catch (_) {
          // Ignore individual snapshot read failures while collecting suggestions.
        }
      }

      if (!mounted) return;
      setState(() {
        _availableTags
          ..clear()
          ..addAll(foundTags);
      });
    } catch (_) {
      // Tag suggestions are optional; the user can still create tags manually.
    } finally {
      if (mounted) setState(() => _loadingTags = false);
    }
  }

  void _addUniqueValue(
    List<String> items,
    String value, {
    bool callSetState = true,
  }) {
    final normalized = value.trim();
    if (normalized.isEmpty || items.contains(normalized)) return;
    if (callSetState) {
      setState(() => items.add(normalized));
    } else {
      items.add(normalized);
    }
    _sourceFieldKey.currentState?.didChange(_selectedSourceCount);
  }

  void _removeValue(List<String> items, String value) {
    setState(() => items.remove(value));
    _sourceFieldKey.currentState?.didChange(_selectedSourceCount);
  }

  void _removeBrowserUploadValue(String value) {
    final index = _sources.indexOf(value);
    if (index < 0) return;
    final token = _browserUploadFiles[index].browserFileToken;
    setState(() {
      _sources.removeAt(index);
      _browserUploadFiles.removeAt(index);
    });
    if (token.trim().isNotEmpty) {
      releaseBrowserUploadFiles(<String>[token]);
    }
    _sourceFieldKey.currentState?.didChange(_selectedSourceCount);
  }

  String? _validateSourceSelection() {
    if (_selectedSourceCount > 0) {
      return null;
    }

    return _usesBrowserUploadMode
        ? 'Add at least one local file to upload.'
        : 'Add at least one source folder.';
  }

  String? _validateRequiredValue(String? value, String label) {
    return (value == null || value.trim().isEmpty)
        ? '$label is required.'
        : null;
  }

  String? _validatePendingAddField(
    String? value, {
    required String label,
    required String actionLabel,
    required String? Function(String value) validateValue,
  }) {
    final trimmed = value?.trim() ?? '';
    if (trimmed.isEmpty) return null;

    final error = validateValue(trimmed);
    if (error != null) return error;
    return 'Click $actionLabel to add this $label, or clear the field.';
  }

  String? _validatePatternValue(String value) {
    if (value.isEmpty) return 'Pattern cannot be empty.';
    if (value.contains('\n') || value.contains('\r')) {
      return 'Enter one pattern at a time.';
    }
    return null;
  }

  String? _validateTagValue(String value) {
    if (value.isEmpty) return 'Tag cannot be empty.';
    if (value.contains('\n') || value.contains('\r')) {
      return 'Enter one tag at a time.';
    }
    if (_selectedTags.contains(value)) {
      return 'This tag is already selected.';
    }
    return null;
  }

  void _tryAddTagValue([String? presetValue]) {
    final value = (presetValue ?? _tagController.text).trim();
    if (value.isEmpty) return;

    final error = _validateTagValue(value);
    if (error != null) {
      _tagController.text = value;
      _formKey.currentState?.validate();
      return;
    }

    _tagController.clear();
    setState(() {
      _availableTags.add(value);
      if (!_selectedTags.contains(value)) {
        _selectedTags.add(value);
      }
    });
    _formKey.currentState?.validate();
  }

  String? _validateMarkerFileValue(String value) {
    if (value.isEmpty) return 'Marker file cannot be empty.';
    final parts = value.split(':');
    final markerName = parts.first.trim();
    if (markerName.isEmpty) return 'Marker file name is required.';
    if (markerName.contains('/') || markerName.contains('\\')) {
      return 'Use a marker file name, not a full path.';
    }
    if (value.contains('\n') || value.contains('\r')) {
      return 'Enter one marker file rule at a time.';
    }
    return null;
  }

  String? _validateExcludeLargerThan(String? value) {
    final trimmed = value?.trim() ?? '';
    if (trimmed.isEmpty) return null;
    if (!_sizeValuePattern.hasMatch(trimmed)) {
      return 'Use values like 500K, 10M, or 2G.';
    }
    return null;
  }

  void _tryAddControllerValue(
    List<String> items,
    TextEditingController controller,
    String? Function(String value) validator,
  ) {
    final value = controller.text.trim();
    if (value.isEmpty) return;

    final error = validator(value);
    if (error != null) {
      _formKey.currentState?.validate();
      return;
    }

    controller.clear();
    _addUniqueValue(items, value);
    _formKey.currentState?.validate();
  }

  Future<void> _submit() async {
    if (_submitting) return;

    final isValid = _formKey.currentState!.validate();
    final sourceError = _validateSourceSelection();
    setState(() => _showSourceRequirement = sourceError != null);
    if (!isValid || sourceError != null) {
      _sourceFieldKey.currentState?.validate();
      return;
    }

    _clearFailure();
    final request = BackupRequest(
      sources: List<String>.from(_sources),
      password: _passwordController.text,
      tags: List<String>.from(_selectedTags),
      includePatterns: List<String>.from(_includePatterns),
      excludePatterns: List<String>.from(_excludePatterns),
      excludePaths: List<String>.from(_excludePaths),
      excludeIfPresent: List<String>.from(_excludeIfPresent),
      skipIfUnchanged: _skipIfUnchanged,
      dryRun: _dryRun,
      oneFileSystem: _oneFileSystem,
      caseInsensitiveMatch: _caseInsensitiveMatch,
      useFsSnapshot: _useFsSnapshot,
      excludeLargerThan: _excludeLargerThanController.text,
      compression: _compression,
    );

    setState(() => _submitting = true);
    var stagedBrowserUploadSessionId = '';
    var backupQueued = false;
    try {
      final repository = await _getActiveRepository();
      if (repository == null) {
        _showFailure(
          title: 'Choose a backup first',
          message: 'Choose a backup before starting. The job will write to the backup shown at the top of this screen.',
          retry: _changeRepository,
          retryLabel: 'Choose a backup',
        );
        return;
      }

      var queuedRequest = request;
      if (_usesBrowserUploadMode) {
        final uploadSession = await ref
            .read(ffiRepositoryProvider)
            .stageBrowserUploadSession(_browserUploadFiles);
        stagedBrowserUploadSessionId = uploadSession.sessionId;
        queuedRequest = request.copyWith(
          sources: uploadSession.sources,
          browserUploadSessionId: uploadSession.sessionId,
        );
      }

      final jobId = await ref
          .read(backupQueueControllerProvider.notifier)
          .enqueue(queuedRequest, repository: repository);
      backupQueued = true;

      if (!mounted) return;
      // Stay on this screen: the persistent queue banner below the repository
      // target is the confirmation, not a transient snackbar.
      setState(() {
        _lastQueuedJobId = jobId;
        _operationError = null;
        _operationErrorMessage = null;
        _retryAction = null;
      });
    } on FfiException catch (error) {
      final isValidationError = error.code == 'INVALID_INPUT';
      _showFailure(
        title: 'Backup could not be queued',
        error: isValidationError ? null : error,
        message: isValidationError ? error.message : null,
        retry: _submit,
      );
    } catch (error) {
      _showFailure(
        title: 'Backup could not be queued',
        error: error,
        retry: _submit,
      );
    } finally {
      if (!backupQueued && stagedBrowserUploadSessionId.trim().isNotEmpty) {
        releaseBrowserUploadSession(stagedBrowserUploadSessionId);
      }
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _retryJob(BackupQueueJob job) async {
    if (_retryingJobId != null) return;
    _clearFailure();
    setState(() => _retryingJobId = job.id);
    try {
      final jobId = await ref
          .read(backupQueueControllerProvider.notifier)
          .enqueue(job.request, repository: job.repository);
      if (!mounted) return;
      setState(() => _lastQueuedJobId = jobId);
    } on FfiException catch (error) {
      final isValidationError = error.code == 'INVALID_INPUT';
      _showFailure(
        title: 'Retry failed',
        error: isValidationError ? null : error,
        message: isValidationError ? error.message : null,
        retry: () => _retryJob(job),
      );
    } catch (error) {
      _showFailure(
        title: 'Retry failed',
        error: error,
        retry: () => _retryJob(job),
      );
    } finally {
      if (mounted) setState(() => _retryingJobId = null);
    }
  }

  Future<void> _openQueuePanel() async {
    await showModalBottomSheet<void>(
      context: context,
      // Above the floating tab bar, not inside the tab navigator.
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.62,
        minChildSize: 0.35,
        maxChildSize: 0.92,
        builder: (context, scrollController) => SingleChildScrollView(
          controller: scrollController,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          child: BackupQueuePanel(showEmptyState: true, onRetryJob: _retryJob),
        ),
      ),
    );
  }

  BackupQueueJob? _jobById(List<BackupQueueJob> jobs, String? id) {
    if (id == null) return null;
    for (final job in jobs) {
      if (job.id == id) return job;
    }
    return null;
  }

  Widget _sectionHeader(String label, {List<Widget> actions = const []}) {
    return Row(
      children: [
        Expanded(child: QuietSectionLabel(label)),
        if (actions.isNotEmpty) Row(children: actions),
      ],
    );
  }

  String _sourceCountLabel(int count) {
    if (_usesBrowserUploadMode) {
      return '$count ${count == 1 ? 'file' : 'files'}';
    }
    return '$count ${count == 1 ? 'folder' : 'folders'}';
  }

  Widget _buildTargetRow(bool isLoading, RepositoryConfig? repository) {
    return QuietRow(
      title: 'Backing up to',
      subtitle: repository == null ? 'Choose a backup first' : repository.name,
      trailing: QuietLink(
        label: repository == null ? 'Choose' : 'Change',
        onTap: isLoading ? null : _changeRepository,
      ),
      onTap: isLoading ? null : _changeRepository,
      trailingChevron: false,
    );
  }

  Widget _buildQueueBanner({
    required int activeCount,
    required int queuedCount,
    required BackupQueueJob? currentJob,
    required BackupQueueJob? latestFailedJob,
    required BackupQueueJob? lastQueuedJob,
    required bool retrying,
    required VoidCallback onOpenQueue,
    required VoidCallback? onRetry,
  }) {
    final isFailureOnly =
        activeCount == 0 && queuedCount == 0 && latestFailedJob != null;
    final String title;
    if (isFailureOnly) {
      title = 'Backup failed';
    } else if (currentJob != null) {
      final running = currentJob.isQueued
          ? 'Backup queued'
          : 'Backup in progress';
      title = queuedCount > 0 ? '$running · $queuedCount queued' : running;
    } else if (lastQueuedJob?.status == BackupQueueJobStatus.succeeded) {
      title = 'Backup completed';
    } else {
      title = 'Backup queue';
    }

    final latest = currentJob ?? latestFailedJob ?? lastQueuedJob;
    final failureMessage = latestFailedJob?.statusMessage.trim() ?? '';
    final String? subtitle;
    if (isFailureOnly) {
      subtitle = failureMessage.isEmpty
          ? 'Open the queue for details.'
          : failureMessage;
    } else if (latest == null) {
      subtitle = null;
    } else {
      subtitle =
          '${latest.repository.name} · ${_repositoryLocationLabel(latest.repository)}';
    }

    return Semantics(
      liveRegion: true,
      container: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          QuietRow(
            title: title,
            subtitle: subtitle,
            onTap: onOpenQueue,
            trailingChevron: true,
          ),
          if (isFailureOnly || latestFailedJob != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  if (onRetry != null) ...[
                    QuietLink(
                      label: retrying
                          ? 'Retrying…'
                          : isFailureOnly
                          ? 'Retry backup'
                          : 'Retry failed',
                      onTap: retrying ? null : onRetry,
                    ),
                    const SizedBox(width: 20),
                  ],
                  QuietLink(label: 'Details', onTap: onOpenQueue),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildSourcesSection(bool isLoading) {
    final browser = _usesBrowserUploadMode;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sectionHeader(
          browser ? 'Source files' : 'Source folders',
          actions: [
            if (browser)
              QuietLink(
                label: 'Add files',
                onTap: isLoading ? null : _addSource,
              ),
            if (browser) const SizedBox(width: 20),
            QuietLink(
              label: 'Add folder',
              onTap: isLoading
                  ? null
                  : (browser ? _addBrowserUploadFolder : _addSource),
            ),
          ],
        ),
        FormField<int>(
          key: _sourceFieldKey,
          initialValue: _sources.length,
          validator: (_) => _validateSourceSelection(),
          builder: (field) => const SizedBox.shrink(),
        ),
        _QuietList(
          values: _sources,
          emptyLabel: browser ? 'No files selected' : 'No folders added',
          onRemove: isLoading
              ? null
              : (value) => browser
                    ? _removeBrowserUploadValue(value)
                    : _removeValue(_sources, value),
        ),
        if (_showSourceRequirement) ...[
          const SizedBox(height: 8),
          Text(
            _validateSourceSelection()!,
            style: context.quietBodySm.copyWith(
              color: Theme.of(context).colorScheme.error,
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildTagsSection(bool isLoading) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sectionHeader(
          'Tags',
          actions: [
            if (_loadingTags)
              const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  semanticsLabel: 'Loading tag suggestions',
                ),
              )
            else
              QuietLink(
                label: 'Refresh suggestions',
                onTap: isLoading
                    ? null
                    : () => _loadTagSuggestions(_passwordController.text),
              ),
          ],
        ),
        const SizedBox(height: 8),
        QuietFieldLabel('Tag'),
        const SizedBox(height: 8),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: TextFormField(
                controller: _tagController,
                enabled: !isLoading,
                validator: (value) => _validatePendingAddField(
                  value,
                  label: 'tag',
                  actionLabel: 'Add',
                  validateValue: _validateTagValue,
                ),
                textInputAction: TextInputAction.done,
                onFieldSubmitted: (_) => _tryAddTagValue(),
                decoration: InputDecoration(
                  hintText: 'Select an existing tag or type a new one',
                  suffixIcon: PopupMenuButton<String>(
                    tooltip: 'Choose existing tag',
                    enabled: !isLoading && _availableTags.isNotEmpty,
                    onSelected: _tryAddTagValue,
                    itemBuilder: (context) {
                      final sorted = _availableTags.toList()
                        ..sort(
                          (a, b) => a.toLowerCase().compareTo(b.toLowerCase()),
                        );
                      return sorted
                          .map(
                            (tag) => PopupMenuItem<String>(
                              value: tag,
                              child: Text(tag),
                            ),
                          )
                          .toList();
                    },
                    icon: const QuietIcon('chevron-down'),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 16),
            Padding(
              padding: const EdgeInsets.only(top: 14),
              child: QuietLink(
                label: 'Add',
                onTap: isLoading ? null : _tryAddTagValue,
              ),
            ),
          ],
        ),
        if (_selectedTags.isNotEmpty) ...[
          const SizedBox(height: 8),
          _QuietList(
            values: _selectedTags,
            emptyLabel: 'No tags selected',
            onRemove: isLoading
                ? null
                : (value) => _removeValue(_selectedTags, value),
          ),
        ],
      ],
    );
  }

  Widget _buildFiltersSection(bool isLoading) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _PatternEditor(
          controller: _includePatternController,
          label: 'Include patterns',
          hintText: 'Projects/** or !**/*.tmp',
          values: _includePatterns,
          enabled: !isLoading,
          validator: (value) => _validatePendingAddField(
            value,
            label: 'include pattern',
            actionLabel: 'Add',
            validateValue: _validatePatternValue,
          ),
          onAdd: () => _tryAddControllerValue(
            _includePatterns,
            _includePatternController,
            _validatePatternValue,
          ),
          onDelete: (value) => _removeValue(_includePatterns, value),
        ),
        const SizedBox(height: 24),
        _PatternEditor(
          controller: _excludePatternController,
          label: 'Exclude patterns',
          hintText: '**/*.log or **/cache/**',
          values: _excludePatterns,
          enabled: !isLoading,
          validator: (value) => _validatePendingAddField(
            value,
            label: 'exclude pattern',
            actionLabel: 'Add',
            validateValue: _validatePatternValue,
          ),
          onAdd: () => _tryAddControllerValue(
            _excludePatterns,
            _excludePatternController,
            _validatePatternValue,
          ),
          onDelete: (value) => _removeValue(_excludePatterns, value),
        ),
        const SizedBox(height: 24),
        _sectionHeader(
          'Excluded paths',
          actions: [
            QuietLink(
              label: 'Add folder',
              onTap: isLoading ? null : _addExcludeFolder,
            ),
            const SizedBox(width: 20),
            QuietLink(
              label: 'Add files',
              onTap: isLoading ? null : _addExcludeFiles,
            ),
          ],
        ),
        _QuietList(
          values: _excludePaths,
          emptyLabel: 'No excluded paths',
          onRemove: isLoading
              ? null
              : (value) => _removeValue(_excludePaths, value),
        ),
      ],
    );
  }

  Widget _buildAdvancedSection(bool isLoading) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: QuietLink(
            label: _showAdvanced ? 'Hide advanced options' : 'Advanced options',
            onTap: () => setState(() => _showAdvanced = !_showAdvanced),
          ),
        ),
        if (_showAdvanced) ...[
          const SizedBox(height: 16),
          _buildTagsSection(isLoading),
          const SizedBox(height: 32),
          _buildFiltersSection(isLoading),
          const SizedBox(height: 24),
          _QuietGroup(
            children: [
              _QuietSwitchRow(
                title: 'Skip unchanged versions',
                subtitle: 'No new version when nothing changed.',
                value: _skipIfUnchanged,
                enabled: !isLoading,
                onChanged: (value) => setState(() => _skipIfUnchanged = value),
              ),
              _QuietSwitchRow(
                title: 'Dry run',
                subtitle: 'Scan and validate without writing.',
                value: _dryRun,
                enabled: !isLoading,
                onChanged: (value) => setState(() => _dryRun = value),
              ),
              _QuietSwitchRow(
                title: 'One filesystem',
                subtitle: 'Do not cross mount points.',
                value: _oneFileSystem,
                enabled: !isLoading,
                onChanged: (value) => setState(() => _oneFileSystem = value),
              ),
              if (defaultTargetPlatform == TargetPlatform.windows)
                _QuietSwitchRow(
                  title: 'Windows VSS backup',
                  subtitle:
                      'Back up open/locked files. Requires administrator.',
                  value: _useFsSnapshot,
                  enabled: !isLoading,
                  onChanged: (value) => setState(() => _useFsSnapshot = value),
                ),
              _QuietSwitchRow(
                title: 'Case-insensitive patterns',
                subtitle: 'Ignore filename casing in patterns.',
                value: _caseInsensitiveMatch,
                enabled: !isLoading,
                onChanged: (value) =>
                    setState(() => _caseInsensitiveMatch = value),
              ),
            ],
          ),
          const SizedBox(height: 24),
          QuietFieldLabel('Compression'),
          const SizedBox(height: 8),
          DropdownButtonFormField<String>(
            initialValue: _compression,
            isExpanded: true,
            items: backupCompressionModes
                .map(
                  (mode) => DropdownMenuItem<String>(
                    value: mode,
                    child: Text(backupCompressionLabel(mode)),
                  ),
                )
                .toList(),
            onChanged: isLoading
                ? null
                : (value) {
                    if (value == null) return;
                    setState(() => _compression = value);
                  },
          ),
          const SizedBox(height: 24),
          QuietFieldLabel('Exclude files larger than'),
          const SizedBox(height: 8),
          TextFormField(
            controller: _excludeLargerThanController,
            enabled: !isLoading,
            validator: _validateExcludeLargerThan,
            decoration: const InputDecoration(hintText: '10M, 500K, 2G'),
          ),
          const SizedBox(height: 24),
          _PatternEditor(
            controller: _excludeIfPresentController,
            label: 'Exclude if marker file is present',
            hintText: 'CACHEDIR.TAG or .backup-ignore',
            values: _excludeIfPresent,
            enabled: !isLoading,
            validator: (value) => _validatePendingAddField(
              value,
              label: 'marker rule',
              actionLabel: 'Add',
              validateValue: _validateMarkerFileValue,
            ),
            onAdd: () => _tryAddControllerValue(
              _excludeIfPresent,
              _excludeIfPresentController,
              _validateMarkerFileValue,
            ),
            onDelete: (value) => _removeValue(_excludeIfPresent, value),
          ),
        ],
      ],
    );
  }

  Widget _buildReviewSection(bool isLoading, RepositoryConfig? repository) {
    final tagSummary = _selectedTags.join(', ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sectionHeader('Review'),
        const SizedBox(height: 4),
        _QuietGroup(
          children: [
            _QuietSummaryRow(
              label: 'Target',
              value: repository?.name ?? 'Choose a backup first',
            ),
            _QuietSummaryRow(
              label: 'Sources',
              value: _sourceCountLabel(_selectedSourceCount),
            ),
            if (tagSummary.isNotEmpty)
              _QuietSummaryRow(label: 'Tags', value: tagSummary),
          ],
        ),
        // The vault already holds this location's password; only ask when it
        // is missing.
        if (repository == null || repository.password.isEmpty) ...[
          const SizedBox(height: 24),
          QuietFieldLabel('Backup password'),
          const SizedBox(height: 8),
          TextFormField(
            controller: _passwordController,
            obscureText: _obscurePassword,
            enabled: !isLoading,
            validator: (value) =>
                _validateRequiredValue(value, 'Backup password'),
            onChanged: (value) {
              if (_availableTags.isEmpty && value.trim().isNotEmpty) {
                _loadTagSuggestions(value);
              }
            },
            decoration: InputDecoration(
              suffixIcon: IconButton(
                tooltip: _obscurePassword ? 'Show password' : 'Hide password',
                icon: QuietGlyph('eye', size: 18, color: context.quietMuted),
                onPressed: () =>
                    setState(() => _obscurePassword = !_obscurePassword),
              ),
            ),
          ),
        ],
        const SizedBox(height: 24),
        QuietPrimaryButton(
          label: 'Run backup',
          busy: _submitting,
          onPressed: isLoading || _selectedSourceCount == 0 ? null : _submit,
        ),
        if (_selectedSourceCount == 0) ...[
          const SizedBox(height: 10),
          Text(
            _usesBrowserUploadMode
                ? 'Add at least one file to back up.'
                : 'Add at least one folder to back up.',
            style: context.quietHint,
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final isLoading = _submitting;
    final queueState = ref.watch(backupQueueControllerProvider);
    final jobs = queueState.jobs;
    final activeCount = jobs.where((job) => job.isActive).length;
    final queuedCount = jobs.where((job) => job.isQueued).length;
    final failedCount = jobs
        .where((job) => job.status == BackupQueueJobStatus.failed)
        .length;
    final attentionCount = activeCount + queuedCount + failedCount;
    BackupQueueJob? currentQueueJob;
    for (final job in jobs.reversed) {
      if (job.isActive || job.isQueued) {
        currentQueueJob = job;
        break;
      }
    }
    BackupQueueJob? latestFailedJob;
    for (final job in jobs) {
      if (job.status == BackupQueueJobStatus.failed) {
        latestFailedJob = job;
      }
    }
    final lastQueuedJob = _jobById(jobs, _lastQueuedJobId);
    final hasOperationFailure =
        _operationError != null || _operationErrorMessage != null;
    final repository = _resolvedRepository ?? widget.repository;

    return QuietPage(
      maxWidth: 720,
      child: Form(
        key: _formKey,
        autovalidateMode: AutovalidateMode.onUserInteraction,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            QuietHeader(
              title: 'Back up',
              subtitle: repository == null
                  ? 'Choose a backup first'
                  : 'One-time backup to ${repository.name}',
              onBack: () => Navigator.of(context).maybePop(),
              actions: [
                if (jobs.isNotEmpty)
                  IconButton(
                    tooltip: 'Backup queue',
                    onPressed: _openQueuePanel,
                    icon: Badge.count(
                      count: attentionCount,
                      isLabelVisible: attentionCount > 0,
                      child: const QuietIcon('list-ordered', size: 20),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 32),
            _buildTargetRow(isLoading, repository),
            if (jobs.isNotEmpty)
              _buildQueueBanner(
                activeCount: activeCount,
                queuedCount: queuedCount,
                currentJob: currentQueueJob,
                latestFailedJob: latestFailedJob,
                lastQueuedJob: lastQueuedJob,
                retrying: _retryingJobId != null,
                onOpenQueue: _openQueuePanel,
                onRetry: latestFailedJob == null
                    ? null
                    : () => _retryJob(latestFailedJob!),
              ),
            if (hasOperationFailure) ...[
              const SizedBox(height: 24),
              ErrorView(
                title: _operationErrorTitle,
                error: _operationError,
                message: _operationErrorMessage,
                retryLabel: _retryLabel,
                onRetry: isLoading ? null : _retryAction,
              ),
            ] else if (_repositoryResolved && _resolvedRepository == null) ...[
              const SizedBox(height: 24),
              ErrorView(
                title: 'Choose a backup first',
                message: 'Choose where this backup should go. Syncter writes to the backup named above, never silently to the last-used one.',
                glyph: 'database',
                tone: ErrorViewTone.warning,
                actionLabel: 'Choose a backup',
                onAction: _changeRepository,
                showDetails: false,
              ),
            ],
            const SizedBox(height: 32),
            _buildSourcesSection(isLoading),
            const SizedBox(height: 24),
            // Tags, patterns and restic switches are for people who ask for
            // them; most backups only need folders.
            _buildAdvancedSection(isLoading),
            const SizedBox(height: 32),
            _buildReviewSection(isLoading, repository),
            const SizedBox(height: 48),
          ],
        ),
      ),
    );
  }
}

class _QuietGroup extends StatelessWidget {
  const _QuietGroup({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: context.quietHair)),
      ),
      child: Column(children: children),
    );
  }
}

class _QuietSummaryRow extends StatelessWidget {
  const _QuietSummaryRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 14),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: context.quietHair)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 108, child: Text(label, style: context.quietLabel)),
          Expanded(
            child: Text(
              value,
              style: context.quietBodySm.copyWith(color: context.quietInk),
            ),
          ),
        ],
      ),
    );
  }
}

class _QuietList extends StatelessWidget {
  const _QuietList({
    required this.values,
    required this.emptyLabel,
    this.onRemove,
  });

  final List<String> values;
  final String emptyLabel;
  final ValueChanged<String>? onRemove;

  @override
  Widget build(BuildContext context) {
    if (values.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Text(emptyLabel, style: context.quietBodySm),
      );
    }
    return _QuietGroup(
      children: values
          .map(
            (value) => QuietRow(
              title: value,
              trailing: onRemove == null
                  ? null
                  : QuietLink(label: 'Remove', onTap: () => onRemove!(value)),
              trailingChevron: false,
            ),
          )
          .toList(),
    );
  }
}

class _QuietSwitchRow extends StatelessWidget {
  const _QuietSwitchRow({
    required this.title,
    required this.subtitle,
    required this.value,
    required this.enabled,
    required this.onChanged,
  });

  final String title;
  final String subtitle;
  final bool value;
  final bool enabled;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return QuietRow(
      title: title,
      subtitle: subtitle,
      trailing: Switch.adaptive(
        value: value,
        onChanged: enabled ? onChanged : null,
      ),
      onTap: enabled ? () => onChanged(!value) : null,
      trailingChevron: false,
    );
  }
}

class _PatternEditor extends StatelessWidget {
  const _PatternEditor({
    required this.controller,
    required this.label,
    required this.hintText,
    required this.values,
    required this.enabled,
    this.validator,
    required this.onAdd,
    required this.onDelete,
  });

  final TextEditingController controller;
  final String label;
  final String hintText;
  final List<String> values;
  final bool enabled;
  final String? Function(String? value)? validator;
  final VoidCallback onAdd;
  final ValueChanged<String> onDelete;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        QuietFieldLabel(label),
        const SizedBox(height: 8),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: TextFormField(
                controller: controller,
                enabled: enabled,
                validator: validator,
                textInputAction: TextInputAction.done,
                onFieldSubmitted: (_) => onAdd(),
                decoration: InputDecoration(hintText: hintText),
              ),
            ),
            const SizedBox(width: 16),
            Padding(
              padding: const EdgeInsets.only(top: 14),
              child: QuietLink(label: 'Add', onTap: enabled ? onAdd : null),
            ),
          ],
        ),
        if (values.isNotEmpty) ...[
          const SizedBox(height: 8),
          _QuietList(
            values: values,
            emptyLabel: 'No values added',
            onRemove: enabled ? onDelete : null,
          ),
        ],
      ],
    );
  }
}

class _RepositoryPickerSheet extends StatelessWidget {
  const _RepositoryPickerSheet({
    required this.repositories,
    required this.selectedId,
  });

  final List<RepositoryConfig> repositories;
  final String? selectedId;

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
                    'This backup only runs against the backup selected here.',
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

String _repositoryLocationLabel(RepositoryConfig repository) {
  final path = repository.path.trim();
  if (repository.type == 'local') return path;
  final remote = repository.remoteName.trim().isNotEmpty
      ? repository.remoteName.trim()
      : repository.type;
  return path.isEmpty ? remote : '$remote:$path';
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
