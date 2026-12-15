import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart' hide SyncJob;
import '../../../core/platform/folder_display.dart';
import '../../../core/platform/repository_capabilities.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/time_formatters.dart';
import '../../../core/utils/transfer_formatters.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../../core/widgets/tone/tone_banner.dart';
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_glow_card.dart';
import '../../../core/widgets/tone/tone_icon.dart';
import '../../../core/widgets/tone/tone_illustration.dart';
import '../../../core/widgets/tone/tone_progress.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../activity/application/activity_jobs.dart';
import '../../activity/application/activity_sidebar_data.dart';
import '../../activity/presentation/activity_widgets.dart';
import '../../backup/presentation/backup_screen.dart';
import '../../settings/presentation/repository_settings_screen.dart';
import '../../snapshot_browser/presentation/snapshot_browser_screen.dart';
import '../../sync/application/sync_job_queue.dart';
import '../../sync/domain/sync_types.dart';
import '../../sync/presentation/sync_settings_screen.dart';
import '../application/repository_browser_controller.dart';
import '../data/activity_ledger_service.dart';
import '../domain/repository_config.dart';
import '../domain/snapshot_summary.dart';

enum ActivityKind { backup, recovery, sync, folderSync, maintenance }

class ActivityFeedItem {
  const ActivityFeedItem({
    required this.id,
    required this.kind,
    required this.title,
    required this.detail,
    required this.time,
    this.snapshotId,
    this.bad = false,
  });

  final String id;
  final ActivityKind kind;
  final String title;
  final String detail;
  final DateTime time;
  final String? snapshotId;
  final bool bad;
}

final activityFeedProvider =
    FutureProvider.family<List<ActivityFeedItem>, RepositoryConfig>((
      ref,
      repository,
    ) async {
      final snapshots = await ref.watch(
        repositorySnapshotsProvider(repository).future,
      );
      final restoreEvents = await ref
          .watch(activityLedgerServiceProvider)
          .recent(repository.id);
      final jobs = await ref
          .watch(syncJobQueueProvider)
          .getJobHistory(limit: 50);
      final database = ref.watch(appDatabaseProvider);
      final runs = await database.select(database.syncRuns).get();
      final pairs = await database.select(database.syncPairs).get();
      final pairNames = {for (final pair in pairs) pair.id: pair.name};
      final pairRepositories = {
        for (final pair in pairs) pair.id: pair.repositoryId,
      };

      final items = <ActivityFeedItem>[
        for (final snapshot in snapshots)
          ActivityFeedItem(
            id: 'backup-${snapshot.id}',
            kind: ActivityKind.backup,
            title: 'Backup succeeded',
            detail:
                '${snapshot.paths.length} '
                '${snapshot.paths.length == 1 ? 'path' : 'paths'} · '
                '${snapshot.hostname.trim().isEmpty ? 'this device' : snapshot.hostname}',
            time: snapshot.time,
            snapshotId: snapshot.id,
          ),
        // A finished backup job already appears as its version ("Backup
        // succeeded"); listing the job too showed one backup twice.
        for (final job in jobs.where(
          (job) =>
              job.repositoryId == repository.id &&
              !(job.syncMode == SyncMode.backup &&
                  job.status == SyncJobStatus.done),
        ))
          ActivityFeedItem(
            id: 'sync-${job.id}',
            kind: job.syncMode == SyncMode.backup
                ? ActivityKind.backup
                : ActivityKind.sync,
            title: syncJobTitle(job),
            detail: syncJobTrigger(job.triggerType),
            time: job.finishedAt ?? job.startedAt ?? job.createdAt,
            bad:
                job.status == SyncJobStatus.failed ||
                job.status == SyncJobStatus.dead,
          ),
        for (final run in runs.where(
          (run) => pairRepositories[run.pairId] == repository.id,
        ))
          ActivityFeedItem(
            id: 'folder-${run.id}',
            kind: ActivityKind.folderSync,
            title: 'Folder sync ${run.status}',
            detail: pairNames[run.pairId] ?? 'Folder pair',
            time: DateTime.fromMillisecondsSinceEpoch(
              run.finishedAt ?? run.startedAt,
            ),
            bad: run.status == 'failed' || run.status == 'cancelled',
          ),
        for (final event in restoreEvents)
          if (!(event.kind == 'backup' && event.status == 'success'))
            ActivityFeedItem(
              id: 'ledger-${event.id}',
              kind: switch (event.kind) {
                'folderSync' => ActivityKind.folderSync,
                'recovery' => ActivityKind.recovery,
                'backup' => ActivityKind.backup,
                'maintenance' => ActivityKind.maintenance,
                _ => ActivityKind.sync,
              },
              title: event.title,
              detail: event.detail,
              time: event.occurredAt,
              bad: event.status == 'error',
            ),
      ]..sort((a, b) => b.time.compareTo(a.time));
      return items.take(80).toList(growable: false);
    });

/// "Backup failed", "Sync finished": what happened, in words.
String syncJobTitle(SyncJob job) {
  final what = job.syncMode == SyncMode.backup ? 'Backup' : 'Sync';
  final how = switch (job.status) {
    SyncJobStatus.done => 'finished',
    SyncJobStatus.failed || SyncJobStatus.dead => 'failed',
    SyncJobStatus.active => 'running',
    SyncJobStatus.paused => 'paused',
    SyncJobStatus.queued => 'waiting',
  };
  return '$what $how';
}

/// How a job started, for the activity detail line.
String syncJobTrigger(String trigger) => switch (trigger.trim()) {
  'manual' => 'Started by you',
  'scheduled' => 'Scheduled',
  'onAppOpen' => 'When Syncter opened',
  'onFileChange' => 'After files changed',
  '' => 'Automatic',
  final other => '${other[0].toUpperCase()}${other.substring(1)}',
};

/// Full Activity screen (S-23, N3): running and queued jobs, history, empty,
/// loading, error and failed-job states in one place.
class ActivityScreen extends ConsumerWidget {
  const ActivityScreen({super.key, this.repository});

  /// The backup whose history is shown; falls back to the selected backup.
  final RepositoryConfig? repository;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final repo =
        repository ?? ref.watch(selectedRepositoryProvider).asData?.value;
    final feedAsync = repo == null
        ? const AsyncValue<List<ActivityFeedItem>>.data(<ActivityFeedItem>[])
        : ref.watch(activityFeedProvider(repo));
    final jobs = ref.watch(activityJobsProvider);
    final canPop = Navigator.of(context).canPop();

    final header = _ActivityHeader(
      subtitle: repo == null
          ? 'Backups, sync and recovery'
          : '${repo.name} · backups, sync and recovery',
      onBack: canPop ? () => Navigator.of(context).maybePop() : null,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 900;
        if (wide) {
          return Scaffold(
            backgroundColor: context.quietCanvas,
            body: SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(48, 32, 48, 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    header,
                    const SizedBox(height: 24),
                    Expanded(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: SingleChildScrollView(
                              padding: const EdgeInsets.only(bottom: 32),
                              child: _HistoryArea(
                                feedAsync: feedAsync,
                                repo: repo,
                                onRetryLoad: () {
                                  if (repo != null) {
                                    ref.invalidate(activityFeedProvider(repo));
                                  }
                                },
                              ),
                            ),
                          ),
                          const SizedBox(width: 40),
                          SizedBox(
                            width: 400,
                            child: SingleChildScrollView(
                              padding: const EdgeInsets.only(bottom: 32),
                              child: _Sidebar(
                                jobs: jobs,
                                repo: repo,
                                items: feedAsync.asData?.value,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        }

        return Scaffold(
          backgroundColor: context.quietCanvas,
          body: SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 24, 24, 120),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  header,
                  const SizedBox(height: 24),
                  if (jobs.isNotEmpty) ...[
                    _RunningArea(jobs: jobs),
                    const SizedBox(height: 24),
                  ],
                  if (repo != null &&
                      !RepositoryCapabilities.describe(repo).isAvailable) ...[
                    _OfflineBanner(
                      repository: repo,
                      onRetry: () => ref.invalidate(activityFeedProvider(repo)),
                    ),
                    const SizedBox(height: 24),
                  ],
                  _HistoryArea(
                    feedAsync: feedAsync,
                    repo: repo,
                    onRetryLoad: () {
                      if (repo != null) {
                        ref.invalidate(activityFeedProvider(repo));
                      }
                    },
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Tab-root-style header from S-23: 32 / 700 on phones, 30 / 700 on desktop,
/// with the back affordance above the title when the route can pop.
class _ActivityHeader extends StatelessWidget {
  const _ActivityHeader({required this.subtitle, required this.onBack});

  final String subtitle;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (onBack != null) ...[
          Row(
            children: [
              const Spacer(),
              QuietBackRow(onBack: onBack!),
            ],
          ),
          const SizedBox(height: 20),
        ],
        LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= 760;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    'Activity',
                    style: TextStyle(
                      fontFamily: 'Inter',
                      fontSize: wide ? 30 : 32,
                      height: wide ? 36 / 30 : 36 / 32,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -1,
                      color: mono.ink,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Text(subtitle, style: context.toneBody.copyWith(fontSize: 13)),
              ],
            );
          },
        ),
      ],
    );
  }
}

/// Running and queued jobs on phone: the first running job as the glow card,
/// then the rest in a hairline card under "Also running" / "Queued".
class _RunningArea extends StatelessWidget {
  const _RunningArea({required this.jobs});

  final List<ActivityJob> jobs;

  @override
  Widget build(BuildContext context) {
    final running = jobs.where((job) => job.running).toList(growable: false);
    final queued = jobs.where((job) => job.queued).toList(growable: false);
    final hero = running.isNotEmpty ? running.first : null;
    final remaining = [...running.skip(hero == null ? 0 : 1), ...queued];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (hero != null) ...[
          _RunningJobCard(job: hero),
          if (remaining.isNotEmpty) const SizedBox(height: 24),
        ],
        if (remaining.isNotEmpty) ...[
          Text(
            hero == null && running.isEmpty ? 'QUEUED' : 'ALSO RUNNING',
            style: context.toneSectionLabel,
          ),
          const SizedBox(height: 8),
          _JobsCard(jobs: remaining),
        ],
      ],
    );
  }
}

class _RunningJobCard extends StatelessWidget {
  const _RunningJobCard({required this.job});

  final ActivityJob job;

  ToneIllustrationSubject get _subject => switch (job.role) {
    ToneRole.teal => ToneIllustrationSubject.restore,
    ToneRole.violet => ToneIllustrationSubject.sync,
    ToneRole.device => ToneIllustrationSubject.sync,
    ToneRole.cloud => ToneIllustrationSubject.protected,
    ToneRole.green => ToneIllustrationSubject.done,
    ToneRole.amber => ToneIllustrationSubject.paused,
    ToneRole.rose => ToneIllustrationSubject.error,
  };

  String _label(BuildContext context) {
    final verb = job.title.startsWith('Restoring')
        ? 'Restoring'
        : job.title.startsWith('Backing up')
        ? 'Backing up'
        : job.title.startsWith('Syncing')
        ? 'Syncing'
        : job.title;
    final fraction = job.fraction;
    return [
      verb,
      if (fraction != null) '${(fraction.clamp(0.0, 1.0) * 100).round()}%',
    ].join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final brightness = Theme.of(context).brightness;
    final accent = job.role.accent(brightness);
    final fraction = job.fraction;
    final canPause = job.running && job.canPause;
    final canCancel = job.canCancel;

    return ToneGlowCard(
      role: job.role,
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 18),
      glowAlignment: const Alignment(0, -0.45),
      glowRadius: 165,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(child: ToneIllustration(_subject, size: 150)),
          const SizedBox(height: 4),
          Text(
            _label(context).toUpperCase(),
            style: context.toneSectionLabel.copyWith(color: accent),
          ),
          const SizedBox(height: 6),
          Text(job.title, style: context.toneCardTitle.copyWith(fontSize: 20)),
          const SizedBox(height: 2),
          Text(job.subtitle, style: context.toneBody.copyWith(fontSize: 13)),
          if (fraction != null) ...[
            const SizedBox(height: 16),
            ToneProgressBar(
              value: fraction,
              role: job.role,
              height: 6,
              backgroundColor: mono.track,
            ),
          ],
          if (canPause || canCancel) ...[
            const SizedBox(height: 16),
            Row(
              children: [
                if (canPause)
                  Expanded(
                    child: ToneButton(
                      label: 'Pause',
                      icon: 'pause',
                      kind: ToneButtonKind.secondary,
                      compact: true,
                      expand: true,
                      onPressed: () => job.onPause?.call(),
                    ),
                  ),
                if (canPause && canCancel) const SizedBox(width: 10),
                if (canCancel)
                  Expanded(
                    child: ToneButton(
                      label: 'Cancel',
                      kind: ToneButtonKind.quiet,
                      compact: true,
                      expand: true,
                      onPressed: () => job.onCancel?.call(),
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _JobsCard extends StatelessWidget {
  const _JobsCard({required this.jobs});

  final List<ActivityJob> jobs;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: mono.surface,
        border: Border.all(color: mono.line),
        borderRadius: BorderRadius.circular(ToneRadius.card),
      ),
      child: Column(
        children: [
          for (var i = 0; i < jobs.length; i++) ...[
            if (i > 0)
              Divider(height: 1, thickness: 1, indent: 16, color: mono.line),
            ActivityJobRow(
              job: jobs[i],
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
            ),
          ],
        ],
      ),
    );
  }
}

/// Desktop sidebar: Running job card(s), then this backup's context and its
/// Backup settings rows (DK-S-23).
class _Sidebar extends ConsumerWidget {
  const _Sidebar({required this.jobs, required this.repo, required this.items});

  final List<ActivityJob> jobs;
  final RepositoryConfig? repo;
  final List<ActivityFeedItem>? items;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final repository = repo;
    final stats = repository == null
        ? null
        : ref.watch(repositoryStatsProvider(repository)).asData?.value;
    final policy = repository == null
        ? null
        : ref.watch(repositoryPolicyProvider(repository.id)).asData?.value;
    final running = jobs.where((job) => job.running).toList(growable: false);
    final queued = jobs.where((job) => job.queued).toList(growable: false);
    final hero = running.isNotEmpty ? running.first : null;
    final remaining = [...running.skip(hero == null ? 0 : 1), ...queued];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (hero != null) ...[
          Text('RUNNING', style: context.toneSectionLabel),
          const SizedBox(height: 8),
          _RunningJobCard(job: hero),
          const SizedBox(height: 24),
        ],
        if (remaining.isNotEmpty) ...[
          Text(
            hero == null ? 'QUEUED' : 'ALSO RUNNING',
            style: context.toneSectionLabel,
          ),
          const SizedBox(height: 8),
          _JobsCard(jobs: remaining),
          const SizedBox(height: 24),
        ],
        if (repository != null) ...[
          Text('BACKUP', style: context.toneSectionLabel),
          const SizedBox(height: 8),
          _BackupContextCard(
            repository: repository,
            items: items,
            stats: stats,
          ),
          if (running.isEmpty && policy != null) ...[
            const SizedBox(height: 24),
            Text('BACKUP SETTINGS', style: context.toneSectionLabel),
            const SizedBox(height: 8),
            _BackupSettingsCard(
              policy: policy,
              onOpen: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) =>
                      RepositorySettingsScreen(repository: repository),
                ),
              ),
            ),
          ],
        ],
      ],
    );
  }
}

class _BackupSettingsCard extends StatelessWidget {
  const _BackupSettingsCard({required this.policy, required this.onOpen});

  final SyncPolicy policy;
  final VoidCallback onOpen;

  static String _scheduleLabel(SyncPolicy policy) {
    return switch (policy.trigger) {
      SyncTrigger.manual => 'Manual',
      SyncTrigger.scheduled => switch (policy.cronExpression?.trim()) {
        null || '' => 'Scheduled',
        '@hourly' => 'Hourly',
        '@daily' => 'Daily',
        '@weekly' => 'Weekly',
        final cron => cron,
      },
      SyncTrigger.onFileChange => 'After files change',
      SyncTrigger.onAppOpen => 'When Syncter opens',
    };
  }

  static String _networkLabel(SyncPolicy policy) {
    return switch (policy.network) {
      NetworkConstraint.wifiOnly => 'Wi-Fi only',
      NetworkConstraint.unmeteredOnly => 'Unmetered only',
      NetworkConstraint.any => 'Any network',
    };
  }

  static String _cleanupLabel(RetentionPolicy retention) {
    if (!retention.autoCleanup) return 'Off';
    final days = retention.keepDaily;
    return 'Keep $days ${days == 1 ? 'day' : 'days'}';
  }

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final rows = <(ToneRole, String, String, String)>[
      (ToneRole.amber, 'calendar', 'Schedule', _scheduleLabel(policy)),
      (ToneRole.cloud, 'wifi', 'Network', _networkLabel(policy)),
      (
        ToneRole.violet,
        'brush-cleaning',
        'Cleanup',
        _cleanupLabel(policy.retention),
      ),
    ];
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: mono.surface,
        border: Border.all(color: mono.line),
        borderRadius: BorderRadius.circular(ToneRadius.card),
      ),
      child: Column(
        children: [
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0)
              Divider(height: 1, thickness: 1, indent: 16, color: mono.line),
            quietTappable(
              onTap: onOpen,
              borderRadius: BorderRadius.zero,
              child: SizedBox(
                height: 64,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: Row(
                    children: [
                      ToneTile(icon: rows[i].$2, role: rows[i].$1, size: 40),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              rows[i].$3,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: context.toneRowTitle,
                            ),
                            const SizedBox(height: 1),
                            Text(
                              rows[i].$4,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: context.toneCaption.copyWith(
                                fontSize: 12.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      QuietGlyph('chevron-right', size: 16, color: mono.faint),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _OfflineBanner extends StatelessWidget {
  const _OfflineBanner({required this.repository, required this.onRetry});

  final RepositoryConfig repository;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return ToneBanner(
      role: ToneRole.amber,
      icon: 'cloud-off',
      title: "${repository.name} can't be reached",
      body: "Retries when it's back online.",
      actionLabel: 'Retry',
      onAction: onRetry,
    );
  }
}

class _BackupContextCard extends StatelessWidget {
  const _BackupContextCard({
    required this.repository,
    required this.items,
    this.stats,
  });

  final RepositoryConfig repository;
  final List<ActivityFeedItem>? items;
  final DashboardStats? stats;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final feed = items ?? const <ActivityFeedItem>[];
    final backupItems = feed
        .where((item) => item.kind == ActivityKind.backup)
        .toList(growable: false);
    final lastBackup = backupItems.isEmpty ? null : backupItems.first.time;
    final isLocal = repository.type == 'local';
    final kind = isLocal ? 'This device · Local disk' : repository.path;
    final statsLoaded = stats?.statsLoaded == true;
    final versions =
        stats?.totalSnapshots ??
        backupItems.where((item) => item.snapshotId != null).length;
    final facts = <(String, String)>[
      ('Versions', '$versions'),
      (
        'Last backup',
        lastBackup == null ? '—' : formatFriendlyDateTime(lastBackup),
      ),
      (
        'Size',
        statsLoaded
            ? TransferFormatters.formatBytes(stats!.totalSizeBytes)
            : '—',
      ),
      (
        'Saved',
        statsLoaded
            ? '${stats!.compressionSpaceSaving.clamp(0, 100).round()}%'
            : '—',
      ),
    ];

    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: mono.surface,
        border: Border.all(color: mono.line),
        borderRadius: BorderRadius.circular(ToneRadius.card),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            child: Row(
              children: [
                ToneTile(
                  icon: isLocal ? 'laptop' : 'cloud',
                  role: isLocal ? ToneRole.device : ToneRole.cloud,
                  size: 40,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        repository.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.toneRowTitle,
                      ),
                      const SizedBox(height: 1),
                      Text(
                        kind,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.toneCaption.copyWith(fontSize: 12.5),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          for (final (label, value) in facts) ...[
            Divider(height: 1, thickness: 1, indent: 16, color: mono.line),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      label,
                      style: context.toneBody.copyWith(
                        fontSize: 12.5,
                        color: mono.muted,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Flexible(
                    child: Text(
                      value,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.right,
                      style: context.toneBody.copyWith(
                        fontSize: 13,
                        color: mono.ink,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// History, empty, loading and error states of the activity feed.
class _HistoryArea extends StatelessWidget {
  const _HistoryArea({
    required this.feedAsync,
    required this.repo,
    required this.onRetryLoad,
  });

  final AsyncValue<List<ActivityFeedItem>> feedAsync;
  final RepositoryConfig? repo;
  final VoidCallback onRetryLoad;

  @override
  Widget build(BuildContext context) {
    return feedAsync.when(
      loading: () => const Padding(
        padding: EdgeInsets.symmetric(vertical: 48),
        child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
      ),
      error: (error, _) => ToneEmptyState(
        subject: ToneIllustrationSubject.error,
        title: 'Could not load activity',
        body: uiErrorMessage(
          error,
          fallback: 'The activity feed could not be loaded. Try again.',
        ),
        actionLabel: 'Try again',
        onAction: onRetryLoad,
      ),
      data: (items) {
        if (items.isEmpty) {
          return Padding(
            padding: const EdgeInsets.only(top: 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const ToneIllustration(ToneIllustrationSubject.done, size: 220),
                const SizedBox(height: 16),
                Text(
                  'No activity yet',
                  textAlign: TextAlign.center,
                  style: context.toneSheetTitle,
                ),
                const SizedBox(height: 6),
                Text(
                  'Back up this device or run a sync to start the log.',
                  textAlign: TextAlign.center,
                  style: context.toneBody,
                ),
                const SizedBox(height: 20),
                SizedBox(
                  width: 220,
                  child: Stack(
                    alignment: Alignment.centerLeft,
                    children: [
                      QuietPrimaryButton(
                        label: 'Back up now',
                        onPressed: repo == null
                            ? null
                            : () => Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) =>
                                      BackupScreen(repository: repo!),
                                ),
                              ),
                      ),
                      Padding(
                        padding: const EdgeInsets.only(left: 22),
                        child: ExcludeSemantics(
                          child: IgnorePointer(
                            child: QuietGlyph(
                              'hard-drive-upload',
                              size: 16,
                              color: repo == null
                                  ? context.mono.faint
                                  : Colors.white,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        }
        final failed = items.first.bad ? items.first : null;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (failed != null) ...[
              _FailedJobCard(item: failed, repo: repo),
              const SizedBox(height: 24),
            ],
            Text('HISTORY', style: context.toneSectionLabel),
            const SizedBox(height: 8),
            _HistoryCard(items: items, repo: repo),
          ],
        );
      },
    );
  }
}

class _FailedJobCard extends StatelessWidget {
  const _FailedJobCard({required this.item, required this.repo});

  final ActivityFeedItem item;
  final RepositoryConfig? repo;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    return ToneGlowCard(
      role: ToneRole.rose,
      padding: const EdgeInsets.all(12),
      glowAlignment: const Alignment(-0.85, -0.2),
      glowRadius: 90,
      child: Row(
        children: [
          const ToneIllustration(ToneIllustrationSubject.error, size: 104),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  item.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: 'Inter',
                    fontSize: 14.5,
                    height: 20 / 14.5,
                    fontWeight: FontWeight.w600,
                    color: mono.ink,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  friendlyFolderPath(item.detail),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: context.toneBody.copyWith(
                    fontSize: 12,
                    height: 17 / 12,
                  ),
                ),
                const SizedBox(height: 8),
                ToneButton(
                  label: 'Retry',
                  icon: 'refresh-cw',
                  kind: ToneButtonKind.secondary,
                  compact: true,
                  onPressed: repo == null
                      ? null
                      : () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => BackupScreen(repository: repo!),
                          ),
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

class _HistoryCard extends StatelessWidget {
  const _HistoryCard({required this.items, required this.repo});

  final List<ActivityFeedItem> items;
  final RepositoryConfig? repo;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: mono.surface,
        border: Border.all(color: mono.line),
        borderRadius: BorderRadius.circular(ToneRadius.card),
      ),
      child: Column(
        children: [
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0)
              Divider(height: 1, thickness: 1, indent: 16, color: mono.line),
            _ActivityHistoryRow(item: items[i], repo: repo),
          ],
        ],
      ),
    );
  }
}

class _ActivityHistoryRow extends StatelessWidget {
  const _ActivityHistoryRow({required this.item, required this.repo});

  final ActivityFeedItem item;
  final RepositoryConfig? repo;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final date = formatVersionTime(context, item.time);
    final (role, glyph) = item.bad
        ? (ToneRole.rose, 'circle-alert')
        : switch (item.kind) {
            ActivityKind.backup => (ToneRole.green, 'circle-check'),
            ActivityKind.recovery => (ToneRole.teal, 'rotate-ccw'),
            ActivityKind.sync => (ToneRole.violet, 'refresh-cw'),
            ActivityKind.folderSync => (ToneRole.violet, 'refresh-cw'),
            ActivityKind.maintenance => (ToneRole.green, 'brush-cleaning'),
          };
    final onTap = switch (item.kind) {
      ActivityKind.backup =>
        item.snapshotId == null || repo == null
            ? null
            : () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => SnapshotBrowserScreen(
                    snapshotID: item.snapshotId!,
                    password: repo!.password,
                    snapshotLabel: formatVersionTime(context, item.time),
                    repository: repo!,
                  ),
                ),
              ),
      ActivityKind.sync ||
      ActivityKind.folderSync ||
      ActivityKind.maintenance => () => Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => const SyncSettingsScreen()),
      ),
      ActivityKind.recovery => null,
    };

    final row = Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
      child: Row(
        children: [
          ToneTile(icon: glyph, role: role, size: 40),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  item.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: 'Inter',
                    fontSize: 14,
                    height: 20 / 14,
                    fontWeight: FontWeight.w600,
                    color: mono.ink,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  // Older entries stored raw sandbox paths; show the readable
                  // place.
                  '${friendlyFolderPath(item.detail)} · $date',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.toneCaption.copyWith(fontSize: 12),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          QuietGlyph('chevron-right', size: 16, color: mono.faint),
        ],
      ),
    );

    if (onTap == null) return row;
    return quietTappable(
      onTap: onTap,
      borderRadius: BorderRadius.zero,
      child: row,
    );
  }
}
