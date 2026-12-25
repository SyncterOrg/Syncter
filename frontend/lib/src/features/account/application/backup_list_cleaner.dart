import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/ffi/repository.dart';
import '../../dashboard/application/repository_browser_controller.dart';
import '../../dashboard/data/repository_config_service.dart';
import '../../sync/data/sync_policy_service.dart';

part 'backup_list_cleaner.g.dart';

/// Takes backups off this device's list when their keys are gone for good: a
/// deleted backup, or one of a workspace this account is no longer in. The
/// schedule goes too, or it would keep failing. Nothing at the storage is
/// touched.
class BackupListCleaner {
  BackupListCleaner(this._ref);

  final Ref _ref;

  Future<void> forget(Iterable<String> backupIds) async {
    final gone = backupIds.toSet();
    if (gone.isEmpty) return;
    await _ref.read(repositoryConfigServiceProvider).forgetRepositories(gone);
    final policies = _ref.read(syncPolicyServiceProvider);
    for (final id in gone) {
      await policies.deletePolicy(id);
    }
    _ref.invalidate(repositoriesProvider);
  }

  /// Every backup on the list that this device holds no key for any more.
  Future<void> forgetWithoutKeys() async {
    final settings = await _ref
        .read(ffiRepositoryProvider)
        .listBackupSettings();
    final kept = {for (final row in settings) '${row['id']}'};
    final rows = await _ref
        .read(repositoryConfigServiceProvider)
        .getRepositories();
    await forget([
      for (final row in rows)
        if (!kept.contains(row.id)) row.id,
    ]);
  }

  /// The backups of one workspace. Read them before the workspace goes: after
  /// it nothing says which backups were in it.
  Future<List<String>> backupsOf(String workspaceId) async {
    final rows = await _ref.read(ffiRepositoryProvider).listBackupSettings();
    return [
      for (final row in rows)
        if ((row['workspaceId'] ?? '').toString() == workspaceId)
          (row['id'] ?? '').toString(),
    ];
  }
}

@Riverpod(keepAlive: true)
BackupListCleaner backupListCleaner(Ref ref) => BackupListCleaner(ref);
