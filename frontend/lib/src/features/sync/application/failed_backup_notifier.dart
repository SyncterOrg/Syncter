import 'dart:async';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';

import '../../../core/database/app_database.dart';
import '../../../core/ffi/repository.dart' show looksLikeLocalNetworkDenied;
import '../../../core/notifications/local_notification_service.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../folder_sync/application/folder_sync_runner.dart'
    show folderSyncErrorCode;

const _toldPrefix = 'failed_backup_told:';
const _fileAccessToldKey = 'file_access_off_told';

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
      final told = await _toldAt(database, key);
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
      final code = looksLikeLocalNetworkDenied(error)
          ? 'LOCAL_NETWORK_DENIED'
          : folderSyncErrorCode(error);
      final copy =
          (code == null ? null : uiErrorCopyForCode(code)) ??
          uiErrorCopy(error, fallback: 'Open Syncter to see why.');
      // One notification per backup, so a newer failure replaces the older one.
      await notifications.showResult(
        notificationId: stableNotificationId('backup:${job.repositoryId}'),
        title: 'Backup failed',
        body: '${repository.name}: ${copy.message}',
        success: false,
        payload: backupNotificationPayload(job.repositoryId),
      );
      await _saveToldAt(database, key, job.finishedAt!);
    }
  } on Object catch (error) {
    debugPrint('[FailedBackupNotifier] skipped: ${error.runtimeType}');
  }
}

/// Says that scheduled work waits because Android's file access is off. The
/// phone tries many times a day; the person hears it once a day.
Future<void> reportFileAccessOff({
  required AppDatabase database,
  required LocalNotificationService notifications,
}) async {
  try {
    final now = DateTime.now().millisecondsSinceEpoch;
    final told = await _toldAt(database, _fileAccessToldKey);
    if (now - told < _tellAgainAfter.inMilliseconds ||
        !await notifications.canPostNotifications()) {
      return;
    }
    final copy = backupStoppedFileAccessNotificationCopy();
    await notifications.showResult(
      notificationId: stableNotificationId(_fileAccessToldKey),
      title: copy.title!,
      body: copy.message,
      success: false,
      // The Backup tab has the button that asks for the access.
      payload: backupNotificationPayload(''),
    );
    await _saveToldAt(database, _fileAccessToldKey, now);
  } on Object catch (error) {
    debugPrint('[FailedBackupNotifier] skipped: ${error.runtimeType}');
  }
}

/// When the person last heard about [key], in milliseconds; 0 for never.
Future<int> _toldAt(AppDatabase database, String key) async {
  final row = await (database.select(
    database.appPreferences,
  )..where((row) => row.key.equals(key))).getSingleOrNull();
  return int.tryParse(row?.value ?? '') ?? 0;
}

Future<void> _saveToldAt(AppDatabase database, String key, int time) => database
    .into(database.appPreferences)
    .insertOnConflictUpdate(
      AppPreferencesCompanion.insert(key: key, value: '$time'),
    );
