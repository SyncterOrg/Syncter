import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/core/ffi/selected_repository_session.dart';
import 'package:syncter/src/features/dashboard/data/repository_config_service.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/sync/application/maintenance_runner.dart';
import 'package:syncter/src/features/sync/data/sync_policy_service.dart';
import 'package:syncter/src/features/sync/domain/sync_types.dart';

class _Configs implements RepositoryConfigService {
  _Configs(this.repositories);
  final List<RepositoryConfig> repositories;

  @override
  Future<List<RepositoryConfig>> getRepositories() async => repositories;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Shared instance: hands out handles bound to the path they connected.
class _Shared implements FFIRepository {
  final calls = <String>[];

  @override
  Future<FFIRepository> connectedHandle(
    String remote,
    String path, {
    String? serializedRemoteConfig,
  }) async => _Handle(path, calls);

  @override
  dynamic noSuchMethod(Invocation invocation) => throw StateError(
    'maintenance used the shared instance: ${invocation.memberName}',
  );
}

class _Handle implements FFIRepository {
  _Handle(this.path, this.calls);
  final String path;
  final List<String> calls;

  @override
  Future<Map<String, dynamic>> forgetByPolicy({
    required String password,
    required Map<String, dynamic> policy,
    Map<String, bool>? groupBy,
    bool dryRun = false,
  }) async {
    calls.add('forget $path $password');
    return {
      'removed': <String>['a', 'b'],
    };
  }

  @override
  Future<void> prune(
    String password,
    String unusedPercent, {
    bool dryRun = false,
    bool repackCacheableOnly = false,
    bool repackUncompressed = false,
    int maxRepackBytes = 0,
    int smallPackBytes = 0,
  }) async => calls.add('prune $path $password');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('retention forgets and prunes on the named location only', () async {
    final database = AppDatabase.test(NativeDatabase.memory());
    addTearDown(database.close);
    const repos = [
      RepositoryConfig(
        id: 'a',
        name: 'A',
        path: '/a',
        password: 'pa',
        type: 'local',
      ),
      RepositoryConfig(
        id: 'b',
        name: 'B',
        path: '/b',
        password: 'pb',
        type: 'local',
      ),
    ];
    final shared = _Shared();
    final configs = _Configs(repos);
    final runner = MaintenanceRunner(
      database: database,
      syncPolicyService: SyncPolicyService(database: database),
      repositoryConfigService: configs,
      sessions: SelectedRepositorySessionFacade(shared, configs),
    );

    final result = await runner.runRetention(
      repositoryId: 'b',
      policy: const RetentionPolicy(autoPrune: true),
    );

    expect(result.success, isTrue);
    expect(result.removedSnapshots, 2);
    expect(shared.calls, ['forget /b pb', 'prune /b pb']);
  });
}
