import '../../../core/database/app_database.dart' hide SyncJob;
import '../../../core/ffi/bridge_platform.dart';
import '../../dashboard/data/repository_config_service.dart';
import '../domain/sync_types.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

final syncEngineProvider = Provider<SyncEngine>((ref) {
  return SyncEngine(
    database: ref.watch(appDatabaseProvider),
    repositoryConfigService: ref.watch(repositoryConfigServiceProvider),
  );
});

class SyncEngine {
  final AppDatabase _database;
  final RepositoryConfigService _repositoryConfigService;

  SyncEngine({
    required AppDatabase database,
    required RepositoryConfigService repositoryConfigService,
  }) : _database = database,
       _repositoryConfigService = repositoryConfigService;

  Future<SyncResult> runSync({
    required String sourcePath,
    required String destPath,
    bool deleteAtDest = true,
    bool copyEmptyDirs = false,
  }) async {
    final result = await FFIBridge.rcloneSync(
      sourcePath: sourcePath,
      destPath: destPath,
      deleteAtDest: deleteAtDest,
      copyEmptyDirs: copyEmptyDirs,
    );
    return SyncResult.fromMap(result, SyncMode.oneWay);
  }

  Future<SyncResult> runCopy({
    required String sourcePath,
    required String destPath,
    bool copyEmptyDirs = false,
  }) async {
    final result = await FFIBridge.rcloneCopy(
      sourcePath: sourcePath,
      destPath: destPath,
      copyEmptyDirs: copyEmptyDirs,
    );
    return SyncResult.fromMap(result, SyncMode.oneWay);
  }

  Future<SyncResult> runBisync({
    required String path1,
    required String path2,
    ConflictResolution conflictResolve = ConflictResolution.newer,
    bool dryRun = false,
  }) async {
    final result = await FFIBridge.rcloneBisync(
      path1: path1,
      path2: path2,
      conflictResolve: conflictResolve.name,
      dryRun: dryRun,
    );
    return SyncResult.fromMap(result, SyncMode.twoWay);
  }

  Future<SyncResult> checkRemote({
    required String sourcePath,
    required String destPath,
  }) async {
    final result = await FFIBridge.rcloneCheckRemote(
      sourcePath: sourcePath,
      destPath: destPath,
    );
    return SyncResult.fromMap(result, SyncMode.oneWay);
  }

  SyncProgress getProgress() {
    final result = FFIBridge.rcloneGetSyncProgress();
    return SyncProgress.fromMap(result);
  }

  AppDatabase get database => _database;
  RepositoryConfigService get repositoryConfigService =>
      _repositoryConfigService;
}
