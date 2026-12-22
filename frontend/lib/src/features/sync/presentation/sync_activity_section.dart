import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart' hide SyncJob;
import '../../../core/database/reread_after_writes.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/async_open_container.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_icon.dart';
import '../../../core/widgets/tone/tone_ignore_rules_card.dart';
import '../../../core/widgets/tone/tone_progress.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_sidebar.dart';
import '../../../core/widgets/tone/tone_skeleton.dart';
import '../../../core/widgets/tone/tone_text.dart';
import '../../../core/widgets/tone/tone_toast.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../activity/application/activity_history.dart';
import '../../dashboard/application/repository_browser_controller.dart';
import '../../dashboard/domain/repository_config.dart';
import '../../folder_sync/application/folder_sync_run_history.dart';
import '../../folder_sync/application/folder_sync_skip_actions.dart';
import '../../folder_sync/data/sync_pair_service.dart';
import '../../folder_sync/presentation/folder_sync_pair_detail_screen.dart';
import '../../folder_sync/presentation/folder_sync_pair_edit_screen.dart';
import '../../folder_sync/presentation/folder_sync_screen.dart';
import '../../settings/presentation/repository_settings_screen.dart';
import '../application/sync_job_queue.dart';
import '../domain/sync_types.dart';

/// The jobs this device has run, newest first, for Sync activity and
/// the desktop Sync home / Folder sync "Sync activity" groups.
///
/// Folder-sync runs come from `sync_runs` (they never write `sync_jobs`), so
/// a stopped or skipped folder-sync run appears here with its pair id
final syncJobHistoryProvider = FutureProvider.autoDispose<List<SyncJob>>((
  ref,
) async {
  final limit = ref.watch(historyLimitProvider(syncActivityList));
  final database = ref.watch(appDatabaseProvider);
  rereadAfterWrites(ref, database, [database.syncJobs]);
  final jobs = await ref
      .watch(syncJobQueueProvider)
      .getJobHistory(limit: limit);
  final runs = await ref.watch(folderSyncRunJobsProvider.future);
  final merged = <SyncJob>[...jobs, ...runs]
    ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
  return merged.take(limit).toList(growable: false);
});

/// One readable sync job row: mode · trigger, outcome or percentage, and progress
/// progress while it runs.
class SyncJobRow extends ConsumerWidget {
  const SyncJobRow({super.key, required this.job});

  final SyncJob job;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final brightness = Theme.of(context).brightness;
    final failed =
        job.status == SyncJobStatus.failed || job.status == SyncJobStatus.dead;
    final active = job.status == SyncJobStatus.active;
    // A run stopped by folder access keeps its trigger title
    // and reads the rose status line instead of an outcome.
    final stopped = job.stopDetail != null && failed;
    // An empty-side stop reads amber, and 182: a run
    // in its three tries reads the amber waiting line with no outcome.
    final emptySide = job.emptySideDetail != null && failed;
    final waiting = job.waitingDetail != null && active;
    final warnings =
        job.status == SyncJobStatus.done &&
        (job.ignoreProblems.isNotEmpty || job.skippedCount > 0);
    final status = _statusLabel(job);
    final detail = stopped
        ? job.stopDetail!
        : emptySide
        ? job.emptySideDetail!
        : waiting
        ? job.waitingDetail!
        : warnings
        ? 'Completed with warnings'
        : job.status == SyncJobStatus.done
        ? 'Completed${job.duration != null ? ' in ${job.duration!.inSeconds}s' : ''}'
        : active
        ? '${(job.progress * 100).clamp(0, 99).round()}%'
        : status;
    final icon = switch (job.status) {
      SyncJobStatus.failed || SyncJobStatus.dead => 'circle-alert',
      SyncJobStatus.done => warnings ? 'file-warning' : 'circle-check',
      SyncJobStatus.paused || SyncJobStatus.interrupted => 'pause',
      SyncJobStatus.cancelled => 'x',
      SyncJobStatus.queued => 'clock',
      SyncJobStatus.active => 'refresh-ccw',
    };

    final title =
        '${job.modeLabel ?? _modeLabel(job.syncMode)} · ${_triggerLabel(job.triggerType)}';
    if (active && !waiting) {
      // The shared ToneListRow does not expose a semantics label for its
      // progress bar; names it "Sync job progress".
      return Container(
        constraints: const BoxConstraints(minHeight: 64),
        padding: const EdgeInsets.fromLTRB(12, 13, 16, 5),
        child: Row(
          children: [
            SizedBox(
              width: 36,
              height: 36,
              child: Center(
                child: ToneIcon(
                  icon,
                  size: 24,
                  role: ToneRole.device,
                  color: context.mono.ink,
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
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: context.toneRowTitle.copyWith(
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    detail,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: context.toneBody.copyWith(
                      fontSize: 12.5,
                      height: 17 / 12.5,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Padding(
                    padding: const EdgeInsets.only(right: 60),
                    child: ToneProgressBar(
                      value: job.progress.clamp(0.0, 1.0).toDouble(),
                      role: ToneRole.violet,
                      backgroundColor: context.mono.surface,
                      semanticLabel: 'Sync job progress',
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }
    final row = ToneListRow(
      title: title,
      subtitle: detail,
      // Design every row is 64 px and the status line is the
      // muted 12.5 / 400 caption; the rose or amber meaning lives in the tile
      leading: stopped
          // Design the stopped row carries the 40 px rose refresh tile
          // (text at x+68, title 600) and no trailing chevron.
          ? const ToneTile(icon: 'refresh-cw', role: ToneRole.rose, size: 40)
          : emptySide
          // The empty-side stop keeps the trigger title with
          // the amber refresh tile.
          ? const ToneTile(icon: 'refresh-cw', role: ToneRole.amber, size: 40)
          : waiting
          // The waiting row carries the amber clock tile.
          ? const ToneTile(icon: 'clock', role: ToneRole.amber, size: 40)
          : warnings
          ? const ToneTile(icon: 'file-warning', role: ToneRole.amber, size: 40)
          : ToneIcon(
              icon,
              size: 24,
              role: failed ? ToneRole.rose : ToneRole.device,
              color: failed
                  ? ToneRole.rose.accent(brightness)
                  : context.mono.ink,
            ),
      danger: failed && !stopped && !emptySide,
      height: 64,
      trailingChevron: !warnings && !stopped && !emptySide && !waiting,
      // The stopped and waiting rows open the
      // pair page they describe.
      onTap: stopped || emptySide || waiting
          ? null
          : warnings
          ? () => _openWarnings(context, ref)
          : null,
    );
    // The stopped and waiting rows open the pair
    // page they describe, as a container transform after the pair lookup.
    final pairId = job.pairId;
    if (!(stopped || emptySide || waiting) || pairId == null) return row;
    return AsyncOpenContainer(
      closedBuilder: (context, open) => quietTappable(
        onTap: open,
        borderRadius: BorderRadius.zero,
        child: row,
      ),
      resolve: () => _resolvePairPage(ref, pairId),
    );
  }

  /// The pair page of this row's folder-sync pair, on the repository it
  /// belongs to. Null when either record is gone.
  Future<Widget?> _resolvePairPage(WidgetRef ref, String pairId) async {
    final pairService = ref.read(syncPairServiceProvider);
    final repositories = ref.read(repositoriesProvider.future);
    final pair = await pairService.get(pairId);
    if (pair == null) return null;
    for (final repository in await repositories) {
      if (repository.id == pair.repositoryId) {
        return FolderSyncPairDetailScreen(pair: pair, repository: repository);
      }
    }
    return null;
  }

  /// The details sheet, or the skipped-files list when the run
  /// only skipped files.
  void _openWarnings(BuildContext context, WidgetRef ref) {
    if (job.ignoreProblems.isNotEmpty) {
      showIgnoreProblemsSheet(
        context,
        problems: job.ignoreProblems,
        skipped: job.skipped,
        sync: job.syncMode != SyncMode.backup,
        finishedAt: job.finishedAt,
        onEditRules: () => _editRules(context, ref),
      );
      return;
    }
    final pairId = job.pairId;
    showSyncSkippedFilesSheet(
      context,
      skipped: job.skipped,
      skippedCount: job.skippedCount,
      subject: job.pairName ?? '',
      onTryAgain: pairId == null
          ? null
          : () => unawaited(rerunFolderSyncPair(ref, pairId)),
      onAlwaysSkip: pairId == null
          ? null
          : () => unawaited(_alwaysSkip(context, ref, pairId)),
    );
  }

  Future<void> _alwaysSkip(
    BuildContext context,
    WidgetRef ref,
    String pairId,
  ) async {
    final paths = job.skipped.map((item) => item.path).toList(growable: false);
    final saved = await alwaysSkipFolderSyncPaths(ref, pairId, paths);
    if (saved || !context.mounted) return;
    showToneToast(
      context,
      message: 'Your changes were not saved. Try again.',
      type: ToneToastType.error,
      icon: 'triangle-alert',
    );
  }

  Future<void> _editRules(BuildContext context, WidgetRef ref) async {
    final repositories = await ref.read(repositoriesProvider.future);
    RepositoryConfig? repository;
    for (final candidate in repositories) {
      if (candidate.id == job.repositoryId) {
        repository = candidate;
        break;
      }
    }
    if (!context.mounted) return;
    if (job.syncMode == SyncMode.backup) {
      if (repository == null) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => RepositorySettingsScreen(
            repository: repository!,
            focusNeverBackUp: true,
          ),
        ),
      );
      return;
    }
    final pairId = job.pairId;
    if (pairId == null) {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => FolderSyncScreen(repository: repository),
        ),
      );
      return;
    }
    final pair = await ref.read(syncPairServiceProvider).get(pairId);
    if (pair == null || repository == null || !context.mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => FolderSyncPairEditScreen(
          repository: repository!,
          pair: pair,
          focusNeverSync: true,
        ),
      ),
    );
  }

  static String _modeLabel(SyncMode mode) => switch (mode) {
    SyncMode.backup => 'Backup',
    SyncMode.oneWay => 'One-way',
    SyncMode.twoWay => 'Two-way',
  };

  static String _triggerLabel(String trigger) => switch (trigger) {
    'scheduled' => 'Scheduled',
    'onFileChange' || 'fileChange' => 'File change',
    'onAppOpen' || 'appOpen' => 'App open',
    _ => 'Manual',
  };

  static String _statusLabel(SyncJob job) => switch (job.status) {
    SyncJobStatus.queued => 'Queued',
    SyncJobStatus.active => 'Running',
    SyncJobStatus.done => 'Completed',
    SyncJobStatus.failed => 'Failed',
    SyncJobStatus.dead => 'Failed permanently',
    SyncJobStatus.paused => 'Paused',
    SyncJobStatus.cancelled => 'Cancelled',
    SyncJobStatus.interrupted => 'Interrupted',
  };
}

/// The "Sync activity" section used on the desktop Sync home and Folder sync
/// designs: up to [limit] recent jobs from [syncJobHistoryProvider].
class SyncActivitySection extends ConsumerWidget {
  const SyncActivitySection({super.key, this.limit = 4});

  final int limit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final jobsAsync = ref.watch(syncJobHistoryProvider);
    return jobsAsync.when(
      skipLoadingOnReload: true,
      loading: () => const ToneSidebarSection(
        title: 'Sync activity',
        child: ToneSkeleton(rows: 3),
      ),
      error: (_, _) => const ToneSidebarSection(
        title: 'Sync activity',
        child: ToneNote(
          'Sync activity could not be loaded. Check your connection and try again.',
        ),
      ),
      data: (jobs) => ToneSidebarSection(
        title: 'Sync activity',
        child: jobs.isEmpty
            ? const ToneNote('No sync jobs yet')
            : ToneGroupCard(
                children: [
                  for (final job in jobs.take(limit)) SyncJobRow(job: job),
                ],
              ),
      ),
    );
  }
}
