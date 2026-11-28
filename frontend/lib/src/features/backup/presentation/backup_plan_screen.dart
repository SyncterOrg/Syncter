import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/folder_access.dart';
import '../../../core/platform/folder_display.dart';
import '../../../core/platform/user_home.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../dashboard/domain/repository_config.dart';
import '../../sync/application/sync_job_queue.dart';
import '../../sync/data/sync_policy_service.dart';
import '../../sync/domain/sync_types.dart';
import '../application/backup_plan_provider.dart';
import '../domain/backup_plan.dart';

/// Chooses what a location backs up and how often.
///
/// With [firstRun] it is steps 2 and 3 of first-time setup (step 1 picked the
/// location) and ends by starting the first backup. Otherwise it edits the
/// plan on one page; [backUpWhenSaved] also starts a backup on save.
class BackupPlanScreen extends ConsumerStatefulWidget {
  const BackupPlanScreen({
    super.key,
    required this.repository,
    this.firstRun = false,
    this.backUpWhenSaved = false,
    this.onDone,
  });

  final RepositoryConfig repository;
  final bool firstRun;
  final bool backUpWhenSaved;

  /// Called after saving (and starting the backup, when asked) or skipping.
  /// Defaults to popping this route.
  final VoidCallback? onDone;

  @override
  ConsumerState<BackupPlanScreen> createState() => _BackupPlanScreenState();
}

class _BackupPlanScreenState extends ConsumerState<BackupPlanScreen> {
  final _folders = <String>[];
  var _frequency = BackupFrequency.daily;
  SyncPolicy _policy = const SyncPolicy();
  var _loaded = false;
  var _step = 0;
  var _busy = false;
  String? _error;

  bool get _startsBackup => widget.firstRun || widget.backUpWhenSaved;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final policy = await ref
          .read(syncPolicyServiceProvider)
          .getPolicy(widget.repository.id);
      if (!mounted) return;
      setState(() {
        _policy = policy;
        if (hasBackupPlan(policy)) {
          _folders.addAll(policy.syncSources);
          _frequency = BackupFrequency.of(policy);
        }
      });
    } catch (error) {
      debugPrint('[BackupPlanScreen] plan not loaded: $error');
    } finally {
      if (mounted) setState(() => _loaded = true);
    }
  }

  Future<void> _pickFolder({String? initialDirectory, String? title}) async {
    final dir = await FilePicker.getDirectoryPath(
      dialogTitle: title ?? 'Choose a folder to back up',
      initialDirectory: initialDirectory,
    );
    if (dir == null || !mounted) return;
    final problem = _overlap(dir);
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    if (!_folders.contains(dir)) {
      setState(() {
        _folders.add(dir);
        _error = null;
      });
    }
    unawaited(ref.read(folderAccessServiceProvider).remember(dir));
  }

  String? _overlap(String folder) => sourceOverlapProblem(
    folder,
    backupPath: widget.repository.path,
    backupType: widget.repository.type,
  );

  Future<void> _finish() async {
    if (_folders.isEmpty || _busy) return;
    for (final folder in _folders) {
      final problem = _overlap(folder);
      if (problem != null) {
        setState(() => _error = '${_folderName(folder)}: $problem');
        return;
      }
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final repositoryId = widget.repository.id;
      await ref
          .read(syncPolicyServiceProvider)
          .savePolicy(
            repositoryId,
            withBackupPlan(_policy, folders: _folders, frequency: _frequency),
          );
      ref.invalidate(backupPolicyProvider(repositoryId));
      if (_startsBackup) {
        // Runs through the scheduler so the schedule counts it as this
        // period's backup instead of starting another one a minute later.
        final queue = ref.read(syncJobQueueProvider);
        await queue.triggerManualJob(
          repositoryId: repositoryId,
          mode: SyncMode.backup,
        );
        final latest = (await queue.getJobHistory(limit: 1)).firstOrNull;
        if (latest?.errorMessage != null) {
          throw StateError(latest!.errorMessage!);
        }
      }
      if (!mounted) return;
      _done();
    } catch (error) {
      debugPrint('[BackupPlanScreen] save failed: $error');
      if (mounted) {
        setState(() {
          _busy = false;
          _error = _startsBackup
              ? "Your choices are saved, but the backup didn't start. "
                    'Try "Back up now" on the Backup tab.'
              : "Couldn't save. Try again.";
        });
      }
    }
  }

  void _done() {
    final onDone = widget.onDone;
    if (onDone != null) {
      onDone();
    } else {
      Navigator.of(context).maybePop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final whatStep = widget.firstRun && _step == 0;
    final whenStep = widget.firstRun && _step == 1;

    final String title;
    final String subtitle;
    if (whatStep) {
      title = 'What should we back up?';
      // Confirms step 1 worked: the location now exists.
      subtitle =
          'Step 2 of 3 · Backups will go to ${widget.repository.name}. '
          'Pick the folders that matter to you.';
    } else if (whenStep) {
      title = 'How often?';
      subtitle = 'Step 3 of 3 · You can change this later.';
    } else {
      title = 'Backup plan';
      subtitle = widget.repository.name;
    }

    VoidCallback? onBack;
    if (whenStep) {
      onBack = () => setState(() => _step = 0);
    } else if (Navigator.of(context).canPop()) {
      onBack = () => Navigator.of(context).maybePop();
    }

    final String actionLabel;
    final VoidCallback? action;
    if (whatStep) {
      actionLabel = 'Continue';
      action = _folders.isEmpty ? null : () => setState(() => _step = 1);
    } else {
      actionLabel = _startsBackup
          ? (widget.firstRun ? 'Start first backup' : 'Save and back up now')
          : 'Save';
      action = _folders.isEmpty ? null : _finish;
    }

    return Scaffold(
      body: QuietPage(
        maxWidth: 640,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            QuietHeader(title: title, subtitle: subtitle, onBack: onBack),
            const SizedBox(height: 24),
            if (!_loaded)
              const Center(child: CircularProgressIndicator())
            else ...[
              if (!whenStep) ..._whatSection(context, heading: !whatStep),
              if (!whatStep && !whenStep) const SizedBox(height: 28),
              if (!whatStep) ..._whenSection(context, heading: !whenStep),
              const SizedBox(height: 28),
              if (_error != null) ...[
                Semantics(
                  liveRegion: true,
                  child: Text(
                    _error!,
                    style: context.quietBodySm.copyWith(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
              ],
              QuietPrimaryButton(
                label: actionLabel,
                busy: _busy,
                onPressed: action,
              ),
              if (whatStep && _folders.isEmpty) ...[
                const SizedBox(height: 10),
                Text(
                  'Add at least one folder to continue.',
                  style: context.quietHint,
                ),
              ],
              if (widget.firstRun) ...[
                const SizedBox(height: 18),
                QuietLink(label: 'Skip for now', onTap: _busy ? null : _done),
              ],
            ],
          ],
        ),
      ),
    );
  }

  List<Widget> _whatSection(BuildContext context, {required bool heading}) {
    final home = userHomeDirectory();
    final desktop =
        !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.macOS ||
            defaultTargetPlatform == TargetPlatform.windows ||
            defaultTargetPlatform == TargetPlatform.linux);
    final suggestions = desktop && home != null
        ? const [
            'Documents',
            'Desktop',
            'Pictures',
          ].where((name) => !_folders.any((f) => f == '$home/$name')).toList()
        : const <String>[];

    return [
      if (heading) const QuietSectionLabel('Folders'),
      if (_folders.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Text('No folders yet.', style: context.quietBodySm),
        ),
      for (final folder in _folders)
        QuietRow(
          title: _folderName(folder),
          subtitle: friendlyFolderPath(folder) == _folderName(folder)
              ? null
              : friendlyFolderPath(folder),
          leading: const QuietIcon('folder', size: 18),
          trailingChevron: false,
          trailing: IconButton(
            tooltip: 'Remove ${_folderName(folder)}',
            icon: const QuietIcon('x', size: 16),
            onPressed: _busy
                ? null
                : () => setState(() => _folders.remove(folder)),
          ),
        ),
      const SizedBox(height: 12),
      if (suggestions.isNotEmpty) ...[
        Text('Suggested', style: context.quietHint),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final name in suggestions)
              ActionChip(
                avatar: const QuietIcon('plus', size: 14),
                label: Text(name),
                onPressed: _busy
                    ? null
                    : () => _pickFolder(
                        initialDirectory: '$home/$name',
                        title: 'Back up $name',
                      ),
              ),
          ],
        ),
        const SizedBox(height: 12),
      ],
      OutlinedButton.icon(
        onPressed: _busy ? null : _pickFolder,
        icon: const QuietIcon('folder-plus', size: 16),
        label: const Text('Add a folder'),
      ),
    ];
  }

  List<Widget> _whenSection(BuildContext context, {required bool heading}) {
    return [
      if (heading) const QuietSectionLabel('How often'),
      for (final frequency in BackupFrequency.values)
        QuietRow(
          selected: _frequency == frequency,
          title: frequency.label,
          subtitle: frequency == BackupFrequency.daily ? 'Recommended' : null,
          trailingChevron: false,
          trailing: _frequency == frequency
              ? QuietIcon('check', size: 16, color: context.quietInk)
              : null,
          onTap: _busy ? null : () => setState(() => _frequency = frequency),
        ),
      const SizedBox(height: 10),
      Text(
        'Scheduled backups run while Syncter is open. Unchanged files are '
        'skipped, so frequent backups stay small.',
        style: context.quietHint,
      ),
    ];
  }
}

String _folderName(String path) => friendlyFolderName(path);
