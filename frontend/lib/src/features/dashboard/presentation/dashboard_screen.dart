import 'dart:async';

import 'package:animations/animations.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../account/application/space_repositories_provider.dart';
import '../../account/application/workspace_providers.dart';
import '../../../core/ffi/repository.dart';
import '../../../core/ffi/scheduler_transport.dart';
import '../../../core/ignore/pending_ignore_ask.dart';
import '../../../core/platform/folder_display.dart';
import '../../../core/platform/repository_capabilities.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/utils/time_formatters.dart';
import '../../../core/utils/transfer_formatters.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/app_test_keys.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../../core/widgets/tone/tone_banner.dart';
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_glow_card.dart';
import '../../../core/widgets/tone/tone_icon.dart';
import '../../../core/widgets/tone/tone_icon_button.dart';
import '../../../core/widgets/tone/tone_ignore_sheets.dart';
import '../../../core/widgets/tone/tone_illustration.dart';
import '../../../core/widgets/tone/tone_progress.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_section_header.dart';
import '../../../core/widgets/tone/tone_sheet.dart';
import '../../../core/widgets/tone/tone_skeleton.dart';
import '../../../core/widgets/tone/tone_tap_target.dart';
import '../../../core/widgets/tone/tone_text.dart';
import '../../../core/widgets/tone/tone_toast.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../activity/application/activity_jobs.dart';
import '../../activity/application/inline_jobs.dart';
import '../../activity/application/latest_run_providers.dart';
import '../../backup/application/backup_exclude_rules_editor.dart';
import '../../backup/application/backup_plan_provider.dart';
import '../../backup/data/backup_settings_writer.dart';
import '../../backup/application/backup_queue_controller.dart';
import '../../backup/domain/backup_plan.dart';
import '../../backup/presentation/backup_plan_screen.dart';
import '../../backup/presentation/backup_screen.dart';
import '../../folder_sync/data/sync_pair_service.dart';
import '../../folder_sync/presentation/folder_sync_screen.dart';
import '../../permissions/application/folder_permissions_controller.dart';
import '../../permissions/application/storage_access_controller.dart';
import '../../permissions/domain/folder_access.dart';
import '../../permissions/presentation/permission_widgets.dart';
import '../../restore/presentation/restore_screen.dart';
import '../../setup/presentation/setup_screen.dart';
import '../../snapshot_browser/presentation/files_screen.dart';
import '../../snapshot_browser/presentation/snapshot_browser_screen.dart';
import '../../sync/application/sync_job_queue.dart';
import '../../sync/data/device_conditions.dart';
import '../../sync/data/sync_policy_service.dart';
import '../../sync/domain/sync_types.dart';
import '../../sync/presentation/sync_home_screen.dart';
import '../application/backup_health.dart';
import '../application/device_condition_changes.dart';
import '../application/device_name_provider.dart';
import '../application/other_device_backups.dart';
import '../application/recent_files_controller.dart';
import '../application/repository_browser_controller.dart';
import '../application/storage_check.dart';
import '../data/repository_config_service.dart';
import '../domain/recent_file.dart';
import '../domain/repository_config.dart';
import '../domain/snapshot_group.dart';
import '../domain/snapshot_summary.dart';
import '../domain/storage_kind.dart';
import 'activity_screen.dart';
import 'repository_detail_screen.dart';
import 'version_history_screen.dart';

/// The selected backup pane sits beside the list only when the content column
/// is at least this wide: 560 px list, 40 px gap, and a pane whose fact rows
/// fit (853 px windows gave the pane about 150 px and clipped them).
const double _sideBySideMinWidth = 820;

/// Consumer home: status card, quick actions and the list of backups, in the
/// Screen tone layout. On wide screens the selected backup's summary and
/// version groups sit to the right.
class DashboardScreen extends ConsumerStatefulWidget {
  const DashboardScreen({super.key, this.embedded = false});

  /// When true, the page is rendered inside the three-tab shell's Backup tab.
  final bool embedded;

  @override
  ConsumerState<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends ConsumerState<DashboardScreen> {
  String? _pausedReason;
  String? _pausedForKey;
  bool _askedOnOpen = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _askPendingOnOpen());
  }

  /// Asked once per app open on the Backup tab, after unlock.
  Future<void> _askPendingOnOpen() async {
    if (_askedOnOpen) return;
    _askedOnOpen = true;
    try {
      final repositories = await ref.read(repositoriesProvider.future);
      final pairs = await ref.read(syncPairServiceProvider).all();
      if (!mounted) return;
      await ref
          .read(pendingIgnoreAskControllerProvider.notifier)
          .askPendingOnOpen(repositories: repositories, pairs: pairs);
    } on Object catch (error) {
      debugPrint('[Dashboard] pending ignore asks skipped: $error');
    }
  }

  @override
  Widget build(BuildContext context) {
    final repositoriesAsync = ref.watch(spaceRepositoriesProvider);
    final storedSelectedRepositoryIdAsync = ref.watch(
      storedSelectedRepositoryIdProvider,
    );
    final selectedRepositoryId = ref.watch(selectedRepositoryIdProvider);
    final selectedAsync = ref.watch(selectedRepositoryProvider);
    final selected = selectedAsync.value;
    final queueState = ref.watch(backupQueueControllerProvider);
    final activeJobCount = ref.watch(activeJobCountProvider);
    final deviceName =
        ref.watch(deviceNameProvider).value ?? fallbackDeviceName;
    final runningJobs = queueState.jobs.where((job) => job.isActive).length;
    final pausedForSelected = selected == null
        ? false
        : queueState.jobs.any(
            (job) => job.repository.id == selected.id && job.isPaused,
          );
    repositoriesAsync.whenData((repositories) {
      if (repositories.isEmpty) return;

      final storedSelectedRepositoryId = storedSelectedRepositoryIdAsync.value;
      final nextRepositoryId = _resolveRepositorySelection(
        repositories,
        selectedRepositoryId,
        storedSelectedRepositoryId,
      );
      if (nextRepositoryId == selectedRepositoryId) {
        return;
      }

      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) return;
        ref.read(selectedRepositoryIdProvider.notifier).set(nextRepositoryId);
        await ref
            .read(repositoryConfigServiceProvider)
            .setSelectedRepositoryId(nextRepositoryId);
      });
    });

    final repositories = repositoriesAsync.value ?? const <RepositoryConfig>[];
    final statsAsync = selected == null
        ? null
        : ref.watch(repositoryStatsProvider(selected));
    // The versions stay on screen while the storage cannot be opened; this
    // says that they were not checked.
    final storageError = selected == null
        ? null
        : statsAsync?.error ??
              ref.watch(
                storageCheckProvider(selected.id)
                    .select((check) => check.error),
              );
    final recentAsync = selected == null
        ? null
        : ref.watch(recentFilesProvider(selected));

    final loading = repositoriesAsync.isLoading;
    final paused = _pausedForKey == (selected?.id ?? '') ? _pausedReason : null;

    final String subtitle;
    if (repositoriesAsync.hasError) {
      subtitle = "Couldn't check backups";
    } else if (loading) {
      subtitle = 'Checking backups…';
    } else if (repositories.isEmpty) {
      subtitle = 'No backups yet';
    } else {
      bool needsAttention(RepositoryConfig repository) {
        final checkError = ref.watch(
          storageCheckProvider(repository.id).select((check) => check.error),
        );
        final runFailed = _lastRunFailed(ref, queueState, repository.id);
        if (!RepositoryCapabilities.describe(repository).isAvailable) {
          return true;
        }
        if (runFailed && !_hasActiveJob(queueState, repository)) return true;
        final isSelected = repository.id == selected?.id;
        final error = isSelected ? storageError : checkError;
        // The banner above the card already asks to sign in again.
        if (isSelected && _needsSignIn(error)) return false;
        return error != null;
      }

      // Every row is asked, so each one's records are watched.
      final attention = repositories
          .map(needsAttention)
          .where((needed) => needed)
          .length;
      if (attention > 0) {
        subtitle =
            '$attention ${attention == 1 ? 'backup needs' : 'backups need'} '
            'attention';
      } else {
        final count = repositories.length;
        final base = '$count ${count == 1 ? 'backup' : 'backups'}';
        if (runningJobs > 0) {
          subtitle = '$base · $runningJobs running';
        } else if (pausedForSelected || paused != null) {
          subtitle = '$base · paused';
        } else {
          subtitle = base;
        }
      }
    }

    void openAddBackup() {
      Navigator.of(context)
          .push(MaterialPageRoute(builder: (_) => const SetupScreen()))
          .then((_) => ref.invalidate(repositoriesProvider));
    }

    // A workspace space offers a new backup only to a role that creates
    // backups, and only once this device holds the team key.
    final canAddBackup = ref.watch(activeSpaceProvider).isEmpty
        ? true
        : (ref.watch(canStartBackupInSpaceProvider).asData?.value ?? false);
    final VoidCallback? addBackupAction = canAddBackup ? openAddBackup : null;

    void openEmptyActivity() => _push(context, const ActivityScreen());
    void openEmptyFolderSync() => _push(context, const FolderSyncScreen());
    void openEmptySync() => _push(context, const SyncHomeScreen());
    void openEmptyRecover() =>
        _push(context, const RestoreScreen(openPickerWhenEmpty: true));

    void refresh() {
      ref.invalidate(repositoriesProvider);
      if (selected != null) {
        // Statistics and recent files are read again with the versions.
        ref.invalidate(repositorySnapshotsProvider(selected));
      }
    }

    void setPaused(String? reason) {
      final key = selected?.id ?? '';
      if (_pausedForKey == key && _pausedReason == reason) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        setState(() {
          _pausedForKey = key;
          _pausedReason = reason;
        });
      });
    }

    final wide = MediaQuery.sizeOf(context).width >= 760;
    final header = widget.embedded
        ? _ToneHomeHeader(
            title: 'Backup',
            subtitle: subtitle,
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _HomeMenuButton(
                  onAddBackup: addBackupAction,
                  onRefresh: refresh,
                  repository: selected,
                  available: selected == null
                      ? false
                      : RepositoryCapabilities.describe(selected).isAvailable,
                  onOpenPlan: selected == null
                      ? null
                      : () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) =>
                                BackupPlanScreen(repository: selected),
                          ),
                        ),
                  onOpenOneTime: selected == null
                      ? null
                      : () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => BackupScreen(repository: selected),
                          ),
                        ),
                ),
              ],
            ),
          )
        : _HomeGreeting(
            hasBackups: repositories.isNotEmpty,
            subtitle: subtitle,
            onAddBackup: addBackupAction,
          );

    Widget leftColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (selected != null && _needsSignIn(storageError))
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: _ReconnectBanner(
              repository: selected,
              error: storageError!,
              onReconnected: refresh,
            ),
          ),
        if (selected != null)
          _BackupStatusCard(
            repository: selected,
            statsAsync: statsAsync,
            storageError: storageError,
            onRetry: refresh,
            onRetryFailedJob: _retryBackupJob,
            onBackUpNow: () => _backUpNow(context, ref, selected),
            onPausedChanged: setPaused,
          ),
        if (selected != null) const SizedBox(height: 20),
        if (selected != null)
          _QuickActions(
            repository: selected,
            activityBadgeCount: activeJobCount,
            onRecover: () =>
                _push(context, RestoreScreen(repository: selected)),
            onActivity: () =>
                _push(context, ActivityScreen(repository: selected)),
            onFolderSync: () =>
                _push(context, FolderSyncScreen(repository: selected)),
            onSync: () => _push(context, SyncHomeScreen(repository: selected)),
          ),
        SizedBox(height: wide ? 10 : 26),
        ToneSectionHeader(
          'Your backups',
          actionLabel: '+ New',
          onAction: addBackupAction,
        ),
        const SizedBox(height: 2),
        ToneGroupCard(
          children: [
            // A backup card grows into its detail page (container transform).
            for (final repository in repositories)
              OpenContainer<void>(
                transitionDuration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : AppMotion.page,
                closedElevation: 0,
                openElevation: 0,
                closedColor: context.mono.surface,
                openColor: context.quietCanvas,
                closedShape: const RoundedRectangleBorder(),
                closedBuilder: (context, open) => _RepositoryRow(
                  repository: repository,
                  onOpen: () {
                    _selectRepository(ref, repository);
                    open();
                  },
                ),
                openBuilder: (context, _) =>
                    RepositoryDetailScreen(repository: repository),
              ),
          ],
        ),
        const OtherDeviceBackupsSection(),
        if (!widget.embedded && selected != null && recentAsync != null) ...[
          const SizedBox(height: 32),
          _RecentFilesSection(
            filesAsync: recentAsync,
            repository: selected,
            onSeeAll: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const FilesScreen()),
            ),
          ),
        ],
      ],
    );

    final content = loading
        ? LayoutBuilder(
            builder: (context, constraints) => constraints.maxWidth >= 1200
                // The two skeleton columns need 1200 px: 520 + 280 + 400.
                ? const Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 520,
                        child: Column(
                          children: [
                            ToneSkeleton(rows: 3),
                            SizedBox(height: 24),
                            ToneSkeleton(rows: 5),
                          ],
                        ),
                      ),
                      SizedBox(width: 280),
                      SizedBox(
                        width: 400,
                        child: Column(
                          children: [
                            ToneSkeleton(rows: 3),
                            SizedBox(height: 24),
                            ToneSkeleton(rows: 4),
                          ],
                        ),
                      ),
                    ],
                  )
                : const _DashboardSkeleton(),
          )
        : repositoriesAsync.hasError
        ? ToneEmptyState(
            subject: ToneIllustrationSubject.offline,
            title: "Couldn't load backups",
            body: uiErrorMessage(
              repositoriesAsync.error!,
              fallback: 'Your backups could not be loaded. Try again.',
            ),
            actionLabel: 'Try again',
            onAction: refresh,
          )
        : repositories.isEmpty
        ? (MediaQuery.sizeOf(context).width >= toneTwoColumnBreakpoint
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 128),
                        child: Align(
                          alignment: Alignment.topLeft,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              ToneEmptyState(
                                subject: ToneIllustrationSubject.first,
                                title: 'No backups yet',
                                body: 'Create your first backup to protect your files.',
                                actionLabel: addBackupAction == null
                                    ? null
                                    : 'New backup',
                                actionIcon: 'plus',
                                onAction: addBackupAction,
                              ),
                              const OtherDeviceBackupsSection(),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 40),
                    SizedBox(
                      width: 400,
                      child: _EmptyBackupSidebar(
                        deviceName: deviceName,
                        onRecover: openEmptyRecover,
                        onActivity: openEmptyActivity,
                        onFolderSync: openEmptyFolderSync,
                        onSync: openEmptySync,
                      ),
                    ),
                  ],
                )
              : Padding(
                  padding: const EdgeInsets.only(top: 22),
                  child: Align(
                    alignment: Alignment.topLeft,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ToneEmptyState(
                          subject: ToneIllustrationSubject.first,
                          title: 'No backups yet',
                          body:
                              'Create your first backup to protect your files.',
                          actionLabel: addBackupAction == null
                              ? null
                              : 'New backup',
                          actionIcon: 'plus',
                          onAction: addBackupAction,
                        ),
                        const OtherDeviceBackupsSection(),
                      ],
                    ),
                  ),
                ))
        : LayoutBuilder(
            builder: (context, constraints) {
              // Gate on the room the content gets, not the window width.
              if (constraints.maxWidth < _sideBySideMinWidth) return leftColumn;
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(width: 520, child: leftColumn),
                  const SizedBox(width: 40),
                  Expanded(
                    child: _SelectedBackupPane(
                      repository: selected,
                      statsAsync: statsAsync,
                      onRestore: selected == null
                          ? null
                          : () => _openRestore(context, ref, selected),
                      onBackup: selected == null
                          ? null
                          : () => _openBackup(context, ref, selected),
                    ),
                  ),
                ],
              );
            },
          );

    final inlineJobIds = <String>[
      for (final job in queueState.jobs)
        if (job.isActive || job.isPaused) 'backup-${job.id}',
    ];
    return IgnoreAskPresenter(
      child: InlineJobRegistration(
        jobIds: inlineJobIds,
        child: QuietPage(
          maxWidth: 1200,
          vertical: 40,
          scrollable: false,
          child: RefreshIndicator(
            onRefresh: () async => refresh(),
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              children: [
                header,
                SizedBox(height: wide ? 30 : 16),
                content,
                const SizedBox(height: 40),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static bool _hasActiveJob(BackupQueueState state, RepositoryConfig repo) {
    return state.jobs.any(
      (job) => job.repository.id == repo.id && job.isActive,
    );
  }

  static bool _needsSignIn(Object? error) =>
      (error is FfiException && error.isRemoteAuthExpired) ||
      storageNeedsSignIn(error);

  static bool _keyMissing(Object? error) =>
      error is FfiException && error.code == 'KEY_NOT_FOUND';

  void _push(BuildContext context, Widget screen) {
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));
  }

  Future<void> _retryBackupJob(BackupQueueJob job) async {
    try {
      await ref
          .read(backupQueueControllerProvider.notifier)
          .enqueue(job.request, repository: job.repository);
    } catch (error) {
      if (!mounted) return;
      showToneToast(
        context,
        message: uiErrorMessage(error, fallback: 'The backup could not start.'),
        type: ToneToastType.error,
      );
    }
  }

  Future<void> _backUpNow(
    BuildContext context,
    WidgetRef ref,
    RepositoryConfig repository,
  ) async {
    final policy = ref.read(backupPolicyProvider(repository.id)).asData?.value;
    final hasPlan = policy != null && hasBackupPlan(policy);
    if (!hasPlan) {
      _push(
        context,
        BackupPlanScreen(repository: repository, backUpWhenSaved: true),
      );
      return;
    }
    if (ref
        .read(backupQueueControllerProvider)
        .jobs
        .any(
          (job) =>
              job.repository.id == repository.id &&
              !job.isTerminal &&
              !job.isPaused,
        )) {
      showToneToast(
        context,
        message: 'This backup is already running.',
        type: ToneToastType.info,
      );
      return;
    }
    try {
      final job = await ref
          .read(syncJobQueueProvider)
          .triggerManualJob(repositoryId: repository.id);
      if (!context.mounted) return;
      showToneToast(
        context,
        message: job.status.manualRunMessage,
        type: ToneToastType.info,
      );
    } catch (error) {
      if (!context.mounted) return;
      showToneToast(
        context,
        message: uiErrorMessage(
          error,
          fallback: "The backup didn't finish. Check the backup plan.",
        ),
        type: ToneToastType.warning,
      );
    }
  }

  /// Selects the backup before its page opens, and saves the choice in the
  /// background so the card's grow animation is not held up by the write.
  void _selectRepository(WidgetRef ref, RepositoryConfig repository) {
    ref.read(selectedRepositoryIdProvider.notifier).set(repository.id);
    unawaited(_saveSelection(ref, repository.id));
  }

  Future<void> _saveSelection(WidgetRef ref, String repositoryId) async {
    try {
      await ref
          .read(repositoryConfigServiceProvider)
          .setSelectedRepositoryId(repositoryId);
    } catch (error) {
      debugPrint('[DashboardScreen] could not save selected backup: $error');
    }
  }

  Future<void> _openRestore(
    BuildContext context,
    WidgetRef ref,
    RepositoryConfig repository,
  ) async {
    await ref
        .read(repositoryConfigServiceProvider)
        .setSelectedRepositoryId(repository.id);
    if (!context.mounted) return;
    _push(context, RestoreScreen(repository: repository));
  }

  Future<void> _openBackup(
    BuildContext context,
    WidgetRef ref,
    RepositoryConfig repository,
  ) async {
    await ref
        .read(repositoryConfigServiceProvider)
        .setSelectedRepositoryId(repository.id);
    if (!context.mounted) return;
    _push(context, BackupScreen(repository: repository));
  }
}

class _ToneHomeHeader extends StatelessWidget {
  const _ToneHomeHeader({
    required this.title,
    required this.subtitle,
    this.trailing,
  });

  final String title;
  final String subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final wide = MediaQuery.sizeOf(context).width >= 760;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Semantics(
                header: true,
                child: Text(
                  title,
                  style: wide
                      ? context.toneTabTitle.copyWith(
                          fontSize: 30,
                          height: 36 / 30,
                        )
                      : context.toneTabTitle,
                ),
              ),
            ),
            if (trailing != null) trailing!,
          ],
        ),
        SizedBox(height: wide ? 4 : 8),
        Text(
          subtitle,
          style: TextStyle(
            fontFamily: 'Inter',
            fontSize: 13,
            height: 18 / 13,
            color: mono.muted,
          ),
        ),
      ],
    );
  }
}

class _HomeMenuButton extends StatelessWidget {
  const _HomeMenuButton({
    required this.onAddBackup,
    required this.onRefresh,
    required this.repository,
    required this.available,
    this.onOpenPlan,
    this.onOpenOneTime,
  });

  final VoidCallback? onAddBackup;
  final VoidCallback onRefresh;
  final RepositoryConfig? repository;
  final bool available;
  final VoidCallback? onOpenPlan;
  final VoidCallback? onOpenOneTime;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      tooltip: 'More',
      padding: EdgeInsets.zero,
      color: context.mono.sheet,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(ToneRadius.card),
        side: BorderSide(color: context.mono.line),
      ),
      child: Padding(
        padding: const EdgeInsets.only(top: 10, left: 8),
        child: QuietIcon('ellipsis', size: 22, color: context.mono.ink),
      ),
      onSelected: (value) {
        switch (value) {
          case 'add':
            onAddBackup?.call();
          case 'refresh':
            onRefresh();
          case 'plan':
            onOpenPlan?.call();
          case 'one-time':
            onOpenOneTime?.call();
        }
      },
      itemBuilder: (_) => [
        if (repository != null)
          const PopupMenuItem(value: 'plan', child: Text('Backup plan')),
        if (repository != null && available)
          const PopupMenuItem(
            value: 'one-time',
            child: Text('One-time backup'),
          ),
        if (onAddBackup != null)
          const PopupMenuItem(value: 'add', child: Text('Add location')),
        const PopupMenuItem(value: 'refresh', child: Text('Refresh')),
      ],
    );
  }
}

class _BackupStatusCard extends ConsumerStatefulWidget {
  const _BackupStatusCard({
    required this.repository,
    required this.statsAsync,
    required this.storageError,
    required this.onRetry,
    required this.onRetryFailedJob,
    required this.onBackUpNow,
    this.onPausedChanged,
  });

  final RepositoryConfig repository;
  final AsyncValue<DashboardStats>? statsAsync;

  /// Why the storage could not be opened the last time, or null.
  final Object? storageError;
  final VoidCallback onRetry;
  final ValueChanged<BackupQueueJob> onRetryFailedJob;
  final VoidCallback onBackUpNow;
  final ValueChanged<String?>? onPausedChanged;

  @override
  ConsumerState<_BackupStatusCard> createState() => _BackupStatusCardState();
}

class _BackupStatusCardState extends ConsumerState<_BackupStatusCard> {
  Future<String?>? _pausedFuture;
  String? _pausedPolicyKey;

  /// "Always skip these files": appends the paths to Never back up and lets
  /// the card refresh.
  Future<void> _alwaysSkip(List<String> paths) async {
    if (paths.isEmpty) return;
    try {
      await ref
          .read(backupExcludeRulesEditorProvider)
          .skipPaths(widget.repository, paths);
      ref.invalidate(repositoriesProvider);
      ref.invalidate(latestBackupRunProvider(widget.repository.id));
    } on Object catch (error) {
      debugPrint('[BackupStatusCard] always-skip failed: $error');
      if (!mounted) return;
      showToneToast(
        context,
        message: 'Your changes were not saved. Try again.',
        type: ToneToastType.error,
        icon: 'triangle-alert',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final brightness = Theme.of(context).brightness;
    final repository = widget.repository;
    final availability = RepositoryCapabilities.describe(repository);
    final statsAsync = widget.statsAsync;
    final stats = statsAsync?.value;
    final count = stats?.totalSnapshots;
    final hasVersions = count != null && count > 0;
    final loading = (statsAsync?.isLoading ?? false) || statsAsync == null;
    // While it is tried again the card says so, not the error of before.
    final storageError = loading ? null : widget.storageError;
    final failed = storageError != null;
    final needsSignIn = _DashboardScreenState._needsSignIn(storageError);
    final queueState = ref.watch(backupQueueControllerProvider);
    final policyAsync = ref.watch(backupPolicyProvider(repository.id));
    final policy = policyAsync.asData?.value;
    final hasPlan = policy != null && hasBackupPlan(policy);
    final icloud = ref.watch(icloudDownloadControllerProvider);
    final storageStatus = ref.watch(storageAccessControllerProvider).value;
    final folderStatuses =
        ref.watch(folderPermissionsControllerProvider).asData?.value ??
        const <String, FolderAccessStatus>{};

    BackupQueueJob? activeJob;
    for (final job in queueState.jobs.reversed) {
      if (job.repository.id == repository.id && job.isActive) {
        activeJob = job;
        break;
      }
    }
    BackupQueueJob? pausedJob;
    for (final job in queueState.jobs.reversed) {
      if (job.repository.id == repository.id && job.isPaused) {
        pausedJob = job;
        break;
      }
    }
    final failedJob = _failedJob(ref, queueState, repository.id);
    // A failure from before the app was opened is only in the run records.
    final runFailed = _lastRunFailed(ref, queueState, repository.id);
    final runTimes = ref.watch(
      backupRunTimesProvider(repository.id).select((it) => it.value),
    );
    ref.listen(
      backupRunTimesProvider(repository.id).select((it) => it.value),
      (_, _) => ref.invalidate(latestBackupRunProvider(repository.id)),
    );
    final overdue = overdueBackup(
      policy,
      lastGood: runTimes?.good ?? stats?.lastBackupTime,
    );
    // The skipped card follows the newest finished run, so it
    // survives a restart and clears after a clean run or "Always skip".
    final latestRun = ref
        .watch(latestBackupRunProvider(repository.id))
        .asData
        ?.value;
    final excludedPaths = {
      for (final entry in repository.excludeRules.entries) entry.value,
    };
    final pendingSkipped = latestRun?.skipped
        .where((item) => !excludedPaths.contains(item.path))
        .toList(growable: false);
    final showSkipped =
        latestRun != null &&
        latestRun.hasSkippedFiles &&
        (latestRun.skipped.isEmpty || (pendingSkipped?.isNotEmpty ?? false));
    final failedError = failedJob?.error is FfiException
        ? failedJob!.error as FfiException
        : null;
    final permissionBlocked =
        storageStatus?.isNeedsAccess == true ||
        failedError?.code == 'PERMISSION_DENIED';
    final lostFolderPath = _lostFolderPath(policy, folderStatuses);
    final icloudForThisRepository =
        icloud.running &&
        pausedJob == null &&
        (activeJob == null || activeJob.repository.id == repository.id);

    if (widget.storageError != null) {
      // The storage may be back when the network is.
      ref.listen(deviceConditionChangesProvider, (_, _) => widget.onRetry());
    }
    if (policy != null) {
      // Asked again when the charger or the network changes.
      final hasRule =
          policy.batteryAware ||
          policy.chargingOnly ||
          policy.network != NetworkConstraint.any;
      final conditions = hasRule
          ? ref.watch(deviceConditionChangesProvider).value
          : null;
      final policyKey =
          '${repository.id}:${policy.batteryAware}:${policy.chargingOnly}:${policy.network.name}:$conditions';
      if (_pausedPolicyKey != policyKey) {
        _pausedPolicyKey = policyKey;
        _pausedFuture = ref
            .read(deviceConditionsProvider)
            .blockedReason(
              batteryAware: policy.batteryAware,
              chargingOnly: policy.chargingOnly,
              network: policy.network,
            );
      }
    } else {
      _pausedFuture = null;
      _pausedPolicyKey = null;
    }

    return FutureBuilder<String?>(
      future: _pausedFuture,
      builder: (context, snapshot) {
        final pausedReason = snapshot.data;
        if (policy != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) widget.onPausedChanged?.call(pausedReason);
          });
        }
        final paused =
            activeJob == null &&
            !runFailed &&
            pausedReason != null &&
            availability.isAvailable &&
            !failed;
        final isOffline = !availability.isAvailable || (failed && !needsSignIn);

        final Color labelColor;
        final String label;
        final String title;
        final String sub;
        final ToneRole glowRole;
        ToneIllustrationSubject? art;
        var skippedArt = false;
        var permissionSub = false;
        final String? buttonLabel;
        final String? buttonIcon;
        final VoidCallback? buttonAction;
        final String? secondaryButtonLabel;
        final String? secondaryButtonIcon;
        final VoidCallback? secondaryButtonAction;
        final double? progressValue;
        var primaryButtonHeight = 40.0;

        if (icloudForThisRepository) {
          glowRole = ToneRole.device;
          label = 'Backing up';
          labelColor = ToneRole.device.accent(brightness);
          title = 'Getting files\nfrom iCloud';
          sub = icloud.total > 0
              ? '${icloud.downloaded} of ${icloud.total} downloaded'
              : 'Downloading files';
          art = ToneIllustrationSubject.sync;
          buttonLabel = 'Pause';
          buttonIcon = 'pause';
          final icloudJobId = activeJob?.id;
          buttonAction = () => icloudJobId != null
              ? ref
                    .read(backupQueueControllerProvider.notifier)
                    .pause(icloudJobId)
              : ref.read(icloudDownloadControllerProvider.notifier).cancel();
          secondaryButtonLabel = null;
          secondaryButtonIcon = null;
          secondaryButtonAction = null;
          progressValue = icloud.total > 0
              ? (icloud.downloaded / icloud.total).clamp(0.0, 1.0)
              : null;
        } else if (permissionBlocked) {
          final copy = fileAccessOffCardCopy();
          glowRole = ToneRole.amber;
          label = copy.label!;
          labelColor = ToneRole.amber.accent(brightness);
          title = 'File access\nis off';
          sub = 'Allow it again to keep\nbacking up.';
          art = ToneIllustrationSubject.locked;
          buttonLabel = copy.actionLabel;
          buttonIcon = 'folder-cog';
          buttonAction = storageStatus?.isPermanentlyDenied == true
              ? () => ref
                    .read(storageAccessControllerProvider.notifier)
                    .openAppSettings()
              : () => ref
                    .read(storageAccessControllerProvider.notifier)
                    .requestAccess();
          secondaryButtonLabel = null;
          secondaryButtonIcon = null;
          secondaryButtonAction = null;
          progressValue = null;
        } else if (lostFolderPath != null) {
          final subject = friendlyFolderName(lostFolderPath);
          final isIPhone =
              !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
          final copy = isIPhone
              ? iphoneFolderLostCardCopy(subject)
              : macFolderLostCardCopy(subject);
          glowRole = ToneRole.amber;
          label = copy.label!;
          labelColor = ToneRole.amber.accent(brightness);
          title = 'Choose the\nfolder again';
          sub = copy.message;
          art = ToneIllustrationSubject.locked;
          buttonLabel = copy.actionLabel;
          buttonIcon = 'folder';
          buttonAction = () => unawaited(_renewFolder(lostFolderPath));
          secondaryButtonLabel = null;
          secondaryButtonIcon = null;
          secondaryButtonAction = null;
          progressValue = null;
        } else if (activeJob != null) {
          glowRole = ToneRole.device;
          label = 'Backing up';
          labelColor = ToneRole.device.accent(brightness);
          title = 'Backing up\n${activeJob.repository.name}';
          final filesTotal = activeJob.progress.totalFiles;
          final filesDone = activeJob.progress.filesDone;
          final parts = <String>[];
          if (filesTotal > 0) {
            parts.add('$filesDone of $filesTotal files');
          } else {
            parts.add(activeJob.status.label);
          }
          final remaining = activeJob.progress.secondsRemaining;
          if (remaining > 0) {
            parts.add(
              '${TransferFormatters.formatDurationSeconds(remaining)} left',
            );
          }
          sub = parts.join('\n');
          art = ToneIllustrationSubject.sync;
          buttonLabel = 'Back up now';
          buttonIcon = 'hard-drive-upload';
          buttonAction = widget.onBackUpNow;
          secondaryButtonLabel = null;
          secondaryButtonIcon = null;
          secondaryButtonAction = null;
          progressValue = activeJob.activeProgressValue;
        } else if (pausedJob != null) {
          final progress = pausedJob.progress;
          glowRole = ToneRole.amber;
          label = 'Paused';
          labelColor = ToneRole.amber.accent(brightness);
          title = 'Backup paused\n${repository.name}';
          sub = progress.totalFiles > 0
              ? '${progress.filesDone} of ${progress.totalFiles} files'
              : 'Resume to continue.';
          art = ToneIllustrationSubject.paused;
          buttonLabel = 'Resume';
          buttonIcon = 'play';
          buttonAction = () => ref
              .read(backupQueueControllerProvider.notifier)
              .resume(pausedJob!.id);
          secondaryButtonLabel = 'Cancel';
          secondaryButtonIcon = 'x';
          secondaryButtonAction = () => ref
              .read(backupQueueControllerProvider.notifier)
              .cancel(pausedJob!.id);
          progressValue = progress.totalBytes > 0 || progress.totalFiles > 0
              ? pausedJob.activeProgressValue
              : null;
        } else if (failedJob != null &&
            failedError?.code == 'SOURCE_UNREADABLE') {
          permissionSub = true;
          glowRole = ToneRole.rose;
          label = 'Backup stopped';
          labelColor = ToneRole.rose.accent(brightness);
          title = "A folder can't\nbe read";
          sub = 'Nothing was saved.\n${repository.name}';
          art = ToneIllustrationSubject.error;
          buttonLabel = 'View folder';
          buttonIcon = 'folder';
          final unreadableFolders =
              failedError?.unreadable ?? const <BackupPathIssue>[];
          buttonAction = () => showUnreadableFoldersSheet(
            context,
            unreadable: unreadableFolders,
            onTryAgain: () => widget.onRetryFailedJob(failedJob),
            onChangeFolders: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => BackupPlanScreen(repository: repository),
              ),
            ),
          );
          secondaryButtonLabel = null;
          secondaryButtonIcon = null;
          secondaryButtonAction = null;
          progressValue = null;
        } else if (failedJob != null && failedError?.code == 'SOURCE_EMPTY') {
          permissionSub = true;
          glowRole = ToneRole.amber;
          label = 'Nothing saved';
          labelColor = ToneRole.amber.accent(brightness);
          final excluded = failedError!.allExcluded;
          title = excluded
              ? 'Your filters\nexclude every file'
              : 'This folder\nhas no files';
          sub = excluded
              ? '${repository.name}. Change the\nfilters to back up.'
              : '${repository.name}. Choose a folder\nthat contains files.';
          art = excluded
              ? ToneIllustrationSubject.search
              : ToneIllustrationSubject.files;
          buttonLabel = excluded ? 'Edit filters' : 'Choose folder';
          buttonIcon = excluded ? 'list-filter' : 'folder';
          buttonAction = () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => BackupPlanScreen(repository: repository),
            ),
          );
          secondaryButtonLabel = null;
          secondaryButtonIcon = null;
          secondaryButtonAction = null;
          progressValue = null;
        } else if (runFailed) {
          glowRole = ToneRole.rose;
          label = 'Backup failed';
          labelColor = ToneRole.rose.accent(brightness);
          title = 'Back up again to\nretry this run';
          sub = 'The run stopped before\nit finished.';
          art = ToneIllustrationSubject.error;
          buttonLabel = 'Retry';
          buttonIcon = 'refresh-cw';
          buttonAction = failedJob == null
              ? widget.onBackUpNow
              : () => widget.onRetryFailedJob(failedJob);
          secondaryButtonLabel = null;
          secondaryButtonIcon = null;
          secondaryButtonAction = null;
          progressValue = null;
        } else if (paused) {
          glowRole = ToneRole.amber;
          label = 'Paused';
          labelColor = ToneRole.amber.accent(brightness);
          final wifi = pausedReason.toLowerCase().contains('wi-fi');
          title = wifi
              ? 'Backups paused\non Wi-Fi'
              : 'Backups paused\non battery';
          sub = wifi
              ? 'Skipped until Wi-Fi\nis back.'
              : 'Skipped while\nthe battery is low.';
          art = ToneIllustrationSubject.paused;
          buttonLabel = 'Back up now';
          buttonIcon = 'hard-drive-upload';
          buttonAction = widget.onBackUpNow;
          secondaryButtonLabel = null;
          secondaryButtonIcon = null;
          secondaryButtonAction = null;
          progressValue = null;
        } else if (isOffline) {
          permissionSub = true;
          final localNetworkDenied =
              failedError?.code == 'LOCAL_NETWORK_DENIED' ||
              (storageError is FfiException &&
                  storageError.code == 'LOCAL_NETWORK_DENIED');
          // Signing out takes the keys along; the storage itself is there.
          final keyMissing =
              availability.isAvailable &&
              _DashboardScreenState._keyMissing(storageError);
          glowRole = ToneRole.amber;
          label = keyMissing ? 'No key' : 'Offline';
          labelColor = ToneRole.amber.accent(brightness);
          if (localNetworkDenied) {
            title = "${repository.name} can't\nbe reached";
            sub = 'Check that it is on.\nAllow Local Network in Settings.';
            art = ToneIllustrationSubject.offline;
            buttonLabel = 'Open settings';
            buttonIcon = 'settings';
            buttonAction = () => unawaited(openLocalNetworkSettings());
            secondaryButtonLabel = 'Retry';
            secondaryButtonIcon = 'refresh-cw';
            secondaryButtonAction = widget.onRetry;
          } else {
            title = !availability.isAvailable
                ? 'Unavailable\nin this app'
                : keyMissing
                ? 'No key on\nthis device'
                : "${repository.name} can't\nbe reached";
            sub = !availability.isAvailable
                ? (availability.reason ??
                      'Open this on the device that created it.')
                : keyMissing
                ? 'Sign in, or connect\nthis backup again.'
                : "Retries when it's back\nonline.";
            art = ToneIllustrationSubject.offline;
            buttonLabel = 'Retry';
            buttonIcon = 'refresh-cw';
            buttonAction = widget.onRetry;
            secondaryButtonLabel = null;
            secondaryButtonIcon = null;
            secondaryButtonAction = null;
          }
          progressValue = null;
        } else if (loading) {
          glowRole = ToneRole.cloud;
          label = 'Checking';
          labelColor = ToneRole.cloud.accent(brightness);
          title = 'Checking\nbackup…';
          sub = 'Reading this backup…';
          art = ToneIllustrationSubject.sync;
          buttonLabel = null;
          buttonIcon = null;
          buttonAction = null;
          secondaryButtonLabel = null;
          secondaryButtonIcon = null;
          secondaryButtonAction = null;
          progressValue = null;
        } else if (overdue != null) {
          glowRole = ToneRole.amber;
          label = 'Overdue';
          labelColor = ToneRole.amber.accent(brightness);
          title = 'No backup for\n${_ageWords(overdue)}';
          sub = 'This backup should run\n${_rhythmWords(policy!)}.';
          art = ToneIllustrationSubject.paused;
          buttonLabel = 'Back up now';
          buttonIcon = 'hard-drive-upload';
          buttonAction = widget.onBackUpNow;
          secondaryButtonLabel = null;
          secondaryButtonIcon = null;
          secondaryButtonAction = null;
          progressValue = null;
        } else if (showSkipped) {
          permissionSub = true;
          skippedArt = true;
          glowRole = ToneRole.amber;
          label = 'Files skipped';
          labelColor = ToneRole.amber.accent(brightness);
          title = skippedCardTitle(latestRun.skippedCount);
          sub = skippedCardSubtitle(
            formatFriendlyDateTime(latestRun.finishedAt),
            repository.name,
          );
          buttonLabel = 'View files';
          buttonIcon = 'list';
          buttonAction = () => showSkippedFilesSheet(
            context,
            skipped: latestRun.skipped,
            skippedCount: latestRun.skippedCount,
            backupName: repository.name,
            onTryAgain: widget.onBackUpNow,
            onAlwaysSkip: () => _alwaysSkip(
              latestRun.skipped
                  .map((item) => item.path)
                  .toList(growable: false),
            ),
          );
          secondaryButtonLabel = null;
          secondaryButtonIcon = null;
          secondaryButtonAction = null;
          progressValue = null;
        } else if (needsSignIn) {
          glowRole = ToneRole.amber;
          label = 'Not checked';
          labelColor = ToneRole.amber.accent(brightness);
          title = 'Reconnect to\ncheck this backup';
          sub = 'Syncter cannot open\nits storage.';
          art = ToneIllustrationSubject.signin;
          buttonLabel = 'Back up now';
          buttonIcon = 'hard-drive-upload';
          buttonAction = widget.onBackUpNow;
          secondaryButtonLabel = null;
          secondaryButtonIcon = null;
          secondaryButtonAction = null;
          progressValue = null;
          primaryButtonHeight = 44;
        } else if (hasVersions) {
          glowRole = ToneRole.cloud;
          label = 'Protected';
          labelColor = mono.ok;
          title = 'Your files\nare protected';
          sub = _lastBackupLine(stats);
          art = ToneIllustrationSubject.protected;
          buttonLabel = 'Back up now';
          buttonIcon = 'hard-drive-upload';
          buttonAction = widget.onBackUpNow;
          secondaryButtonLabel = null;
          secondaryButtonIcon = null;
          secondaryButtonAction = null;
          progressValue = null;
          primaryButtonHeight = 44;
        } else {
          glowRole = ToneRole.cloud;
          label = 'No versions yet';
          labelColor = mono.muted;
          title = 'Run a backup to\nprotect your files';
          sub = 'Run a backup to create your first version.';
          art = ToneIllustrationSubject.first;
          buttonLabel = hasPlan ? 'Back up now' : 'Choose what to back up';
          buttonIcon = 'hard-drive-upload';
          buttonAction = widget.onBackUpNow;
          secondaryButtonLabel = null;
          secondaryButtonIcon = null;
          secondaryButtonAction = null;
          progressValue = null;
        }

        return ToneGlowCard(
          role: glowRole,
          glowAlignment: const Alignment(1.18, -0.05),
          glowRadius: 150,
          padding: EdgeInsets.zero,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final wideCard = constraints.maxWidth >= 460;
              const permissionButtons = {
                'Allow access',
                'Allow',
                'Choose folder',
                'View folder',
                'View files',
                'Edit filters',
                'Open settings',
              };
              final desiredButtonWidth =
                  buttonLabel == 'Retry' ||
                      buttonLabel == 'Resume' ||
                      buttonLabel == 'Cancel' ||
                      buttonLabel == 'Pause'
                  ? 110.0
                  : buttonLabel != null &&
                        permissionButtons.contains(buttonLabel)
                  ? (wideCard ? 60.0 : 46.0) + 9.2 * buttonLabel.length
                  : buttonLabel == 'Choose what to back up'
                  ? 196.0
                  : wideCard
                  ? 180.0
                  : 156.0;
              final cardWidth = constraints.maxWidth;
              final desiredArt = wideCard
                  ? 170.0
                  : (cardWidth * 0.44).clamp(120.0, 170.0);
              final maxArt = cardWidth - 20 - desiredButtonWidth - 12;
              final artSize = maxArt < desiredArt
                  ? maxArt.clamp(72.0, desiredArt)
                  : desiredArt;
              final textWidth = (cardWidth - artSize - 20 - 14).clamp(
                96.0,
                cardWidth - 40,
              );
              final shownSub = wideCard
                  ? sub.replaceAll(
                      '\n',
                      activeJob != null || permissionSub ? ' · ' : ' ',
                    )
                  : sub;
              final twoLineSub = shownSub.contains('\n');
              final gapAfterSub = progressValue != null
                  ? (wideCard ? 13.0 : 10.0)
                  : (wideCard || !twoLineSub ? 11.0 : 18.0);
              return Stack(
                children: [
                  Positioned(
                    right: wideCard ? 30 : 10,
                    top: wideCard ? 30 : 40,
                    child: IgnorePointer(
                      child: skippedArt
                          ? SkippedIllustration(size: artSize)
                          : ToneIllustration(art!, size: artSize),
                    ),
                  ),
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: wideCard ? 200 : 196,
                    ),
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        wideCard ? 24 : 20,
                        wideCard ? 25 : 21,
                        12,
                        0,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            children: [
                              Container(
                                width: 7,
                                height: 7,
                                decoration: BoxDecoration(
                                  color: labelColor,
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 7),
                              Flexible(
                                child: Text(
                                  label.toUpperCase(),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: context.toneSectionLabel.copyWith(
                                    color: labelColor,
                                    fontSize: 10,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          SizedBox(height: wideCard ? 9 : 11),
                          SizedBox(
                            width: cardWidth - 40,
                            child: Text(
                              title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: wideCard
                                  ? context.toneCardTitle.copyWith(
                                      fontSize: 23,
                                      height: 28 / 23,
                                    )
                                  : context.toneCardTitle,
                            ),
                          ),
                          SizedBox(height: wideCard ? 8 : 4),
                          SizedBox(
                            width: textWidth,
                            child: Text(
                              shownSub,
                              style: TextStyle(
                                fontFamily: 'Inter',
                                fontSize: 13,
                                height: 17 / 13,
                                color: mono.muted,
                              ),
                            ),
                          ),
                          SizedBox(height: gapAfterSub),
                          if (progressValue != null) ...[
                            SizedBox(
                              width: wideCard
                                  ? 200
                                  : (textWidth < 150 ? textWidth : 150),
                              child: ToneProgressBar(
                                value: progressValue,
                                role: glowRole,
                                height: 4,
                                backgroundColor: mono.surface,
                              ),
                            ),
                            SizedBox(height: wideCard ? 8 : 4),
                          ],
                          if (buttonLabel != null)
                            SizedBox(
                              width: desiredButtonWidth > textWidth
                                  ? textWidth
                                  : desiredButtonWidth,
                              child: ToneButton(
                                label: buttonLabel,
                                icon: buttonIcon,
                                compact: true,
                                height: primaryButtonHeight,
                                expand: true,
                                onPressed: buttonAction,
                              ),
                            ),
                          if (secondaryButtonLabel != null) ...[
                            const SizedBox(height: 8),
                            SizedBox(
                              width: desiredButtonWidth > textWidth
                                  ? textWidth
                                  : desiredButtonWidth,
                              child: ToneButton(
                                label: secondaryButtonLabel,
                                icon: secondaryButtonIcon,
                                kind: ToneButtonKind.quiet,
                                compact: true,
                                expand: true,
                                onPressed: secondaryButtonAction,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        );
      },
    );
  }

  Future<void> _renewFolder(String oldPath) async {
    final isIPhone = !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
    try {
      String? newPath;
      if (isIPhone) {
        final status = await ref
            .read(folderPermissionsControllerProvider.notifier)
            .pickFolder();
        newPath = status?.path;
      } else {
        final dir = await FilePicker.getDirectoryPath(
          dialogTitle: 'Choose ${friendlyFolderName(oldPath)}',
        );
        if (dir != null && mounted) {
          newPath = dir;
          await ref
              .read(folderPermissionsControllerProvider.notifier)
              .remember(dir);
        }
      }
      if (newPath == null || !mounted) return;
      final policies = ref.read(syncPolicyServiceProvider);
      final current = await policies.getPolicy(widget.repository.id);
      final sources = [
        for (final source in current.syncSources)
          source == oldPath ? newPath : source,
      ];
      await policies.savePolicy(
        widget.repository.id,
        withBackupPlan(
          current,
          folders: sources,
          frequency: BackupFrequency.of(current),
        ),
      );
      await ref
          .read(backupSettingsWriterProvider)
          .writeSaved(widget.repository.id);
      if (!kIsWeb) {
        try {
          ref.read(schedulerTransportProvider).wake();
        } on Object catch (error) {
          debugPrint('[BackupStatus] scheduler wake failed: $error');
        }
      }
      ref.invalidate(backupPolicyProvider(widget.repository.id));
    } on Object catch (error) {
      debugPrint('[BackupStatus] folder renewal not saved: $error');
      if (!mounted) return;
      showToneToast(
        context,
        message: "Couldn't save the folder. Choose it again.",
        type: ToneToastType.error,
      );
    }
  }
}

String? _lostFolderPath(
  SyncPolicy? policy,
  Map<String, FolderAccessStatus> statuses,
) {
  if (policy == null) return null;
  for (final source in policy.syncSources) {
    final status = statuses[source];
    if (status != null && status.needsRenewal) return source;
  }
  return null;
}

/// Whether the newest backup run of a backup failed: this session's queue, or
/// the records of the runs before the app was opened.
bool _lastRunFailed(
  WidgetRef ref,
  BackupQueueState queueState,
  String repositoryId,
) {
  final recorded = ref.watch(
    backupRunTimesProvider(repositoryId)
        .select((times) => times.value?.lastRunFailed ?? false),
  );
  return recorded || _failedJob(ref, queueState, repositoryId) != null;
}

/// This session's newest finished run when it failed and no later run, for
/// example one of the background service, went well.
BackupQueueJob? _failedJob(
  WidgetRef ref,
  BackupQueueState queueState,
  String repositoryId,
) {
  final good = ref.watch(
    backupRunTimesProvider(repositoryId).select((times) => times.value?.good),
  );
  final latest = _latestTerminalJob(queueState, repositoryId);
  if (latest?.status != BackupQueueJobStatus.failed) return null;
  final finished = latest!.finishedAt;
  final superseded = good != null && finished != null && good.isAfter(finished);
  return superseded ? null : latest;
}

/// "5 hours", "4 days", "3 weeks".
String _ageWords(Duration age) {
  if (age.inHours < 48) return '${age.inHours} hours';
  if (age.inDays < 14) return '${age.inDays} days';
  return '${age.inDays ~/ 7} weeks';
}

String _rhythmWords(SyncPolicy policy) =>
    switch (policy.cronExpression?.trim()) {
      '@hourly' => 'every hour',
      '@weekly' => 'every week',
      _ => 'every day',
    };

String _lastBackupLine(DashboardStats? stats) {
  final time = stats?.lastBackupTime;
  if (time != null) {
    final friendly = formatFriendlyDateTime(time);
    final lower = friendly.isEmpty
        ? friendly
        : '${friendly[0].toLowerCase()}${friendly.substring(1)}';
    return 'Last backup $lower';
  }
  final days = stats?.daysSinceLastBackup;
  if (days == null || days < 0) return 'No backups yet';
  if (days == 0) return 'Last backup today';
  if (days == 1) return 'Last backup yesterday';
  return 'Last backup $days days ago';
}

/// Desktop empty state: the Quick actions list and a Backup context
/// card in the right sidebar, with no backup selected.
class _EmptyBackupSidebar extends StatelessWidget {
  const _EmptyBackupSidebar({
    required this.deviceName,
    required this.onRecover,
    required this.onActivity,
    required this.onFolderSync,
    required this.onSync,
  });

  final String deviceName;
  final VoidCallback onRecover;
  final VoidCallback onActivity;
  final VoidCallback onFolderSync;
  final VoidCallback onSync;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    Widget factRow(String label) => SizedBox(
      height: 44,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            Text(
              label,
              style: TextStyle(
                fontFamily: 'Inter',
                fontSize: 12.5,
                height: 16 / 12.5,
                color: mono.muted,
              ),
            ),
            const Spacer(),
            Text(
              '—',
              style: TextStyle(
                fontFamily: 'Inter',
                fontSize: 13,
                height: 18 / 13,
                color: mono.ink,
              ),
            ),
          ],
        ),
      ),
    );
    final actions = [
      (ToneRole.teal, 'rotate-ccw', 'Recover', onRecover),
      (ToneRole.amber, 'history', 'Activity', onActivity),
      (ToneRole.violet, 'folders', 'Folder sync', onFolderSync),
      (ToneRole.cloud, 'refresh-cw', 'Sync', onSync),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const ToneSectionHeader('Quick actions'),
        const SizedBox(height: 8),
        ToneGroupCard(
          children: [
            for (final (role, icon, name, onTap) in actions)
              ToneListRow(
                title: name,
                leading: ToneTile(role: role, icon: icon, size: 40),
                showChevron: true,
                onTap: onTap,
              ),
          ],
        ),
        const SizedBox(height: 24),
        const ToneSectionHeader('Backup'),
        const SizedBox(height: 8),
        ToneGroupCard(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                children: [
                  const ToneTile(
                    role: ToneRole.device,
                    icon: 'laptop',
                    size: 40,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          deviceName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.toneRowTitle,
                        ),
                        const SizedBox(height: 1),
                        Text(
                          'This device · No backup yet',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.toneBody.copyWith(fontSize: 12.5),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            factRow('Versions'),
            factRow('Last backup'),
            factRow('Size'),
            factRow('Saved'),
          ],
        ),
      ],
    );
  }
}

class _QuickActions extends StatelessWidget {
  const _QuickActions({
    required this.repository,
    required this.activityBadgeCount,
    required this.onRecover,
    required this.onActivity,
    required this.onFolderSync,
    required this.onSync,
  });

  final RepositoryConfig repository;
  final int activityBadgeCount;
  final VoidCallback onRecover;
  final VoidCallback onActivity;
  final VoidCallback onFolderSync;
  final VoidCallback onSync;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final items = [
      (ToneRole.teal, 'rotate-ccw', 'Recover', onRecover),
      (ToneRole.amber, 'history', 'Activity', onActivity),
      (ToneRole.violet, 'folders', 'Folder sync', onFolderSync),
      (ToneRole.cloud, 'refresh-cw', 'Sync', onSync),
    ];
    return Row(
      children: [
        for (final (role, icon, name, onTap) in items)
          Expanded(
            child: Semantics(
              button: true,
              label: name,
              onTap: onTap,
              excludeSemantics: true,
              child: InkWell(
                onTap: onTap,
                borderRadius: BorderRadius.circular(12),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Column(
                    children: [
                      Stack(
                        clipBehavior: Clip.none,
                        children: [
                          ToneTile(role: role, icon: icon, size: 52),
                          if (name == 'Activity' && activityBadgeCount > 0)
                            Positioned(
                              left: 40,
                              top: -8,
                              child: ToneBadge('$activityBadgeCount'),
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Text(
                        name,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontFamily: 'Inter',
                          fontSize: 12.5,
                          height: 16 / 12.5,
                          color: mono.muted,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _ReconnectBanner extends ConsumerWidget {
  const _ReconnectBanner({
    required this.repository,
    required this.error,
    required this.onReconnected,
  });

  final RepositoryConfig repository;

  /// Why the storage has to be connected again.
  final Object error;
  final VoidCallback onReconnected;

  String get _reconnectLabel {
    return switch (storageKindOf(repository)) {
      'google' => 'Reconnect Google Drive',
      'onedrive' => 'Reconnect OneDrive',
      'dropbox' => 'Reconnect Dropbox',
      _ => 'Reconnect',
    };
  }

  bool get _expired =>
      error is FfiException && (error as FfiException).isRemoteAuthExpired;

  /// Null for a sign-in that expired, which has its own words.
  UiErrorCopy? get _otherReason => _expired ? null : uiErrorCopy(error);

  String get _title => _expired
      ? 'Reconnect Cloud Account'
      : _otherReason?.title ?? 'The storage refused the sign-in';

  Future<void> _openSheet(BuildContext context, WidgetRef ref) async {
    await showToneSheet<void>(
      context,
      title: _title,
      builder: (sheetContext) {
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              _otherReason?.message ?? 'Cloud access for this backup has expired. Reconnect the account to keep browsing this version without leaving the current screen.',
              style: sheetContext.toneBody,
            ),
            const SizedBox(height: 24),
            ToneButton(
              label: _reconnectLabel,
              icon: 'link',
              expand: true,
              onPressed: () {
                Navigator.of(sheetContext).pop();
                _startReconnect(context, ref);
              },
            ),
            const SizedBox(height: 8),
            ToneButton(
              label: 'Not now',
              kind: ToneButtonKind.quiet,
              expand: true,
              onPressed: () => Navigator.of(sheetContext).pop(),
            ),
          ],
        );
      },
    );
  }

  Future<void> _startReconnect(BuildContext context, WidgetRef ref) async {
    final updated = await Navigator.of(context).push<RepositoryConfig>(
      MaterialPageRoute(
        builder: (_) => SetupScreen(reconnectRepository: repository),
      ),
    );
    if (!context.mounted) return;
    if (updated != null) onReconnected();
    ref.invalidate(repositoriesProvider);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ToneBanner(
      role: ToneRole.amber,
      title: _title,
      icon: 'key-round',
      actionLabel: 'Reconnect',
      onAction: () => _openSheet(context, ref),
    );
  }
}

class _RepositoryRow extends ConsumerWidget {
  const _RepositoryRow({required this.repository, required this.onOpen});

  final RepositoryConfig repository;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final availability = RepositoryCapabilities.describe(repository);
    final isAvailable = availability.isAvailable;
    final isRouteCurrent = ModalRoute.of(context)?.isCurrent ?? true;
    final statsAsync = isRouteCurrent && isAvailable
        ? ref.watch(repositoryStatsProvider(repository))
        : null;
    final queueState = ref.watch(backupQueueControllerProvider);
    final policy = ref.watch(backupPolicyProvider(repository.id)).asData?.value;
    final folderStatuses =
        ref.watch(folderPermissionsControllerProvider).asData?.value ??
        const <String, FolderAccessStatus>{};
    final storageStatus = ref.watch(storageAccessControllerProvider).value;
    final icloud = ref.watch(icloudDownloadControllerProvider);
    BackupQueueJob? activeJob;
    for (final job in queueState.jobs.reversed) {
      if (job.repository.id == repository.id && job.isActive) {
        activeJob = job;
        break;
      }
    }
    BackupQueueJob? pausedJob;
    for (final job in queueState.jobs.reversed) {
      if (job.repository.id == repository.id && job.isPaused) {
        pausedJob = job;
        break;
      }
    }
    final latestTerminal = _latestTerminalJob(queueState, repository.id);
    final isLocal = repository.type == 'local';
    final isPhone =
        !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.iOS ||
            defaultTargetPlatform == TargetPlatform.android) &&
        MediaQuery.sizeOf(context).width < 760;
    final deviceTitle = isLocal && isPhone
        ? ref.watch(deviceNameProvider).value ?? fallbackDeviceName
        : repository.name;
    final wide = MediaQuery.sizeOf(context).width >= 760;
    final unavailableReason = availability.reason;
    final kind = storageKindLabel(repository);
    final lostFolderPath = _lostFolderPath(policy, folderStatuses);
    final latestError = latestTerminal?.error is FfiException
        ? latestTerminal!.error as FfiException
        : null;
    final storageError =
        statsAsync?.error ??
        ref.watch(
          storageCheckProvider(repository.id).select((check) => check.error),
        );
    final localNetworkDenied =
        storageError is FfiException &&
        storageError.code == 'LOCAL_NETWORK_DENIED';
    final runFailed = _lastRunFailed(ref, queueState, repository.id);

    void handleTap() {
      if (isAvailable) {
        onOpen();
        return;
      }
      if (unavailableReason == null || unavailableReason.isEmpty) return;
      showToneToast(
        context,
        message: unavailableReason,
        type: ToneToastType.warning,
      );
    }

    final semanticsLabel = isAvailable
        ? 'Open $deviceTitle, $kind'
        : '$deviceTitle, unavailable. '
              '${unavailableReason ?? 'Tap for availability details.'}';

    final provider = storageKindBrand(repository);
    final Widget leading;
    final isNetwork = const {
      'sftp',
      'smb',
      'webdav',
    }.contains(storageKindOf(repository));
    if (!isAvailable) {
      leading = const ToneTile(role: ToneRole.amber, icon: 'server', size: 40);
    } else if (provider != null) {
      leading = ToneTile(provider: provider, size: 40);
    } else if (isNetwork) {
      leading = const ToneTile(role: ToneRole.amber, icon: 'server', size: 40);
    } else if (isLocal) {
      leading = ToneTile(
        role: ToneRole.device,
        icon: isPhone ? 'smartphone' : 'laptop',
        size: 40,
      );
    } else {
      leading = const ToneTile(role: ToneRole.cloud, icon: 'cloud', size: 40);
    }

    final String subtitle;
    if (!isAvailable) {
      subtitle = '$kind · Offline';
    } else if (icloud.running &&
        (activeJob == null || activeJob.repository.id == repository.id)) {
      subtitle = '$kind · Getting files from iCloud';
    } else if (activeJob != null) {
      subtitle = '$kind · backing up';
    } else if (pausedJob != null) {
      subtitle = '$kind · paused';
    } else if (storageStatus?.isNeedsAccess == true ||
        latestError?.code == 'PERMISSION_DENIED') {
      subtitle = '$kind · Waiting for file access';
    } else if (lostFolderPath != null) {
      subtitle = '$kind · Choose the folder again';
    } else if (latestError?.code == 'LOCAL_NETWORK_DENIED' ||
        localNetworkDenied) {
      subtitle = "$kind · Can't be reached";
    } else if (latestTerminal?.status == BackupQueueJobStatus.succeeded &&
        latestTerminal!.hasSkippedFiles) {
      final count = latestTerminal.skippedCount;
      subtitle = '$kind · $count ${count == 1 ? 'file' : 'files'} skipped';
    } else if (latestError?.code == 'SOURCE_UNREADABLE') {
      subtitle = '$kind · Backup stopped';
    } else if (latestError?.code == 'SOURCE_EMPTY') {
      subtitle = latestError!.allExcluded
          ? '$kind · No files left to back up'
          : '$kind · This folder has no files';
    } else if (runFailed) {
      subtitle = '$kind · Backup failed';
    } else if (_DashboardScreenState._needsSignIn(storageError)) {
      subtitle = '$kind · Sign in again';
    } else if (_DashboardScreenState._keyMissing(storageError)) {
      subtitle = '$kind · No key on this device';
    } else if (storageError != null && statsAsync?.error == null) {
      subtitle = '$kind · Offline';
    } else {
      subtitle = _rowSubtitle(repository, statsAsync, isAvailable: isAvailable);
    }
    final progressRole = isLocal ? ToneRole.device : ToneRole.cloud;
    final pausedActions = pausedJob == null
        ? null
        : SizedBox(
            height: 44,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _PausedBackupAction(
                  icon: 'play',
                  tooltip: 'Resume backup',
                  // The 4 px gap is split evenly between the two tap areas.
                  maxExtendRight: 2,
                  onPressed: () => ref
                      .read(backupQueueControllerProvider.notifier)
                      .resume(pausedJob!.id),
                ),
                const SizedBox(width: 4),
                _PausedBackupAction(
                  icon: 'x',
                  tooltip: 'Cancel backup',
                  maxExtendLeft: 2,
                  onPressed: () => ref
                      .read(backupQueueControllerProvider.notifier)
                      .cancel(pausedJob!.id),
                ),
              ],
            ),
          );

    final row = Opacity(
      opacity: isAvailable ? 1 : 0.74,
      child: ToneListRow(
        title: deviceTitle,
        subtitle: subtitle,
        leading: leading,
        onTap: handleTap,
        showChevron: activeJob == null && pausedJob == null,
        progress:
            activeJob?.activeProgressValue ??
            (pausedJob != null &&
                    (pausedJob.progress.totalBytes > 0 ||
                        pausedJob.progress.totalFiles > 0)
                ? pausedJob.activeProgressValue
                : null),
        progressRole: progressRole,
        progressWidth: wide ? 310 : null,
        trailingGap: 12,
        trailing: activeJob != null
            ? SizedBox(
                width: 44,
                child: Text(
                  '${activeJob.activeProgressPercent}%',
                  textAlign: TextAlign.right,
                  style: TextStyle(
                    fontFamily: 'Inter',
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: context.mono.ink,
                  ),
                ),
              )
            : pausedActions,
      ),
    );

    if (pausedJob != null) {
      return Semantics(
        container: true,
        explicitChildNodes: true,
        label: semanticsLabel,
        child: row,
      );
    }
    return Semantics(
      button: true,
      excludeSemantics: true,
      label: semanticsLabel,
      onTap: handleTap,
      child: row,
    );
  }
}

/// The newest finished backup job for one location. Older failures must not
/// keep the failed card after a later run saved a version.
BackupQueueJob? _latestTerminalJob(
  BackupQueueState state,
  String repositoryId,
) {
  for (final job in state.jobs.reversed) {
    if (job.repository.id != repositoryId) continue;
    if (job.status == BackupQueueJobStatus.succeeded ||
        job.status == BackupQueueJobStatus.failed) {
      return job;
    }
  }
  return null;
}

class _SelectedBackupPane extends ConsumerWidget {
  const _SelectedBackupPane({
    required this.repository,
    required this.statsAsync,
    required this.onRestore,
    required this.onBackup,
  });

  final RepositoryConfig? repository;
  final AsyncValue<DashboardStats>? statsAsync;
  final VoidCallback? onRestore;
  final VoidCallback? onBackup;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mono = context.mono;
    final repo = repository;
    if (repo == null) return const SizedBox.shrink();
    final stats = statsAsync?.value;
    final kind = storageKindLabel(repo);
    final snapshotsAsync = ref.watch(repositorySnapshotsProvider(repo));
    final snapshots = snapshotsAsync.asData?.value ?? const <SnapshotSummary>[];
    final groups = SnapshotGroup.groupSnapshots(
      snapshots,
      groupBy: SnapshotGroupBy.hostPath,
    );
    final count = stats?.totalSnapshots;
    final loaded = stats?.statsLoaded ?? false;
    final provider = storageKindBrand(repo);

    Widget factRow(String label, String value) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
      child: Row(
        children: [
          Text(
            label,
            style: TextStyle(
              fontFamily: 'Inter',
              fontSize: 12.5,
              height: 16 / 12.5,
              color: mono.muted,
            ),
          ),
          // Expanded, not Flexible beside a Spacer: both would share the free
          // space, and a short value would stop short of the row's end.
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.end,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: 'Inter',
                fontSize: 13,
                height: 18 / 13,
                color: mono.ink,
              ),
            ),
          ),
        ],
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const ToneSectionHeader('Selected backup'),
        const SizedBox(height: 8),
        ToneGroupCard(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                children: [
                  provider != null
                      ? ToneTile(provider: provider, size: 40)
                      : ToneTile(
                          role: repo.type == 'local'
                              ? ToneRole.device
                              : ToneRole.cloud,
                          icon: repo.type == 'local' ? 'laptop' : 'cloud',
                          size: 40,
                        ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(repo.name, style: context.toneRowTitle),
                        const SizedBox(height: 1),
                        Text(
                          repo.type == 'local'
                              ? 'This device · Local disk'
                              : '$kind · ${repo.path}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.toneBody.copyWith(fontSize: 12.5),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            factRow('Versions', count == null ? '—' : '$count'),
            factRow(
              'Last backup',
              stats?.lastBackupTime != null
                  ? formatFriendlyDateTime(stats!.lastBackupTime!)
                  : _lastBackupLabel(stats?.daysSinceLastBackup),
            ),
            factRow(
              'Size',
              stats != null && loaded
                  ? TransferFormatters.formatBytes(stats.totalSizeBytes)
                  : '—',
            ),
            factRow(
              'Saved',
              stats != null && loaded
                  ? '${stats.compressionSpaceSaving.clamp(0, 100).round()}%'
                  : '—',
            ),
          ],
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 16,
          runSpacing: 12,
          children: [
            SizedBox(
              width: 150,
              child: ToneButton(
                label: 'Recover',
                kind: ToneButtonKind.secondary,
                icon: 'rotate-ccw',
                height: 48,
                expand: true,
                onPressed: onRestore,
              ),
            ),
            SizedBox(
              width: 150,
              child: ToneButton(
                label: 'Back up',
                icon: 'hard-drive-upload',
                height: 48,
                expand: true,
                onPressed: onBackup,
              ),
            ),
          ],
        ),
        const SizedBox(height: 28),
        ToneSectionHeader(
          'Versions',
          actionLabel: groups.isEmpty ? null : 'Version history',
          onAction: groups.isEmpty
              ? null
              : () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => VersionHistoryScreen(
                      repository: repo,
                      group: groups.first,
                    ),
                  ),
                ),
        ),
        const SizedBox(height: 2),
        if (snapshotsAsync.isLoading && snapshots.isEmpty)
          const ToneSkeleton(rows: 3)
        else if (groups.isEmpty)
          ToneCard(
            padding: const EdgeInsets.all(16),
            child: ToneNote(
              snapshotsAsync.hasError
                  ? 'Versions could not be loaded. Pull to retry.'
                  : 'Run a backup to create your first version.',
            ),
          )
        else
          ToneGroupCard(
            children: [
              for (final group in groups.take(4))
                ToneListRow(
                  title: group.displayLabel,
                  subtitle: _groupMeta(group),
                  showChevron: true,
                  trailing: ToneIconButton(
                    icon: 'ellipsis',
                    tooltip: 'Version actions',
                    semanticLabel: 'Version actions',
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => VersionHistoryScreen(
                          repository: repo,
                          group: group,
                        ),
                      ),
                    ),
                  ),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => SnapshotBrowserScreen(
                        snapshotID: group.latest.id,
                        snapshotLabel: formatVersionTime(
                          context,
                          group.latest.time,
                        ),
                        repository: repo,
                      ),
                    ),
                  ),
                ),
            ],
          ),
      ],
    );
  }

  static String _groupMeta(SnapshotGroup group) {
    final latest = group.latest;
    final rel = _groupRelative(latest.time);
    return [
      if (group.hostname.isNotEmpty) group.hostname,
      rel,
      if (group.versionCount > 1) '${group.versionCount} versions',
    ].join(' · ');
  }

  static String _groupRelative(DateTime time) {
    final diff = DateTime.now().difference(time);
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    if (diff.inDays < 7) return '${diff.inDays}d ago';
    return '${time.year}-${time.month.toString().padLeft(2, '0')}-${time.day.toString().padLeft(2, '0')}';
  }
}

class _HomeGreeting extends StatelessWidget {
  const _HomeGreeting({
    required this.hasBackups,
    required this.subtitle,
    required this.onAddBackup,
  });

  final bool hasBackups;
  final String subtitle;
  final VoidCallback? onAddBackup;

  @override
  Widget build(BuildContext context) {
    final hour = DateTime.now().hour;
    final greeting = hour < 12
        ? 'Good morning'
        : hour < 18
        ? 'Good afternoon'
        : 'Good evening';
    final mono = context.mono;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: mono.raised,
                shape: BoxShape.circle,
              ),
              child: QuietIcon('user', size: 20, color: mono.ink),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    greeting,
                    style: context.toneBody.copyWith(fontSize: 13),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    hasBackups ? 'Your files are protected' : 'Get started',
                    style: context.toneCaption,
                  ),
                ],
              ),
            ),
            if (onAddBackup != null)
              IconButton(
                key: AppTestKeys.addRepository,
                tooltip: 'New backup',
                onPressed: onAddBackup,
                icon: QuietIcon('plus', size: 22, color: mono.ink),
              ),
          ],
        ),
        const SizedBox(height: 22),
        Text('Backups', style: context.toneTabTitle),
        const SizedBox(height: 8),
        Text(subtitle, style: context.toneBody.copyWith(fontSize: 13)),
      ],
    );
  }
}

class _DashboardSkeleton extends StatelessWidget {
  const _DashboardSkeleton();

  @override
  Widget build(BuildContext context) {
    return Column(
      children: const [
        ToneSkeleton(rows: 3),
        SizedBox(height: 32),
        ToneSkeleton(rows: 5),
      ],
    );
  }
}

class _RecentFilesSection extends StatelessWidget {
  const _RecentFilesSection({
    required this.filesAsync,
    required this.repository,
    required this.onSeeAll,
  });

  final AsyncValue<List<RecentFile>> filesAsync;
  final RepositoryConfig repository;
  final VoidCallback onSeeAll;

  @override
  Widget build(BuildContext context) {
    final files = filesAsync.value ?? const <RecentFile>[];
    if (filesAsync.isLoading && files.isEmpty) {
      return const ToneSkeleton(rows: 1, rowHeight: 80);
    }
    if (files.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ToneSectionHeader(
          'Recent files',
          actionLabel: files.isEmpty ? null : 'See all',
          onAction: files.isEmpty ? null : onSeeAll,
        ),
        const SizedBox(height: 2),
        SizedBox(
          height: 112,
          // Keyed by backup: switching backups fades the new files in.
          child: ToneListFade(
            key: ValueKey(repository.id),
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: files.length,
              separatorBuilder: (_, _) => const SizedBox(width: 9),
              itemBuilder: (context, index) => SizedBox(
                width: 132,
                child: _RecentFileCard(
                  file: files[index],
                  repository: repository,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _RecentFileCard extends StatelessWidget {
  const _RecentFileCard({required this.file, required this.repository});

  final RecentFile file;
  final RepositoryConfig repository;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Open ${file.name}',
      child: ToneCard(
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => SnapshotBrowserScreen(
              snapshotID: file.snapshotId,
              snapshotLabel: file.snapshotTime == null
                  ? _shortId(file.snapshotId)
                  : formatVersionTime(context, file.snapshotTime!),
              repository: repository,
            ),
          ),
        ),
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ToneTile(
              role: ToneRole.device,
              icon: _fileIcon(file.name),
              size: 30,
            ),
            const Spacer(),
            Text(
              file.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: context.toneBody.copyWith(
                color: context.mono.ink,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              _recentMeta(file),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.toneCaption,
            ),
          ],
        ),
      ),
    );
  }
}

String _rowSubtitle(
  RepositoryConfig repository,
  AsyncValue<DashboardStats>? statsAsync, {
  required bool isAvailable,
}) {
  if (!isAvailable) return 'Unavailable in this app';
  final kind = storageKindLabel(repository);
  if (statsAsync == null) return '$kind · Checking status…';
  return statsAsync.when(
    data: (stats) => '$kind · ${_statsSummary(stats)}',
    loading: () => '$kind · Checking status…',
    error: (_, _) => '$kind · Status unavailable',
  );
}

/// 30 px circular row action with a 44 px hit area capped on the side that
/// faces a close neighbour, so two actions never overlap invisibly.
class _PausedBackupAction extends StatelessWidget {
  const _PausedBackupAction({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.maxExtendLeft,
    this.maxExtendRight,
  });

  final String icon;
  final String tooltip;
  final VoidCallback onPressed;
  final double? maxExtendLeft;
  final double? maxExtendRight;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    return ToneTapTarget(
      minSize: 44,
      layoutWidth: 30,
      layoutHeight: 30,
      maxExtendLeft: maxExtendLeft,
      maxExtendRight: maxExtendRight,
      child: Tooltip(
        message: tooltip,
        excludeFromSemantics: true,
        child: Semantics(
          button: true,
          label: tooltip,
          onTap: onPressed,
          excludeSemantics: true,
          child: InkWell(
            onTap: onPressed,
            customBorder: const CircleBorder(),
            child: SizedBox(
              width: 44,
              height: 44,
              child: Center(
                child: Container(
                  width: 30,
                  height: 30,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: mono.surface,
                    shape: BoxShape.circle,
                    border: Border.all(color: mono.line),
                  ),
                  child: QuietGlyph(icon, size: 14, color: mono.muted),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

String _statsSummary(DashboardStats stats) {
  if (stats.totalSnapshots == 0) return 'No versions yet';
  final count = stats.totalSnapshots;
  return '$count ${count == 1 ? 'version' : 'versions'} · '
      '${_lastBackupLabel(stats.daysSinceLastBackup)}';
}

String _lastBackupLabel(int? days) {
  if (days == null || days < 0) return 'No backups yet';
  if (days == 0) return 'Today';
  if (days == 1) return 'Yesterday';
  return '${days}d ago';
}

String _shortId(String id) => id.length >= 8 ? id.substring(0, 8) : id;

String _recentMeta(RecentFile file) {
  final size = TransferFormatters.formatBytes(file.sizeBytes);
  final date = file.modifiedAt;
  if (date == null) return size;
  final days = DateTime.now().difference(date).inDays;
  final when = days <= 0
      ? 'Today'
      : days == 1
      ? 'Yesterday'
      : '${days}d ago';
  return '$size · $when';
}

String _fileIcon(String name) {
  final ext = name.contains('.')
      ? name.substring(name.lastIndexOf('.') + 1).toLowerCase()
      : '';
  if (const {'png', 'jpg', 'jpeg', 'gif', 'webp', 'heic'}.contains(ext)) {
    return 'image';
  }
  if (const {'zip', 'tar', 'gz', 'bz2', 'xz', '7z', 'rar'}.contains(ext)) {
    return 'folder-archive';
  }
  if (const {
    'txt',
    'md',
    'log',
    'csv',
    'json',
    'yaml',
    'yml',
    'xml',
    'pdf',
  }.contains(ext)) {
    return 'file-text';
  }
  return 'file';
}

String? _resolveRepositorySelection(
  List<RepositoryConfig> repositories,
  String? currentId,
  String? storedId,
) {
  RepositoryConfig? resolveUsable(String? id) {
    if (id == null || id.trim().isEmpty) return null;
    for (final repository in repositories) {
      final availability = RepositoryCapabilities.describe(repository);
      if (repository.id == id && availability.isAvailable) {
        return repository;
      }
    }
    return null;
  }

  final currentRepository = resolveUsable(currentId);
  if (currentRepository != null) return currentRepository.id;

  final storedRepository = resolveUsable(storedId);
  if (storedRepository != null) return storedRepository.id;

  return RepositoryCapabilities.firstUsableRepository(repositories)?.id;
}

/// Backups other devices of this account made. Browse and restore only: runs,
/// edits and deletes stay on the device that owns the backup.
class OtherDeviceBackupsSection extends ConsumerStatefulWidget {
  const OtherDeviceBackupsSection({super.key});

  @override
  ConsumerState<OtherDeviceBackupsSection> createState() =>
      _OtherDeviceBackupsSectionState();
}

class _OtherDeviceBackupsSectionState
    extends ConsumerState<OtherDeviceBackupsSection> {
  /// Backups the engine says are stored only on their device's own disk.
  final _onlyOnDevice = <String>{};
  final _opening = <String>{};

  Future<void> _open(OtherDeviceBackup backup) async {
    if (_opening.contains(backup.id)) return;
    setState(() => _opening.add(backup.id));
    try {
      final target = await ref
          .read(ffiRepositoryProvider)
          .openBackup(backup.id);
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => RestoreScreen(
            repository: backup.toRepositoryConfig(
              remote: target.remote,
              path: target.path,
            ),
          ),
        ),
      );
    } on FfiException catch (error) {
      debugPrint('[OtherDeviceBackups] open failed: ${error.code}');
      if (!mounted) return;
      if (error.code == 'BACKUP_ON_OTHER_DEVICE') {
        setState(() => _onlyOnDevice.add(backup.id));
        return;
      }
      showToneToast(
        context,
        message: error.code == 'LOGIN_NOT_FOUND'
            ? "Couldn't open ${backup.name}. This device doesn't have the login "
                  'for its storage. ${_deviceOf(backup)} has it.'
            : "Couldn't open this backup. Try again.",
        type: ToneToastType.error,
      );
    } finally {
      if (mounted) setState(() => _opening.remove(backup.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final backups =
        ref.watch(otherDeviceBackupsProvider).asData?.value ??
        const <OtherDeviceBackup>[];
    if (backups.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 26),
        const ToneSectionHeader('On other devices'),
        const SizedBox(height: 2),
        ToneGroupCard(
          children: [
            for (final backup in backups)
              ToneListRow(
                title: backup.name,
                subtitle: _onlyOnDevice.contains(backup.id)
                    ? _onlyOnSubtitle(backup)
                    : _otherDeviceSubtitle(backup),
                onTap: _onlyOnDevice.contains(backup.id)
                    ? null
                    : () => _open(backup),
              ),
          ],
        ),
      ],
    );
  }
}

String _onlyOnSubtitle(OtherDeviceBackup backup) {
  final device = backup.ownerDeviceName.trim();
  return 'Only on ${device.isEmpty ? 'another device' : device}';
}

String _deviceOf(OtherDeviceBackup backup) {
  final device = backup.ownerDeviceName.trim();
  return device.isEmpty ? 'The device that made it' : device;
}

String _otherDeviceSubtitle(OtherDeviceBackup backup) {
  final device = backup.ownerDeviceName.trim().isEmpty
      ? 'Another device'
      : backup.ownerDeviceName.trim();
  final result = switch (backup.lastResult) {
    'ok' => 'Last backup finished',
    'warnings' => 'Last backup finished with warnings',
    'cancelled' => 'Last backup cancelled',
    'failed' => "Last backup couldn't finish",
    _ => 'No backup run yet',
  };
  return '$device · $result';
}
