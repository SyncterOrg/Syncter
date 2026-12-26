import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/ffi/scheduler_transport.dart';
import '../../../core/ignore/ignore_detection_service.dart';
import '../../../core/ignore/ignore_problem.dart';
import '../../../core/ignore/pending_ignore_ask.dart';
import '../../../core/platform/folder_display.dart';
import '../../../core/platform/user_home.dart';
import '../../../core/platform_detection.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/tone/tone_banner.dart';
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_choice_chip.dart';
import '../../../core/widgets/tone/tone_icon.dart';
import '../../../core/widgets/tone/tone_ignore_sheets.dart';
import '../../../core/widgets/tone/tone_illustration.dart';
import '../../../core/widgets/tone/tone_progress.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_section_header.dart';
import '../../../core/widgets/tone/tone_steps.dart';
import '../../../core/widgets/tone/tone_text.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../account/presentation/gate_ui.dart';
import '../../dashboard/application/repository_browser_controller.dart';
import '../../dashboard/data/repository_config_service.dart';
import '../../dashboard/domain/repository_config.dart';
import '../../permissions/application/folder_permissions_controller.dart';
import '../../permissions/application/notification_permission_controller.dart';
import '../../permissions/application/storage_access_controller.dart';
import '../../sync/application/sync_job_queue.dart';
import '../../sync/data/sync_policy_service.dart';
import '../../sync/domain/sync_types.dart';
import '../application/backup_plan_provider.dart';
import '../data/backup_settings_writer.dart';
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
  var _loadFailed = false;
  var _step = 0;
  var _busy = false;
  String? _error;
  String? _protectedFolder;
  var _allowAttempted = false;
  var _asking = false;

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
        _loaded = true;
      });
    } catch (error) {
      // No form then: saving it would replace the plan with an empty one.
      debugPrint('[BackupPlanScreen] plan not loaded: $error');
      if (mounted) setState(() => _loadFailed = true);
    }
  }

  void _retryLoad() {
    setState(() => _loadFailed = false);
    unawaited(_load());
  }

  Future<void> _pickFolder({String? initialDirectory, String? title}) async {
    if (_busy) return;
    final android = !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    if (android) {
      final access = await ref.read(storageAccessControllerProvider.future);
      if (!mounted) return;
      if (!access.isAllowed) {
        setState(() => _allowAttempted = true);
        await ref
            .read(storageAccessControllerProvider.notifier)
            .requestAccess();
        return;
      }
    }
    final ios = !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
    final String? dir;
    if (ios) {
      final picked = await ref
          .read(folderPermissionsControllerProvider.notifier)
          .pickFolder();
      dir = picked?.path;
    } else {
      dir = await FilePicker.getDirectoryPath(
        dialogTitle: title ?? 'Choose a folder to back up',
        initialDirectory: initialDirectory,
      );
    }
    final folder = dir;
    if (folder == null || !mounted) return;
    if (android) {
      final protected = await ref
          .read(storageAccessControllerProvider.notifier)
          .protectedFolderName(folder);
      if (!mounted) return;
      if (protected != null) {
        setState(() {
          _protectedFolder = protected;
          _error = null;
        });
        return;
      }
    }
    final problem = _overlap(folder);
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    if (!_folders.contains(folder)) {
      setState(() {
        _folders.add(folder);
        _error = null;
        _protectedFolder = null;
      });
    }
    if (!ios) {
      unawaited(
        ref.read(folderPermissionsControllerProvider.notifier).remember(folder),
      );
    }
    if (!mounted) return;
    unawaited(_askOnce());
  }

  /// Asks once per unanswered ignore file found in the chosen folders
  /// The answer is saved to the backup row at once.
  Future<void> _askOnce() async {
    if (_folders.isEmpty || _asking) return;
    _asking = true;
    try {
      final service = ref.read(ignoreDetectionServiceProvider);
      final result = await service.detectPaths(_folders);
      var repository = widget.repository;
      final anyUnanswered = IgnoreFileType.values.any((type) {
        if (repository.excludeRules.answerFor(type) != null) return false;
        return switch (type) {
          IgnoreFileType.gitignore => result.hasGitignore,
          IgnoreFileType.stignore => result.hasStignore,
        };
      });
      if (!anyUnanswered) return;
      final current = await ref
          .read(repositoryConfigServiceProvider)
          .getRepositories();
      for (final candidate in current) {
        if (candidate.id == repository.id) {
          repository = candidate;
          break;
        }
      }
      var answered = false;
      for (final type in IgnoreFileType.values) {
        if (repository.excludeRules.answerFor(type) != null) continue;
        final found = switch (type) {
          IgnoreFileType.gitignore => result.hasGitignore,
          IgnoreFileType.stignore => result.hasStignore,
        };
        if (!found || !mounted) continue;
        final answer = await ref
            .read(pendingIgnoreAskControllerProvider.notifier)
            .askBackup(
              repository: repository,
              type: type,
              folderPath: result.folders.isEmpty
                  ? (_folders.isEmpty ? '' : _folders.first)
                  : result.folders.first.path,
            );
        repository = repository.copyWith(
          excludeRules: repository.excludeRules.withAnswer(type, answer),
        );
        answered = true;
      }
      if (answered && mounted) ref.invalidate(repositoriesProvider);
    } on Object catch (error) {
      debugPrint('[BackupPlanScreen] ignore-file check skipped: $error');
    } finally {
      _asking = false;
    }
  }

  String? _overlap(String folder) => sourceOverlapProblem(
    folder,
    backupPath: widget.repository.path,
    backupType: widget.repository.type,
  );

  Future<void> _continueFromFolders() async {
    unawaited(_askOnce());
    if (mounted) setState(() => _step = 1);
  }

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
      await ref.read(backupSettingsWriterProvider).writeSaved(repositoryId);
      ref.invalidate(backupPolicyProvider(repositoryId));
      try {
        if (_startsBackup) {
          // Saved as a job, so the schedule counts it as this period's backup
          // instead of starting another one a minute later.
          await ref
              .read(syncJobQueueProvider)
              .triggerManualJob(repositoryId: repositoryId);
        }
      } finally {
        // Only now: a scheduler that sees the new plan before the backup
        // above would start the same backup itself.
        _wakeScheduler();
      }
      if (!mounted) return;
      // A backup that starts now asks once it is done.
      if (!_startsBackup && _frequency != BackupFrequency.manual) {
        unawaited(
          ref
              .read(notificationPermissionControllerProvider.notifier)
              .requestPermission(onlyOnce: true),
        );
      }
      _done();
    } catch (error) {
      debugPrint('[BackupPlanScreen] save failed: $error');
      if (mounted) {
        setState(() {
          _busy = false;
          _error = _startsBackup
              ? _startFailureMessage(error)
              : "Couldn't save. Try again.";
        });
      }
    }
  }

  void _wakeScheduler() {
    if (kIsWeb || !mounted) return;
    try {
      ref.read(schedulerTransportProvider).wake();
    } on Object catch (error) {
      debugPrint('[BackupPlanScreen] scheduler wake failed: $error');
    }
  }

  /// The saved choices stay put on every failure. An empty folder names the
  /// folder and the next step; other failures keep the generic line.
  String _startFailureMessage(Object error) {
    final text = error.toString();
    if (text.contains('SOURCE_EMPTY')) {
      // Filters that exclude every file also stop with SOURCE_EMPTY; the
      // folder may have files, so it gets the filters line (as activity does).
      final copy = text.contains('exclude every file')
          ? filtersExcludeAllCopy()
          : folderEmptyCopy();
      return '${copy.title}. ${copy.message}';
    }
    return "Your choices are saved, but the backup didn't start. "
        'Try "Back up now" on the Backup tab.';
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
      action = _folders.isEmpty ? null : _continueFromFolders;
    } else {
      actionLabel = _startsBackup
          ? (widget.firstRun ? 'Start first backup' : 'Save and back up now')
          : 'Save';
      action = _folders.isEmpty ? null : _finish;
    }

    return IgnoreAskPresenter(
      child: ToneGateScaffold(
        title: title,
        subtitle: subtitle,
        onBack: onBack,
        art: ToneIllustrationSubject.first,
        headerArt: ToneIllustrationSubject.first,
        titleSize: 28,
        phoneTopPadding: onBack == null ? 52 : 20,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.firstRun) ...[
              ToneStepDots(count: 3, active: whatStep ? 1 : 2),
              const SizedBox(height: 18),
            ],
            if (_loadFailed) ...[
              const ToneErrorNote("Your backup plan couldn't be loaded."),
              const SizedBox(height: 16),
              ToneButton(
                label: 'Try again',
                expand: true,
                onPressed: _retryLoad,
              ),
            ] else if (!_loaded)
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
              SizedBox(height: whenStep || whatStep ? 16 : 24),
              ToneButton(
                label: actionLabel,
                loading: _busy,
                expand: true,
                onPressed: action,
              ),
              if (widget.firstRun) ...[
                const SizedBox(height: 18),
                ToneGateLink(
                  label: 'Skip for now',
                  chevron: true,
                  onTap: _busy ? null : _done,
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }

  List<Widget> _whatSection(BuildContext context) {
    final mono = context.mono;
    final home = userHomeDirectory();
    final android = !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    final desktop =
        !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.macOS ||
            defaultTargetPlatform == TargetPlatform.windows ||
            defaultTargetPlatform == TargetPlatform.linux);
    const androidSuggestions = [
      ('Camera', '/storage/emulated/0/DCIM/Camera'),
      ('Pictures', '/storage/emulated/0/Pictures'),
      ('Downloads', '/storage/emulated/0/Download'),
    ];
    final suggestions = android
        ? androidSuggestions
              .where((item) => !_folders.contains(item.$2))
              .toList(growable: false)
        : desktop && home != null
        ? [
            for (final name in const ['Documents', 'Desktop', 'Pictures'])
              if (!_folders.contains('$home/$name')) (name, '$home/$name'),
          ]
        : const <(String, String)>[];

    final storageStatus = ref.watch(storageAccessControllerProvider).value;
    final needsAccess = android && (storageStatus?.isNeedsAccess ?? false);
    final showStillOff =
        needsAccess &&
        (_allowAttempted || storageStatus?.isPermanentlyDenied == true);
    final accessCopy = showStillOff
        ? fileAccessStillOffCopy()
        : allowFilesCopy();
    final protectedCopy = _protectedFolder == null
        ? null
        : protectedFolderCopy(_protectedFolder!);

    return [
      const ToneSectionHeader('Folders'),
      const SizedBox(height: 8),
      if (_folders.isEmpty)
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 8),
          child: ToneBody('No folders yet.'),
        )
      else
        ToneGroupCard(
          children: [
            for (final folder in _folders)
              SizedBox(height: 56, child: _folderRow(context, folder)),
          ],
        ),
      if (needsAccess) ...[
        const SizedBox(height: 16),
        ToneBanner(
          role: ToneRole.amber,
          icon: 'folder-cog',
          title: accessCopy.title!,
          body: accessCopy.message,
          actionLabel: accessCopy.actionLabel,
          onAction: () async {
            if (showStillOff) {
              await ref
                  .read(storageAccessControllerProvider.notifier)
                  .openAppSettings();
              return;
            }
            setState(() => _allowAttempted = true);
            await ref
                .read(storageAccessControllerProvider.notifier)
                .requestAccess();
          },
        ),
      ],
      if (protectedCopy != null) ...[
        const SizedBox(height: 16),
        ToneBanner(
          role: ToneRole.amber,
          icon: 'lock',
          title: protectedCopy.title!,
          body: protectedCopy.message,
        ),
      ],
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
        const SizedBox(height: 3),
        Wrap(
          spacing: 8,
          // 12 px between wrapped rows keeps the 44 px chip tap areas from
          // overlapping (the 32 px visual chip leaves 6 px each side).
          runSpacing: 12,
          children: [
            for (final item in suggestions)
              ToneChoiceChip(
                icon: 'plus',
                label: item.$1,
                onTap: _busy
                    ? null
                    : () => _pickFolder(
                        initialDirectory: item.$2,
                        title: 'Back up ${item.$1}',
                      ),
              ),
          ],
        ),
        const SizedBox(height: 12),
      ],
      GateSecondaryButton(
        label: 'Add a folder',
        icon: 'folder-plus',
        height: 46,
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
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    name,
                    style: TextStyle(
                      fontFamily: 'Inter',
                      fontSize: 15,
                      height: 20 / 15,
                      fontWeight: FontWeight.w500,
                      color: mono.ink,
                    ),
                  ),
                ),
                if (path != name) ...[
                  const SizedBox(height: 1),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      path,
                      style: TextStyle(
                        fontFamily: 'Inter',
                        fontSize: 12.5,
                        height: 18 / 12.5,
                        fontWeight: FontWeight.w400,
                        color: mono.muted,
                      ),
                    ),
                  ),
                ],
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

  static String get _whenItRuns {
    if (kIsWeb) return 'Scheduled backups run while Syncter is open.';
    if (isPhonePlatform()) {
      return 'Scheduled backups also run while Syncter is closed, when your '
          'phone allows it.';
    }
    return 'Scheduled backups go on after you close the window.';
  }

  List<Widget> _whenSection(BuildContext context, {required bool hint}) {
    return [
      const ToneSectionHeader('How often'),
      const SizedBox(height: 8),
      ToneGroupCard(
        children: [
          for (final frequency in {
            BackupFrequency.daily,
            BackupFrequency.hourly,
            BackupFrequency.weekly,
            BackupFrequency.manual,
            if (hasBackupPlan(_policy)) BackupFrequency.of(_policy),
          })
            ToneChoiceRow(
              title: frequency.label,
              description: switch (frequency) {
                BackupFrequency.daily => 'Recommended',
                BackupFrequency.onFileChange when isPhonePlatform() =>
                  fileChangeNotOnPhone,
                _ => null,
              },
              selected: _frequency == frequency,
              onTap: _busy
                  ? null
                  : () => setState(() => _frequency = frequency),
            ),
        ],
      ),
      if (hint) ...[
        const SizedBox(height: 12),
        _BoardHint(
          '$_whenItRuns Unchanged files are skipped, so frequent backups stay '
          'small.',
        ),
      ],
    ];
  }
}

/// Hint whose block reserves the design's wrapped line count.
class _BoardHint extends StatelessWidget {
  const _BoardHint(this.message);

  final String message;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final lines = toneBoardWrapLines(message, constraints.maxWidth, 12);
        return ConstrainedBox(
          constraints: BoxConstraints(minHeight: lines * 17.0),
          child: ToneHint(message),
        );
      },
    );
  }
}

String _folderName(String path) => friendlyFolderName(path);
