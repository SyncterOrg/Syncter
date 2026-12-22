import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/features/connections/data/connection_service.dart';
import 'package:syncter/src/features/dashboard/data/repository_config_service.dart';
import 'package:syncter/src/features/folder_sync/application/folder_sync_runner.dart';
import 'package:syncter/src/features/folder_sync/application/folder_sync_scheduler.dart';
import 'package:syncter/src/features/folder_sync/data/sync_pair_service.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_endpoint.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_enums.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_pair.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_run.dart';
import 'package:syncter/src/features/sync/data/device_conditions.dart';
import 'package:syncter/src/features/sync/domain/sync_types.dart'
    show NetworkConstraint;

/// Never blocks: these tests are about leases and due checks.
class _AllowConditions implements DeviceConditions {
  @override
  Future<String?> blockedReason({
    required bool batteryAware,
    required bool chargingOnly,
    required NetworkConstraint network,
  }) async => null;
}

/// Never touched by these tests: [FolderSyncRunner.start] is overridden.
class _UnusedConnections implements ConnectionService {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _UnusedRepositories implements RepositoryConfigService {

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RecordingRunner extends FolderSyncRunner {
  _RecordingRunner({required super.pairs})
    : super(
        connections: _UnusedConnections(),
        repositories: _UnusedRepositories(),
      );

  final List<String> started = <String>[];

  /// The confirm id of every start: a scheduled run never carries one
  /// (only the REVIEW sheet's Confirm does).
  final List<String?> confirmIds = <String?>[];

  @override
  Future<SyncRun> start(
    String pairId, {
    bool dryRun = false,
    String trigger = 'manual',
    bool resync = false,
    String resyncMode = 'newer',
    String? confirmReviewId,
  }) async {
    started.add(pairId);
    confirmIds.add(confirmReviewId);
    return SyncRun(
      id: 'run-$pairId',
      pairId: pairId,
      triggerType: trigger,
      mode: SyncMode.copy,
      status: SyncRunStatus.running,
      startedAt: DateTime.now(),
    );
  }
}

class _FakeBackend implements FolderSyncBackend {
  int startCalls = 0;

  @override
  Map<String, dynamic> start(Map<String, dynamic> request) {
    startCalls++;
    return {'success': true};
  }

  @override
  Map<String, dynamic> poll(String runId) {
    return {
      'success': true,
      'data': {'status': 'success'},
    };
  }

  @override
  Map<String, dynamic> cancel(String runId) => {'success': true};
}

Future<void> _until(bool Function() condition) async {
  for (var i = 0; i < 400 && !condition(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

SyncPair _duePair({String id = 'pair-1'}) {
  return SyncPair(
    id: id,
    repositoryId: 'repo-1',
    name: 'Documents',
    sources: const [
      SyncEndpoint(kind: 'local', path: '/src', localPath: '/src'),
    ],
    destinations: const [
      SyncEndpoint(kind: 'local', path: '/dst', localPath: '/dst'),
    ],
    mode: SyncMode.copy,
    enabled: true,
    includeSourceFolder: false,
    encryptionMode: 'none',
    trashEnabled: false,
    scheduleType: 'interval',
    intervalMinutes: 60,
    createdAt: DateTime(2026, 1, 1),
    updatedAt: DateTime(2026, 1, 1),
  );
}

void main() {
  late AppDatabase database;
  late SyncPairService pairs;

  setUp(() {
    database = AppDatabase.test(NativeDatabase.memory());
    pairs = SyncPairService(database);
  });

  tearDown(() async {
    await database.close();
  });

  group('scheduler lease', () {
    test('runDue starts nothing while the lease is denied', () async {
      await pairs.save(_duePair());
      final runner = _RecordingRunner(pairs: pairs);
      final scheduler = FolderSyncScheduler(
        pairs: pairs,
        runner: runner,
        conditions: _AllowConditions(),
        schedulerLease: () async => false,
      );

      await scheduler.runDue();

      expect(runner.started, isEmpty);
    });

    test('runDue starts a due pair when the lease is held', () async {
      await pairs.save(_duePair());
      final runner = _RecordingRunner(pairs: pairs);
      final scheduler = FolderSyncScheduler(
        pairs: pairs,
        runner: runner,
        conditions: _AllowConditions(),
        schedulerLease: () async => true,
      );

      await scheduler.runDue();

      expect(runner.started, ['pair-1']);
    });

    test('a scheduled run never carries a confirm id', () async {
      await pairs.save(_duePair());
      final runner = _RecordingRunner(pairs: pairs);
      final scheduler = FolderSyncScheduler(
        pairs: pairs,
        runner: runner,
        conditions: _AllowConditions(),
        schedulerLease: () async => true,
      );

      await scheduler.runDue();

      expect(runner.started, ['pair-1']);
      expect(runner.confirmIds, hasLength(1));
      expect(runner.confirmIds.single, isNull);
    });
  });

  group('interrupted runs', () {
    Future<List<String>> runDueAfter(SyncRunStatus status) async {
      await pairs.save(_duePair());
      // Ten minutes into the hourly interval: not due by the clock.
      final started = DateTime.now().subtract(const Duration(minutes: 10));
      await pairs.saveRun(
        SyncRun(
          id: 'last',
          pairId: 'pair-1',
          mode: SyncMode.copy,
          status: status,
          startedAt: started,
          heartbeatAt: started,
        ),
      );
      final runner = _RecordingRunner(pairs: pairs);
      await FolderSyncScheduler(
        pairs: pairs,
        runner: runner,
        conditions: _AllowConditions(),
        schedulerLease: () async => true,
      ).runDue();
      return runner.started;
    }

    test('a run cut short by a shutdown resumes now', () async {
      expect(await runDueAfter(SyncRunStatus.interrupted), ['pair-1']);
    });

    test(
      'a run left running by a crash is marked interrupted and resumes',
      () async {
        expect(await runDueAfter(SyncRunStatus.running), ['pair-1']);
        expect(
          (await pairs.latestRun('pair-1'))!.status,
          SyncRunStatus.interrupted,
        );
      },
    );

    test('a cancelled run waits for its interval', () async {
      expect(await runDueAfter(SyncRunStatus.cancelled), isEmpty);
    });
  });

  group('runner foreign-run guard', () {
    late FolderSyncRunner runner;
    late _FakeBackend backend;

    setUp(() {
      backend = _FakeBackend();
      runner = FolderSyncRunner(
        pairs: pairs,
        connections: _UnusedConnections(),
        repositories: _UnusedRepositories(),
        backend: backend,
      );
    });

    test('a fresh heartbeat from another process blocks start', () async {
      await pairs.save(_duePair());
      await pairs.saveRun(
        SyncRun(
          id: 'foreign-run',
          pairId: 'pair-1',
          mode: SyncMode.copy,
          status: SyncRunStatus.running,
          startedAt: DateTime.now().subtract(const Duration(seconds: 5)),
          heartbeatAt: DateTime.now(),
        ),
      );

      await expectLater(
        runner.start('pair-1'),
        throwsA(
          isA<FolderSyncException>().having(
            (error) => error.code,
            'code',
            'ALREADY_RUNNING',
          ),
        ),
      );
      expect(backend.startCalls, 0);
    });

    test('a stale heartbeat lets start proceed', () async {
      await pairs.save(_duePair());
      await pairs.saveRun(
        SyncRun(
          id: 'stale-run',
          pairId: 'pair-1',
          mode: SyncMode.copy,
          status: SyncRunStatus.running,
          startedAt: DateTime.now().subtract(const Duration(minutes: 10)),
          heartbeatAt: DateTime.now().subtract(const Duration(minutes: 5)),
        ),
      );

      final run = await runner.start('pair-1');

      expect(run.id, isNotEmpty);
      expect(backend.startCalls, 1);
      // Let the unawaited poll finish so tearDown can close the database.
      await _until(() => !runner.isRunning('pair-1'));
      expect(runner.isRunning('pair-1'), isFalse);
    });
  });
}
