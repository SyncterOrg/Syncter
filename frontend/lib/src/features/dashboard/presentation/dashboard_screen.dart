import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/ffi/repository.dart';
import '../../../core/platform/repository_capabilities.dart';
import '../../../core/theme/app_theme.dart';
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
import '../../../core/widgets/tone/tone_illustration.dart';
import '../../../core/widgets/tone/tone_link.dart';
import '../../../core/widgets/tone/tone_progress.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_section_header.dart';
import '../../../core/widgets/tone/tone_sheet.dart';
import '../../../core/widgets/tone/tone_skeleton.dart';
import '../../../core/widgets/tone/tone_text.dart';
import '../../../core/widgets/tone/tone_toast.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../activity/application/activity_jobs.dart';
import '../../backup/application/backup_plan_provider.dart';
import '../../backup/application/backup_queue_controller.dart';
import '../../backup/domain/backup_plan.dart';
import '../../backup/presentation/backup_plan_screen.dart';
import '../../backup/presentation/backup_screen.dart';
import '../../folder_sync/presentation/folder_sync_screen.dart';
import '../../restore/presentation/restore_screen.dart';
import '../../setup/presentation/setup_screen.dart';
import '../../snapshot_browser/presentation/files_screen.dart';
import '../../snapshot_browser/presentation/snapshot_browser_screen.dart';
import '../../sync/application/sync_job_queue.dart';
import '../../sync/data/device_conditions.dart';
import '../../sync/presentation/sync_home_screen.dart';
import '../application/recent_files_controller.dart';
import '../application/repository_browser_controller.dart';
import '../data/repository_config_service.dart';
import '../domain/recent_file.dart';
import '../domain/repository_config.dart';
import '../domain/snapshot_group.dart';
import '../domain/snapshot_summary.dart';
import 'activity_screen.dart';
import 'repository_detail_screen.dart';
import 'version_history_screen.dart';

/// Consumer home: status card, quick actions and the list of backups, in the
/// Screen tone layout (S-14). On wide screens the selected backup's summary and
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

  @override
  Widget build(BuildContext context) {
    final repositoriesAsync = ref.watch(repositoriesProvider);
    final storedSelectedRepositoryIdAsync = ref.watch(
      storedSelectedRepositoryIdProvider,
    );
    final selectedRepositoryId = ref.watch(selectedRepositoryIdProvider);
    final selectedAsync = ref.watch(selectedRepositoryProvider);
    final selected = selectedAsync.value;
    final queueState = ref.watch(backupQueueControllerProvider);
    final activeJobCount = ref.watch(activeJobCountProvider);
    final runningJobs = queueState.jobs.where((job) => job.isActive).length;
    final failedForSelected = selected == null
        ? false
        : queueState.jobs.any(
            (job) =>
                job.repository.id == selected.id &&
                job.status == BackupQueueJobStatus.failed,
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
      final attention =
          repositories
              .where(
                (repository) =>
                    !RepositoryCapabilities.describe(repository).isAvailable,
              )
              .length +
          (selected != null &&
                  RepositoryCapabilities.describe(selected).isAvailable &&
                  ((statsAsync?.hasError ?? false) ||
                      (!_hasActiveJob(queueState, selected) &&
                          failedForSelected))
              ? 1
              : 0);
      if (attention > 0) {
        subtitle =
            '$attention ${attention == 1 ? 'backup needs' : 'backups need'} '
            'attention';
      } else {
        final count = repositories.length;
        final base = '$count ${count == 1 ? 'backup' : 'backups'}';
        if (runningJobs > 0) {
          subtitle = '$base · $runningJobs running';
        } else if (paused != null) {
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

    void refresh() {
      ref.invalidate(repositoriesProvider);
      if (selected != null) {
        ref.invalidate(repositoryStatsProvider(selected));
        ref.invalidate(recentFilesProvider(selected));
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
                KeyedSubtree(
                  key: AppTestKeys.addRepository,
                  child: ToneLink(label: 'Add location', onTap: openAddBackup),
                ),
                const SizedBox(width: 4),
                _HomeMenuButton(
                  onAddBackup: openAddBackup,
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
            onAddBackup: openAddBackup,
          );

    Widget leftColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (selected != null && _cloudAuthExpired(statsAsync))
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: _ReconnectBanner(
              repository: selected,
              onReconnected: () {
                ref.invalidate(repositoriesProvider);
                ref.invalidate(repositoryStatsProvider(selected));
              },
            ),
          ),
        if (selected != null)
          _BackupStatusCard(
            repository: selected,
            statsAsync: statsAsync,
            onRetry: refresh,
            onBackUpNow: () => _backUpNow(context, ref, selected),
            onPausedChanged: setPaused,
          ),
        if (selected != null) const SizedBox(height: 16),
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
        const SizedBox(height: 24),
        ToneSectionHeader(
          'Your backups',
          actionLabel: '+ New',
          onAction: openAddBackup,
        ),
        const SizedBox(height: 8),
        ToneGroupCard(
          children: [
            for (final repository in repositories)
              _RepositoryRow(
                repository: repository,
                onOpen: () => _openRepository(context, ref, repository),
              ),
          ],
        ),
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
        ? (wide
              ? const Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 520,
                      child: Column(
                        children: [
                          ToneSkeleton(rows: 3),
                          SizedBox(height: 20),
                          ToneSkeleton(rows: 5),
                        ],
                      ),
                    ),
                    SizedBox(width: 40),
                    Expanded(
                      child: Column(
                        children: [
                          ToneSkeleton(rows: 3),
                          SizedBox(height: 20),
                          ToneSkeleton(rows: 4),
                        ],
                      ),
                    ),
                  ],
                )
              : const _DashboardSkeleton())
        : repositoriesAsync.hasError
        ? ToneEmptyState(
            subject: ToneIllustrationSubject.error,
            title: "Couldn't load backups",
            body: uiErrorMessage(
              repositoriesAsync.error!,
              fallback: 'Your backups could not be loaded. Try again.',
            ),
            actionLabel: 'Try again',
            onAction: refresh,
          )
        : repositories.isEmpty
        ? ToneEmptyState(
            subject: ToneIllustrationSubject.first,
            title: 'No backups yet',
            body: 'Create your first backup to protect your files.',
            actionLabel: 'New backup',
            actionIcon: 'plus',
            onAction: openAddBackup,
          )
        : wide
        ? Row(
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
          )
        : leftColumn;

    return QuietPage(
      maxWidth: 1160,
      vertical: 40,
      scrollable: false,
      child: RefreshIndicator(
        onRefresh: () async => refresh(),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            header,
            const SizedBox(height: 24),
            content,
            const SizedBox(height: 40),
          ],
        ),
      ),
    );
  }

  static bool _hasActiveJob(BackupQueueState state, RepositoryConfig repo) {
    return state.jobs.any(
      (job) => job.repository.id == repo.id && job.isActive,
    );
  }

  static bool _cloudAuthExpired(AsyncValue<DashboardStats>? statsAsync) {
    final error = statsAsync?.error;
    return error is FfiException && error.isRemoteAuthExpired;
  }

  void _push(BuildContext context, Widget screen) {
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));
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
    final queue = ref.read(syncJobQueueProvider);
    await queue.triggerManualJob(repositoryId: repository.id);
    final latest = (await queue.getJobHistory(limit: 1)).firstOrNull;
    if (!context.mounted) return;
    if (latest?.errorMessage == null) {
      showToneToast(
        context,
        message: 'Backup started.',
        type: ToneToastType.info,
      );
    } else {
      showToneToast(
        context,
        message: "The backup didn't start. Check the backup plan.",
        type: ToneToastType.warning,
      );
    }
  }

  Future<void> _openRepository(
    BuildContext context,
    WidgetRef ref,
    RepositoryConfig repository,
  ) async {
    ref.read(selectedRepositoryIdProvider.notifier).set(repository.id);
    await ref
        .read(repositoryConfigServiceProvider)
        .setSelectedRepositoryId(repository.id);
    if (!context.mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => RepositoryDetailScreen(repository: repository),
      ),
    );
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Semantics(
                header: true,
                child: Text(title, style: context.toneTabTitle),
              ),
            ),
            if (trailing != null)
              Padding(padding: const EdgeInsets.only(top: 2), child: trailing!),
          ],
        ),
        const SizedBox(height: 8),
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

  final VoidCallback onAddBackup;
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
      icon: QuietIcon('ellipsis', size: 22, color: context.mono.ink),
      onSelected: (value) {
        switch (value) {
          case 'add':
            onAddBackup();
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
    required this.onRetry,
    required this.onBackUpNow,
    this.onPausedChanged,
  });

  final RepositoryConfig repository;
  final AsyncValue<DashboardStats>? statsAsync;
  final VoidCallback onRetry;
  final VoidCallback onBackUpNow;
  final ValueChanged<String?>? onPausedChanged;

  @override
  ConsumerState<_BackupStatusCard> createState() => _BackupStatusCardState();
}

class _BackupStatusCardState extends ConsumerState<_BackupStatusCard> {
  Future<String?>? _pausedFuture;
  String? _pausedPolicyKey;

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
    final failed = statsAsync?.hasError ?? false;
    final authExpired = _DashboardScreenState._cloudAuthExpired(statsAsync);
    final queueState = ref.watch(backupQueueControllerProvider);
    final policyAsync = ref.watch(backupPolicyProvider(repository.id));
    final policy = policyAsync.asData?.value;
    final hasPlan = policy != null && hasBackupPlan(policy);

    BackupQueueJob? activeJob;
    for (final job in queueState.jobs.reversed) {
      if (job.repository.id == repository.id && job.isActive) {
        activeJob = job;
        break;
      }
    }
    BackupQueueJob? failedJob;
    for (final job in queueState.jobs) {
      if (job.repository.id == repository.id &&
          job.status == BackupQueueJobStatus.failed) {
        failedJob = job;
      }
    }

    if (policy != null) {
      final policyKey =
          '${repository.id}:${policy.batteryAware}:${policy.chargingOnly}:${policy.network.name}';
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
            failedJob == null &&
            pausedReason != null &&
            availability.isAvailable &&
            !failed;
        final isOffline = !availability.isAvailable || (failed && !authExpired);

        final Color labelColor;
        final String label;
        final String title;
        final String sub;
        final ToneRole glowRole;
        final ToneIllustrationSubject art;
        final String? buttonLabel;
        final String? buttonIcon;
        final VoidCallback? buttonAction;
        final double? progressValue;

        if (activeJob != null) {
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
          progressValue = activeJob.activeProgressValue;
        } else if (failedJob != null) {
          glowRole = ToneRole.rose;
          label = 'Backup failed';
          labelColor = ToneRole.rose.accent(brightness);
          title = 'Back up again to\nretry this run';
          sub = 'The run stopped before\nit finished.';
          art = ToneIllustrationSubject.error;
          buttonLabel = 'Retry';
          buttonIcon = 'refresh-cw';
          buttonAction = widget.onRetry;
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
          progressValue = null;
        } else if (isOffline) {
          glowRole = ToneRole.amber;
          label = 'Offline';
          labelColor = ToneRole.amber.accent(brightness);
          title = !availability.isAvailable
              ? 'Unavailable\nin this app'
              : "${repository.name} can't\nbe reached";
          sub = !availability.isAvailable
              ? (availability.reason ??
                    'Open this on the device that created it.')
              : "Retries when it's back\nonline.";
          art = ToneIllustrationSubject.offline;
          buttonLabel = 'Retry';
          buttonIcon = 'refresh-cw';
          buttonAction = widget.onRetry;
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
          progressValue = null;
        } else if (hasVersions) {
          glowRole = ToneRole.cloud;
          label = 'Protected';
          labelColor = mono.ok;
          title = 'Your files\nare protected';
          sub = _lastBackupLine(stats?.daysSinceLastBackup);
          art = ToneIllustrationSubject.protected;
          buttonLabel = 'Back up now';
          buttonIcon = 'hard-drive-upload';
          buttonAction = widget.onBackUpNow;
          progressValue = null;
        } else if (authExpired) {
          glowRole = ToneRole.cloud;
          label = 'Protected';
          labelColor = mono.ok;
          title = 'Your files\nare protected';
          sub = 'Reconnect to check\nthis backup.';
          art = ToneIllustrationSubject.protected;
          buttonLabel = 'Back up now';
          buttonIcon = 'hard-drive-upload';
          buttonAction = widget.onBackUpNow;
          progressValue = null;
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
          progressValue = null;
        }

        final desiredButtonWidth = buttonLabel == 'Retry'
            ? 110.0
            : buttonLabel == 'Choose what to back up'
            ? 196.0
            : 156.0;
        return ToneGlowCard(
          role: glowRole,
          glowAlignment: const Alignment(1.18, -0.05),
          glowRadius: 150,
          padding: EdgeInsets.zero,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final cardWidth = constraints.maxWidth;
              final desiredArt = (cardWidth * 0.44).clamp(120.0, 170.0);
              final maxArt = cardWidth - 20 - desiredButtonWidth - 12;
              final artSize = maxArt < desiredArt
                  ? maxArt.clamp(72.0, desiredArt)
                  : desiredArt;
              final textWidth = (cardWidth - artSize - 20 - 14).clamp(
                96.0,
                cardWidth - 40,
              );
              return Stack(
                children: [
                  Positioned(
                    right: 0,
                    top: 30,
                    child: IgnorePointer(
                      child: ToneIllustration(art, size: artSize),
                    ),
                  ),
                  ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 196),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 21, 12, 8),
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
                          const SizedBox(height: 11),
                          SizedBox(
                            width: textWidth,
                            child: Text(title, style: context.toneCardTitle),
                          ),
                          const SizedBox(height: 4),
                          SizedBox(
                            width: textWidth,
                            child: Text(
                              sub,
                              style: TextStyle(
                                fontFamily: 'Inter',
                                fontSize: 13,
                                height: 17 / 13,
                                color: mono.muted,
                              ),
                            ),
                          ),
                          if (progressValue != null) ...[
                            const SizedBox(height: 6),
                            SizedBox(
                              width: textWidth < 150 ? textWidth : 150,
                              child: ToneProgressBar(
                                value: progressValue,
                                role: glowRole,
                                height: 4,
                                backgroundColor: mono.surface,
                              ),
                            ),
                          ],
                          SizedBox(height: progressValue != null ? 8 : 12),
                          if (buttonLabel != null)
                            SizedBox(
                              width: desiredButtonWidth > textWidth
                                  ? textWidth
                                  : desiredButtonWidth,
                              child: ToneButton(
                                label: buttonLabel,
                                icon: buttonIcon,
                                compact: true,
                                expand: true,
                                onPressed: buttonAction,
                              ),
                            ),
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
}

String _lastBackupLine(int? days) {
  if (days == null || days < 0) return 'No backups yet';
  if (days == 0) return 'Last backup today';
  if (days == 1) return 'Last backup yesterday';
  return 'Last backup $days days ago';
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
                      const SizedBox(height: 8),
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
    required this.onReconnected,
  });

  final RepositoryConfig repository;
  final VoidCallback onReconnected;

  String? get _provider {
    final raw = repository.rcloneConfig?.trim();
    if (raw == null || raw.isEmpty) {
      if (repository.type == 'google' || repository.type == 'onedrive') {
        return repository.type;
      }
      return null;
    }
    try {
      final decoded = _decodeConfig(raw);
      switch (decoded) {
        case 'drive':
        case 'google':
          return 'google';
        case 'onedrive':
          return 'onedrive';
      }
    } catch (_) {}
    return repository.type == 'google' || repository.type == 'onedrive'
        ? repository.type
        : null;
  }

  static String? _decodeConfig(String raw) {
    // Avoid importing dart:convert at the top for one lookup.
    final match = RegExp(r'"type"\s*:\s*"([^"]+)"').firstMatch(raw);
    return match?.group(1);
  }

  String get _reconnectLabel {
    switch (_provider) {
      case 'google':
        return 'Reconnect Google Drive';
      case 'onedrive':
        return 'Reconnect OneDrive';
      default:
        return 'Reconnect';
    }
  }

  Future<void> _openSheet(BuildContext context, WidgetRef ref) async {
    await showToneSheet<void>(
      context,
      title: 'Reconnect Cloud Account',
      builder: (sheetContext) {
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Cloud access for this backup has expired. Reconnect the account to keep browsing this version without leaving the current screen.',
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
        builder: (_) => SetupScreen(
          reconnectRepository: repository,
          reconnectPassword: repository.password,
        ),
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
      title: 'Reconnect Cloud Account',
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
    BackupQueueJob? activeJob;
    for (final job in queueState.jobs.reversed) {
      if (job.repository.id == repository.id && job.isActive) {
        activeJob = job;
        break;
      }
    }
    final isLocal = repository.type == 'local';
    final unavailableReason = availability.reason;
    final kind = _backupKind(repository);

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
        ? 'Open ${repository.name}, $kind'
        : '${repository.name}, unavailable. '
              '${unavailableReason ?? 'Tap for availability details.'}';

    final provider = _providerBrand(repository);
    final Widget leading;
    if (!isAvailable) {
      leading = const ToneTile(role: ToneRole.amber, icon: 'server', size: 40);
    } else if (provider != null) {
      leading = ToneTile(provider: provider, size: 40);
    } else if (isLocal) {
      leading = const ToneTile(role: ToneRole.device, icon: 'laptop', size: 40);
    } else {
      leading = const ToneTile(role: ToneRole.cloud, icon: 'cloud', size: 40);
    }

    final subtitle = !isAvailable
        ? '$kind · Offline'
        : activeJob != null
        ? '$kind · backing up'
        : _rowSubtitle(repository, statsAsync, isAvailable: isAvailable);
    final progressRole = isLocal ? ToneRole.device : ToneRole.cloud;

    return Semantics(
      button: true,
      excludeSemantics: true,
      label: semanticsLabel,
      onTap: handleTap,
      child: Opacity(
        opacity: isAvailable ? 1 : 0.74,
        child: ToneListRow(
          title: repository.name,
          subtitle: subtitle,
          leading: leading,
          onTap: handleTap,
          showChevron: activeJob == null,
          progress: activeJob?.activeProgressValue,
          progressRole: progressRole,
          trailing: activeJob == null
              ? null
              : Text(
                  '${activeJob.activeProgressPercent}%',
                  style: TextStyle(
                    fontFamily: 'Inter',
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: context.mono.ink,
                  ),
                ),
        ),
      ),
    );
  }
}

String? _providerBrand(RepositoryConfig repository) {
  switch (repository.type) {
    case 'google':
    case 'drive':
      return 'google-drive';
    case 'onedrive':
      return 'onedrive';
    case 'dropbox':
      return 'dropbox';
    case 'cloudflare':
      return 'cloudflare';
    case 'b2':
      return 'backblaze';
    case 's3':
      return 'amazon-s3';
    default:
      return null;
  }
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
    final kind = _backupKind(repo);
    final snapshotsAsync = ref.watch(repositorySnapshotsProvider(repo));
    final snapshots = snapshotsAsync.asData?.value ?? const <SnapshotSummary>[];
    final groups = SnapshotGroup.groupSnapshots(
      snapshots,
      groupBy: SnapshotGroupBy.hostPath,
    );
    final count = stats?.totalSnapshots;
    final loaded = stats?.statsLoaded ?? false;
    final provider = _providerBrand(repo);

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
          const Spacer(),
          Text(
            value,
            style: TextStyle(
              fontFamily: 'Inter',
              fontSize: 13,
              height: 18 / 13,
              color: mono.ink,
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
              padding: const EdgeInsets.all(16),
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
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(repo.name, style: context.toneRowTitle),
                        const SizedBox(height: 2),
                        Text(
                          '$kind · ${repo.path}',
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
              _lastBackupLabel(stats?.daysSinceLastBackup),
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
        const SizedBox(height: 20),
        Row(
          children: [
            Expanded(
              child: ToneButton(
                label: 'Recover',
                kind: ToneButtonKind.secondary,
                icon: 'rotate-ccw',
                expand: true,
                onPressed: onRestore,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: ToneButton(
                label: 'Back up',
                icon: 'hard-drive-upload',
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
        const SizedBox(height: 8),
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
                        password: repo.password,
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
  final VoidCallback onAddBackup;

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
        SizedBox(height: 20),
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
        const SizedBox(height: 8),
        SizedBox(
          height: 112,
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
              password: repository.password,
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

String? _backupKind(RepositoryConfig repository) {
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
      return repository.remoteName.isEmpty ? 'Backup' : 'Cloud storage';
  }
}

String _rowSubtitle(
  RepositoryConfig repository,
  AsyncValue<DashboardStats>? statsAsync, {
  required bool isAvailable,
}) {
  if (!isAvailable) return 'Unavailable in this app';
  final kind = _backupKind(repository);
  if (statsAsync == null) return '$kind · Checking status…';
  return statsAsync.when(
    data: (stats) => '$kind · ${_statsSummary(stats)}',
    loading: () => '$kind · Checking status…',
    error: (_, _) => '$kind · Status unavailable',
  );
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
