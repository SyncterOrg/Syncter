import 'dart:async';

import 'package:drift/drift.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/database/app_database.dart';
import '../../backup/domain/backup_plan.dart';
import '../../sync/domain/sync_types.dart';
import '../data/activity_ledger_service.dart';
import 'repository_browser_controller.dart';

part 'backup_health.g.dart';

/// When the newest good and the newest failed backup run of one backup ended.
typedef BackupRunTimes = ({DateTime? good, DateTime? failed});

extension BackupRunTimesResult on BackupRunTimes {
  /// Whether the newest run is the failed one.
  bool get lastRunFailed {
    final failed = this.failed;
    if (failed == null) return false;
    return good == null || failed.isAfter(good!);
  }
}

/// [BackupRunTimes] of [repositoryId] from the records that outlive the app:
/// the activity list and the scheduled runs. Read again on every change, also
/// one written by the background service.
@riverpod
Future<BackupRunTimes> backupRunTimes(Ref ref, String repositoryId) async {
  final database = ref.watch(appDatabaseProvider);
  final ledger = ref.watch(activityLedgerServiceProvider);
  final changes = database
      .tableUpdates(
        TableUpdateQuery.onAllTables([
          database.syncJobs,
          database.appPreferences,
        ]),
      )
      .listen((_) => ref.invalidateSelf());
  ref.onDispose(changes.cancel);

  DateTime? good;
  DateTime? failed;
  // Newest first, so the first of each kind is the one to keep.
  for (final entry in await ledger.recent(repositoryId)) {
    if (entry.kind != 'backup') continue;
    if (entry.status == 'error') {
      failed ??= entry.occurredAt;
    } else if (entry.runComplete || entry.status == 'success') {
      good ??= entry.occurredAt;
    }
  }

  Future<DateTime?> newestJob(List<String> statuses) async {
    final jobs = database.syncJobs;
    final finished = jobs.finishedAt.max();
    final row =
        await (database.selectOnly(jobs)
              ..addColumns([finished])
              ..where(
                jobs.repositoryId.equals(repositoryId) &
                    jobs.syncMode.equals(SyncMode.backup.name) &
                    jobs.status.isIn(statuses),
              ))
            .getSingle();
    final value = row.read(finished);
    return value == null ? null : DateTime.fromMillisecondsSinceEpoch(value);
  }

  return (
    good: _later(good, await newestJob(const ['done'])),
    failed: _later(failed, await newestJob(const ['failed', 'dead'])),
  );
}

/// The names of the backups whose newest run failed, for the tray.
@riverpod
Future<List<String>> failingBackups(Ref ref) async {
  final names = <String>[];
  for (final repository in await ref.watch(repositoriesProvider.future)) {
    final times = await ref.watch(backupRunTimesProvider(repository.id).future);
    if (times.lastRunFailed) names.add(repository.name);
  }
  return names;
}

DateTime? _later(DateTime? a, DateTime? b) {
  if (a == null || b == null) return a ?? b;
  return b.isAfter(a) ? b : a;
}

/// How long the plan of [policy] has gone without a good backup, once that is
/// more than two of its intervals. Null while the plan is kept, and for plans
/// without a schedule.
Duration? overdueBackup(
  SyncPolicy? policy, {
  required DateTime? lastGood,
  DateTime? now,
}) {
  if (policy == null || lastGood == null || !hasBackupPlan(policy)) return null;
  if (policy.trigger != SyncTrigger.scheduled) return null;
  final interval = switch (policy.cronExpression?.trim()) {
    '@hourly' => const Duration(hours: 1),
    '@weekly' => const Duration(days: 7),
    _ => const Duration(days: 1),
  };
  final age = (now ?? DateTime.now()).difference(lastGood);
  return age > interval * 2 ? age : null;
}
