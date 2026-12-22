import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/database/app_database.dart';
import '../../../core/ignore/ignore_problem.dart';
import '../../dashboard/data/activity_ledger_service.dart';
import '../../sync/domain/sync_types.dart';
import '../domain/latest_run.dart';

part 'latest_run_providers.g.dart';

/// The newest finished backup run of [repositoryId], read from records that
/// already persist: the activity ledger (manual and scheduled runs) and the
/// `sync_jobs` rows (scheduled runs). Backups that failed are skipped, so a
/// failure never erases the last amber line.
@riverpod
Future<LatestBackupRun?> latestBackupRun(Ref ref, String repositoryId) async {
  final id = repositoryId.trim();
  if (id.isEmpty) return null;

  LatestBackupRun? latest;

  final ledger = await ref.read(activityLedgerServiceProvider).recent(id);
  for (final entry in ledger) {
    // Only a finished run counts: a pause, cancel or interruption notice is
    // an activity entry too (status "info", no runComplete) and must not
    // clear the amber line. A "success" entry is always a finished run.
    if (entry.kind != 'backup' || entry.status == 'error') continue;
    if (!entry.runComplete && entry.status != 'success') continue;
    latest = LatestBackupRun(
      finishedAt: entry.occurredAt,
      ignoreProblems: entry.ignoreProblems,
      ignoreProblemsCount: entry.ignoreProblemsCount,
      skippedCount: entry.skippedCount,
      skipped: entry.skipped,
      emptySources: entry.emptySources,
    );
    break;
  }

  final database = ref.read(appDatabaseProvider);
  final rows =
      await (database.select(database.syncJobs)
            ..where(
              (table) =>
                  table.repositoryId.equals(id) &
                  table.status.equals('done') &
                  table.finishedAt.isNotNull(),
            )
            ..orderBy([(table) => OrderingTerm.desc(table.finishedAt)])
            ..limit(1))
          .get();
  for (final row in rows) {
    final finishedAt = DateTime.fromMillisecondsSinceEpoch(row.finishedAt!);
    if (latest != null && !finishedAt.isAfter(latest.finishedAt)) continue;
    final report = parseSyncJobSkippedJson(row.skippedJson);
    latest = LatestBackupRun(
      finishedAt: finishedAt,
      ignoreProblems: report.ignoreProblems,
      ignoreProblemsCount: _skippedProblemsCount(
        row.skippedJson,
        report.ignoreProblems,
      ),
      skippedCount: report.count,
      skipped: report.skipped,
      emptySources: report.emptySources,
    );
  }

  return latest;
}

/// The newest finished run of one sync pair from `sync_runs.stats_json`.
/// Successful runs only, so a failure does not clear the amber line.
@riverpod
Future<LatestSyncPairRun?> latestSyncPairRun(Ref ref, String pairId) async {
  final id = pairId.trim();
  if (id.isEmpty) return null;
  final database = ref.read(appDatabaseProvider);
  final row =
      await (database.select(database.syncRuns)
            ..where(
              (table) =>
                  table.pairId.equals(id) & table.status.equals('success'),
            )
            ..orderBy([
              (table) => OrderingTerm.desc(
                coalesce([table.finishedAt, table.startedAt]),
              ),
            ])
            ..limit(1))
          .getSingleOrNull();
  if (row == null) return null;
  final problems = _problemsFromStats(row.statsJson);
  return LatestSyncPairRun(
    finishedAt: DateTime.fromMillisecondsSinceEpoch(
      row.finishedAt ?? row.startedAt,
    ),
    ignoreProblems: problems.problems,
    ignoreProblemsCount: problems.count,
  );
}

int _skippedProblemsCount(String? raw, List<IgnoreProblem> problems) {
  if (raw == null || raw.trim().isEmpty) return problems.length;
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return problems.length;
    return IgnoreProblemReport.fromJson(
      decoded['ignore_problems'],
      count: decoded['ignore_problems_count'],
    ).count;
  } on Object {
    return problems.length;
  }
}

IgnoreProblemReport _problemsFromStats(String raw) {
  if (raw.trim().isEmpty) return const IgnoreProblemReport.empty();
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return const IgnoreProblemReport.empty();
    return IgnoreProblemReport.fromJson(
      decoded['ignore_problems'],
      count: decoded['ignore_problems_count'],
    );
  } on Object {
    return const IgnoreProblemReport.empty();
  }
}
