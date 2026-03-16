import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/ffi/repository.dart';
import '../../dashboard/application/dashboard_controller.dart';
import '../../dashboard/data/repository_config_service.dart';
import '../application/backup_controller.dart';

String _formatDurationShort(int seconds) {
  if (seconds <= 0) return '0s';
  final duration = Duration(seconds: seconds);
  final hours = duration.inHours;
  final minutes = duration.inMinutes.remainder(60);
  final secs = duration.inSeconds.remainder(60);
  if (hours > 0) return '${hours}h ${minutes}m';
  if (minutes > 0) return '${minutes}m ${secs}s';
  return '${secs}s';
}

String _formatBytes(int bytes) {
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var value = bytes.toDouble();
  var unitIndex = 0;
  while (value >= 1024 && unitIndex < units.length - 1) {
    value /= 1024;
    unitIndex++;
  }
  final decimals = value >= 100 || unitIndex == 0 ? 0 : 1;
  return '${value.toStringAsFixed(decimals)} ${units[unitIndex]}';
}

class BackupScreen extends ConsumerStatefulWidget {
  const BackupScreen({super.key});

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
  final List<String> _includePatterns = [];
  final List<String> _excludePatterns = [];
  final List<String> _excludePaths = [];
  final List<String> _excludeIfPresent = [];
  final List<String> _selectedTags = [];
  final Set<String> _availableTags = <String>{};
  final Set<String> _openInfoPanels = <String>{};

  bool _obscurePassword = true;
  bool _skipIfUnchanged = true;
  bool _dryRun = false;
  bool _oneFileSystem = false;
  bool _caseInsensitiveMatch = false;
  bool _loadingTags = false;
  bool _showSourceRequirement = false;

  static final RegExp _sizeValuePattern = RegExp(
    r'^\d+(?:\.\d+)?\s*(?:[kKmMgGtTpP]i?[bB]?|[bB])?$',
  );

  @override
  void initState() {
    super.initState();
    _prefillPassword();
  }

  Future<void> _prefillPassword() async {
    final repos = await ref
        .read(repositoryConfigServiceProvider)
        .getRepositories();
    if (mounted && repos.isNotEmpty && _passwordController.text.isEmpty) {
      setState(() => _passwordController.text = repos.first.password);
      await _loadTagSuggestions(repos.first.password);
    }
  }

  @override
  void dispose() {
    _passwordController.dispose();
    _includePatternController.dispose();
    _excludePatternController.dispose();
    _excludeIfPresentController.dispose();
    _excludeLargerThanController.dispose();
    _tagController.dispose();
    super.dispose();
  }

  Future<void> _addSource() async {
    final dir = await FilePicker.platform.getDirectoryPath(
      dialogTitle: 'Select folder to include in the backup',
    );
    if (dir != null && mounted) {
      setState(() => _showSourceRequirement = false);
      _addUniqueValue(_sources, dir);
    }
  }

  Future<void> _addExcludeFolder() async {
    final dir = await FilePicker.platform.getDirectoryPath(
      dialogTitle: 'Select folder to exclude from the backup',
    );
    if (dir != null && mounted) {
      _addUniqueValue(_excludePaths, dir);
    }
  }

  Future<void> _addExcludeFiles() async {
    final result = await FilePicker.platform.pickFiles(
      allowMultiple: true,
      dialogTitle: 'Select files to exclude from the backup',
    );
    if (result == null || !mounted) return;
    for (final file in result.paths.whereType<String>()) {
      _addUniqueValue(_excludePaths, file, callSetState: false);
    }
    setState(() {});
  }

  Future<void> _loadTagSuggestions(String password) async {
    final effectivePassword = password.trim();
    if (effectivePassword.isEmpty || _loadingTags) return;

    setState(() => _loadingTags = true);
    try {
      final repos = await ref
          .read(repositoryConfigServiceProvider)
          .getRepositories();
      if (repos.isEmpty) return;

      final repoConfig = repos.first;
      final effectiveRemote = repoConfig.remoteName.isNotEmpty
          ? repoConfig.remoteName
          : (repoConfig.type == 'local' ? '' : repoConfig.type);
      final repo = ref.read(ffiRepositoryProvider);
      await repo.connect(effectiveRemote, repoConfig.path);

      final snapshotIds = await repo.listSnapshots();
      final foundTags = <String>{};
      for (final snapshotId in snapshotIds) {
        try {
          final snapshot = await repo.getSnapshot(
            snapshotId,
            effectivePassword,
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
    _sourceFieldKey.currentState?.didChange(_sources.length);
  }

  void _removeValue(List<String> items, String value) {
    setState(() => items.remove(value));
    _sourceFieldKey.currentState?.didChange(_sources.length);
  }

  void _toggleInfoPanel(String key) {
    setState(() {
      if (_openInfoPanels.contains(key)) {
        _openInfoPanels.remove(key);
      } else {
        _openInfoPanels.add(key);
      }
    });
  }

  bool _isInfoPanelOpen(String key) => _openInfoPanels.contains(key);

  String? _validateSourceSelection() {
    return _sources.isEmpty ? 'Add at least one source folder.' : null;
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
    final isValid = _formKey.currentState!.validate();
    final sourceError = _validateSourceSelection();
    setState(() => _showSourceRequirement = sourceError != null);
    if (!isValid || sourceError != null) {
      _sourceFieldKey.currentState?.validate();
      return;
    }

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
      excludeLargerThan: _excludeLargerThanController.text,
    );

    await ref.read(backupControllerProvider.notifier).performBackup(request);

    if (!mounted) return;
    final current = ref.read(backupControllerProvider);
    if (current.hasError) {
      if (_isNotInitializedError(current.error)) {
        // Repo was never initialized — don't ask for password, show setup hint.
        // The error card already shows the message; nothing extra needed.
        return;
      }
      if (_isPasswordError(current.error)) {
        // Reset so the error card never flashes, then show retry dialog.
        ref.read(backupControllerProvider.notifier).reset();
        await _showPasswordRetryDialog();
      }
    }
  }

  bool _isNotInitializedError(Object? error) {
    return error is FfiException && error.isRepositoryMissing;
  }

  bool _isPasswordError(Object? error) {
    return error is FfiException && error.isWrongPassword;
  }

  Future<void> _showPasswordRetryDialog() async {
    final ctrl = TextEditingController();
    bool obscure = true;

    final newPwd = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (dCtx) => StatefulBuilder(
        builder: (dCtx, setSt) {
          final cs = Theme.of(dCtx).colorScheme;
          return AlertDialog(
            icon: Icon(Icons.lock_reset_rounded, size: 32, color: cs.error),
            title: const Text('Wrong Password'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'The password you entered is incorrect. '
                  'Please enter the correct repository password and try again.',
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: ctrl,
                  obscureText: obscure,
                  autofocus: true,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (v) {
                    if (v.trim().isNotEmpty) Navigator.pop(dCtx, v.trim());
                  },
                  decoration: InputDecoration(
                    labelText: 'Repository Password',
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    prefixIcon: const Icon(Icons.lock_outline),
                    suffixIcon: IconButton(
                      icon: Icon(
                        obscure
                            ? Icons.visibility_off_outlined
                            : Icons.visibility_outlined,
                      ),
                      onPressed: () => setSt(() => obscure = !obscure),
                    ),
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dCtx),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () {
                  final v = ctrl.text.trim();
                  if (v.isNotEmpty) Navigator.pop(dCtx, v);
                },
                child: const Text('Retry'),
              ),
            ],
          );
        },
      ),
    );

    ctrl.dispose();

    if (newPwd != null && mounted) {
      _passwordController.text = newPwd;
      await _submit(); // re-run with the new password; will re-show dialog if still wrong
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(backupControllerProvider);
    final cs = Theme.of(context).colorScheme;
    final theme = Theme.of(context);

    // Navigate away on success
    ref.listen<AsyncValue<BackupState>>(backupControllerProvider, (_, next) {
      if (next.value?.step == BackupStep.done) {
        // Invalidate dashboard so snapshot list refreshes when we pop back.
        ref.invalidate(dashboardControllerProvider);
        final result = next.value?.resultData ?? const <String, dynamic>{};
        final id = next.value?.snapshotId ?? '';
        final skipped = result['snapshot_skipped'] == true;
        final dryRun = result['dry_run'] == true;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: Colors.green.shade700,
            content: Row(
              children: [
                const Icon(Icons.check_circle, color: Colors.white, size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    dryRun
                        ? 'Dry run finished successfully. No snapshot was written.'
                        : skipped
                        ? 'Backup finished. No changes were detected, so no new snapshot was created.'
                        : id.isNotEmpty
                        ? 'Backup complete — snapshot ${id.substring(0, 8)}…'
                        : 'Backup completed successfully',
                  ),
                ),
              ],
            ),
          ),
        );
        Navigator.of(context).pop();
      }
    });

    final isLoading =
        state.isLoading ||
        (state.value?.step == BackupStep.connecting ||
            state.value?.step == BackupStep.archiving);
    final backupStep = state.value?.step ?? BackupStep.idle;
    final backupProgress = state.value?.progress ?? const BackupProgress();
    final error = state.error;

    return Scaffold(
      appBar: AppBar(title: const Text('New Backup')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Form(
          key: _formKey,
          autovalidateMode: AutovalidateMode.onUserInteraction,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // ── Header ────────────────────────────────────────────────────
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      cs.primary.withValues(alpha: 0.1),
                      cs.tertiary.withValues(alpha: 0.05),
                    ],
                  ),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Row(
                  children: [
                    Icon(Icons.backup_rounded, size: 36, color: cs.primary),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Create Backup',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Build a backup set with multiple sources, filters, and tags.',
                            style: TextStyle(
                              color: cs.onSurface.withValues(alpha: 0.6),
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

              // ── Progress indicator ────────────────────────────────────────
              if (isLoading) ...[
                _BackupProgressCard(step: backupStep, progress: backupProgress),
                const SizedBox(height: 20),
              ],

              // ── Error card ────────────────────────────────────────────────
              if (error != null) ...[
                _ErrorCard(error: error),
                const SizedBox(height: 20),
              ],

              _SectionCard(
                title: 'Included Paths',
                subtitle:
                    'Pick one or more folders to back up. Each path becomes a backup root.',
                titleAction: _InfoIconButton(
                  isOpen: _isInfoPanelOpen('sources'),
                  onPressed: () => _toggleInfoPanel('sources'),
                ),
                action: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    FilledButton.tonalIcon(
                      onPressed: isLoading ? null : _addSource,
                      icon: const Icon(Icons.add_rounded),
                      label: const Text('Add folder'),
                    ),
                  ],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    FormField<int>(
                      key: _sourceFieldKey,
                      initialValue: _sources.length,
                      validator: (_) => _validateSourceSelection(),
                      builder: (field) {
                        final hasSourceError = field.hasError;
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (hasSourceError && !_showSourceRequirement)
                              const SizedBox.shrink(),
                          ],
                        );
                      },
                    ),
                    if (_isInfoPanelOpen('sources')) ...[
                      const _InlineInfoNote(
                        icon: Icons.layers_outlined,
                        title: 'Backup roots',
                        message:
                            'Add multiple folders when one snapshot should cover separate locations. Each selected path is backed up as its own root.',
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (_showSourceRequirement) ...[
                      _InlineInfoNote(
                        icon: Icons.error_outline_rounded,
                        title: 'Source required',
                        message: _validateSourceSelection()!,
                        tone: _InlineInfoTone.warning,
                      ),
                      const SizedBox(height: 12),
                    ],
                    _ChipList(
                      values: _sources,
                      emptyLabel: 'No source paths added yet.',
                      onDeleted: isLoading
                          ? null
                          : (value) => _removeValue(_sources, value),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              _SectionCard(
                title: 'Tags',
                subtitle:
                    'Select existing tags or create new ones for this backup.',
                titleAction: _InfoIconButton(
                  isOpen: _isInfoPanelOpen('tags'),
                  onPressed: () => _toggleInfoPanel('tags'),
                ),
                action: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _loadingTags
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : IconButton(
                            onPressed: isLoading
                                ? null
                                : () => _loadTagSuggestions(
                                    _passwordController.text,
                                  ),
                            tooltip: 'Reload tag suggestions',
                            icon: const Icon(Icons.refresh_rounded),
                          ),
                  ],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_isInfoPanelOpen('tags')) ...[
                      const _InlineInfoNote(
                        icon: Icons.sell_outlined,
                        title: 'Tagging',
                        message:
                            'Tags make it easier to filter snapshots later. You can reuse existing tags or create new ones directly here.',
                      ),
                      const SizedBox(height: 12),
                    ],
                    Row(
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
                              labelText: 'Tag',
                              hintText:
                                  'Select an existing tag or type a new one',
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                              suffixIcon: PopupMenuButton<String>(
                                tooltip: 'Choose existing tag',
                                enabled:
                                    !isLoading && _availableTags.isNotEmpty,
                                onSelected: _tryAddTagValue,
                                itemBuilder: (context) {
                                  final sortedTags = _availableTags.toList()
                                    ..sort(
                                      (a, b) => a.toLowerCase().compareTo(
                                        b.toLowerCase(),
                                      ),
                                    );
                                  return sortedTags
                                      .map(
                                        (tag) => PopupMenuItem<String>(
                                          value: tag,
                                          child: Text(tag),
                                        ),
                                      )
                                      .toList();
                                },
                                icon: const Icon(Icons.arrow_drop_down_rounded),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        FilledButton.tonal(
                          onPressed: isLoading ? null : _tryAddTagValue,
                          child: const Text('Add'),
                        ),
                      ],
                    ),
                    if (_selectedTags.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      _ChipList(
                        values: _selectedTags,
                        emptyLabel: 'No tags selected.',
                        onDeleted: isLoading
                            ? null
                            : (value) => _removeValue(_selectedTags, value),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 16),

              _SectionCard(
                title: 'Matching Rules',
                subtitle:
                    'Use restic-style patterns to narrow or exclude paths inside the selected sources.',
                titleAction: _InfoIconButton(
                  isOpen: _isInfoPanelOpen('matching'),
                  onPressed: () => _toggleInfoPanel('matching'),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_isInfoPanelOpen('matching')) ...[
                      const _InlineInfoNote(
                        icon: Icons.rule_folder_outlined,
                        title: 'Pattern behavior',
                        message:
                            'Include rules keep matching paths and the folders needed to reach them. Exclude rules remove matches and their descendants. Use ** for recursive matches.',
                      ),
                      const SizedBox(height: 16),
                    ],
                    _PatternEditor(
                      controller: _includePatternController,
                      label: 'Include patterns',
                      hintText: '/home/user/projects/** or !**/*.tmp',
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
                      onDelete: (value) =>
                          _removeValue(_includePatterns, value),
                    ),
                    const SizedBox(height: 16),
                    _PatternEditor(
                      controller: _excludePatternController,
                      label: 'Exclude patterns',
                      hintText: '**/*.log or /home/user/cache/**',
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
                      onDelete: (value) =>
                          _removeValue(_excludePatterns, value),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Excluded explicit paths',
                            style: theme.textTheme.titleSmall,
                          ),
                        ),
                        TextButton.icon(
                          onPressed: isLoading ? null : _addExcludeFolder,
                          icon: const Icon(Icons.folder_off_rounded),
                          label: const Text('Folder'),
                        ),
                        TextButton.icon(
                          onPressed: isLoading ? null : _addExcludeFiles,
                          icon: const Icon(Icons.note_add_rounded),
                          label: const Text('Files'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    _ChipList(
                      values: _excludePaths,
                      emptyLabel: 'No explicit exclusions added.',
                      onDeleted: isLoading
                          ? null
                          : (value) => _removeValue(_excludePaths, value),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              _SectionCard(
                title: 'Advanced Options',
                subtitle:
                    'Fine-tune snapshot creation, filesystem boundaries, and exclusion markers.',
                child: Column(
                  children: [
                    _OptionSwitchTile(
                      title: 'Skip snapshot if unchanged',
                      subtitle:
                          'Avoid creating a new snapshot when the latest matching snapshot has the same tree.',
                      info:
                          'This compares the current backup against the latest matching snapshot and avoids writing a duplicate snapshot when nothing changed.',
                      infoVisible: _isInfoPanelOpen('skipIfUnchanged'),
                      value: _skipIfUnchanged,
                      enabled: !isLoading,
                      onToggleInfo: () => _toggleInfoPanel('skipIfUnchanged'),
                      onChanged: (value) =>
                          setState(() => _skipIfUnchanged = value),
                    ),
                    _OptionSwitchTile(
                      title: 'Dry run',
                      subtitle:
                          'Test the backup configuration without writing a snapshot to the repository.',
                      info:
                          'Dry runs still scan files and validate your filters, but the repository stays in no-write mode so no snapshot is created.',
                      infoVisible: _isInfoPanelOpen('dryRun'),
                      value: _dryRun,
                      enabled: !isLoading,
                      onToggleInfo: () => _toggleInfoPanel('dryRun'),
                      onChanged: (value) => setState(() => _dryRun = value),
                    ),
                    _OptionSwitchTile(
                      title: 'Stay on one filesystem',
                      subtitle:
                          'Do not cross mount points when traversing the selected source paths.',
                      info:
                          'Use this when a source folder contains mounted drives or bind mounts that should not be included in the backup.',
                      infoVisible: _isInfoPanelOpen('oneFileSystem'),
                      value: _oneFileSystem,
                      enabled: !isLoading,
                      onToggleInfo: () => _toggleInfoPanel('oneFileSystem'),
                      onChanged: (value) =>
                          setState(() => _oneFileSystem = value),
                    ),
                    _OptionSwitchTile(
                      title: 'Case-insensitive pattern matching',
                      subtitle:
                          'Apply include and exclude patterns without considering filename casing.',
                      info:
                          'This only affects pattern-based matching. Explicitly selected include and exclude paths remain exact.',
                      infoVisible: _isInfoPanelOpen('caseInsensitive'),
                      value: _caseInsensitiveMatch,
                      enabled: !isLoading,
                      onToggleInfo: () => _toggleInfoPanel('caseInsensitive'),
                      onChanged: (value) =>
                          setState(() => _caseInsensitiveMatch = value),
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _excludeLargerThanController,
                      enabled: !isLoading,
                      validator: _validateExcludeLargerThan,
                      decoration: InputDecoration(
                        labelText: 'Exclude files larger than',
                        hintText: '10M, 500K, 2G',
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        suffixIcon: _InfoIconButton(
                          isOpen: _isInfoPanelOpen('sizeFilter'),
                          onPressed: () => _toggleInfoPanel('sizeFilter'),
                        ),
                      ),
                    ),
                    if (_isInfoPanelOpen('sizeFilter')) ...[
                      const SizedBox(height: 10),
                      const _InlineInfoNote(
                        icon: Icons.straighten_rounded,
                        title: 'Size filter',
                        message:
                            'Use restic byte suffixes like K, M, or G. Files larger than this threshold are skipped during backup.',
                        compact: true,
                      ),
                    ],
                    const SizedBox(height: 16),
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
                      infoVisible: _isInfoPanelOpen('markerFiles'),
                      infoMessage:
                          'Marker files let you skip whole directories when a specific file exists inside them. Examples include CACHEDIR.TAG for cache folders or a custom file like .backup-ignore for generated data.',
                      infoTitle: 'Marker files',
                      onToggleInfo: () => _toggleInfoPanel('markerFiles'),
                      onAdd: () => _tryAddControllerValue(
                        _excludeIfPresent,
                        _excludeIfPresentController,
                        _validateMarkerFileValue,
                      ),
                      onDelete: (value) =>
                          _removeValue(_excludeIfPresent, value),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              // ── Password field ────────────────────────────────────────────
              TextFormField(
                controller: _passwordController,
                obscureText: _obscurePassword,
                enabled: !isLoading,
                validator: (value) =>
                    _validateRequiredValue(value, 'Repository password'),
                onChanged: (value) {
                  if (_availableTags.isEmpty && value.trim().isNotEmpty) {
                    _loadTagSuggestions(value);
                  }
                },
                decoration: InputDecoration(
                  labelText: 'Repository Password',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  prefixIcon: const Icon(Icons.lock_outline),
                  suffixIcon: IconButton(
                    icon: Icon(
                      _obscurePassword
                          ? Icons.visibility_off_outlined
                          : Icons.visibility_outlined,
                    ),
                    onPressed: () =>
                        setState(() => _obscurePassword = !_obscurePassword),
                  ),
                ),
              ),
              const SizedBox(height: 32),

              // ── Submit button ─────────────────────────────────────────────
              FilledButton.icon(
                onPressed: isLoading ? null : _submit,
                icon: isLoading
                    ? const SizedBox(
                        height: 18,
                        width: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.cloud_upload_rounded),
                label: Text(
                  _buttonLabel(backupStep, isLoading, backupProgress),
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
    );
  }

  String _buttonLabel(BackupStep step, bool loading, BackupProgress progress) {
    if (!loading) return 'Start Backup';
    switch (step) {
      case BackupStep.connecting:
        return 'Opening repository…';
      case BackupStep.archiving:
        final percent = (progress.percentDone * 100).round();
        return percent > 0 ? 'Backing up… $percent%' : 'Backing up…';
      default:
        return 'Working…';
    }
  }
}

class _SectionCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final Widget child;
  final Widget? titleAction;
  final Widget? action;

  const _SectionCard({
    required this.title,
    required this.subtitle,
    required this.child,
    this.titleAction,
    this.action,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final theme = Theme.of(context);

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
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            title,
                            style: theme.textTheme.titleMedium,
                          ),
                        ),
                        if (titleAction != null) ...[
                          const SizedBox(width: 6),
                          titleAction!,
                        ],
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      style: TextStyle(
                        color: cs.onSurface.withValues(alpha: 0.65),
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              if (action != null) ...[const SizedBox(width: 12), action!],
            ],
          ),
          const SizedBox(height: 14),
          child,
        ],
      ),
    );
  }
}

class _ChipList extends StatelessWidget {
  final List<String> values;
  final String emptyLabel;
  final ValueChanged<String>? onDeleted;

  const _ChipList({
    required this.values,
    required this.emptyLabel,
    required this.onDeleted,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    if (values.isEmpty) {
      return Text(
        emptyLabel,
        style: TextStyle(color: cs.onSurface.withValues(alpha: 0.6)),
      );
    }

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: values.map((value) {
        return InputChip(
          label: SizedBox(
            width: 260,
            child: Text(value, overflow: TextOverflow.ellipsis),
          ),
          onDeleted: onDeleted == null ? null : () => onDeleted!(value),
        );
      }).toList(),
    );
  }
}

class _PatternEditor extends StatelessWidget {
  final TextEditingController controller;
  final String label;
  final String hintText;
  final List<String> values;
  final bool enabled;
  final String? Function(String? value)? validator;
  final bool infoVisible;
  final String? infoTitle;
  final String? infoMessage;
  final VoidCallback? onToggleInfo;
  final VoidCallback onAdd;
  final ValueChanged<String> onDelete;

  const _PatternEditor({
    required this.controller,
    required this.label,
    required this.hintText,
    required this.values,
    required this.enabled,
    this.validator,
    this.infoVisible = false,
    this.infoTitle,
    this.infoMessage,
    this.onToggleInfo,
    required this.onAdd,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(label, style: Theme.of(context).textTheme.titleSmall),
            ),
            if (onToggleInfo != null)
              _InfoIconButton(isOpen: infoVisible, onPressed: onToggleInfo!),
          ],
        ),
        if (infoVisible && infoMessage != null) ...[
          const SizedBox(height: 8),
          _InlineInfoNote(
            icon: Icons.info_outline_rounded,
            title: infoTitle ?? 'About this field',
            message: infoMessage!,
            compact: true,
          ),
        ],
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextFormField(
                controller: controller,
                enabled: enabled,
                validator: validator,
                textInputAction: TextInputAction.done,
                onFieldSubmitted: (_) => onAdd(),
                decoration: InputDecoration(
                  hintText: hintText,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            FilledButton.tonal(
              onPressed: enabled ? onAdd : null,
              child: const Text('Add'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        _ChipList(
          values: values,
          emptyLabel: 'No values added.',
          onDeleted: enabled ? onDelete : null,
        ),
      ],
    );
  }
}

class _OptionSwitchTile extends StatelessWidget {
  final String title;
  final String subtitle;
  final String info;
  final bool infoVisible;
  final bool value;
  final bool enabled;
  final VoidCallback onToggleInfo;
  final ValueChanged<bool> onChanged;

  const _OptionSwitchTile({
    required this.title,
    required this.subtitle,
    required this.info,
    required this.infoVisible,
    required this.value,
    required this.enabled,
    required this.onToggleInfo,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          value: value,
          onChanged: enabled ? onChanged : null,
          title: Row(
            children: [
              Expanded(child: Text(title)),
              _InfoIconButton(isOpen: infoVisible, onPressed: onToggleInfo),
            ],
          ),
          subtitle: Text(subtitle),
        ),
        if (infoVisible)
          Padding(
            padding: const EdgeInsets.only(left: 12, right: 12, bottom: 8),
            child: _InlineInfoNote(
              icon: Icons.info_outline_rounded,
              title: 'What this does',
              message: info,
              compact: true,
            ),
          ),
      ],
    );
  }
}

class _InfoIconButton extends StatelessWidget {
  final bool isOpen;
  final VoidCallback onPressed;

  const _InfoIconButton({required this.isOpen, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return IconButton(
      onPressed: onPressed,
      tooltip: isOpen ? 'Hide info' : 'Show info',
      visualDensity: VisualDensity.compact,
      style: IconButton.styleFrom(
        backgroundColor: isOpen
            ? cs.secondaryContainer
            : cs.surfaceContainerHighest,
        foregroundColor: isOpen ? cs.onSecondaryContainer : cs.primary,
      ),
      icon: Icon(
        isOpen ? Icons.info_rounded : Icons.info_outline_rounded,
        size: 18,
      ),
    );
  }
}

enum _InlineInfoTone { neutral, warning }

class _InlineInfoNote extends StatelessWidget {
  final IconData icon;
  final String title;
  final String message;
  final _InlineInfoTone tone;
  final bool compact;

  const _InlineInfoNote({
    required this.icon,
    required this.title,
    required this.message,
    this.tone = _InlineInfoTone.neutral,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final background = tone == _InlineInfoTone.warning
        ? cs.errorContainer.withValues(alpha: 0.65)
        : cs.secondaryContainer.withValues(alpha: compact ? 0.5 : 0.7);
    final borderColor = tone == _InlineInfoTone.warning
        ? cs.error.withValues(alpha: 0.35)
        : cs.secondary.withValues(alpha: 0.25);
    final foreground = tone == _InlineInfoTone.warning
        ? cs.onErrorContainer
        : cs.onSecondaryContainer;

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 12 : 14,
        vertical: compact ? 10 : 12,
      ),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(compact ? 12 : 14),
        border: Border.all(color: borderColor),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: compact ? 28 : 32,
            height: compact ? 28 : 32,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.4),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, size: compact ? 16 : 18, color: foreground),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: foreground,
                    fontWeight: FontWeight.w700,
                    fontSize: compact ? 12 : 13,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  message,
                  style: TextStyle(
                    color: foreground.withValues(alpha: 0.88),
                    fontSize: compact ? 11.5 : 12.5,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ── Backup progress widget ───────────────────────────────────────────────────

class _BackupProgressCard extends StatelessWidget {
  final BackupStep step;
  final BackupProgress progress;

  const _BackupProgressCard({required this.step, required this.progress});

  @override
  Widget build(BuildContext context) {
    const steps = [
      BackupStep.connecting,
      BackupStep.archiving,
      BackupStep.done,
    ];
    const labels = ['Open repository', 'Archive files', 'Done'];
    final cs = Theme.of(context).colorScheme;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cs.primaryContainer.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cs.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            step == BackupStep.connecting
                ? 'Preparing backup'
                : 'Backup in progress',
            style: TextStyle(
              color: cs.onSurface,
              fontSize: 14,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: List.generate(steps.length * 2 - 1, (i) {
              if (i.isOdd) {
                return Expanded(
                  child: Container(
                    height: 2,
                    color: step.index > (i ~/ 2) + 1
                        ? cs.primary
                        : cs.outlineVariant,
                  ),
                );
              }
              final idx = i ~/ 2;
              final active = step == steps[idx];
              final done = step.index > steps[idx].index;
              return Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: done
                      ? cs.primary
                      : active
                      ? cs.primaryContainer
                      : cs.surfaceContainerHighest,
                  border: Border.all(
                    color: done || active ? cs.primary : cs.outlineVariant,
                    width: 2,
                  ),
                ),
                child: done
                    ? Icon(Icons.check, size: 14, color: cs.onPrimary)
                    : active
                    ? const Padding(
                        padding: EdgeInsets.all(5),
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : null,
              );
            }),
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: List.generate(labels.length, (i) {
              final active = step == steps[i];
              return Text(
                labels[i],
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: active ? FontWeight.bold : FontWeight.normal,
                  color: active
                      ? cs.primary
                      : cs.onSurface.withValues(alpha: 0.5),
                ),
              );
            }),
          ),
          if (step == BackupStep.archiving) ...[
            const SizedBox(height: 16),
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: LinearProgressIndicator(
                minHeight: 10,
                value: progress.totalBytes > 0 || progress.totalFiles > 0
                    ? progress.percentDone
                    : null,
                backgroundColor: cs.surfaceContainerHighest,
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Text(
                  '${(progress.percentDone * 100).toStringAsFixed(1)}%',
                  style: TextStyle(
                    color: cs.primary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const Spacer(),
                if (progress.phase.isNotEmpty)
                  Text(
                    progress.phase,
                    style: TextStyle(
                      color: cs.onSurface.withValues(alpha: 0.65),
                      fontSize: 12,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                _ProgressMetric(
                  label: 'Elapsed',
                  value: _formatDurationShort(progress.secondsElapsed),
                ),
                _ProgressMetric(
                  label: 'Remaining',
                  value: progress.secondsRemaining > 0
                      ? _formatDurationShort(progress.secondsRemaining)
                      : 'Estimating…',
                ),
                _ProgressMetric(
                  label: 'Transferred',
                  value:
                      '${_formatBytes(progress.bytesDone)} / ${_formatBytes(progress.totalBytes)}',
                ),
                _ProgressMetric(
                  label: 'Files',
                  value: '${progress.filesDone} / ${progress.totalFiles}',
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _ProgressMetric extends StatelessWidget {
  final String label;
  final String value;

  const _ProgressMetric({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      constraints: const BoxConstraints(minWidth: 132),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: cs.surface.withValues(alpha: 0.75),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cs.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              color: cs.onSurface.withValues(alpha: 0.6),
              fontSize: 11,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: TextStyle(color: cs.onSurface, fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
  }
}

// ── Error card widget ─────────────────────────────────────────────────────────

class _ErrorCard extends StatelessWidget {
  final Object error;
  const _ErrorCard({required this.error});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isFfi = error is FfiException;
    final ffiError = isFfi ? error as FfiException : null;
    final code = ffiError?.code;
    final message = error.toString();

    // For NOT_INITIALIZED show a special actionable card.
    if (ffiError?.isRepositoryMissing == true) {
      return Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: cs.tertiaryContainer,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: cs.tertiary.withValues(alpha: 0.4)),
        ),
        child: Row(
          children: [
            Icon(
              Icons.info_outline_rounded,
              color: cs.onTertiaryContainer,
              size: 20,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                'Repository not initialized. Go to Setup → Create to '
                'create a new repository at this path first.',
                style: TextStyle(color: cs.onTertiaryContainer, fontSize: 13),
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cs.errorContainer,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cs.error.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.error_outline_rounded, color: cs.error, size: 18),
              const SizedBox(width: 8),
              Text(
                code != null
                    ? 'Error · $code'
                    : ffiError?.exitCode != null
                    ? 'Error · exit ${ffiError!.exitCode}'
                    : 'Error',
                style: TextStyle(
                  color: cs.onErrorContainer,
                  fontWeight: FontWeight.bold,
                  fontSize: 13,
                ),
              ),
              const Spacer(),
              IconButton(
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.copy_rounded, size: 15),
                tooltip: 'Copy error',
                onPressed: () =>
                    Clipboard.setData(ClipboardData(text: message)),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            message,
            style: TextStyle(
              color: cs.onErrorContainer,
              fontSize: 12,
              fontFamily: 'monospace',
            ),
          ),
        ],
      ),
    );
  }
}
