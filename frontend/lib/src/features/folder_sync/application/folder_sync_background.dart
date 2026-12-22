import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:workmanager/workmanager.dart';

import '../../../core/database/app_database.dart';
import '../../../core/ffi/bridge_platform.dart';
import '../../../core/notifications/local_notification_service.dart';
import '../../../core/vault/engine_vault.dart';
import '../../../core/vault/secure_storage.dart';
import '../../account/data/engine_account.dart';
import '../../auth/data/sync_client_service.dart';
import '../../connections/data/connection_service.dart';
import '../../dashboard/data/repository_config_service.dart';
import '../data/folder_sync_metadata_sync_service.dart';
import '../data/sync_pair_service.dart';
import '../domain/sync_enums.dart';
import 'folder_sync_runner.dart';
import 'folder_sync_scheduler.dart';
import 'folder_sync_stop_watcher.dart';

const folderSyncMetadataTask = 'syncter.folderSyncMetadata';
const _folderSyncNextTask = 'syncter.folderSyncNext';
const _legacyFolderSyncPeriodicTask = 'syncter-folder-sync-metadata';

/// Runs due folder syncs on a phone while the app is closed.
///
/// Not registered yet: nothing calls this file, so phones sync only while the
/// app runs. It stays because background sync on phones builds on it.
@pragma('vm:entry-point')
void folderSyncBackgroundDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    if (task != folderSyncMetadataTask) return true;
    WidgetsFlutterBinding.ensureInitialized();
    await FFIBridge.configure();
    final db = acquireAppDatabase();
    try {
      try {
        await EngineVault().open();
      } on Object catch (error) {
        // A locked or unconfigured vault is a normal state, not a transient
        // failure. The 15-minute one-off chain retries; returning false here
        // would add a WorkManager retry storm on top of it.
        debugPrint('[FolderSyncBackground] vault not open: $error');
        return true;
      }
      final syncClient = SyncClientService(database: db);
      final pairs = SyncPairService(db);
      final connections = ConnectionService(db);
      final repositories = RepositoryConfigService(
        db,
        // The factory hands this isolate the private file on
        // Linux, so a background run never touches the system keyring.
        createSecureStorage(),
      );
      await FolderSyncMetadataSyncService(
        EngineAccount(
          serverUrl: syncClient.getServerUrl,
          platform: accountPlatformName(),
        ),
        pairs,
        connections,
        repositories,
      ).sync();
      final runner = FolderSyncRunner(
        pairs: pairs,
        connections: connections,
        repositories: repositories,
      );
      // A background run stopped by folder access notifies,
      // for as long as this background task holds the pairs.
      final stopWatcher = startFolderSyncStopWatcher(
        database: db,
        pairs: pairs,
        notifications: LocalNotificationService(),
      );
      try {
        await FolderSyncScheduler(pairs: pairs, runner: runner).runDue();
        // The runner polls a started run in this isolate; staying alive until
        // no run has a fresh heartbeat is what lets the watcher see the run
        // finish and post the stop notification.
        await _awaitRunningPairs(pairs);
      } finally {
        stopWatcher();
      }
      return true;
    } finally {
      await releaseAppDatabase();
      await _scheduleNextFolderSync();
    }
  });
}

Future<void> _scheduleNextFolderSync() async {
  await Workmanager().registerOneOffTask(
    _folderSyncNextTask,
    folderSyncMetadataTask,
    existingWorkPolicy: ExistingWorkPolicy.replace,
    initialDelay: const Duration(minutes: 15),
    constraints: Constraints(networkType: NetworkType.connected),
  );
}

/// Waits while any pair has a run with a fresh heartbeat, so this background
/// task outlives the runs it started. Bounded by the WorkManager task limit.
Future<void> _awaitRunningPairs(SyncPairService pairs) async {
  final deadline = DateTime.now().add(const Duration(minutes: 9));
  while (DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(const Duration(seconds: 2));
    var active = false;
    try {
      for (final pair in await pairs.all()) {
        final run = await pairs.latestRun(pair.id);
        if (run == null || run.status != SyncRunStatus.running) continue;
        final heartbeat = run.heartbeatAt ?? run.startedAt;
        if (heartbeat.isAfter(
          DateTime.now().subtract(const Duration(seconds: 30)),
        )) {
          active = true;
          break;
        }
      }
    } on Object catch (error) {
      debugPrint('[FolderSyncBackground] run wait failed: $error');
      return;
    }
    if (!active) return;
  }
}

Future<void> initializeFolderSyncBackground() async {
  if (kIsWeb) return;
  if (defaultTargetPlatform != TargetPlatform.android &&
      defaultTargetPlatform != TargetPlatform.iOS) {
    return;
  }
  await Workmanager().initialize(folderSyncBackgroundDispatcher);
  // Older builds registered an OS-scheduled 15-minute periodic task. Remove it
  // so it cannot keep firing alongside the self-rescheduling one-off chain.
  await Workmanager().cancelByUniqueName(_legacyFolderSyncPeriodicTask);
  if (kDebugMode) {
    await Workmanager().registerOneOffTask(
      'syncter-folder-sync-debug-${DateTime.now().millisecondsSinceEpoch}',
      folderSyncMetadataTask,
      existingWorkPolicy: ExistingWorkPolicy.replace,
      initialDelay: Duration.zero,
      expedited: true,
      outOfQuotaPolicy: OutOfQuotaPolicy.runAsNonExpeditedWorkRequest,
    );
  }
  await _scheduleNextFolderSync();
}
