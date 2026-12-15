import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/folder_access.dart';
import '../../../core/platform/folder_display.dart';
import '../../../core/platform/user_home.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_choice_chip.dart';
import '../../../core/widgets/tone/tone_icon.dart';
import '../../../core/widgets/tone/tone_illustration.dart';
import '../../../core/widgets/tone/tone_link.dart';
import '../../../core/widgets/tone/tone_progress.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_section_header.dart';
import '../../../core/widgets/tone/tone_steps.dart';
import '../../../core/widgets/tone/tone_text.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../account/presentation/gate_ui.dart';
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
        await queue.triggerManualJob(repositoryId: repositoryId);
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

    return ToneGateScaffold(
      title: title,
      subtitle: subtitle,
      onBack: onBack,
      art: ToneIllustrationSubject.first,
      headerArt: ToneIllustrationSubject.first,
      titleSize: 28,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.firstRun) ...[
            ToneStepDots(count: 3, active: whatStep ? 1 : 2),
            const SizedBox(height: 18),
          ],
          if (!_loaded)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 32),
              child: ToneProgressBar(indeterminate: true),
            )
          else ...[
            if (!whenStep) ..._whatSection(context),
            if (!whatStep && !whenStep) const SizedBox(height: 26),
            if (!whatStep) ..._whenSection(context, hint: whenStep),
            if (_error != null) ...[
              SizedBox(height: whenStep || whatStep ? 16 : 20),
              ToneErrorNote(_error!),
            ],
            SizedBox(height: whenStep || whatStep ? 14 : 20),
            QuietPrimaryButton(
              label: actionLabel,
              busy: _busy,
              onPressed: action,
            ),
            if (whatStep && _folders.isEmpty) ...[
              const SizedBox(height: 10),
              const ToneHint('Add at least one folder to continue.'),
            ],
            if (widget.firstRun) ...[
              const SizedBox(height: 16),
              ToneLink(
                fontWeight: FontWeight.w500,
                label: 'Skip for now',
                chevron: true,
                onTap: _busy ? null : _done,
              ),
            ],
          ],
        ],
      ),
    );
  }

  List<Widget> _whatSection(BuildContext context) {
    final mono = context.mono;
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
      const ToneSectionHeader('Folders'),
      const SizedBox(height: 8),
      if (_folders.isEmpty)
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 8),
          child: ToneBody('No folders yet.'),
        )
      else
        ToneCard(
          child: Column(
            children: [
              for (var i = 0; i < _folders.length; i++) ...[
                if (i > 0)
                  Padding(
                    padding: const EdgeInsets.only(left: 16),
                    child: Divider(height: 1, thickness: 1, color: mono.line),
                  ),
                _folderRow(context, _folders[i]),
              ],
            ],
          ),
        ),
      const SizedBox(height: 16),
      if (suggestions.isNotEmpty) ...[
        Text(
          'Suggested',
          style: TextStyle(
            fontFamily: 'Inter',
            fontSize: 12,
            height: 17 / 12,
            fontWeight: FontWeight.w400,
            color: mono.subtle,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final name in suggestions)
              ToneChoiceChip(
                icon: 'plus',
                label: name,
                onTap: _busy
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
      ToneButton(
        label: 'Add a folder',
        kind: ToneButtonKind.secondary,
        icon: 'folder-plus',
        expand: true,
        onPressed: _busy ? null : _pickFolder,
      ),
    ];
  }

  Widget _folderRow(BuildContext context, String folder) {
    final mono = context.mono;
    final name = _folderName(folder);
    final path = friendlyFolderPath(folder);
    return SizedBox(
      height: 56,
      child: Row(
        children: [
          const SizedBox(width: 12),
          SizedBox(
            width: 36,
            height: 36,
            child: Center(
              child: ToneIcon(
                'folder',
                size: 22,
                role: ToneRole.device,
                color: mono.ink,
                glowOpacity: 0.6,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: 'Inter',
                    fontSize: 15,
                    height: 20 / 15,
                    fontWeight: FontWeight.w500,
                    color: mono.ink,
                  ),
                ),
                if (path != name)
                  Text(
                    path,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: 'Inter',
                      fontSize: 12.5,
                      height: 18 / 12.5,
                      fontWeight: FontWeight.w400,
                      color: mono.muted,
                    ),
                  ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Remove $name',
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
            icon: QuietIcon('x', size: 16, color: mono.faint),
            onPressed: _busy
                ? null
                : () => setState(() => _folders.remove(folder)),
          ),
          const SizedBox(width: 4),
        ],
      ),
    );
  }

  List<Widget> _whenSection(BuildContext context, {required bool hint}) {
    return [
      const ToneSectionHeader('How often'),
      const SizedBox(height: 8),
      ToneGroupCard(
        children: [
          for (final frequency in BackupFrequency.values)
            ToneChoiceRow(
              title: frequency.label,
              description: frequency == BackupFrequency.daily
                  ? 'Recommended'
                  : null,
              selected: _frequency == frequency,
              onTap: _busy
                  ? null
                  : () => setState(() => _frequency = frequency),
            ),
        ],
      ),
      if (hint) ...[
        const SizedBox(height: 12),
        const ToneHint(
          'Scheduled backups run while Syncter is open. Unchanged files are '
          'skipped, so frequent backups stay small.',
        ),
      ],
    ];
  }
}

String _folderName(String path) => friendlyFolderName(path);
