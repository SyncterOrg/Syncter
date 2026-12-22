import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/core/ffi/selected_repository_session.dart';
import 'package:syncter/src/features/dashboard/application/repository_browser_controller.dart';
import 'package:syncter/src/features/dashboard/application/storage_check.dart';
import 'package:syncter/src/features/dashboard/data/repository_metadata_cache_service.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/dashboard/domain/snapshot_summary.dart';

class _Engine implements FFIRepository {
  Object? listError;
  List<String> ids = ['v1', 'v2'];

  /// Versions the engine lists but cannot read.
  Set<String> unreadable = {};

  @override
  Future<List<String>> listSnapshots() async {
    if (listError != null) throw listError!;
    return ids;
  }

  @override
  Future<void> prepareRepository(String backupId) async {}

  @override
  Future<List<Map<String, dynamic>>> getSnapshotSummariesBatch(
    List<String> snapshotIDs,
    String backupId,
  ) async => [
    for (final id in snapshotIDs)
      if (!unreadable.contains(id)) _version(id).toJson(),
  ];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Facade implements SelectedRepositorySessionFacade {
  _Facade(this.engine);

  final _Engine engine;
  Object? connectError;

  @override
  Future<ConnectedSelectedRepository> connectRepository(
    RepositoryConfig repository, {
    String? serializedRemoteConfig,
  }) async {
    if (connectError != null) throw connectError!;
    return ConnectedSelectedRepository(
      repository: repository,
      ffiRepository: engine,
      effectiveRemote: 'cloud',
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

SnapshotSummary _version(String id) => SnapshotSummary(
  id: id,
  time: DateTime.utc(2026, 12, 1),
  paths: const ['/Users/alex/Work'],
  hostname: 'MacBook Pro',
);

void main() {
  late AppDatabase database;
  late _Engine engine;
  late _Facade facade;
  late ProviderContainer container;
  var number = 0;
  late RepositoryConfig repository;

  setUp(() {
    database = AppDatabase.test(NativeDatabase.memory());
    engine = _Engine();
    facade = _Facade(engine);
    // The first look of a run is remembered per backup, so each test has one
    // of its own.
    repository = RepositoryConfig(
      id: 'backup-${number++}',
      name: 'Photos',
      path: 'photos',
      type: 'rclone',
      remoteName: 'cloud',
    );
    container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        selectedRepositorySessionFacadeProvider.overrideWithValue(facade),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await database.close();
  });

  Future<void> storeVersions() => container
      .read(repositoryMetadataStoreProvider)
      .upsertRepositorySnapshotData(
        repository.id,
        const ['v1', 'v2'],
        [_version('v1'), _version('v2')],
      );

  Future<List<SnapshotSummary>> load() =>
      container.read(repositorySnapshotsProvider(repository).future);

  StorageCheckResult check() =>
      container.read(storageCheckProvider(repository.id));

  test('a storage that cannot be opened at start is reported next to the '
      'stored versions', () async {
    await storeVersions();
    facade.connectError = const FfiException(
      'token expired',
      code: 'REMOTE_AUTH_EXPIRED',
    );

    expect(await load(), hasLength(2));
    await pumpEventQueue();
    expect(check().error, isA<FfiException>());
  });

  test('a later look that fails keeps the versions and reports the error, and '
      'one that works clears it', () async {
    await storeVersions();
    await load();
    await pumpEventQueue();
    expect(check().error, isNull);

    facade.connectError = const FfiException('no route to host');
    container.invalidate(repositorySnapshotsProvider(repository));
    expect(await load(), hasLength(2));
    expect(check().error, isA<FfiException>());

    facade.connectError = null;
    container.invalidate(repositorySnapshotsProvider(repository));
    expect(await load(), hasLength(2));
    expect(check().error, isNull);
  });

  test('a stopped look and a busy backup are not storage problems', () async {
    await storeVersions();
    await load();
    await pumpEventQueue();

    for (final error in const [
      FfiException('cancelled', code: 'CANCELLED'),
      FfiException('locked by another run', code: 'REPOSITORY_LOCKED'),
    ]) {
      engine.listError = error;
      container.invalidate(repositorySnapshotsProvider(repository));
      expect(await load(), hasLength(2));
      expect(check().error, isNull, reason: '$error');
    }
  });

  test('versions the engine cannot read are counted', () async {
    engine.unreadable = {'v2'};
    expect(await load(), hasLength(1));
    expect(check().unreadable, 1);

    engine.unreadable = {};
    container.invalidate(repositorySnapshotsProvider(repository));
    expect(await load(), hasLength(2));
    expect(check().unreadable, 0);
  });
}
