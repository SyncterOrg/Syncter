import 'package:flutter/foundation.dart';

import '../../../core/ffi/repository.dart';
import '../../backup/data/backup_settings_writer.dart';
import '../../dashboard/data/repository_config_service.dart';
import '../../dashboard/domain/repository_config.dart';
import '../../sync/domain/sync_types.dart';

/// The person cancelled the set-up; nothing of it is kept.
class SetupCancelled implements Exception {
  const SetupCancelled();
}

/// Creates the empty encrypted backup [backup] names. A location that already
/// holds a backup fails with REPOSITORY_EXISTS and is not connected silently.
///
/// The settings go first, because the engine files the new key with their
/// workspace. When the backup cannot be created they are taken back, so other
/// devices are not offered a backup that does not exist.
Future<void> createBackupAt({
  required FFIRepository repository,
  required RepositoryConfig backup,
  required String storageName,
  String workspaceId = '',
}) async {
  try {
    await _writeSettings(repository, backup, storageName, workspaceId);
    await repository.initRepository(backup.remoteName, backup.path, backup.id);
  } catch (_) {
    await _dropSettings(repository, backup.id, forgetKey: false);
    rethrow;
  }
}

/// Opens the backup already stored where [backup] points with the [secret] the
/// person typed, and returns the row to save for it.
///
/// A location this app lists already keeps its row, with its name, schedule
/// and rules. It gets the typed key only after that key opened the backup.
///
/// Throws [SetupCancelled] when [isCancelled] says so before anything is saved.
Future<RepositoryConfig> connectBackupAt({
  required FFIRepository repository,
  required RepositoryConfigService configs,
  required RepositoryConfig backup,
  required String secret,
  required bool secretIsRecoveryKey,
  required String storageName,
  String workspaceId = '',
  bool Function()? isCancelled,
}) async {
  Future<void> storeKey(String backupId) => secretIsRecoveryKey
      ? repository.connectBackupWithRecoveryKey(
          backupId: backupId,
          recoveryKey: secret,
          remote: backup.remoteName,
          path: backup.path,
          workspaceId: workspaceId,
        )
      : repository.connectBackupKey(
          backupId: backupId,
          password: secret,
          workspaceId: workspaceId,
        );

  try {
    await storeKey(backup.id);
    // Bound handle: the shared instance can be switched by another screen
    // between connecting and checking.
    final connected = await repository.connectedHandle(
      backup.remoteName,
      backup.path,
      serializedRemoteConfig: backup.rcloneConfig,
    );
    await connected.check(backup.id);
    if (isCancelled?.call() ?? false) throw const SetupCancelled();

    final listed = await configs.repositoryAtLocation(backup);
    if (listed != null) {
      await storeKey(listed.id);
      await _dropSettings(repository, backup.id, forgetKey: true);
      return listed.copyWith(
        rcloneConfig: backup.rcloneConfig,
        connectionId: backup.connectionId,
      );
    }
    await _writeSettings(repository, backup, storageName, workspaceId);
    return backup;
  } catch (_) {
    // Only the key typed for this attempt: the person still has it.
    await _dropSettings(repository, backup.id, forgetKey: true);
    rethrow;
  }
}

Future<void> _writeSettings(
  FFIRepository repository,
  RepositoryConfig backup,
  String storageName,
  String workspaceId,
) => writeBackupSettings(
  repository: repository,
  backupId: backup.id,
  name: backup.name,
  type: backup.type,
  policy: const SyncPolicy(),
  storedConfig: backup.rcloneConfig,
  excludeRules: backup.excludeRules,
  storageName: storageName,
  workspaceId: workspaceId,
  path: backup.path,
);

/// Never throws: the caller is already reporting why the set-up failed.
Future<void> _dropSettings(
  FFIRepository repository,
  String backupId, {
  required bool forgetKey,
}) async {
  try {
    await repository.deleteBackupSettings(backupId, forgetKey: forgetKey);
  } on Object catch (error) {
    debugPrint('[BackupSetup] settings of a failed set-up stay: $error');
  }
}
