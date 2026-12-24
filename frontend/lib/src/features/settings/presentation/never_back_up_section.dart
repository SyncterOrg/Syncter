import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../core/ignore/exclude_rules.dart';
import '../../../core/ignore/ignore_detection_service.dart';
import '../../../core/platform/folder_access.dart';
import '../../../core/widgets/tone/tone_ignore_rules_card.dart';
import '../../../core/widgets/tone/tone_ignore_sheets.dart';
import '../../../core/widgets/tone/tone_section_header.dart';
import '../../../core/widgets/tone/tone_toast.dart';
import '../../activity/application/job_results.dart';
import '../../backup/application/backup_exclude_rules_editor.dart';
import '../../dashboard/application/repository_browser_controller.dart';
import '../../dashboard/domain/repository_config.dart';
import '../../permissions/application/folder_permissions_controller.dart';
import '../../sync/data/sync_policy_service.dart';

/// "Never back up" in Backup settings' General section.
///
/// Saves at once: a removal shows the Undo toast and writes
/// the previous rules back on Undo; the Follow switches show only for files
/// that detection found.
class NeverBackUpSection extends ConsumerStatefulWidget {
  const NeverBackUpSection({super.key, required this.repository});

  final RepositoryConfig repository;

  @override
  ConsumerState<NeverBackUpSection> createState() => _NeverBackUpSectionState();
}

class _NeverBackUpSectionState extends ConsumerState<NeverBackUpSection> {
  late ExcludeRules _rules = widget.repository.excludeRules;
  late final Future<List<String>> _folders = _loadFolders();

  @override
  void didUpdateWidget(covariant NeverBackUpSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.repository.excludeRules != widget.repository.excludeRules) {
      _rules = widget.repository.excludeRules;
    }
  }

  Future<List<String>> _loadFolders() async {
    try {
      final policy = await ref
          .read(syncPolicyServiceProvider)
          .getPolicy(widget.repository.id);
      return policy.syncSources
          .where((path) => path.trim().isNotEmpty)
          .toList(growable: false);
    } on Object catch (error) {
      debugPrint('[NeverBackUpSection] folders not loaded: $error');
      return const [];
    }
  }

  Future<void> _save(ExcludeRules next) async {
    setState(() => _rules = next);
    try {
      await ref
          .read(backupExcludeRulesEditorProvider)
          .save(widget.repository, next);
      ref.invalidate(repositoriesProvider);
    } on Object catch (error) {
      debugPrint('[NeverBackUpSection] rules not saved: $error');
      if (!mounted) return;
      _showNotSaved();
    }
  }

  void _showNotSaved() {
    setState(() => _rules = widget.repository.excludeRules);
    showToneToast(
      context,
      message: 'Your changes were not saved. Try again.',
      type: ToneToastType.error,
      icon: 'triangle-alert',
    );
  }

  /// The Undo toast stays when the person leaves this page, so [container] and
  /// [backup] come from before that.
  Future<void> _undo(
    ProviderContainer container,
    RepositoryConfig backup,
    ExcludeRulesRemoval removal,
  ) async {
    if (mounted) setState(() => _rules = _rules.undo(removal));
    try {
      await container
          .read(backupExcludeRulesEditorProvider)
          .putBack(backup, removal);
      container.invalidate(repositoriesProvider);
    } on Object catch (error) {
      debugPrint('[NeverBackUpSection] undo not saved: $error');
      if (mounted) return _showNotSaved();
      await container
          .read(jobResultsProvider.notifier)
          .report(
            message: 'Your changes were not saved. Try again.',
            type: ToneToastType.error,
            icon: 'triangle-alert',
          );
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
    await _save(_rules.add(entry));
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
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
      final picked = await ref
          .read(folderPermissionsControllerProvider.notifier)
          .pickFolder();
      return picked?.path;
    }
    final dir = await FilePicker.getDirectoryPath(
      dialogTitle: 'Choose a folder',
    );
    if (dir != null && dir.trim().isNotEmpty) {
      unawaited(ref.read(folderAccessServiceProvider).remember(dir));
    }
    return dir;
  }

  Future<void> _remove(int index) async {
    final removal = _rules.removeAt(index);
    final removed = removal.removed;
    if (removed == null) return;
    final container = ProviderScope.containerOf(context, listen: false);
    final backup = widget.repository;
    await _save(removal.rules);
    if (!mounted) return;
    await showUndoToast(
      context,
      message: 'Removed ${ToneIgnoreRulesCard.labelFor(removed)}',
      onCommit: () {},
      onUndo: () => unawaited(_undo(container, backup, removal)),
    );
  }

  @override
  Widget build(BuildContext context) {
    const queryLess = IgnoreDetectionQuery.folders([]);
    final foldersAsync = _folders;
    return FutureBuilder<List<String>>(
      future: foldersAsync,
      builder: (context, snapshot) {
        final folders = snapshot.data ?? const <String>[];
        final query = folders.isEmpty
            ? queryLess
            : IgnoreDetectionQuery.folders(folders);
        final detection = ref.watch(ignoreDetectionControllerProvider(query));
        final state = detection.asData?.value;
        final known = state != null && !state.isLoading;
        final hasGitignore = known && state.result.hasGitignore;
        final hasStignore = known && state.result.hasStignore;
        return LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= 760;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const ToneSectionHeader('Never back up'),
                const SizedBox(height: 8),
                ToneIgnoreRulesCard(
                  entries: _rules.entries,
                  entryHeight: wide ? 56 : 52,
                  onAddPath: _addPath,
                  onRemove: _remove,
                  showGitignore: hasGitignore,
                  showStignore: hasStignore,
                  followGitignore: _rules.followGitignore ?? false,
                  followStignore: _rules.followStignore ?? false,
                  onFollowGitignoreChanged: (value) =>
                      unawaited(_save(_rules.withFollowGitignore(value))),
                  onFollowStignoreChanged: (value) =>
                      unawaited(_save(_rules.withFollowStignore(value))),
                ),
                const SizedBox(height: 16),
                ToneIgnoreRulesNote(
                  onHowItWorks: () => unawaited(ToneIgnoreRulesNote.openDocs()),
                ),
              ],
            );
          },
        );
      },
    );
  }
}
