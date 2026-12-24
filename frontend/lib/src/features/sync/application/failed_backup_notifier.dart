import 'dart:async';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';

import '../../../core/database/app_database.dart';
import '../../../core/notifications/local_notification_service.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../folder_sync/application/folder_sync_runner.dart'
    show folderSyncErrorCode;

const _toldPrefix = 'failed_backup_told:';

/// A backup that keeps failing is named once a day, not at every try.
const _tellAgainAfter = Duration(days: 1);

/// Posts a notification for every scheduled backup that fails while the app runs.
/// The engine runs them by itself, so nobody sees an error otherwise. Returns the
/// disposer.
VoidCallback startFailedBackupNotifier({
  required AppDatabase database,
  required LocalNotificationService notifications,
}) {
  final since = DateTime.now().millisecondsSinceEpoch;
  Future<void> last = Future.value();
  void check() => last = last.then(
    (_) => reportFailedBackups(
      database: database,
      notifications: notifications,
      since: since,
    ),
  );
  final changes = database
      .tableUpdates(TableUpdateQuery.onTable(database.syncJobs))
      .listen((_) => check());
  return () => unawaited(changes.cancel());
}

/// Names the backups that the engine gave up after [since]. A backup that will be
/// tried again has not failed yet, and a manual one shows its error in the app.
Future<void> reportFailedBackups({
  required AppDatabase database,
  required LocalNotificationService notifications,
  required int since,
}) async {
  try {
    final jobs = database.syncJobs;
    final failed =
        await (database.select(jobs)
              ..where(
                (job) =>
                    job.status.isIn(const ['failed', 'dead']) &
                    job.triggerType.equals('manual').not() &
                    job.finishedAt.isBiggerThanValue(since),
              )
              ..orderBy([(job) => OrderingTerm.desc(job.finishedAt)]))
            .get();
    if (failed.isEmpty || !await notifications.canPostNotifications()) return;
    final named = <String>{};
    for (final job in failed) {
      if (!named.add(job.repositoryId)) continue;
      final key = '$_toldPrefix${job.repositoryId}';
      final toldRow = await (database.select(
        database.appPreferences,
      )..where((row) => row.key.equals(key))).getSingleOrNull();
      final told = int.tryParse(toldRow?.value ?? '') ?? 0;
      if (job.finishedAt! <= told) continue;
      final worked =
          await (database.select(jobs)
                ..where(
                  (row) =>
                      row.repositoryId.equals(job.repositoryId) &
                      row.status.equals('done') &
                      row.finishedAt.isBiggerThanValue(told),
                )
                ..limit(1))
              .getSingleOrNull();
      if (worked == null &&
          job.finishedAt! - told < _tellAgainAfter.inMilliseconds) {
        continue;
      }
      final repository = await (database.select(
        database.repositories,
      )..where((row) => row.id.equals(job.repositoryId))).getSingleOrNull();
      if (repository == null) continue;
      final error = job.errorMessage ?? '';
      final code = folderSyncErrorCode(error);
      final copy =
          (code == null ? null : uiErrorCopyForCode(code)) ??
          uiErrorCopy(error, fallback: 'Open Syncter to see why.');
      await notifications.showResult(
        notificationId: _idFor(job.repositoryId),
        title: 'Backup failed',
        body: '${repository.name}: ${copy.message}',
        success: false,
      );
      await database
          .into(database.appPreferences)
          .insertOnConflictUpdate(
            AppPreferencesCompanion.insert(
              key: key,
              value: '${job.finishedAt}',
            ),
          );
    }
  } on Object catch (error) {
    debugPrint('[FailedBackupNotifier] skipped: ${error.runtimeType}');
  }
}

/// One notification per backup, so a newer failure replaces the older one.
int _idFor(String repositoryId) {
  var hash = 0x811c9dc5;
  for (final code in 'backup:$repositoryId'.codeUnits) {
    hash = ((hash ^ code) * 0x01000193) & 0x7fffffff;
  }
  return hash;
}
