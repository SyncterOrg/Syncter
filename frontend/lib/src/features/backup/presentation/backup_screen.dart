import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/ffi/repository.dart';
import '../../../core/ffi/selected_repository_session.dart';
import '../../../core/platform/browser_upload_picker.dart';
import '../../../core/platform/browser_upload_registry.dart';
import '../../../core/platform/folder_access.dart';
import '../../../core/platform/folder_display.dart';
import '../../../core/platform/repository_capabilities.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/transfer_formatters.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../../core/widgets/tone/tone_banner.dart';
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_field.dart';
import '../../../core/widgets/tone/tone_icon.dart';
import '../../../core/widgets/tone/tone_icon_button.dart';
import '../../../core/widgets/tone/tone_illustration.dart';
import '../../../core/widgets/tone/tone_link.dart';
import '../../../core/widgets/tone/tone_progress.dart';
import '../../../core/widgets/tone/tone_pushed_header.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_section_header.dart';
import '../../../core/widgets/tone/tone_select_field.dart';
import '../../../core/widgets/tone/tone_sheet.dart';
import '../../../core/widgets/tone/tone_text.dart';
import '../../../core/widgets/tone/tone_toast.dart';
import '../../../core/widgets/tone/tone_toggle_row.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../dashboard/application/repository_browser_controller.dart';
import '../../dashboard/data/repository_config_service.dart';
import '../../dashboard/domain/repository_config.dart';
import '../../settings/data/backup_defaults_service.dart';
import '../../sync/data/sync_policy_service.dart';
import '../application/backup_queue_controller.dart';
import '../domain/backup_plan.dart';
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
  String? _completionToastJobId;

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
      await showToneSheet<void>(
        context,
        title: 'Choose a backup',
        builder: (sheetContext) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const ToneEmptyState(
              subject: ToneIllustrationSubject.first,
              title: 'No backups available',
              body:
                  'Create or connect a backup before starting. '
                  'Local backups in the standalone web build must be opened in the native app.',
              maxArtWidth: 180,
            ),
            const SizedBox(height: 16),
            Center(
              child: SizedBox(
                width: 120,
                child: ToneButton(
                  label: 'Close',
                  kind: ToneButtonKind.quiet,
                  expand: true,
                  onPressed: () => Navigator.of(sheetContext).pop(),
                ),
              ),
            ),
          ],
        ),
      );
      return;
    }

    final chosen = await showToneSheet<RepositoryConfig>(
      context,
      title: 'Choose a backup',
      subtitle: 'This backup only runs against the backup selected here.',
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
        showToneToast(context, message: problem, type: ToneToastType.warning);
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
      showToneToast(
        context,
        message: _backupUi.excludeFolderUnavailableReason,
        type: ToneToastType.warning,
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
    await showToneSheet<void>(
      context,
      title: 'Backup queue',
      builder: (_) => BackupQueuePanel(
        showEmptyState: true,
        showHeader: false,
        onRetryJob: _retryJob,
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

  String _sourceCountLabel(int count) {
    if (_usesBrowserUploadMode) {
      return '$count ${count == 1 ? 'file' : 'files'}';
    }
    return '$count ${count == 1 ? 'folder' : 'folders'}';
  }

  Widget _sectionHeader(String label, {List<Widget> actions = const []}) {
    return Row(
      children: [
        Expanded(child: ToneSectionHeader(label)),
        if (actions.isNotEmpty)
          Row(mainAxisSize: MainAxisSize.min, children: actions),
      ],
    );
  }

  String _formatDuration(int seconds) =>
      TransferFormatters.formatDurationSeconds(seconds);

  String _finishedLabel(DateTime? time) {
    if (time == null) return '';
    final local = time.toLocal();
    final now = DateTime.now();
    final sameDay =
        local.year == now.year &&
        local.month == now.month &&
        local.day == now.day;
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    if (sameDay) return 'Today, $hh:$mm';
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
    return '${months[local.month - 1]} ${local.day}, $hh:$mm';
  }

  Widget _buildTargetRow(bool isLoading, RepositoryConfig? repository) {
    return ToneGroupCard(
      children: [
        ToneListRow(
          title: 'Backing up to',
          subtitle: repository == null
              ? 'Choose a backup first'
              : repository.name,
          trailing: ToneLink(
            label: repository == null ? 'Choose' : 'Change',
            onTap: isLoading ? null : _changeRepository,
          ),
          onTap: isLoading ? null : _changeRepository,
          showChevron: false,
        ),
      ],
    );
  }

  Widget _buildQueueStatus({
    required int activeCount,
    required int queuedCount,
    required BackupQueueJob? currentJob,
    required BackupQueueJob? latestFailedJob,
    required BackupQueueJob? lastQueuedJob,
    required bool retrying,
    required VoidCallback onOpenQueue,
    required VoidCallback? onRetry,
  }) {
    final widgets = <Widget>[];
    if (currentJob != null) {
      final location =
          '${currentJob.repository.name} · ${_repositoryLocationLabel(currentJob.repository)}';
      if (currentJob.isQueued) {
        widgets.add(
          ToneBanner(
            role: ToneRole.amber,
            icon: 'clock',
            title: 'Backup queued',
            body: location,
            actionLabel: 'Details',
            onAction: onOpenQueue,
          ),
        );
      } else {
        final hasProgress =
            currentJob.progress.totalBytes > 0 ||
            currentJob.progress.totalFiles > 0;
        final percent = currentJob.activeProgressPercent;
        final detailParts = <String>[];
        final transferParts = <String>[];
        if (currentJob.progress.phase.isNotEmpty) {
          detailParts.add(currentJob.progress.phase);
        }
        if (hasProgress) detailParts.add('$percent%');
        if (currentJob.progress.totalFiles > 0) {
          detailParts.add(
            '${currentJob.progress.filesDone} of ${currentJob.progress.totalFiles} files',
          );
        }
        if (currentJob.progress.secondsRemaining > 0) {
          detailParts.add(
            '${_formatDuration(currentJob.progress.secondsRemaining)} left',
          );
        }
        if (currentJob.progress.hasByteProgress) {
          if (currentJob.progress.totalBytes > 0) {
            transferParts.add(
              '${TransferFormatters.formatBytes(currentJob.progress.bytesDone)} / ${TransferFormatters.formatBytes(currentJob.progress.totalBytes)}',
            );
          } else {
            transferParts.add(
              TransferFormatters.formatBytes(currentJob.progress.bytesDone),
            );
          }
        }
        if (currentJob.progress.bytesPerSecond > 0) {
          transferParts.add(
            TransferFormatters.formatRate(currentJob.progress.bytesPerSecond),
          );
        }
        if (currentJob.progress.secondsRemaining > 0) {
          transferParts.add(
            'eta ${_formatDuration(currentJob.progress.secondsRemaining)}',
          );
        }
        final running = currentJob.isQueued
            ? 'Backup queued'
            : 'Backup in progress';
        widgets.add(
          ToneBanner(
            role: ToneRole.device,
            icon: 'hard-drive-upload',
            title: queuedCount > 0 ? '$running · $queuedCount queued' : running,
            body: location,
          ),
        );
        widgets.add(const SizedBox(height: 12));
        widgets.add(
          ToneProgressBar(
            value: hasProgress ? currentJob.activeProgressValue : 0,
            indeterminate: !hasProgress,
            role: ToneRole.device,
            height: 6,
            semanticLabel: 'Backup progress for ${currentJob.title}',
          ),
        );
        widgets.add(const SizedBox(height: 10));
        widgets.add(
          ToneNote(
            detailParts.isNotEmpty
                ? detailParts.join(' · ')
                : 'Preparing backup…',
          ),
        );
        if (transferParts.isNotEmpty) {
          widgets.add(const SizedBox(height: 4));
          widgets.add(ToneNote(transferParts.join(' · ')));
        }
        widgets.add(const SizedBox(height: 12));
        widgets.add(
          Row(
            children: [
              ToneButton(
                label: 'Cancel',
                kind: ToneButtonKind.quiet,
                compact: true,
                onPressed: () => ref
                    .read(backupQueueControllerProvider.notifier)
                    .cancel(currentJob.id),
              ),
              const SizedBox(width: 12),
              ToneButton(
                label: 'Details',
                kind: ToneButtonKind.quiet,
                compact: true,
                onPressed: onOpenQueue,
              ),
            ],
          ),
        );
      }
    } else if (lastQueuedJob?.status == BackupQueueJobStatus.succeeded) {
      // The completion state is drawn by build as the done empty state.
    } else {
      widgets.add(
        ToneBanner(
          role: ToneRole.device,
          icon: 'list',
          title: 'Backup queue',
          body: 'Open the queue for details.',
          actionLabel: 'Details',
          onAction: onOpenQueue,
        ),
      );
    }

    if (latestFailedJob != null && currentJob != null) {
      if (widgets.isNotEmpty) widgets.add(const SizedBox(height: 12));
      final failureMessage = latestFailedJob.statusMessage.trim();
      widgets.add(
        ToneBanner(
          role: ToneRole.rose,
          icon: 'triangle-alert',
          title: 'Backup failed',
          body: failureMessage.isEmpty
              ? 'Open the queue for details.'
              : failureMessage,
        ),
      );
      widgets.add(const SizedBox(height: 8));
      widgets.add(
        Row(
          children: [
            if (onRetry != null) ...[
              ToneButton(
                label: retrying ? 'Retrying…' : 'Retry failed',
                kind: ToneButtonKind.quiet,
                compact: true,
                onPressed: retrying ? null : onRetry,
              ),
              const SizedBox(width: 12),
            ],
            ToneButton(
              label: 'Details',
              kind: ToneButtonKind.quiet,
              compact: true,
              onPressed: onOpenQueue,
            ),
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: widgets,
    );
  }

  Widget _buildSourcesSection(bool isLoading) {
    final browser = _usesBrowserUploadMode;
    final actions = <Widget>[
      if (browser)
        ToneLink(label: 'Add files', onTap: isLoading ? null : _addSource),
      if (browser) const SizedBox(width: 12),
      ToneLink(
        label: 'Add folder',
        onTap: isLoading
            ? null
            : (browser ? _addBrowserUploadFolder : _addSource),
      ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sectionHeader(
          browser ? 'Source files' : 'Source folders',
          actions: actions,
        ),
        const SizedBox(height: 8),
        FormField<int>(
          key: _sourceFieldKey,
          initialValue: _sources.length,
          validator: (_) => _validateSourceSelection(),
          builder: (field) => const SizedBox.shrink(),
        ),
        _QuietList(
          values: _sources,
          emptyLabel: browser ? 'No files selected' : 'No folders added',
          showPathSubtitle: !browser,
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
            style: TextStyle(
              fontFamily: 'Inter',
              fontSize: 13,
              height: 17 / 13,
              color: ToneRole.rose.accent(Theme.of(context).brightness),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildTagsSection(bool isLoading) {
    final mono = context.mono;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sectionHeader(
          'Tags',
          actions: [
            if (_loadingTags)
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 8),
                child: SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    semanticsLabel: 'Loading tag suggestions',
                  ),
                ),
              )
            else
              ToneLink(
                label: 'Refresh suggestions',
                onTap: isLoading
                    ? null
                    : () => _loadTagSuggestions(_passwordController.text),
              ),
          ],
        ),
        const SizedBox(height: 8),
        const ToneFieldLabel('Tag'),
        const SizedBox(height: 8),
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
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
                style: TextStyle(
                  fontFamily: 'Inter',
                  fontSize: 15,
                  height: 20 / 15,
                  color: mono.ink,
                ),
                decoration: toneInputDecoration(
                  context,
                  hintText: 'Select an existing tag or type a new one',
                  suffixIcon: PopupMenuButton<String>(
                    tooltip: 'Choose existing tag',
                    enabled: !isLoading && _availableTags.isNotEmpty,
                    color: mono.sheet,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(ToneRadius.card),
                      side: BorderSide(color: mono.line),
                    ),
                    onSelected: _tryAddTagValue,
                    constraints: const BoxConstraints(minWidth: 240),
                    itemBuilder: (context) {
                      final sorted = _availableTags.toList()
                        ..sort(
                          (a, b) => a.toLowerCase().compareTo(b.toLowerCase()),
                        );
                      return sorted
                          .map(
                            (tag) => PopupMenuItem<String>(
                              value: tag,
                              height: 44,
                              child: Row(
                                children: [
                                  QuietGlyph(
                                    'tag',
                                    size: 16,
                                    color: mono.muted,
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(child: Text(tag)),
                                ],
                              ),
                            ),
                          )
                          .toList();
                    },
                    icon: QuietGlyph(
                      'chevron-down',
                      size: 18,
                      color: mono.muted,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            ToneLink(label: 'Add', onTap: isLoading ? null : _tryAddTagValue),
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

  Widget _buildIncludePatternEditor(bool isLoading) {
    return _PatternEditor(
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
    );
  }

  Widget _buildFiltersSection(bool isLoading, {bool includePatterns = true}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (includePatterns) ...[
          _buildIncludePatternEditor(isLoading),
          const SizedBox(height: 24),
        ],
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
            ToneLink(
              label: 'Add folder',
              onTap: isLoading ? null : _addExcludeFolder,
            ),
            const SizedBox(width: 12),
            ToneLink(
              label: 'Add files',
              onTap: isLoading ? null : _addExcludeFiles,
            ),
          ],
        ),
        const SizedBox(height: 8),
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

  Widget _buildAdvancedSection(
    bool isLoading, {
    bool showTags = true,
    bool showIncludePatterns = true,
  }) {
    final mono = context.mono;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ToneGroupCard(
          children: [
            ToneListRow(
              title: _showAdvanced
                  ? 'Hide advanced options'
                  : 'Advanced options',
              minHeight: 48,
              showChevron: false,
              trailing: QuietGlyph(
                _showAdvanced ? 'chevron-up' : 'chevron-down',
                size: 16,
                color: mono.muted,
              ),
              onTap: () => setState(() => _showAdvanced = !_showAdvanced),
            ),
          ],
        ),
        if (_showAdvanced) ...[
          const SizedBox(height: 24),
          if (showTags) ...[
            _buildTagsSection(isLoading),
            const SizedBox(height: 32),
          ],
          _buildFiltersSection(isLoading, includePatterns: showIncludePatterns),
          const SizedBox(height: 24),
          ToneGroupCard(
            children: [
              ToneToggleRow(
                title: 'Skip unchanged versions',
                subtitle: 'No new version when nothing changed.',
                value: _skipIfUnchanged,
                enabled: !isLoading,
                onChanged: (value) => setState(() => _skipIfUnchanged = value),
              ),
              ToneToggleRow(
                title: 'Dry run',
                subtitle: 'Scan and validate without writing.',
                value: _dryRun,
                enabled: !isLoading,
                onChanged: (value) => setState(() => _dryRun = value),
              ),
              ToneToggleRow(
                title: 'One filesystem',
                subtitle: 'Do not cross mount points.',
                value: _oneFileSystem,
                enabled: !isLoading,
                onChanged: (value) => setState(() => _oneFileSystem = value),
              ),
              if (defaultTargetPlatform == TargetPlatform.windows)
                ToneToggleRow(
                  title: 'Windows VSS backup',
                  subtitle:
                      'Back up open/locked files. Requires administrator.',
                  value: _useFsSnapshot,
                  enabled: !isLoading,
                  onChanged: (value) => setState(() => _useFsSnapshot = value),
                ),
              ToneToggleRow(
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
          ToneSelectField<String>(
            label: 'Compression',
            value: _compression,
            options: backupCompressionModes
                .map(
                  (mode) => ToneSelectOption(
                    value: mode,
                    label: backupCompressionLabel(mode),
                  ),
                )
                .toList(),
            onChanged: isLoading
                ? null
                : (value) =>
                      setState(() => _compression = value ?? _compression),
          ),
          const SizedBox(height: 24),
          const ToneFieldLabel('Exclude files larger than'),
          const SizedBox(height: 8),
          TextFormField(
            controller: _excludeLargerThanController,
            enabled: !isLoading,
            validator: _validateExcludeLargerThan,
            style: TextStyle(
              fontFamily: 'Inter',
              fontSize: 15,
              height: 20 / 15,
              color: mono.ink,
            ),
            decoration: toneInputDecoration(context, hintText: '10M, 500K, 2G'),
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
    final mono = context.mono;
    final tagSummary = _selectedTags.join(', ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const ToneSectionHeader('Review'),
        const SizedBox(height: 8),
        ToneGroupCard(
          children: [
            ToneValueRow(
              label: 'Target',
              value: repository?.name ?? 'Choose a backup first',
            ),
            ToneValueRow(
              label: 'Sources',
              value: _sourceCountLabel(_selectedSourceCount),
            ),
            if (tagSummary.isNotEmpty)
              ToneValueRow(label: 'Tags', value: tagSummary),
          ],
        ),
        // The vault already holds this location's password; only ask when it
        // is missing.
        if (repository == null || repository.password.isEmpty) ...[
          const SizedBox(height: 24),
          const ToneFieldLabel('Backup password'),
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
            style: TextStyle(
              fontFamily: 'Inter',
              fontSize: 15,
              height: 20 / 15,
              color: mono.ink,
            ),
            decoration: toneInputDecoration(
              context,
              suffixIcon: IconButton(
                tooltip: _obscurePassword ? 'Show password' : 'Hide password',
                icon: QuietGlyph('eye', size: 18, color: mono.muted),
                onPressed: () =>
                    setState(() => _obscurePassword = !_obscurePassword),
              ),
            ),
          ),
        ],
        const SizedBox(height: 24),
        ToneButton(
          label: 'Run backup',
          icon: 'hard-drive-upload',
          expand: true,
          loading: _submitting,
          onPressed: isLoading || _selectedSourceCount == 0 ? null : _submit,
        ),
        if (_selectedSourceCount == 0) ...[
          const SizedBox(height: 12),
          ToneNote(
            _usesBrowserUploadMode
                ? 'Add at least one file to back up.'
                : 'Add at least one folder to back up.',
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
    ref.listen<BackupQueueState>(backupQueueControllerProvider, (_, next) {
      final job = _jobById(next.jobs, _lastQueuedJobId);
      if (job != null &&
          job.status == BackupQueueJobStatus.succeeded &&
          _completionToastJobId != job.id) {
        _completionToastJobId = job.id;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          showToneToast(
            context,
            message: job.statusMessage,
            sub: job.repository.name,
            type: ToneToastType.success,
          );
        });
      }
    });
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
    final isDone =
        lastQueuedJob != null &&
        lastQueuedJob.status == BackupQueueJobStatus.succeeded &&
        currentQueueJob == null;
    final isFailureOnly =
        !isDone &&
        activeCount == 0 &&
        queuedCount == 0 &&
        latestFailedJob != null;

    final queueButton = jobs.isEmpty
        ? null
        : Stack(
            clipBehavior: Clip.none,
            children: [
              ToneIconButton(
                icon: 'list-ordered',
                tooltip: 'Backup queue',
                onPressed: _openQueuePanel,
              ),
              if (attentionCount > 0)
                Positioned(
                  right: -4,
                  top: -4,
                  child: ToneBadge('$attentionCount'),
                ),
            ],
          );

    final operationError = _operationError;
    final failureMessage =
        _operationErrorMessage ??
        (operationError == null
            ? null
            : uiErrorMessage(operationError, fallback: 'Try again.'));
    final failedJob = latestFailedJob;

    final wide = MediaQuery.sizeOf(context).width >= 760;
    final mainChildren = <Widget>[
      if (isDone) ...[
        ToneEmptyState(
          subject: ToneIllustrationSubject.done,
          title: 'Backup completed',
          body: [
            lastQueuedJob.repository.name,
            if (_finishedLabel(lastQueuedJob.finishedAt).isNotEmpty)
              _finishedLabel(lastQueuedJob.finishedAt),
            if (lastQueuedJob.progress.totalFiles > 0)
              '${lastQueuedJob.progress.totalFiles} files',
          ].join(' · '),
        ),
      ] else if (isFailureOnly && failedJob != null) ...[
        ToneEmptyState(
          subject: ToneIllustrationSubject.error,
          title: 'Backup failed',
          body: 'Open the queue for details.',
          actionLabel: 'Retry backup',
          actionIcon: 'refresh-cw',
          onAction: _retryingJobId != null ? null : () => _retryJob(failedJob),
          secondaryLabel: 'Details',
          onSecondary: _openQueuePanel,
        ),
      ] else ...[
        _buildTargetRow(isLoading, repository),
        if (jobs.isNotEmpty) ...[
          const SizedBox(height: 16),
          _buildQueueStatus(
            activeCount: activeCount,
            queuedCount: queuedCount,
            currentJob: currentQueueJob,
            latestFailedJob: latestFailedJob,
            lastQueuedJob: lastQueuedJob,
            retrying: _retryingJobId != null,
            onOpenQueue: _openQueuePanel,
            onRetry: failedJob == null ? null : () => _retryJob(failedJob),
          ),
        ],
        if (hasOperationFailure) ...[
          const SizedBox(height: 16),
          ToneBanner(
            role: ToneRole.rose,
            icon: 'circle-alert',
            title: _operationErrorTitle,
            body: failureMessage,
            actionLabel: _retryLabel,
            onAction: isLoading ? null : _retryAction,
          ),
        ] else if (_repositoryResolved && _resolvedRepository == null) ...[
          const SizedBox(height: 16),
          ToneBanner(
            role: ToneRole.amber,
            icon: 'triangle-alert',
            title: 'Choose a backup first',
            body: 'Choose where this backup should go. Syncter writes to the backup named above, never silently to the last-used one.',
            actionLabel: 'Choose a backup',
            onAction: _changeRepository,
          ),
        ],
        const SizedBox(height: 24),
        _buildSourcesSection(isLoading),
        const SizedBox(height: 24),
        // Tags, patterns and restic switches are for people who ask for
        // them; most backups only need folders.
        _buildAdvancedSection(
          isLoading,
          showTags: !wide,
          showIncludePatterns: !wide,
        ),
        const SizedBox(height: 32),
        _buildReviewSection(isLoading, repository),
      ],
    ];

    final body = wide
        ? Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: mainChildren,
                ),
              ),
              const SizedBox(width: 40),
              SizedBox(
                width: 400,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildTagsSection(isLoading),
                    const SizedBox(height: 32),
                    _buildIncludePatternEditor(isLoading),
                    const SizedBox(height: 32),
                    const BackupQueuePanel(compact: true),
                  ],
                ),
              ),
            ],
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: mainChildren,
          );

    return QuietPage(
      maxWidth: wide ? 1160 : 720,
      child: Form(
        key: _formKey,
        autovalidateMode: AutovalidateMode.onUserInteraction,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TonePushedHeader(
              title: 'Back up',
              subtitle: repository == null
                  ? 'Choose a backup first'
                  : 'One-time backup to ${repository.name}',
              onBack: () => Navigator.of(context).maybePop(),
              trailing: queueButton,
            ),
            const SizedBox(height: 24),
            body,
            const SizedBox(height: 48),
          ],
        ),
      ),
    );
  }
}

class _QuietList extends StatelessWidget {
  const _QuietList({
    required this.values,
    required this.emptyLabel,
    this.onRemove,
    this.showPathSubtitle = false,
  });

  final List<String> values;
  final String emptyLabel;
  final ValueChanged<String>? onRemove;
  final bool showPathSubtitle;

  @override
  Widget build(BuildContext context) {
    if (values.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: ToneNote(emptyLabel),
      );
    }
    return ToneGroupCard(
      children: values
          .map(
            (value) => ToneListRow(
              title: showPathSubtitle ? friendlyFolderName(value) : value,
              subtitle: showPathSubtitle ? value : null,
              minHeight: 56,
              showChevron: false,
              trailing: onRemove == null
                  ? null
                  : ToneLink(label: 'Remove', onTap: () => onRemove!(value)),
            ),
          )
          .toList(),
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
    final mono = context.mono;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ToneFieldLabel(label),
        const SizedBox(height: 8),
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: TextFormField(
                controller: controller,
                enabled: enabled,
                validator: validator,
                textInputAction: TextInputAction.done,
                onFieldSubmitted: (_) => onAdd(),
                style: TextStyle(
                  fontFamily: 'Inter',
                  fontSize: 15,
                  height: 20 / 15,
                  color: mono.ink,
                ),
                decoration: toneInputDecoration(context, hintText: hintText),
              ),
            ),
            const SizedBox(width: 8),
            ToneLink(label: 'Add', onTap: enabled ? onAdd : null),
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
    return ToneGroupCard(
      children: [
        for (final repository in repositories)
          ToneListRow(
            title: repository.name,
            subtitle:
                '${_backupKind(repository)} · ${_repositoryLocationLabel(repository)}',
            trailing: repository.id == selectedId
                ? Text(
                    'Selected',
                    style: context.toneBody.copyWith(fontSize: 13),
                  )
                : null,
            showChevron: repository.id != selectedId,
            onTap: () => Navigator.of(context).pop(repository),
          ),
      ],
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
