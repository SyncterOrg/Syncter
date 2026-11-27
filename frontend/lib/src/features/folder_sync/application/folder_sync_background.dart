import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:workmanager/workmanager.dart';

import '../../../core/database/app_database.dart';
import '../../../core/ffi/bridge_platform.dart';
import '../../../core/vault/background_vault_store.dart';
import '../../../core/vault/vault_service.dart';
import '../../../core/vault/vault_store_platform.dart';
import '../../auth/data/sync_client_service.dart';
import '../../connections/data/connection_service.dart';
import '../../dashboard/data/repository_config_service.dart';
import '../data/folder_sync_metadata_sync_service.dart';
import '../data/sync_pair_service.dart';
import 'folder_sync_runner.dart';
import 'folder_sync_scheduler.dart';

const folderSyncMetadataTask = 'syncter.folderSyncMetadata';
const _folderSyncNextTask = 'syncter.folderSyncNext';
const _legacyFolderSyncPeriodicTask = 'syncter-folder-sync-metadata';

@pragma('vm:entry-point')
void folderSyncBackgroundDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    if (task != folderSyncMetadataTask) return true;
    WidgetsFlutterBinding.ensureInitialized();
    await FFIBridge.configure();
    final db = acquireAppDatabase();
    try {
      final vault = VaultService(
        store: await openVaultStore(),
        backgroundStore: BackgroundVaultStore(),
      );
      await vault.init();
      if (!await vault.unlockFromBackground()) {
        // A locked/unconfigured background vault is a normal state, not a
        // transient failure. The 15-minute one-off chain retries; returning
        // false here would add a WorkManager retry storm on top of it.
        return true;
      }
      final syncClient = SyncClientService(database: db);
      final pairs = SyncPairService(db);
      final connections = ConnectionService(db);
      final repositories = RepositoryConfigService(
        db,
        const FlutterSecureStorage(),
        vault,
      );
      await FolderSyncMetadataSyncService(
        syncClient,
        pairs,
        connections,
        repositories,
      ).sync();
      final runner = FolderSyncRunner(
        pairs: pairs,
        connections: connections,
        repositories: repositories,
        vault: vault,
      );
      await FolderSyncScheduler(pairs: pairs, runner: runner).runDue();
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
