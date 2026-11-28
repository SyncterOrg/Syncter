import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/folder_display.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/database/app_database.dart' hide SyncJob;
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../backup/presentation/backup_screen.dart';
import '../../snapshot_browser/presentation/snapshot_browser_screen.dart';
import '../../sync/application/sync_job_queue.dart';
import '../../sync/domain/sync_types.dart';
import '../../sync/presentation/sync_settings_screen.dart';
import '../application/repository_browser_controller.dart';
import '../data/activity_ledger_service.dart';
import '../domain/repository_config.dart';

enum ActivityKind { backup, recovery, sync, folderSync }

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

/// Full activity screen opened from the Backup tab's activity rail.
class ActivityScreen extends ConsumerWidget {
  const ActivityScreen({super.key, required this.repository});

  final RepositoryConfig repository;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final feedAsync = ref.watch(activityFeedProvider(repository));

    return QuietPage(
      maxWidth: 720,
      scrollable: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          QuietHeader(
            title: 'Activity',
            subtitle: '${repository.name} · backups, sync and recovery',
            onBack: () => Navigator.of(context).maybePop(),
          ),
          const SizedBox(height: 36),
          Expanded(
            child: feedAsync.when(
              loading: () => const Center(
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              error: (error, _) => QuietEmptyState(
                title: 'Could not load activity',
                body: uiErrorMessage(
                  error,
                  fallback: 'The activity feed could not be loaded. Try again.',
                ),
                action: QuietLink(
                  label: 'Try again',
                  onTap: () => ref.invalidate(activityFeedProvider(repository)),
                ),
              ),
              data: (items) => items.isEmpty
                  ? QuietEmptyState(
                      title: 'No activity yet',
                      body:
                          'Back up this device or run a sync to start the log.',
                      action: SizedBox(
                        width: 216,
                        child: QuietPrimaryButton(
                          label: 'Back up now',
                          onPressed: () => Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) =>
                                  BackupScreen(repository: repository),
                            ),
                          ),
                        ),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.only(bottom: 32),
                      itemCount: items.length,
                      itemBuilder: (context, index) {
                        final item = items[index];
                        return _ActivityRow(
                          item: item,
                          onTap: switch (item.kind) {
                            ActivityKind.backup =>
                              item.snapshotId == null
                                  ? null
                                  : () => Navigator.of(context).push(
                                      MaterialPageRoute<void>(
                                        builder: (_) => SnapshotBrowserScreen(
                                          snapshotID: item.snapshotId!,
                                          password: repository.password,
                                          snapshotLabel: formatVersionTime(
                                            context,
                                            item.time,
                                          ),
                                          repository: repository,
                                        ),
                                      ),
                                    ),
                            ActivityKind.sync || ActivityKind.folderSync =>
                              () => Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => const SyncSettingsScreen(),
                                ),
                              ),
                            ActivityKind.recovery => null,
                          },
                        );
                      },
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ActivityRow extends StatelessWidget {
  const _ActivityRow({required this.item, required this.onTap});

  final ActivityFeedItem item;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    // Same local, locale-formatted time as the rest of the app.
    final date = formatVersionTime(context, item.time);
    final glyph = switch (item.kind) {
      ActivityKind.backup => 'cloud-check',
      ActivityKind.recovery => 'rotate-ccw',
      ActivityKind.sync => 'refresh-ccw',
      ActivityKind.folderSync => 'folders',
    };
    return QuietRow(
      title: item.title,
      // Older entries stored raw sandbox paths; show the readable place.
      subtitle: '${friendlyFolderPath(item.detail)} · $date',
      leading: QuietIcon(glyph, size: 19),
      onTap: onTap,
    );
  }
}
