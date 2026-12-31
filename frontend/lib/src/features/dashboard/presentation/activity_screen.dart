import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart' hide SyncJob;
import '../../../core/ffi/repository.dart';
import '../../../core/ignore/ignore_problem.dart';
import '../../../core/platform/folder_display.dart';
import '../../../core/platform/repository_capabilities.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/time_formatters.dart';
import '../../../core/utils/transfer_formatters.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/async_open_container.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../../core/widgets/tone/tone_pushed_header.dart';
import '../../../core/widgets/tone/tone_banner.dart';
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_glow_card.dart';
import '../../../core/widgets/tone/tone_icon.dart';
import '../../../core/widgets/tone/tone_ignore_rules_card.dart';
import '../../../core/widgets/tone/tone_illustration.dart';
import '../../../core/widgets/tone/tone_progress.dart';
import '../../../core/widgets/tone/tone_skeleton.dart';
import '../../../core/widgets/tone/tone_tap_target.dart';
import '../../../core/widgets/tone/tone_toast.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../activity/application/activity_history.dart';
import '../../activity/application/activity_jobs.dart';
import '../../activity/application/activity_sidebar_data.dart';
import '../../activity/application/job_results.dart';
import '../../activity/presentation/activity_widgets.dart';
import '../../backup/domain/backup_plan.dart';
import '../../backup/presentation/backup_screen.dart';
import '../../folder_sync/application/folder_sync_skip_actions.dart';
import '../../folder_sync/data/sync_pair_service.dart';
import '../../folder_sync/domain/sync_empty_side.dart';
import '../../folder_sync/presentation/folder_sync_pair_detail_screen.dart';
import '../../folder_sync/presentation/folder_sync_pair_edit_screen.dart';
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

String _historyWhen(DateTime time) {
  final now = DateTime.now();
  final diff = now.difference(time);
  if (diff.inMinutes < 1) return 'Just now';
  if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
  if (diff.inHours < 24) return '${diff.inHours}h ago';
  final local = time.toLocal();
  final yesterday = now.subtract(const Duration(days: 1));
  if (local.year == yesterday.year &&
      local.month == yesterday.month &&
      local.day == yesterday.day) {
    return 'Yesterday';
  }
  if (local.year == now.year) {
    return '${monthNames[local.month - 1]} ${local.day}';
  }
  return '${local.year}-${local.month.toString().padLeft(2, '0')}-'
      '${local.day.toString().padLeft(2, '0')}';
}

class ActivityFeedItem {
  const ActivityFeedItem({
    required this.id,
    required this.kind,
    required this.title,
    required this.detail,
    required this.time,
    this.snapshotId,
    this.pairId,
    this.openPairPage = false,
    this.bad = false,
    this.role,
    this.icon,
    this.subtitle,
    this.ignoreProblems = const [],
    this.skipped = const [],
    this.skippedCount = 0,
  });

  final String id;
  final ActivityKind kind;
  final String title;
  final String detail;
  final DateTime time;
  final String? snapshotId;

  /// The sync pair of a folder-sync row, for its "Edit rules" link.
  final String? pairId;

  /// A stopped folder-sync row opens its pair page instead of Sync settings
  final bool openPairPage;
  final bool bad;

  /// Optional role and glyph for permission-result rows.
  final ToneRole? role;
  final String? icon;

  /// Full subtitle when the row must not append the relative time again.
  final String? subtitle;

  /// Ignore-file problems of a run with warnings.
  final List<IgnoreProblem> ignoreProblems;
  final List<BackupPathIssue> skipped;

  /// Exact number of skipped files, when the engine capped the list.
  final int skippedCount;
}

final activityFeedProvider =
    FutureProvider.family<List<ActivityFeedItem>, RepositoryConfig>((
      ref,
      repository,
    ) async {
      ref.listen(jobResultsProvider, (_, _) => ref.invalidateSelf());
      final snapshots = await ref.watch(
        repositorySnapshotsProvider(repository).future,
      );
      final restoreEvents = await ref
          .watch(activityLedgerServiceProvider)
          .recent(repository.id);
      final limit = ref.watch(historyLimitProvider(repository.id));
      final jobs = await ref
          .watch(syncJobQueueProvider)
          .getJobHistory(limit: limit, notableFor: repository.id);
      final database = ref.watch(appDatabaseProvider);
      final pairs = await (database.select(
        database.syncPairs,
      )..where((pair) => pair.repositoryId.equals(repository.id))).get();
      final pairNames = {for (final pair in pairs) pair.id: pair.name};
      final runs = await ref
          .watch(syncPairServiceProvider)
          .recentRuns(limit: limit, pairIds: pairNames.keys);
      final pairSources = {
        for (final pair in pairs)
          pair.id: _firstEndpointPath(pair.sourcesJson, local: true),
      };
      final pairDestinations = {
        for (final pair in pairs)
          pair.id: _firstEndpointPath(pair.destinationsJson, local: false),
      };
      final runStats = {
        for (final run in runs) run.id: folderRunStats(run.statsJson),
      };

      bool nearLedger(DateTime time, String prefix) => restoreEvents.any(
        (event) =>
            event.kind == 'backup' &&
            (event.title.startsWith(prefix) ||
                event.ignoreProblems.isNotEmpty) &&
            event.occurredAt.difference(time).inSeconds.abs() < 120,
      );

      final items = <ActivityFeedItem>[
        for (final snapshot in snapshots)
          if (!nearLedger(snapshot.time, 'Backed up,'))
            ActivityFeedItem(
              id: 'backup-${snapshot.id}',
              kind: ActivityKind.backup,
              title: 'Backup succeeded',
              detail:
                  '${snapshot.paths.length} '
                  '${snapshot.paths.length == 1 ? 'path' : 'paths'} · '
                  '${snapshot.hostname.trim().isEmpty ? 'this device' : snapshot.hostname}',
              subtitle:
                  '${snapshot.hostname.trim().isEmpty ? 'this device' : snapshot.hostname}'
                  ' · ${_historyWhen(snapshot.time)}',
              time: snapshot.time,
              snapshotId: snapshot.id,
            ),
        // A finished backup job already appears as its version ("Backup
        // succeeded"); listing the job too showed one backup twice. A run
        // that skipped files or stopped for permissions gets its own row.
        for (final job
            in jobs
                .where(
                  (job) =>
                      !(job.syncMode == SyncMode.backup &&
                          job.status == SyncJobStatus.done &&
                          job.skippedCount == 0 &&
                          job.ignoreProblems.isEmpty),
                )
                .map((job) => _syncJobActivity(job, repository, nearLedger))
                .whereType<ActivityFeedItem>())
          job,
        for (final run in runs)
          folderRunActivityItem(
            id: run.id,
            pairId: run.pairId,
            status: run.status.wireValue,
            startedAt: run.startedAt.millisecondsSinceEpoch,
            finishedAt: run.finishedAt?.millisecondsSinceEpoch,
            errorMessage: run.errorMessage,
            pairName: pairNames[run.pairId] ?? 'Folder pair',
            sourceFolder: _baseName(pairSources[run.pairId] ?? ''),
            destinationFolder: _baseName(pairDestinations[run.pairId] ?? ''),
            stopReview: syncEmptySideReview(run.statsJson),
            stats: runStats[run.id] ?? folderRunStats('{}'),
          ),
        for (final event in restoreEvents)
          if (!(event.kind == 'backup' &&
              event.status == 'success' &&
              event.ignoreProblems.isEmpty))
            _ledgerActivity(event),
      ]..sort((a, b) => b.time.compareTo(a.time));
      return items.take(limit).toList(growable: false);
    });

ActivityFeedItem? _syncJobActivity(
  SyncJob job,
  RepositoryConfig repository,
  bool Function(DateTime time, String prefix) nearLedger,
) {
  final time = job.finishedAt ?? job.startedAt ?? job.createdAt;
  final isBackup = job.syncMode == SyncMode.backup;
  if (isBackup &&
      job.status == SyncJobStatus.done &&
      job.ignoreProblems.isNotEmpty) {
    if (nearLedger(time, 'Backed up,')) return null;
    return ActivityFeedItem(
      id: 'sync-${job.id}',
      kind: ActivityKind.backup,
      title: 'Completed with warnings',
      detail: repository.name,
      subtitle: _warningSubtitle(
        repository.name,
        skippedCount: job.skippedCount,
        warnings: job.ignoreProblems.length,
      ),
      time: time,
      role: ToneRole.amber,
      icon: 'file-warning',
      ignoreProblems: job.ignoreProblems,
      skipped: job.skipped,
    );
  }
  if (isBackup && job.status == SyncJobStatus.done && job.skippedCount > 0) {
    if (nearLedger(time, 'Backed up,')) return null;
    final count = job.skippedCount;
    return ActivityFeedItem(
      id: 'sync-${job.id}',
      kind: ActivityKind.backup,
      title: 'Backed up, $count ${count == 1 ? 'file' : 'files'} skipped',
      detail: repository.name,
      subtitle: '${repository.name} · ${formatFriendlyDateTime(time)}',
      time: time,
      role: ToneRole.amber,
      icon: 'file-warning',
    );
  }
  final error = job.errorMessage ?? '';
  if (isBackup &&
      (job.status == SyncJobStatus.failed ||
          job.status == SyncJobStatus.dead)) {
    if (error.contains('SOURCE_UNREADABLE') ||
        error.contains("can't be read")) {
      return ActivityFeedItem(
        id: 'sync-${job.id}',
        kind: ActivityKind.backup,
        title: 'Backup stopped',
        detail: repository.name,
        subtitle: "${repository.name} · A folder can't be read",
        time: time,
        role: ToneRole.rose,
        icon: 'triangle-alert',
        bad: true,
      );
    }
    if (error.contains('SOURCE_EMPTY') ||
        error.contains('no files') ||
        error.contains('exclude every file')) {
      final excluded = error.contains('exclude') || error.contains('filters');
      return ActivityFeedItem(
        id: 'sync-${job.id}',
        kind: ActivityKind.backup,
        title: 'Nothing saved',
        detail: repository.name,
        subtitle: excluded
            ? '${repository.name} · No files left to back up'
            : '${repository.name} · This folder has no files',
        time: time,
        role: ToneRole.amber,
        icon: excluded ? 'list-filter' : 'folder',
      );
    }
  }
  return ActivityFeedItem(
    id: 'sync-${job.id}',
    kind: isBackup ? ActivityKind.backup : ActivityKind.sync,
    title: syncJobTitle(job),
    detail: syncJobTrigger(job.triggerType),
    time: time,
    bad: job.status == SyncJobStatus.failed || job.status == SyncJobStatus.dead,
  );
}

ActivityFeedItem folderRunActivityItem({
  required String id,
  required String pairId,
  required String status,
  required int startedAt,
  required int? finishedAt,
  required String? errorMessage,
  required String pairName,
  String sourceFolder = '',
  String destinationFolder = '',
  SyncEmptySideReview? stopReview,
  required ({
    List<IgnoreProblem> problems,
    int problemCount,
    List<BackupPathIssue> skipped,
    int skippedCount,
  })
  stats,
}) {
  final time = DateTime.fromMillisecondsSinceEpoch(finishedAt ?? startedAt);
  final error = errorMessage ?? '';
  if (status == 'success' &&
      (stats.problems.isNotEmpty || stats.skippedCount > 0)) {
    // A run that only skipped files reads "<name> · N files
    // skipped"; one that also hit ignore-file problems combines both exact
    // totals. The count keys are the engine's, so a capped list still shows
    // the real number (contract section 5).
    final subtitle = stats.skippedCount > 0 && stats.problems.isEmpty
        ? '$pairName · ${stats.skippedCount} '
              '${stats.skippedCount == 1 ? 'file' : 'files'} skipped'
        : _warningSubtitle(
            pairName,
            skippedCount: stats.skippedCount,
            warnings: stats.problemCount > 0
                ? stats.problemCount
                : stats.problems.length,
          );
    return ActivityFeedItem(
      id: 'folder-$id',
      kind: ActivityKind.folderSync,
      title: 'Completed with warnings',
      detail: pairName,
      subtitle: subtitle,
      time: time,
      role: ToneRole.amber,
      icon: 'file-warning',
      pairId: pairId,
      ignoreProblems: stats.problems,
      skipped: stats.skipped,
      skippedCount: stats.skippedCount,
    );
  }
  if (error.contains('SOURCE_EMPTY')) {
    // The amber row names the pair and the empty
    // side the run stopped on.
    final named = stopReview?.name ?? '';
    final cause = syncStopCause(
      reason: stopReview?.reason ?? '',
      folder: named.isNotEmpty ? named : sourceFolder,
    );
    return ActivityFeedItem(
      id: 'folder-$id',
      kind: ActivityKind.folderSync,
      title: 'Sync stopped',
      detail: pairName,
      subtitle: '$pairName · $cause',
      time: time,
      role: ToneRole.amber,
      icon: 'refresh-cw',
      pairId: pairId,
      openPairPage: true,
    );
  }
  // The row names the side that stopped and the
  // folder it could not read or write. It stays a history row: the Activity
  // screen's lead card is for a failed backup job (draws the
  // stopped sync as a row).
  if (error.contains('SOURCE_UNREADABLE')) {
    return ActivityFeedItem(
      id: 'folder-$id',
      kind: ActivityKind.folderSync,
      title: 'Sync stopped',
      detail: pairName,
      subtitle: "$pairName · Can't read $sourceFolder",
      time: time,
      role: ToneRole.rose,
      icon: 'refresh-cw',
      pairId: pairId,
      openPairPage: true,
    );
  }
  if (error.contains('DEST_PERMISSION_DENIED')) {
    return ActivityFeedItem(
      id: 'folder-$id',
      kind: ActivityKind.folderSync,
      title: 'Sync stopped',
      detail: pairName,
      subtitle: "$pairName · Can't write $destinationFolder",
      time: time,
      role: ToneRole.rose,
      icon: 'refresh-cw',
      pairId: pairId,
      openPairPage: true,
    );
  }
  if (error.contains('BACKUP_STORAGE')) {
    return ActivityFeedItem(
      id: 'folder-$id',
      kind: ActivityKind.folderSync,
      title: 'Sync stopped',
      detail: pairName,
      subtitle: '$pairName · $syncBackupStorageCause',
      time: time,
      role: ToneRole.rose,
      icon: 'refresh-cw',
      pairId: pairId,
      openPairPage: true,
    );
  }
  return ActivityFeedItem(
    id: 'folder-$id',
    kind: ActivityKind.folderSync,
    title: 'Folder sync $status',
    detail: pairName,
    time: time,
    bad: status == 'failed',
    pairId: pairId,
  );
}

/// `"<name> · N ignore-file problems"` or
/// `"<name> · N skipped · N warnings"`.
String _warningSubtitle(
  String name, {
  required int skippedCount,
  required int warnings,
}) {
  final warningWord = warnings == 1 ? 'warning' : 'warnings';
  if (skippedCount > 0) {
    return '$name · $skippedCount skipped · $warnings $warningWord';
  }
  return '$name · $warnings ignore-file '
      '${warnings == 1 ? 'problem' : 'problems'}';
}

/// The stored stats a folder-sync run carries: ignore-file problems with
/// their exact total and the skipped files with theirs (contract section 5).
({
  List<IgnoreProblem> problems,
  int problemCount,
  List<BackupPathIssue> skipped,
  int skippedCount,
})
folderRunStats(String statsJson) {
  var problems = const <IgnoreProblem>[];
  var problemCount = 0;
  var skipped = const <BackupPathIssue>[];
  var skippedCount = 0;
  if (statsJson.trim().isEmpty) {
    return (
      problems: problems,
      problemCount: problemCount,
      skipped: skipped,
      skippedCount: skippedCount,
    );
  }
  try {
    final decoded = jsonDecode(statsJson);
    if (decoded is Map) {
      problems = IgnoreProblem.listFromJson(decoded['ignore_problems']);
      final rawProblems = decoded['ignore_problems_count'];
      problemCount = rawProblems is num ? rawProblems.toInt() : problems.length;
      final rawSkipped = decoded['skipped'];
      if (rawSkipped is List) {
        skipped = rawSkipped
            .whereType<Map<Object?, Object?>>()
            .map(
              (item) => BackupPathIssue.fromMap(
                item.map((key, value) => MapEntry(key.toString(), value)),
              ),
            )
            .toList(growable: false);
      }
      final rawCount = decoded['skipped_count'];
      skippedCount = rawCount is num ? rawCount.toInt() : skipped.length;
    }
  } on Object {
    // Malformed stats leave the row without counts.
  }
  return (
    problems: problems,
    problemCount: problemCount,
    skipped: skipped,
    skippedCount: skippedCount,
  );
}

/// The first endpoint path stored on a pair row, local path preferred.
String _firstEndpointPath(String raw, {required bool local}) {
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! List || decoded.isEmpty) return '';
    final first = decoded.first;
    if (first is! Map) return '';
    final path = first['path'];
    final localPath = first['localPath'];
    final value = local && localPath is String && localPath.isNotEmpty
        ? localPath
        : path;
    return value is String ? value : '';
  } on Object {
    return '';
  }
}

String _baseName(String path) {
  final cleaned = path.trim().replaceAll(RegExp(r'[/\\]+$'), '');
  if (cleaned.isEmpty) return '';
  return cleaned.split(RegExp(r'[/\\]')).last;
}

/// The pair page of a stopped folder-sync row, on the repository the row
/// belongs to. Null when the pair is gone.
Future<Widget?> _resolvePairPage(
  WidgetRef ref,
  String pairId,
  RepositoryConfig repository,
) async {
  final pair = await ref.read(syncPairServiceProvider).get(pairId);
  if (pair == null) return null;
  return FolderSyncPairDetailScreen(pair: pair, repository: repository);
}

/// "Always skip these files" from an Activity row appends the
/// listed paths to the pair's Never sync list and saves at once.
Future<void> _alwaysSkipFromActivity(
  BuildContext context,
  WidgetRef ref,
  String pairId,
  List<String> paths,
) async {
  final saved = await alwaysSkipFolderSyncPaths(ref, pairId, paths);
  if (saved || !context.mounted) return;
  showToneToast(
    context,
    message: 'Your changes were not saved. Try again.',
    type: ToneToastType.error,
    icon: 'triangle-alert',
  );
}

ActivityFeedItem _ledgerActivity(ActivityLedgerEntry event) {
  final kind = switch (event.kind) {
    'folderSync' => ActivityKind.folderSync,
    'recovery' => ActivityKind.recovery,
    'backup' => ActivityKind.backup,
    'maintenance' => ActivityKind.maintenance,
    _ => ActivityKind.sync,
  };
  if (event.kind == 'backup') {
    if (event.ignoreProblems.isNotEmpty &&
        event.title != 'Backup stopped' &&
        event.title != 'Nothing saved') {
      return ActivityFeedItem(
        id: 'ledger-${event.id}',
        kind: kind,
        title: 'Completed with warnings',
        detail: event.detail,
        subtitle: _warningSubtitle(
          event.detail,
          skippedCount: event.skippedCount,
          warnings: event.ignoreProblems.length,
        ),
        time: event.occurredAt,
        role: ToneRole.amber,
        icon: 'file-warning',
        ignoreProblems: event.ignoreProblems,
        skipped: event.skipped,
      );
    }
    if (event.title.startsWith('Backed up,')) {
      return ActivityFeedItem(
        id: 'ledger-${event.id}',
        kind: kind,
        title: event.title,
        detail: event.detail,
        subtitle:
            '${event.detail} · ${formatFriendlyDateTime(event.occurredAt)}',
        time: event.occurredAt,
        role: ToneRole.amber,
        icon: 'file-warning',
      );
    }
    if (event.title == 'Backup stopped') {
      return ActivityFeedItem(
        id: 'ledger-${event.id}',
        kind: kind,
        title: event.title,
        detail: event.detail,
        subtitle: event.detail,
        time: event.occurredAt,
        role: ToneRole.rose,
        icon: 'triangle-alert',
        bad: true,
      );
    }
    if (event.title == 'Nothing saved') {
      final excluded = event.detail.contains('filters');
      return ActivityFeedItem(
        id: 'ledger-${event.id}',
        kind: kind,
        title: event.title,
        detail: event.detail,
        subtitle: event.detail,
        time: event.occurredAt,
        role: ToneRole.amber,
        icon: excluded ? 'list-filter' : 'folder',
      );
    }
  }
  // Done, but not all of it: a recovery that could not write every file.
  final warning = event.status == 'warning';
  return ActivityFeedItem(
    id: 'ledger-${event.id}',
    kind: kind,
    title: event.title,
    detail: event.detail,
    time: event.occurredAt,
    bad: event.status == 'error',
    role: warning ? ToneRole.amber : null,
    icon: warning ? 'file-warning' : null,
  );
}

/// "Backup failed", "Sync finished": what happened, in words.
String syncJobTitle(SyncJob job) {
  final what = job.syncMode == SyncMode.backup ? 'Backup' : 'Sync';
  final how = switch (job.status) {
    SyncJobStatus.done => 'finished',
    SyncJobStatus.failed || SyncJobStatus.dead => 'failed',
    SyncJobStatus.active => 'running',
    SyncJobStatus.paused => 'paused',
    SyncJobStatus.queued => 'waiting',
    SyncJobStatus.cancelled => 'cancelled',
    SyncJobStatus.interrupted => 'interrupted',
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

/// Full Activity screen: running and queued jobs, history, empty,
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
    final cutoff = repo == null
        ? null
        : ref.watch(activityHistoryCutsProvider)[repo.id];
    final visibleFeed = cutoff == null
        ? feedAsync
        : feedAsync.whenData(
            (items) => items
                .where((item) => !item.time.isBefore(cutoff))
                .toList(growable: false),
          );
    final onShowOlder =
        repo != null &&
            (visibleFeed.value?.length ?? 0) >=
                ref.watch(historyLimitProvider(repo.id))
        ? ref.read(historyLimitProvider(repo.id).notifier).showOlder
        : null;
    final jobs = ref.watch(activityJobsProvider);
    final canPop = Navigator.of(context).canPop();

    void refresh() {
      if (repo != null) {
        ref.invalidate(activityFeedProvider(repo));
      }
    }

    Future<void> clearHistory() async {
      if (repo == null) return;
      final cuts = ref.read(activityHistoryCutsProvider.notifier);
      final now = DateTime.now();
      final previous = cuts.hideOlderThan(repo.id, now);
      if (!context.mounted) return;
      await showUndoToast(
        context,
        message: 'History cleared',
        icon: 'history',
        duration: const Duration(seconds: 5),
        onCommit: () => cuts.persist(repo.id, now),
        onUndo: () => cuts.restoreCutoff(repo.id, previous),
      );
    }

    final header = _ActivityHeader(
      subtitle: repo == null
          ? 'Backups, sync and recovery'
          : '${repo.name} · backups, sync and recovery',
      onBack: canPop ? () => Navigator.of(context).maybePop() : null,
      onRefresh: refresh,
      onClearHistory: repo == null ? null : clearHistory,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 900;
        if (wide) {
          return Scaffold(
            backgroundColor: context.quietCanvas,
            body: SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(48, 40, 24, 24),
                child: Align(
                  alignment: Alignment.topLeft,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1200),
                    child: SizedBox(
                      width: double.infinity,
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
                                      feedAsync: visibleFeed,
                                      repo: repo,
                                      onRetryLoad: refresh,
                                      onShowOlder: onShowOlder,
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
                  const SizedBox(height: 16),
                  if (jobs.isNotEmpty) ...[
                    _RunningArea(jobs: jobs),
                    const SizedBox(height: 24),
                  ],
                  if (repo != null &&
                      !RepositoryCapabilities.describe(repo).isAvailable) ...[
                    _OfflineCard(repository: repo, onRetry: refresh),
                    const SizedBox(height: 24),
                  ],
                  _HistoryArea(
                    feedAsync: visibleFeed,
                    repo: repo,
                    onRetryLoad: refresh,
                    onShowOlder: onShowOlder,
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

enum _ActivityMenuAction { refresh, clearHistory }

/// Tab-root-style header from title, one muted line and the ⋯ menu
/// (Refresh, Clear history). When the route can pop the back arrow sits in the
/// trailing row.
class _ActivityHeader extends StatelessWidget {
  const _ActivityHeader({
    required this.subtitle,
    required this.onBack,
    required this.onRefresh,
    required this.onClearHistory,
  });

  final String subtitle;
  final VoidCallback? onBack;
  final VoidCallback onRefresh;
  final Future<void> Function()? onClearHistory;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final menu = PopupMenuButton<_ActivityMenuAction>(
      key: const ValueKey<String>('activity.menu'),
      tooltip: 'More',
      padding: EdgeInsets.zero,
      position: PopupMenuPosition.under,
      // The design puts the menu just below the icon, overlapping the header's
      // trailing air.
      offset: const Offset(0, -8),
      color: mono.tab,
      elevation: 12,
      constraints: const BoxConstraints.tightFor(width: 240),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: mono.line),
      ),
      icon: QuietIcon('ellipsis', size: 22, color: mono.ink),
      onSelected: (action) {
        switch (action) {
          case _ActivityMenuAction.refresh:
            onRefresh();
          case _ActivityMenuAction.clearHistory:
            unawaited(onClearHistory?.call());
        }
      },
      itemBuilder: (_) => [
        _menuItem(
          context,
          value: _ActivityMenuAction.refresh,
          icon: 'refresh-cw',
          label: 'Refresh',
        ),
        if (onClearHistory != null)
          _menuItem(
            context,
            value: _ActivityMenuAction.clearHistory,
            icon: 'history',
            label: 'Clear history',
          ),
      ],
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 760;
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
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
                  Text(
                    subtitle,
                    style: context.toneBody.copyWith(fontSize: 13),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Transform.translate(
              offset: Offset(toneEdgeOutset(context, 80), 0),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  menu,
                  if (onBack != null) QuietBackRow(onBack: onBack!),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  PopupMenuItem<_ActivityMenuAction> _menuItem(
    BuildContext context, {
    required _ActivityMenuAction value,
    required String icon,
    required String label,
  }) {
    final mono = context.mono;
    return PopupMenuItem<_ActivityMenuAction>(
      value: value,
      height: 44,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          QuietGlyph(icon, size: 18, color: mono.ink),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: 'Inter',
                fontSize: 14.5,
                height: 20 / 14.5,
                fontWeight: FontWeight.w400,
                color: mono.ink,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Running, paused and queued jobs on phone: the first active job (running,
/// then paused) as the glow card, then the rest in a hairline card under
/// "Also running" / "Queued".
class _RunningArea extends StatelessWidget {
  const _RunningArea({required this.jobs});

  final List<ActivityJob> jobs;

  @override
  Widget build(BuildContext context) {
    final active = jobs.where((job) => !job.queued).toList(growable: false);
    final queued = jobs.where((job) => job.queued).toList(growable: false);
    final hero = active.isNotEmpty ? active.first : null;
    final remaining = [...active.skip(hero == null ? 0 : 1), ...queued];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (hero != null) ...[
          _RunningJobCard(job: hero),
          if (remaining.isNotEmpty) const SizedBox(height: 24),
        ],
        if (remaining.isNotEmpty) ...[
          Text(
            active.isEmpty ? 'QUEUED' : 'ALSO RUNNING',
            style: context.toneSectionLabel,
          ),
          const SizedBox(height: 8),
          _JobsCard(jobs: remaining),
        ],
      ],
    );
  }
}

class _RunningJobCard extends StatefulWidget {
  const _RunningJobCard({required this.job});

  final ActivityJob job;

  @override
  State<_RunningJobCard> createState() => _RunningJobCardState();
}

class _RunningJobCardState extends State<_RunningJobCard> {
  String? _busyAction;

  Future<void> _run(String action, Future<void> Function()? callback) async {
    if (callback == null || _busyAction != null) return;
    setState(() => _busyAction = action);
    try {
      await callback();
    } on Object catch (error) {
      debugPrint('[ActivityScreen] $action failed: $error');
      if (mounted) showJobActionError(context, action, error);
    } finally {
      if (mounted) setState(() => _busyAction = null);
    }
  }

  ToneIllustrationSubject _subject(ToneRole role) => switch (role) {
    ToneRole.teal => ToneIllustrationSubject.restore,
    ToneRole.violet => ToneIllustrationSubject.sync,
    ToneRole.device => ToneIllustrationSubject.sync,
    ToneRole.cloud => ToneIllustrationSubject.protected,
    ToneRole.green => ToneIllustrationSubject.done,
    ToneRole.amber => ToneIllustrationSubject.paused,
    ToneRole.rose => ToneIllustrationSubject.error,
  };

  String _label() {
    final job = widget.job;
    if (job.paused) return 'Paused';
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
    final job = widget.job;
    final paused = job.paused;
    final cardRole = paused ? ToneRole.amber : job.role;
    final accent = cardRole.accent(brightness);
    final fraction = job.fraction;
    final showResume = paused && job.canResume;
    final showPause = !paused && job.canPause;
    final canCancel = job.canCancel;
    final busy = _busyAction != null;

    return LayoutBuilder(
      builder: (context, constraints) {
        final wideCard = constraints.maxWidth >= 350;
        final card = ToneGlowCard(
          role: cardRole,
          padding: EdgeInsets.fromLTRB(20, 10, 20, wideCard ? 6.5 : 14.5),
          glowAlignment: const Alignment(0, -0.45),
          glowRadius: 165,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: ToneIllustration(
                  paused ? ToneIllustrationSubject.paused : _subject(job.role),
                  size: wideCard ? 170 : 150,
                ),
              ),
              SizedBox(height: wideCard ? 14 : 5),
              Text(
                _label().toUpperCase(),
                style: context.toneSectionLabel.copyWith(color: accent),
              ),
              SizedBox(height: wideCard ? 6 : 4),
              Text(
                job.title,
                style: context.toneCardTitle.copyWith(
                  fontSize: wideCard ? 18 : 20,
                  height: wideCard ? 22 / 18 : 24 / 20,
                  letterSpacing: -0.4,
                ),
              ),
              SizedBox(height: wideCard ? 6 : 4),
              Text(
                job.subtitle,
                style: context.toneBody.copyWith(fontSize: 13, height: 17 / 13),
              ),
              if (fraction != null) ...[
                SizedBox(height: wideCard ? 17 : 14),
                ToneProgressBar(
                  value: fraction,
                  role: job.role,
                  height: 6,
                  backgroundColor: mono.track,
                ),
              ],
              if (showResume || showPause || canCancel) ...[
                SizedBox(height: wideCard ? 10 : 13),
                _jobActions(
                  wideCard: wideCard,
                  first: showResume
                      ? ToneButton(
                          label: 'Resume',
                          icon: 'play',
                          kind: ToneButtonKind.secondary,
                          compact: true,
                          expand: true,
                          loading: _busyAction == 'resume',
                          onPressed: busy
                              ? null
                              : () => _run('resume', job.onResume),
                        )
                      : showPause
                      ? ToneButton(
                          label: 'Pause',
                          icon: 'pause',
                          kind: ToneButtonKind.secondary,
                          compact: true,
                          expand: true,
                          loading: _busyAction == 'pause',
                          onPressed: busy
                              ? null
                              : () => _run('pause', job.onPause),
                        )
                      : null,
                  second: canCancel
                      ? ToneButton(
                          label: 'Cancel',
                          kind: ToneButtonKind.quiet,
                          compact: true,
                          expand: true,
                          loading: _busyAction == 'cancel',
                          onPressed: busy
                              ? null
                              : () => _run('cancel', job.onCancel),
                        )
                      : null,
                ),
              ],
            ],
          ),
        );
        return card;
      },
    );
  }

  Widget _jobActions({
    required bool wideCard,
    required Widget? first,
    required Widget? second,
  }) {
    if (first != null && second != null) {
      return _JobButtonPair(
        spacing: wideCard ? 16 : 10,
        first: first,
        second: second,
      );
    }
    return first ?? second!;
  }
}

/// Two job buttons side by side at the design's 146 px width each; they stack
/// when they do not fit.
class _JobButtonPair extends StatelessWidget {
  const _JobButtonPair({
    required this.first,
    required this.second,
    required this.spacing,
  });

  final Widget first;
  final Widget second;
  final double spacing;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final scale = MediaQuery.textScalerOf(context).scale(1);
        final needed = 2 * 140 * scale + spacing;
        if (constraints.maxWidth < needed) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              first,
              SizedBox(height: spacing),
              second,
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(child: first),
            SizedBox(width: spacing),
            Expanded(child: second),
          ],
        );
      },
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
      child: ToneListFade(
        child: Column(
          children: [
            for (var i = 0; i < jobs.length; i++) ...[
              if (i > 0)
                Divider(height: 1, thickness: 1, indent: 16, color: mono.line),
              ActivityJobRow(
                job: jobs[i],
                padding: const EdgeInsets.fromLTRB(14, 14, 13, 14),
                tileSize: 40,
                tileGap: 14,
                actionGap: 10,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Desktop sidebar: Running job card(s), then this backup's context and its
/// Backup settings rows.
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
    final active = jobs.where((job) => !job.queued).toList(growable: false);
    final queued = jobs.where((job) => job.queued).toList(growable: false);
    final hero = active.isNotEmpty ? active.first : null;
    final remaining = [...active.skip(hero == null ? 0 : 1), ...queued];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (hero != null) ...[
          Text(
            hero.paused ? 'PAUSED' : 'RUNNING',
            style: context.toneSectionLabel,
          ),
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
          if (hero == null && policy != null) ...[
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
        '@hourly' => 'Hourly',
        '@weekly' => 'Weekly',
        _ => 'Daily',
      },
      SyncTrigger.onFileChange =>
        neverRunsHere(policy) ? fileChangeNotOnPhone : 'After files change',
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
        policy.retention.cleanupLabel,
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
                height: 63,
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

class _OfflineCard extends StatelessWidget {
  const _OfflineCard({required this.repository, required this.onRetry});

  final RepositoryConfig repository;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final wide = MediaQuery.sizeOf(context).width >= 900;
    return ToneGlowCard(
      role: ToneRole.amber,
      padding: const EdgeInsets.fromLTRB(6, 12, 16, 8),
      glowAlignment: const Alignment(-0.75, -0.35),
      glowRadius: 95,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const ToneIllustration(ToneIllustrationSubject.offline, size: 104),
          const SizedBox(width: 6),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    "${repository.name} can't be reached",
                    maxLines: 2,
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
                    "Retries when it's back online",
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: context.toneBody.copyWith(
                      fontSize: 12,
                      height: 17 / 12,
                    ),
                  ),
                  const SizedBox(height: 8),
                  _CardRetryButton(
                    width: wide ? 110 : 96,
                    height: wide ? 32 : 30,
                    onPressed: onRetry,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Retry: 30 px on phone and 32 px on desktop as the design draws it,
/// with a 44 px touch area.
class _CardRetryButton extends StatelessWidget {
  const _CardRetryButton({
    required this.width,
    required this.height,
    required this.onPressed,
  });

  final double width;
  final double height;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final enabled = onPressed != null;
    final color = enabled ? mono.ink : mono.faint;
    return Semantics(
      button: true,
      enabled: enabled,
      label: 'Retry',
      onTap: enabled ? onPressed : null,
      excludeSemantics: true,
      child: ToneTapTarget(
        minSize: 44,
        layoutWidth: width,
        layoutHeight: height,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: enabled ? onPressed : null,
            borderRadius: BorderRadius.circular(ToneRadius.control),
            child: Container(
              width: width,
              height: height,
              decoration: BoxDecoration(
                border: Border.all(color: mono.line),
                borderRadius: BorderRadius.circular(ToneRadius.control),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  QuietGlyph('refresh-cw', size: 16, color: color),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      'RETRY',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.toneButtonLabel.copyWith(color: color),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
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
    final lastBackup =
        stats?.lastBackupTime ??
        (backupItems.isEmpty ? null : backupItems.first.time);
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
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 11),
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
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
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
    required this.onShowOlder,
  });

  final AsyncValue<List<ActivityFeedItem>> feedAsync;
  final RepositoryConfig? repo;
  final VoidCallback onRetryLoad;

  /// Null when the list already goes back to its start.
  final VoidCallback? onShowOlder;

  @override
  Widget build(BuildContext context) {
    return feedAsync.when(
      // "Show older" keeps the rows on screen while it reads more.
      skipLoadingOnReload: true,
      loading: () => const Padding(
        padding: EdgeInsets.symmetric(vertical: 24),
        child: ToneSkeleton(rows: 4),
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
            child: ToneEmptyState(
              subject: ToneIllustrationSubject.done,
              title: 'No activity yet',
              body: 'Back up this device or run a sync to start the log.',
              actionLabel: 'Back up now',
              actionIcon: 'hard-drive-upload',
              onAction: repo == null
                  ? null
                  : () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => BackupScreen(repository: repo!),
                      ),
                    ),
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
            if (onShowOlder != null) ShowOlderRow(onTap: onShowOlder!),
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
    final wide = MediaQuery.sizeOf(context).width >= 900;
    return ToneGlowCard(
      role: ToneRole.rose,
      padding: wide
          ? const EdgeInsets.fromLTRB(12, 10, 12, 8)
          : const EdgeInsets.fromLTRB(6, 12, 6, 12),
      glowAlignment: const Alignment(-0.85, -0.2),
      glowRadius: 90,
      child: Row(
        children: [
          ToneIllustration(
            ToneIllustrationSubject.error,
            size: wide ? 110 : 104,
          ),
          SizedBox(width: wide ? 22 : 6),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  item.title,
                  maxLines: 2,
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
                // The page it opens starts a backup, so only a backup has it.
                if (item.kind == ActivityKind.backup) ...[
                  const SizedBox(height: 8),
                  _CardRetryButton(
                    width: wide ? 110 : 96,
                    height: wide ? 32 : 30,
                    onPressed: repo == null
                        ? null
                        : () => Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => BackupScreen(repository: repo!),
                            ),
                          ),
                  ),
                ],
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
    return ToneGroupCard(
      children: [
        for (final item in items) _ActivityHistoryRow(item: item, repo: repo),
      ],
    );
  }
}

class _ActivityHistoryRow extends ConsumerWidget {
  const _ActivityHistoryRow({required this.item, required this.repo});

  final ActivityFeedItem item;
  final RepositoryConfig? repo;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mono = context.mono;
    final date = _historyWhen(item.time);
    final (role, glyph) = item.role != null && item.icon != null
        ? (item.role!, item.icon!)
        // A run with ignore-file problems reads amber with the
        // warning glyph, never the green success tile.
        : item.ignoreProblems.isNotEmpty
        ? (ToneRole.amber, 'file-warning')
        : item.bad
        ? (ToneRole.rose, 'circle-alert')
        : switch (item.kind) {
            ActivityKind.backup => (ToneRole.green, 'circle-check'),
            ActivityKind.recovery => (ToneRole.teal, 'rotate-ccw'),
            ActivityKind.sync => (ToneRole.violet, 'refresh-cw'),
            ActivityKind.folderSync => (ToneRole.violet, 'refresh-cw'),
            ActivityKind.maintenance => (ToneRole.green, 'brush-cleaning'),
          };
    Future<void> editRules() async {
      final repository = repo;
      if (repository == null) return;
      if (item.kind == ActivityKind.backup) {
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => RepositorySettingsScreen(
              repository: repository,
              focusNeverBackUp: true,
            ),
          ),
        );
        return;
      }
      final pairId = item.pairId;
      if (pairId == null) return;
      final pair = await ref.read(syncPairServiceProvider).get(pairId);
      if (pair == null || !context.mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => FolderSyncPairEditScreen(
            repository: repository,
            pair: pair,
            focusNeverSync: true,
          ),
        ),
      );
    }

    final VoidCallback? onTap;
    if (item.ignoreProblems.isNotEmpty) {
      onTap = () => showIgnoreProblemsSheet(
        context,
        problems: item.ignoreProblems,
        skipped: item.skipped,
        sync: item.kind == ActivityKind.folderSync,
        finishedAt: item.time,
        onEditRules: () => unawaited(editRules()),
      );
    } else if (item.kind == ActivityKind.folderSync &&
        item.skipped.isNotEmpty &&
        item.pairId != null) {
      // A folder-sync run that only skipped files lists them
      // with Try again and Always skip these files.
      final pairId = item.pairId!;
      final paths = item.skipped
          .map((entry) => entry.path)
          .toList(growable: false);
      onTap = () => showSyncSkippedFilesSheet(
        context,
        skipped: item.skipped,
        skippedCount: item.skippedCount > 0
            ? item.skippedCount
            : item.skipped.length,
        subject: item.detail,
        onTryAgain: () => unawaited(rerunFolderSyncPair(ref, pairId)),
        onAlwaysSkip: () =>
            unawaited(_alwaysSkipFromActivity(context, ref, pairId, paths)),
      );
    } else if (item.openPairPage && item.pairId != null) {
      // Opens through the container transform below, after the pair lookup.
      onTap = null;
    } else {
      onTap = switch (item.kind) {
        ActivityKind.backup =>
          item.snapshotId == null || repo == null
              ? null
              : () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => SnapshotBrowserScreen(
                      snapshotID: item.snapshotId!,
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
    }

    final row = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 64),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 16, 12),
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
                    maxLines: 3,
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
                    // A path inside the app's own folder shows its readable
                    // place. Two lines keep a narrow screen's labels whole
                    // (320 px at 1.3x); at the design width the widest status
                    // line fits one line, so the row stays at the design's 64 px.
                    item.subtitle ??
                        (item.ignoreProblems.isNotEmpty
                            ? friendlyFolderPath(item.detail)
                            : '${friendlyFolderPath(item.detail)} · $date'),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: context.toneCaption.copyWith(fontSize: 12),
                  ),
                ],
              ),
            ),
            QuietGlyph('chevron-right', size: 16, color: mono.faint),
          ],
        ),
      ),
    );

    // A stopped folder-sync row opens the pair
    // page it describes, as a container transform after the pair lookup.
    final pairId = item.openPairPage ? item.pairId : null;
    final pairRepository = repo;
    if (pairId != null && pairRepository != null) {
      return AsyncOpenContainer(
        closedBuilder: (context, open) => quietTappable(
          onTap: open,
          borderRadius: BorderRadius.zero,
          child: row,
        ),
        resolve: () => _resolvePairPage(ref, pairId, pairRepository),
      );
    }
    if (onTap == null) return row;
    return quietTappable(
      onTap: onTap,
      borderRadius: BorderRadius.zero,
      child: row,
    );
  }
}
