import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/features/backup/data/backup_settings_writer.dart';
import 'package:syncter/src/features/dashboard/data/repository_config_service.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/sync/data/sync_policy_service.dart';
import 'package:syncter/src/features/sync/domain/sync_types.dart';

/// Records each settings write; [failingIds] make the write throw.
class _FakeRepository implements FFIRepository {
  _FakeRepository({this.failingIds = const {}});

  final Set<String> failingIds;
  final writes = <(String, Map<String, dynamic>)>[];

  @override
  Future<void> putBackupSettings(
    String backupId,
    Map<String, dynamic> settings,
  ) async {
    if (failingIds.contains(backupId)) throw StateError('engine busy');
    writes.add((backupId, settings));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _FakeConfigs implements RepositoryConfigService {
  _FakeConfigs(this.repositories);

  final List<RepositoryConfig> repositories;

  @override
  Future<List<RepositoryConfig>> getRepositories() async => repositories;

  @override
  Future<RepositoryConfig?> getRepository(String id) async {
    for (final repository in repositories) {
      if (repository.id == id) return repository;
    }
    return null;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _FakePolicies implements SyncPolicyService {
  @override
  Future<SyncPolicy> getPolicy(String repositoryId) async => const SyncPolicy();

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

const _photos = RepositoryConfig(
  id: 'b1',
  name: 'Photos',
  path: 'restic-backups',
  type: 'rclone',
  remoteName: 'conn_1',
);

const _documents = RepositoryConfig(
  id: 'b2',
  name: 'Documents',
  path: 'docs/restic',
  type: 'rclone',
  remoteName: 'conn_2',
);

void main() {
  test('each saved backup writes its path and storage at start', () async {
    final repository = _FakeRepository();
    final writer = BackupSettingsWriter(
      repository: repository,
      configs: _FakeConfigs([_photos, _documents]),
      policies: _FakePolicies(),
    );

    await writer.writeAllSaved();

    expect(repository.writes.map((write) => write.$1), ['b1', 'b2']);
    final photos = repository.writes.first.$2;
    expect(photos['path'], 'restic-backups');
    expect(photos['storageName'], 'conn_1');
    expect(repository.writes.last.$2['path'], 'docs/restic');
  });

  test(
    'a failed settings write is logged and the next backup still writes',
    () async {
      final repository = _FakeRepository(failingIds: {'b1'});
      final writer = BackupSettingsWriter(
        repository: repository,
        configs: _FakeConfigs([_photos, _documents]),
        policies: _FakePolicies(),
      );

      await expectLater(writer.writeAllSaved(), completes);

      expect(repository.writes.map((write) => write.$1), ['b2']);
    },
  );
}
