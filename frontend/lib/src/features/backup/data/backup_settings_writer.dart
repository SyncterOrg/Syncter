import 'package:flutter/foundation.dart';

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/ffi/repository.dart';
import '../../../core/ffi/storage_login.dart';
import '../../../core/ignore/exclude_rules.dart';
import '../../dashboard/data/repository_config_service.dart';
import '../../sync/data/sync_policy_service.dart';
import '../../sync/domain/sync_types.dart';

part 'backup_settings_writer.g.dart';

/// Writes a backup's settings to the engine's key store: name, folders,
/// schedule, retention, exclude rules and the storage reference. The storage
/// reference is the login token; no login or secret is sent.
///
/// Call this before the backup is initialized (the engine files the access key
/// with the settings' workspace), and again after each change of the backup.
Future<void> writeBackupSettings({
  required FFIRepository repository,
  required String backupId,
  required String name,
  required SyncPolicy policy,
  String type = 'local',
  String? storedConfig,
  ExcludeRules excludeRules = const ExcludeRules.empty(),
  String storageName = '',
  String workspaceId = '',
  String path = '',
}) {
  return repository.putBackupSettings(backupId, {
    'name': name,
    'connection': storageLoginTokenOf(storedConfig) ?? '',
    'workspaceId': workspaceId,
    // The folder on the storage that holds the backup; another device opens
    // the backup from it.
    'path': path,
    'sourceFolders': policy.syncSources,
    'schedule': {
      'trigger': policy.trigger.name,
      'cronExpression': policy.cronExpression,
    },
    'retention': policy.retention.toJson(),
    'excludeRules': excludeRules.toJson(),
    // The storage kind is the rclone remote type when the backup has a login.
    'storageType': storageLoginDisplayOf(storedConfig)['type'] ?? type,
    'storageName': storageName.isEmpty ? type : storageName,
  });
}

/// Writes the settings of a saved backup from its stored row and policy.
/// Screens call it after each change to the backup, its folders or its rules.
@riverpod
BackupSettingsWriter backupSettingsWriter(Ref ref) {
  return BackupSettingsWriter(
    repository: ref.watch(ffiRepositoryProvider),
    configs: ref.watch(repositoryConfigServiceProvider),
    policies: ref.watch(syncPolicyServiceProvider),
  );
}

class BackupSettingsWriter {
  BackupSettingsWriter({
    required FFIRepository repository,
    required RepositoryConfigService configs,
    required SyncPolicyService policies,
  }) : _repository = repository,
       _configs = configs,
       _policies = policies;

  final FFIRepository _repository;
  final RepositoryConfigService _configs;
  final SyncPolicyService _policies;

  /// Never throws: the local change is already saved, so a failed engine
  /// write is logged and the next change writes the settings again.
  Future<void> writeSaved(String backupId) async {
    try {
      final config = await _configs.getRepository(backupId);
      if (config == null) return;
      final policy = await _policies.getPolicy(backupId);
      await writeBackupSettings(
        repository: _repository,
        backupId: backupId,
        name: config.name,
        type: config.type,
        policy: policy,
        storedConfig: config.rcloneConfig,
        excludeRules: config.excludeRules,
        storageName: config.remoteName,
        path: config.path,
      );
    } catch (error) {
      debugPrint('[BackupSettings] write failed for $backupId: $error');
    }
  }

  /// Writes the settings of every saved backup. Runs at each start, so the
  /// key store gets the path and storage of backups made before it had them;
  /// the engine skips a write that changes nothing.
  Future<void> writeAllSaved() async {
    try {
      final repositories = await _configs.getRepositories();
      for (final repository in repositories) {
        await writeSaved(repository.id);
      }
    } catch (error) {
      debugPrint('[BackupSettings] start write skipped: $error');
    }
  }
}
