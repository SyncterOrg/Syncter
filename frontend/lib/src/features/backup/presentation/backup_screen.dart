import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/ffi/repository.dart';
import '../../../core/ffi/selected_repository_session.dart';
import '../../../core/platform/repository_capabilities.dart';
import '../../../core/platform/browser_upload_picker.dart';
import '../../../core/platform/browser_upload_registry.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/transfer_formatters.dart';
import '../../dashboard/data/repository_config_service.dart';
import '../../dashboard/domain/repository_config.dart';
import '../../settings/data/backup_defaults_service.dart';
import '../application/backup_queue_controller.dart';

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
  final Set<String> _openInfoPanels = <String>{};

  bool _obscurePassword = true;
  bool _skipIfUnchanged = true;
  bool _dryRun = false;
  bool _oneFileSystem = false;
  bool _caseInsensitiveMatch = false;
  String _compression = kBackupCompressionAuto;
  bool _loadingTags = false;
  bool _submitting = false;
  bool _showSourceRequirement = false;
  bool _showAdvanced = false;
  int _currentStep = 0;
  RepositoryConfig? _resolvedRepository;

  static final RegExp _sizeValuePattern = RegExp(
    r'^\d+(?:\.\d+)?\s*(?:[kKmMgGtTpP]i?[bB]?|[bB])?$',
  );

  BackupUiCapabilities get _backupUi => RepositoryCapabilities.backupUiFor(
    _resolvedRepository ?? widget.repository,
  );

  bool get _usesBrowserUploadMode => _backupUi.usesBrowserUploadMode;

  int get _selectedSourceCount =>
      _usesBrowserUploadMode ? _browserUploadFiles.length : _sources.length;

  int get _browserUploadTotalBytes =>
      _browserUploadFiles.fold(0, (total, file) => total + file.byteLength);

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

    final resolvedCompression = await ref
        .read(backupDefaultsServiceProvider)
        .resolveCompressionForRepository(repository);
    if (mounted) {
      setState(() => _compression = resolvedCompression);
    }

    await _loadTagSuggestions(repository.password);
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

    final dir = await FilePicker.platform.getDirectoryPath(
      dialogTitle: 'Select folder to include in the backup',
    );
    if (dir != null && mounted) {
      setState(() => _showSourceRequirement = false);
      _addUniqueValue(_sources, dir);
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
    for (final file in result.files) {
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

  List<String> _buildInclusionSummary() {
    if (_usesBrowserUploadMode) {
      return [
        '${_browserUploadFiles.length} local ${_browserUploadFiles.length == 1 ? 'file' : 'files'} selected',
        'Browser upload size: ${TransferFormatters.formatBytes(_browserUploadTotalBytes)}',
        if (_includePatterns.isEmpty)
          'Selected files are uploaded through the browser WASM bridge to the connected remote repository',
        ..._includePatterns.map((pattern) => 'Include: $pattern'),
      ];
    }

    final items = <String>[
      '${_sources.length} source ${_sources.length == 1 ? 'root' : 'roots'} selected',
    ];

    if (_includePatterns.isEmpty) {
      items.add('All paths under selected sources');
    } else {
      for (final pattern in _includePatterns) {
        items.add('Include: $pattern');
      }
    }

    return items;
  }

  List<String> _buildEffectiveExclusionSummary() {
    final items = <String>[];

    if (_excludePatterns.isNotEmpty) {
      for (final pattern in _excludePatterns) {
        items.add('Exclude: $pattern');
      }
    }
    if (_excludePaths.isNotEmpty) {
      for (final path in _excludePaths) {
        items.add('Path: $path');
      }
    }
    if (_excludeIfPresent.isNotEmpty) {
      for (final marker in _excludeIfPresent) {
        items.add('Marker: $marker');
      }
    }
    if (_oneFileSystem) {
      items.add('One filesystem');
    }

    final maxSize = _excludeLargerThanController.text.trim();
    if (maxSize.isNotEmpty) {
      items.add('Max size: $maxSize');
    }

    if (_caseInsensitiveMatch &&
        (_includePatterns.isNotEmpty || _excludePatterns.isNotEmpty)) {
      items.add('Case-insensitive patterns');
    }

    return items;
  }

  List<String> _buildSnapshotBehaviorSummary() {
    return [
      if (_usesBrowserUploadMode) 'Browser-upload backup (WASM)',
      _skipIfUnchanged ? 'Skip unchanged snapshots' : 'Always create snapshot',
      _dryRun ? 'Dry run' : 'Write snapshot',
      'Compression: ${backupCompressionLabel(_compression)}',
      ..._selectedTags.map((tag) => 'Tag: $tag'),
    ];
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
      compression: _compression,
    );

    setState(() => _submitting = true);
    var stagedBrowserUploadSessionId = '';
    var backupQueued = false;
    try {
      final repository = await _getActiveRepository();
      if (repository == null) {
        throw const FfiException(
          'No repository configured. Please select or create a repository first.',
          code: 'NO_REPO',
        );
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
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Backup queued. Job ${jobId.substring(0, jobId.length >= 8 ? 8 : jobId.length)} will run in the background.',
          ),
        ),
      );
      Navigator.of(context).pop();
    } on FfiException catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error.message)));
    } finally {
      if (!backupQueued && stagedBrowserUploadSessionId.trim().isNotEmpty) {
        releaseBrowserUploadSession(stagedBrowserUploadSessionId);
      }
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final theme = Theme.of(context);
    final appTheme = context.appTheme;
    final isLoading = _submitting;

    return Scaffold(
      appBar: AppBar(title: const Text('New Backup')),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 960),
          child: Form(
            key: _formKey,
            autovalidateMode: AutovalidateMode.onUserInteraction,
            child: Stepper(
              currentStep: _currentStep,
              onStepContinue: () {
                if (_currentStep == 2) {
                  _submit();
                  return;
                }
                if (_currentStep == 0) {
                  final error = _validateSourceSelection();
                  if (error != null) {
                    setState(() => _showSourceRequirement = true);
                    return;
                  }
                }
                setState(() => _currentStep += 1);
              },
              onStepCancel: () {
                if (_currentStep > 0) setState(() => _currentStep -= 1);
              },
              onStepTapped: (step) => setState(() => _currentStep = step),
              controlsBuilder: (context, details) {
                final isLast = _currentStep == 2;
                return Padding(
                  padding: const EdgeInsets.only(top: 20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (_currentStep == 2)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton(
                            onPressed: () =>
                                setState(() => _showAdvanced = !_showAdvanced),
                            child: Text(
                              _showAdvanced
                                  ? 'Hide advanced'
                                  : 'Show advanced options',
                            ),
                          ),
                        ),
                      const SizedBox(height: 8),
                      Wrap(
                        alignment: WrapAlignment.end,
                        spacing: 12,
                        runSpacing: 12,
                        children: [
                          if (_currentStep > 0)
                            OutlinedButton(
                              onPressed: isLoading
                                  ? null
                                  : details.onStepCancel,
                              child: const Text('Back'),
                            ),
                          FilledButton(
                            onPressed: isLoading
                                ? null
                                : details.onStepContinue,
                            child: isLoading
                                ? SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: cs.onSurface,
                                    ),
                                  )
                                : Text(isLast ? 'Add to Queue' : 'Continue'),
                          ),
                        ],
                      ),
                    ],
                  ),
                );
              },
              steps: _buildSteps(cs, theme, appTheme, isLoading),
            ),
          ),
        ),
      ),
    );
  }

  List<Step> _buildSteps(
    ColorScheme cs,
    ThemeData theme,
    AppThemeTokens appTheme,
    bool isLoading,
  ) {
    final inclusionSummary = _buildInclusionSummary();
    final effectiveExclusions = _buildEffectiveExclusionSummary();
    final snapshotBehavior = _buildSnapshotBehaviorSummary();

    final allSteps = <Step>[
      Step(
        title: const Text('Sources'),
        subtitle: Text(
          _sources.isNotEmpty
              ? '${_sources.length} source${_sources.length == 1 ? '' : 's'}'
              : 'Select paths',
          style: TextStyle(
            fontSize: 12,
            color: cs.onSurface.withValues(alpha: appTheme.mutedMedium),
          ),
        ),
        isActive: _currentStep >= 0,
        state: _currentStep > 0 ? StepState.complete : StepState.indexed,
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _SectionCard(
              title: 'Backup sources',
              subtitle: _usesBrowserUploadMode
                  ? 'Pick one or more local files. They are uploaded from this browser session and backed up to the connected remote repository.'
                  : 'Pick one or more folders to back up.',
              titleAction: _InfoIconButton(
                isOpen: _isInfoPanelOpen('sources'),
                onPressed: () => _toggleInfoPanel('sources'),
              ),
              action: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.tonalIcon(
                    onPressed: isLoading ? null : _addSource,
                    icon: Icon(
                      _usesBrowserUploadMode
                          ? Icons.upload_file_rounded
                          : Icons.add_rounded,
                    ),
                    label: Text(
                      _usesBrowserUploadMode ? 'Add files' : 'Add folder',
                    ),
                  ),
                  if (_usesBrowserUploadMode) ...[
                    FilledButton.tonalIcon(
                      onPressed: isLoading ? null : _addBrowserUploadFolder,
                      icon: const Icon(Icons.drive_folder_upload_rounded),
                      label: const Text('Add folder'),
                    ),
                  ],
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  FormField<int>(
                    key: _sourceFieldKey,
                    initialValue: _sources.length,
                    validator: (_) => _validateSourceSelection(),
                    builder: (field) => const SizedBox.shrink(),
                  ),
                  if (_isInfoPanelOpen('sources')) ...[
                    const SizedBox(height: 8),
                    _InlineInfoNote(
                      icon: _usesBrowserUploadMode
                          ? Icons.cloud_upload_rounded
                          : Icons.layers_outlined,
                      title: _usesBrowserUploadMode
                          ? 'Browser uploads'
                          : 'Backup roots',
                      message: _usesBrowserUploadMode
                          ? 'Standalone web backups use uploaded local files via the WASM bridge.'
                          : 'Add multiple folders when one snapshot should cover separate locations.',
                    ),
                  ],
                  if (_showSourceRequirement) ...[
                    const SizedBox(height: 8),
                    _InlineInfoNote(
                      icon: Icons.error_outline_rounded,
                      title: 'Source required',
                      message: _validateSourceSelection()!,
                      tone: _InlineInfoTone.warning,
                    ),
                  ],
                  const SizedBox(height: 8),
                  _ChipList(
                    values: _sources,
                    emptyLabel: _usesBrowserUploadMode
                        ? 'No local files selected yet'
                        : 'No source paths added yet',
                    onDeleted: isLoading
                        ? null
                        : (value) => _usesBrowserUploadMode
                              ? _removeBrowserUploadValue(value)
                              : _removeValue(_sources, value),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            _SectionCard(
              title: 'Tags',
              subtitle: 'Select existing tags or create new ones.',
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
                      message: 'Tags make it easier to filter snapshots later.',
                    ),
                    const SizedBox(height: 8),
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
                              enabled: !isLoading && _availableTags.isNotEmpty,
                              onSelected: _tryAddTagValue,
                              itemBuilder: (context) {
                                final sorted = _availableTags.toList()
                                  ..sort(
                                    (a, b) => a.toLowerCase().compareTo(
                                      b.toLowerCase(),
                                    ),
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
                    const SizedBox(height: 8),
                    _ChipList(
                      values: _selectedTags,
                      emptyLabel: 'No tags selected',
                      onDeleted: isLoading
                          ? null
                          : (value) => _removeValue(_selectedTags, value),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
      Step(
        title: const Text('Filters'),
        subtitle: Text(
          _excludePatterns.isEmpty &&
                  _excludePaths.isEmpty &&
                  _includePatterns.isEmpty
              ? 'None'
              : '${_includePatterns.length + _excludePatterns.length + _excludePaths.length} rule${_includePatterns.length + _excludePatterns.length + _excludePaths.length == 1 ? '' : 's'}',
          style: TextStyle(
            fontSize: 12,
            color: cs.onSurface.withValues(alpha: appTheme.mutedMedium),
          ),
        ),
        isActive: _currentStep >= 1,
        state: _currentStep > 1 ? StepState.complete : StepState.indexed,
        content: _SectionCard(
          title: 'Matching rules',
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
                const SizedBox(height: 12),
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
                onDelete: (value) => _removeValue(_includePatterns, value),
              ),
              const SizedBox(height: 12),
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
                onDelete: (value) => _removeValue(_excludePatterns, value),
              ),
              const SizedBox(height: 12),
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
              const SizedBox(height: 4),
              _ChipList(
                values: _excludePaths,
                emptyLabel: 'No explicit exclusions added',
                onDeleted: isLoading
                    ? null
                    : (value) => _removeValue(_excludePaths, value),
              ),
            ],
          ),
        ),
      ),
      Step(
        title: const Text('Review'),
        subtitle: Text(
          'Password + summary',
          style: TextStyle(
            fontSize: 12,
            color: cs.onSurface.withValues(alpha: appTheme.mutedMedium),
          ),
        ),
        isActive: _currentStep >= 2,
        state: _currentStep > 2 ? StepState.complete : StepState.indexed,
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _SectionCard(
              title: 'Summary',
              subtitle:
                  'Review the exact scope that will apply when this job runs.',
              titleAction: _InfoIconButton(
                isOpen: _isInfoPanelOpen('filterSummary'),
                onPressed: () => _toggleInfoPanel('filterSummary'),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_isInfoPanelOpen('filterSummary')) ...[
                    const _InlineInfoNote(
                      icon: Icons.preview_rounded,
                      title: 'Pre-queue verification',
                      message:
                          'This summary combines your source roots, include/exclude rules, and snapshot flags.',
                      compact: true,
                    ),
                    const SizedBox(height: 8),
                  ],
                  _SummaryGroup(
                    title: 'Included scope',
                    entries: inclusionSummary,
                  ),
                  const SizedBox(height: 10),
                  _SummaryGroup(
                    title: 'Effective exclusions',
                    entries: effectiveExclusions,
                    emptyLabel: 'No exclusions configured',
                  ),
                  const SizedBox(height: 10),
                  _SummaryGroup(
                    title: 'Snapshot behavior',
                    entries: snapshotBehavior,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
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
                labelText: 'Repository password',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                prefixIcon: const Icon(Icons.lock_outline),
                suffixIcon: IconButton(
                  tooltip: _obscurePassword ? 'Show password' : 'Hide password',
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
            if (_showAdvanced) ...[
              const SizedBox(height: 20),
              _SectionCard(
                title: 'Advanced options',
                subtitle:
                    'Fine-tune snapshot creation, filesystem boundaries, and exclusion markers.',
                child: Column(
                  children: [
                    _OptionSwitchTile(
                      title: 'Skip snapshot if unchanged',
                      subtitle:
                          'Avoid creating a new snapshot when nothing has changed.',
                      info:
                          'Compares the current backup against the latest matching snapshot.',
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
                          'Test configuration without writing a snapshot.',
                      info:
                          'Dry runs scan files and validate filters without writing to the repository.',
                      infoVisible: _isInfoPanelOpen('dryRun'),
                      value: _dryRun,
                      enabled: !isLoading,
                      onToggleInfo: () => _toggleInfoPanel('dryRun'),
                      onChanged: (value) => setState(() => _dryRun = value),
                    ),
                    _OptionSwitchTile(
                      title: 'Stay on one filesystem',
                      subtitle:
                          'Do not cross mount points when traversing source paths.',
                      info:
                          'Use when a source folder contains mounted drives that should not be included.',
                      infoVisible: _isInfoPanelOpen('oneFileSystem'),
                      value: _oneFileSystem,
                      enabled: !isLoading,
                      onToggleInfo: () => _toggleInfoPanel('oneFileSystem'),
                      onChanged: (value) =>
                          setState(() => _oneFileSystem = value),
                    ),
                    _OptionSwitchTile(
                      title: 'Case-insensitive matching',
                      subtitle:
                          'Apply patterns without considering filename casing.',
                      info:
                          'Only affects pattern-based matching, not explicit paths.',
                      infoVisible: _isInfoPanelOpen('caseInsensitive'),
                      value: _caseInsensitiveMatch,
                      enabled: !isLoading,
                      onToggleInfo: () => _toggleInfoPanel('caseInsensitive'),
                      onChanged: (value) =>
                          setState(() => _caseInsensitiveMatch = value),
                    ),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<String>(
                      initialValue: _compression,
                      decoration: InputDecoration(
                        labelText: 'Compression',
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        suffixIcon: _InfoIconButton(
                          isOpen: _isInfoPanelOpen('compression'),
                          onPressed: () => _toggleInfoPanel('compression'),
                        ),
                      ),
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
                    if (_isInfoPanelOpen('compression')) ...[
                      const SizedBox(height: 8),
                      const _InlineInfoNote(
                        icon: Icons.compress_rounded,
                        title: 'Compression mode',
                        message:
                            'Higher compression uses more CPU but saves storage space.',
                        compact: true,
                      ),
                    ],
                    const SizedBox(height: 8),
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
                      const SizedBox(height: 8),
                      const _InlineInfoNote(
                        icon: Icons.straighten_rounded,
                        title: 'Size filter',
                        message:
                            'Use restic byte suffixes. Files larger than this threshold are skipped.',
                        compact: true,
                      ),
                    ],
                    const SizedBox(height: 12),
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
                          'Marker files let you skip whole directories when a specific file exists inside them.',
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
            ],
          ],
        ),
      ),
    ];

    return allSteps;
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
    final appTheme = context.appTheme;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: cs.outlineVariant.withValues(alpha: appTheme.borderOpacity),
        ),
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
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: cs.onSurface.withValues(
                          alpha: appTheme.mutedMedium,
                        ),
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
      final appTheme = context.appTheme;
      return Text(
        emptyLabel,
        style: TextStyle(
          color: cs.onSurface.withValues(alpha: appTheme.mutedMedium),
        ),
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

class _SummaryGroup extends StatelessWidget {
  final String title;
  final List<String> entries;
  final String? emptyLabel;

  const _SummaryGroup({
    required this.title,
    required this.entries,
    this.emptyLabel,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final theme = Theme.of(context);
    final appTheme = context.appTheme;
    final hasEntries = entries.isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 8),
        if (hasEntries)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: entries
                .map(
                  (entry) => Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: cs.outlineVariant.withValues(
                          alpha: appTheme.strongBorderOpacity,
                        ),
                      ),
                    ),
                    child: Text(
                      entry,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                )
                .toList(),
          )
        else
          Text(
            emptyLabel ?? 'Nothing configured.',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: cs.onSurface.withValues(alpha: appTheme.mutedMedium),
            ),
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
        Material(
          color: Colors.transparent,
          child: SwitchListTile.adaptive(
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
    final appTheme = context.appTheme;
    return IconButton(
      onPressed: onPressed,
      tooltip: isOpen ? 'Hide info' : 'Show info',
      visualDensity: VisualDensity.compact,
      style: IconButton.styleFrom(
        backgroundColor: isOpen
            ? cs.primary.withValues(alpha: appTheme.iconContainerOpacity)
            : cs.surfaceContainerHigh,
        foregroundColor: isOpen ? cs.primary : cs.primary,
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
    final appTheme = context.appTheme;
    final background = tone == _InlineInfoTone.warning
        ? appTheme.warningSurface
        : cs.secondaryContainer.withValues(alpha: compact ? 0.5 : 0.7);
    final borderColor = tone == _InlineInfoTone.warning
        ? appTheme.warning.withValues(alpha: 0.35)
        : cs.secondary.withValues(alpha: 0.25);
    final foreground = tone == _InlineInfoTone.warning
        ? appTheme.warning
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
              color: cs.surface.withValues(alpha: 0.45),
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
