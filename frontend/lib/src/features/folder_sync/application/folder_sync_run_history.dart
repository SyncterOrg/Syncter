import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart' hide SyncJob;
import '../../../core/database/reread_after_writes.dart';
import '../../../core/ffi/repository.dart';
import '../../../core/ignore/ignore_problem.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../activity/application/activity_history.dart';
import '../../sync/domain/sync_types.dart'
    show SyncJob, SyncJobStatus, SyncMode;
import '../data/sync_pair_service.dart';
import '../domain/sync_empty_side.dart';
import '../domain/sync_endpoint.dart';
import '../domain/sync_enums.dart' as fs;
import '../domain/sync_run.dart';
import 'folder_sync_runner.dart' show folderSyncErrorCode;

/// Folder-sync runs (`sync_runs`) shaped as [SyncJob] rows for Sync activity and its "Edit rules" link.
///
/// Folder-sync runs never write `sync_jobs`, so the Sync job history alone
/// shows no folder-sync run at all and the pair could not be reached from
/// the row. The rows carry the pair id so the
/// row's Edit rules opens that pair's editor at Never sync.
final folderSyncRunJobsProvider = FutureProvider.autoDispose<List<SyncJob>>((
  ref,
) async {
  final service = ref.watch(syncPairServiceProvider);
  final database = ref.watch(appDatabaseProvider);
  rereadAfterWrites(ref, database, [database.syncRuns, database.syncPairs]);
  final runs = await service.recentRuns(
    limit: ref.watch(historyLimitProvider(syncActivityList)),
  );
  final pairRows = await database.select(database.syncPairs).get();
  final pairs = {for (final row in pairRows) row.id: row};
  final jobs = <SyncJob>[];
  for (final run in runs) {
    final pair = pairs[run.pairId];
    if (pair == null || SyncPairService.isHidden(pair.id)) continue;
    jobs.add(folderSyncRunJob(run: run, pair: pair));
  }
  return jobs;
});

/// One `sync_runs` row as a Sync activity row. Split out so tests can shape
/// a run without a database.
SyncJob folderSyncRunJob({required SyncRun run, required SyncPairRecord pair}) {
  final stats = _stats(run.statsJson);
  final code = run.status == fs.SyncRunStatus.failed
      ? folderSyncErrorCode(run.errorMessage)
      : null;
  final write = code == 'DEST_PERMISSION_DENIED';
  final stopped = write || code == 'SOURCE_UNREADABLE';
  // The empty-side stop and the wait before a
  // re-check carry their own amber lines (contract section 9).
  final emptySide = code == 'SOURCE_EMPTY'
      ? syncEmptySideReview(run.statsJson)
      : null;
  final waiting = run.status == fs.SyncRunStatus.running
      ? syncEmptySideWaiting(run.statsJson)
      : null;
  return SyncJob(
    id: 'run-${run.id}',
    repositoryId: pair.repositoryId,
    pairId: run.pairId,
    pairName: pair.name,
    syncMode: run.mode == fs.SyncMode.twoWay
        ? SyncMode.twoWay
        : SyncMode.oneWay,
    modeLabel: _modeLabel(run.mode),
    triggerType: run.triggerType,
    status: _status(run.status),
    progress: stats.totalFiles > 0
        ? (stats.filesDone / stats.totalFiles).clamp(0.0, 1.0)
        : 0,
    startedAt: run.startedAt,
    finishedAt: run.finishedAt,
    createdAt: run.startedAt,
    errorMessage: run.errorMessage,
    skippedCount: stats.skippedCount,
    skipped: stats.skipped,
    ignoreProblems: stats.ignoreProblems,
    stopDetail: stopped
        ? syncStoppedStatusLine(
            write: write,
            folder: _baseName(write ? _destination(pair) : _source(pair)),
          )
        : code == 'BACKUP_STORAGE'
        ? 'Sync stopped · $syncBackupStorageCause'
        : null,
    emptySideDetail: emptySide == null
        ? null
        : syncEmptySideStatusLine(
            folder: _emptySideFolder(pair, emptySide),
            reason: emptySide.reason,
          ),
    waitingDetail: waiting?.statusLine,
  );
}

/// The empty side's folder name: the review names it, else the pair's own
/// endpoint decides it (contract section 9).
String _emptySideFolder(SyncPairRecord pair, SyncEmptySideReview review) {
  if (review.name.isNotEmpty) return review.name;
  final path = review.side == 'destination'
      ? _destination(pair)
      : _source(pair);
  return _baseName(path);
}

String _modeLabel(fs.SyncMode mode) => switch (mode) {
  fs.SyncMode.copy => 'Copy',
  fs.SyncMode.mirror => 'Mirror',
  fs.SyncMode.move => 'Move',
  fs.SyncMode.twoWay => 'Two-way',
};

SyncJobStatus _status(fs.SyncRunStatus status) => switch (status) {
  fs.SyncRunStatus.success => SyncJobStatus.done,
  fs.SyncRunStatus.failed => SyncJobStatus.failed,
  fs.SyncRunStatus.cancelled => SyncJobStatus.cancelled,
  fs.SyncRunStatus.interrupted => SyncJobStatus.interrupted,
  fs.SyncRunStatus.running => SyncJobStatus.active,
  fs.SyncRunStatus.queued => SyncJobStatus.queued,
};

({
  List<BackupPathIssue> skipped,
  int skippedCount,
  List<IgnoreProblem> ignoreProblems,
  int filesDone,
  int totalFiles,
})
_stats(String statsJson) {
  var skipped = const <BackupPathIssue>[];
  var skippedCount = 0;
  var ignoreProblems = const <IgnoreProblem>[];
  var filesDone = 0;
  var totalFiles = 0;
  if (statsJson.trim().isEmpty) {
    return (
      skipped: skipped,
      skippedCount: skippedCount,
      ignoreProblems: ignoreProblems,
      filesDone: filesDone,
      totalFiles: totalFiles,
    );
  }
  try {
    final decoded = jsonDecode(statsJson);
    if (decoded is Map) {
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
      ignoreProblems = IgnoreProblem.listFromJson(decoded['ignore_problems']);
      final rawDone = decoded['filesDone'];
      final rawTotal = decoded['totalFiles'];
      filesDone = rawDone is num ? rawDone.toInt() : 0;
      totalFiles = rawTotal is num ? rawTotal.toInt() : 0;
    }
  } on Object {
    // Malformed stats leave the row without counts.
  }
  return (
    skipped: skipped,
    skippedCount: skippedCount,
    ignoreProblems: ignoreProblems,
    filesDone: filesDone,
    totalFiles: totalFiles,
  );
}

String _source(SyncPairRecord pair) {
  final endpoint = _firstEndpoint(pair.sourcesJson);
  if (endpoint == null) return '';
  return endpoint.localPath ?? endpoint.path;
}

String _destination(SyncPairRecord pair) =>
    _firstEndpoint(pair.destinationsJson)?.path ?? '';

SyncEndpoint? _firstEndpoint(String raw) {
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! List || decoded.isEmpty) return null;
    final first = decoded.first;
    if (first is! Map) return null;
    return SyncEndpoint.fromJson(Map<String, dynamic>.from(first));
  } on Object {
    return null;
  }
}

String _baseName(String path) {
  final cleaned = path.trim().replaceAll(RegExp(r'[/\\]+$'), '');
  if (cleaned.isEmpty) return '';
  return cleaned.split(RegExp(r'[/\\]')).last;
}
