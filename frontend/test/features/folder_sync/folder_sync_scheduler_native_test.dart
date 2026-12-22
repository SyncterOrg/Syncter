import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/ffi/scheduler_transport.dart';
import 'package:syncter/src/features/connections/data/connection_service.dart';
import 'package:syncter/src/features/dashboard/data/repository_config_service.dart';
import 'package:syncter/src/features/folder_sync/application/folder_sync_runner.dart';
import 'package:syncter/src/features/folder_sync/application/folder_sync_scheduler.dart';
import 'package:syncter/src/features/folder_sync/application/folder_sync_watcher.dart';
import 'package:syncter/src/features/folder_sync/data/sync_pair_service.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_endpoint.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_enums.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_pair.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_run.dart';

import '../../support/fake_scheduler_ffi.dart';

class _UnusedConnections implements ConnectionService {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _UnusedRepositories implements RepositoryConfigService {

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _UnusedRunner extends FolderSyncRunner {
  _UnusedRunner({required super.pairs})
    : super(
        connections: _UnusedConnections(),
        repositories: _UnusedRepositories(),
      );

  @override
  Future<SyncRun> start(
    String pairId, {
    bool dryRun = false,
    String trigger = 'manual',
    bool resync = false,
    String resyncMode = 'newer',
    String? confirmReviewId,
  }) async {
    return SyncRun(
      id: 'run-$pairId',
      pairId: pairId,
      mode: SyncMode.copy,
      startedAt: DateTime.now(),
    );
  }
}

class _FakeWatcher implements FolderSyncWatcher {
  String? path;
  Duration? debounce;
  int startCount = 0;
  int stopCount = 0;

  @override
  Future<void> start({
    required String path,
    required Duration debounce,
    required void Function() onChange,
  }) async {
    startCount++;
    this.path = path;
    this.debounce = debounce;
  }

  @override
  Future<void> stop() async => stopCount++;
}

SyncPair _onChangePair() => SyncPair(
  id: 'pair-1',
  repositoryId: 'repo-1',
  name: 'Documents',
  sources: const [
    SyncEndpoint(kind: 'local', path: '/docs', localPath: '/docs'),
  ],
  destinations: const [
    SyncEndpoint(kind: 'local', path: '/dst', localPath: '/dst'),
  ],
  mode: SyncMode.copy,
  enabled: true,
  includeSourceFolder: false,
  encryptionMode: 'none',
  trashEnabled: false,
  scheduleType: 'onChange',
  debounceSeconds: 5,
  createdAt: DateTime(2026, 1, 1),
  updatedAt: DateTime(2026, 1, 1),
);

void main() {
  late AppDatabase database;
  late SyncPairService pairs;
  late _UnusedRunner runner;

  setUp(() async {
    database = AppDatabase.test(NativeDatabase.memory());
    pairs = SyncPairService(database);
    runner = _UnusedRunner(pairs: pairs);
    await pairs.save(_onChangePair());
  });

  tearDown(() async {
    await database.close();
  });

  test('native refresh wakes Go and starts no Dart watcher', () async {
    final ffi = FakeSchedulerFfi()
      ..on('SyncterSchedulerWake', (_) => schedulerOk({'woken': true}));
    var created = 0;
    final scheduler = FolderSyncScheduler(
      pairs: pairs,
      runner: runner,
      isWeb: false,
      transport: SchedulerTransport(ffi),
      createWatcher: () {
        created++;
        return _FakeWatcher();
      },
    );

    scheduler.start();
    await scheduler.refresh();

    expect(ffi.callsFor('SyncterSchedulerWake'), hasLength(1));
    expect(created, 0);
    scheduler.stop();
  });

  test('web refresh still starts Dart watchers and sends no wake', () async {
    final ffi = FakeSchedulerFfi();
    final watchers = <_FakeWatcher>[];
    final scheduler = FolderSyncScheduler(
      pairs: pairs,
      runner: runner,
      isWeb: true,
      transport: SchedulerTransport(ffi),
      createWatcher: () {
        final watcher = _FakeWatcher();
        watchers.add(watcher);
        return watcher;
      },
    );

    await scheduler.refresh();

    expect(ffi.callsFor('SyncterSchedulerWake'), isEmpty);
    expect(watchers, hasLength(1));
    expect(watchers.single.path, '/docs');
    expect(watchers.single.debounce, const Duration(seconds: 5));
    scheduler.stop();
  });
}
