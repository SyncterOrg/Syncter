import 'package:drift/native.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/ignore/exclude_rules.dart';
import 'package:syncter/src/features/connections/data/connection_service.dart';
import 'package:syncter/src/features/dashboard/data/repository_config_service.dart';
import 'package:syncter/src/features/folder_sync/application/folder_sync_runner.dart';
import 'package:syncter/src/features/folder_sync/data/sync_pair_service.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_endpoint.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_enums.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_pair.dart';

class _CapturingBackend implements FolderSyncBackend {
  Map<String, dynamic>? request;

  @override
  Map<String, dynamic> start(Map<String, dynamic> request) {
    this.request = request;
    return {'success': true};
  }

  @override
  Map<String, dynamic> poll(String runId) => {
    'success': true,
    'data': {'status': 'success'},
  };

  @override
  Map<String, dynamic> cancel(String runId) => {'success': true};
}

class _UnusedStorage implements FlutterSecureStorage {
  const _UnusedStorage();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase database;
  late SyncPairService pairs;
  late _CapturingBackend backend;
  late FolderSyncRunner runner;

  setUp(() {
    database = AppDatabase.test(NativeDatabase.memory());
    pairs = SyncPairService(database);
    backend = _CapturingBackend();
    runner = FolderSyncRunner(
      pairs: pairs,
      connections: ConnectionService(database),
      repositories: RepositoryConfigService(
        database,
        const _UnusedStorage(),
      ),
      backend: backend,
    );
  });

  tearDown(() async {
    await database.close();
  });

  test('a pair run sends exclude_rules beside the legacy filters', () async {
    const rules = ExcludeRules(
      entries: [ExcludeEntry.path('/src/raw'), ExcludeEntry.pattern('*.tmp')],
      followStignore: true,
    );
    final pair = SyncPair(
      id: 'pair-rules',
      repositoryId: 'repo-1',
      name: 'Documents',
      sources: const [
        SyncEndpoint(kind: 'local', path: '/src', localPath: '/src'),
      ],
      destinations: const [
        SyncEndpoint(kind: 'local', path: '/dst', localPath: '/dst'),
      ],
      mode: SyncMode.copy,
      filters: const ['*.log'],
      excludeRules: rules,
      encryptionMode: 'none',
      trashEnabled: false,
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );
    await pairs.save(pair);

    await runner.start(pair.id, trigger: 'manual');

    expect(backend.request, isNotNull);
    expect(backend.request!['exclude_rules'], rules.toJson());
    expect(backend.request!['filters'], ['*.log']);
  });
}
