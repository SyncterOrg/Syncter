import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:syncter/src/core/database/app_database.dart' hide SyncJob;
import 'package:syncter/src/core/ffi/bridge.dart';
import 'package:syncter/src/core/ffi/scheduler_transport.dart';
import 'package:syncter/src/core/utils/retry_write.dart';
import 'package:syncter/src/features/connections/data/connection_service.dart';
import 'package:syncter/src/features/dashboard/data/repository_config_service.dart';
import 'package:syncter/src/features/folder_sync/application/folder_sync_runner.dart';
import 'package:syncter/src/features/folder_sync/data/sync_pair_service.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_conflict.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_endpoint.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_enums.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_pair.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_run.dart';

import '../../support/fake_scheduler_ffi.dart';
import '../../support/fake_storage_access.dart';

class _Unused implements ConnectionService, RepositoryConfigService {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// An engine whose run goes on until the test ends it.
class _Backend implements FolderSyncBackend {
  final requests = <Map<String, dynamic>>[];
  final cancelled = <String>[];
  Map<String, dynamic> data = {'status': 'running'};
  Map<String, dynamic>? startAnswer;

  /// Polls a cancelled run still answers "running".
  int stopsAfter = 0;

  void end(String status, {String? error, List<Map<String, dynamic>>? both}) {
    data = {
      'status': status,
      if (error != null) 'error': error,
      if (both != null) 'conflicts': both,
    };
  }

  @override
  Map<String, dynamic> start(Map<String, dynamic> request) {
    requests.add(request);
    return startAnswer ?? {'success': true, 'runId': request['runId']};
  }

  @override
  Map<String, dynamic> poll(String runId) {
    if (cancelled.contains(runId) && stopsAfter-- <= 0) end('cancelled');
    return {'success': true, 'data': data};
  }

  @override
  Map<String, dynamic> cancel(String runId) {
    cancelled.add(runId);
    return {'success': true};
  }
}

/// Fails the next [failures] writes of a run or a pair.
class _Pairs extends SyncPairService {
  _Pairs(super.database);

  int failures = 0;

  void _fail() {
    if (failures > 0) {
      failures--;
      throw StateError('database is locked');
    }
  }

  @override
  Future<void> saveRun(SyncRun run) {
    _fail();
    return super.saveRun(run);
  }

  @override
  Future<void> updateRunState(
    String pairId,
    SyncPairStatus status, {
    String? lastRunId,
    bool? needsResync,
  }) {
    _fail();
    return super.updateRunState(
      pairId,
      status,
      lastRunId: lastRunId,
      needsResync: needsResync,
    );
  }
}

class _PathProvider extends PathProviderPlatform {
  _PathProvider(this.path);

  final String path;

  @override
  Future<String?> getApplicationSupportPath() async => path;
}

SyncPair _pair({
  SyncMode mode = SyncMode.mirror,
  String encryptionMode = 'none',
  List<SyncEndpoint>? destinations,
}) => SyncPair(
  id: 'pair-1',
  repositoryId: 'repo-1',
  name: 'Photo edits',
  sources: const [
    SyncEndpoint(kind: 'local', path: '/data/Edits', localPath: '/data/Edits'),
  ],
  destinations:
      destinations ??
      const [
        SyncEndpoint(
          kind: 'local',
          path: '/data/Copy',
          localPath: '/data/Copy',
        ),
      ],
  mode: mode,
  encryptionMode: encryptionMode,
  trashEnabled: true,
  createdAt: DateTime(2026, 1, 1),
  updatedAt: DateTime(2026, 1, 1),
);

Map<String, dynamic> _copy(String path, {String side = 'local'}) => {
  'path': path,
  'side': side,
  'original': 'a.txt',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory support;
  late PathProviderPlatform previousPathProvider;
  late AppDatabase database;
  late _Pairs pairs;
  late _Backend backend;
  late FakeSchedulerFfi scheduler;
  late FakeStorageAccess storage;
  late FolderSyncRunner runner;

  setUp(() async {
    support = await Directory.systemTemp.createTemp('syncter-runner');
    previousPathProvider = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _PathProvider(support.path);
    retryWriteDelay = Duration.zero;
    database = AppDatabase.test(NativeDatabase.memory());
    pairs = _Pairs(database);
    backend = _Backend();
    scheduler = FakeSchedulerFfi();
    storage = FakeStorageAccess(allowed: true);
    runner = FolderSyncRunner(
      pairs: pairs,
      connections: _Unused(),
      backend: backend,
      scheduler: SchedulerTransport(scheduler),
      storage: storage,
      pollInterval: const Duration(milliseconds: 10),
    );
  });

  tearDown(() async {
    if (runner.isRunning('pair-1')) await runner.cancel('pair-1');
    FFIBridge.debugSyncCallOverride = null;
    FolderSyncRunner.cancelWait = const Duration(seconds: 10);
    retryWriteDelay = const Duration(seconds: 1);
    PathProviderPlatform.instance = previousPathProvider;
    await database.close();
    await support.delete(recursive: true);
  });

  Future<void> waitForEnd() async {
    for (var i = 0; i < 500 && runner.isRunning('pair-1'); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(runner.isRunning('pair-1'), isFalse);
  }

  Future<void> addRun({required Duration age, String status = 'running'}) {
    final at = DateTime.now().subtract(age).millisecondsSinceEpoch;
    return database
        .into(database.syncRuns)
        .insert(
          SyncRunsCompanion.insert(
            id: 'other-run',
            pairId: 'pair-1',
            status: drift.Value(status),
            startedAt: at,
            heartbeatAt: drift.Value(at),
          ),
        );
  }

  group('the end of a run', () {
    test('keeps what the person changed while it ran', () async {
      await pairs.save(_pair());
      await runner.start('pair-1');
      final during = (await pairs.get('pair-1'))!;
      expect(during.status, SyncPairStatus.syncing);
      await pairs.save(during.copyWith(enabled: false, intervalMinutes: 77));

      backend.end('success');
      await waitForEnd();

      final after = (await pairs.get('pair-1'))!;
      expect(after.enabled, isFalse);
      expect(after.intervalMinutes, 77);
      expect(after.status, SyncPairStatus.idle);
      expect(after.lastRunId, backend.requests.single['runId']);
    });

    test('does not bring back a pair deleted meanwhile', () async {
      await pairs.save(_pair());
      await runner.start('pair-1');
      await pairs.delete('pair-1');
      backend.end('success', both: [_copy('a.txt..syncter-conflict1')]);
      await waitForEnd();

      expect(await pairs.get('pair-1'), isNull);
      expect(await pairs.runs('pair-1'), isEmpty);
      expect(await pairs.conflicts('pair-1'), isEmpty);
    });

    test('is stored although some writes failed', () async {
      await pairs.save(_pair());
      await runner.start('pair-1');
      pairs.failures = 3;
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(runner.isRunning('pair-1'), isTrue);

      pairs.failures = 2;
      backend.end('success');
      await waitForEnd();
      expect((await pairs.latestRun('pair-1'))!.status, SyncRunStatus.success);
      expect((await pairs.get('pair-1'))!.status, SyncPairStatus.idle);
    });

    test('of a dry run leaves the pair as it was', () async {
      await pairs.save(
        _pair(mode: SyncMode.twoWay)
            .copyWith(needsResync: true, status: SyncPairStatus.needsResync),
      );
      await runner.start('pair-1', dryRun: true, resync: true);
      backend.end('success');
      await waitForEnd();

      final pair = (await pairs.get('pair-1'))!;
      expect(pair.lastRunId, isNull);
      expect(pair.needsResync, isTrue);
      expect(pair.status, SyncPairStatus.needsResync);
    });
  });

  group('without file access on Android', () {
    final refused = throwsA(
      isA<FolderSyncException>()
          .having((error) => error.code, 'code', 'PERMISSION_DENIED')
          .having(
            (error) => error.message,
            'message',
            'Allow file access for Syncter in Android settings.',
          ),
    );
    SyncEndpoint remote(String name) =>
        SyncEndpoint(kind: 'remote', remoteName: name, path: '/data/Copy');

    setUp(() => storage.allowed = false);

    for (final dryRun in [false, true]) {
      test('no ${dryRun ? 'preview' : 'sync'} starts', () async {
        await pairs.save(_pair());
        await expectLater(runner.start('pair-1', dryRun: dryRun), refused);

        expect(backend.requests, isEmpty);
        expect(await pairs.runs('pair-1'), isEmpty);
        expect(runner.isRunning('pair-1'), isFalse);
      });
    }

    test('only pairs with a folder of this phone stop', () async {
      final cloud = _pair().copyWith(
        sources: [remote('r2')],
        destinations: [remote('s3')],
      );
      await pairs.save(cloud.copyWith(destinations: [remote('local')]));
      await expectLater(runner.start('pair-1'), refused);

      await pairs.save(cloud);
      await runner.start('pair-1');
      expect(backend.requests, hasLength(1));
    });

    test('no conflict is resolved', () async {
      await pairs.save(_pair(mode: SyncMode.twoWay));
      FFIBridge.debugSyncCallOverride = (name, _) => fail('called $name');
      await expectLater(
        runner.resolveConflict(
          'pair-1',
          const SyncConflict(
            id: 'pair-1:a.txt',
            pairId: 'pair-1',
            runId: 'run-1',
            path: 'a.txt..syncter-conflict1',
          ),
          'both',
        ),
        refused,
      );
    });
  });

  group('start', () {
    test('runs once for two quick presses', () async {
      await pairs.save(_pair());
      final first = runner.start('pair-1');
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
      await first;
      expect(backend.requests, hasLength(1));
    });

    test('can be tried again after it failed', () async {
      await pairs.save(_pair());
      pairs.failures = 1;
      await expectLater(runner.start('pair-1'), throwsStateError);
      expect(runner.isRunning('pair-1'), isFalse);

      backend.startAnswer = {
        'success': false,
        'code': 'SOURCE_UNREADABLE',
        'error': 'no access',
      };
      await expectLater(
        runner.start('pair-1'),
        throwsA(isA<FolderSyncException>()),
      );
      expect((await pairs.get('pair-1'))!.status, SyncPairStatus.error);
      expect(
        folderSyncErrorCode((await pairs.latestRun('pair-1'))!.errorMessage),
        'SOURCE_UNREADABLE',
      );

      backend.startAnswer = null;
      await runner.start('pair-1');
      expect(runner.isRunning('pair-1'), isTrue);
    });

    test('changes nothing when another process got there first', () async {
      await pairs.save(_pair());
      final run = SyncRun(
        id: 'mine',
        pairId: 'pair-1',
        status: SyncRunStatus.running,
        startedAt: DateTime.now(),
      );
      await addRun(age: const Duration(seconds: 5));
      expect(await pairs.startRun(run), isFalse);
      expect((await pairs.runs('pair-1')).single.id, 'other-run');
      expect((await pairs.get('pair-1'))!.status, SyncPairStatus.idle);
    });

    for (final (name, age) in [
      ('a killed run', const Duration(minutes: 5)),
      (
        'a run from before the clock was turned back',
        const Duration(hours: -5),
      ),
    ]) {
      test('closes $name and goes on', () async {
        await pairs.save(_pair());
        await addRun(age: age);
        await runner.start('pair-1');
        final other = (await pairs.runs('pair-1'))
            .singleWhere((run) => run.id == 'other-run');
        expect(other.status, SyncRunStatus.interrupted);
        expect((await pairs.get('pair-1'))!.status, SyncPairStatus.syncing);
      });
    }

    test('keeps the guard files where the engine looks for them', () async {
      final id = 'pair-1';
      final bisync = p.join(support.path, 'folder_sync', 'bisync');

      await pairs.save(_pair());
      await runner.start(id);

      expect(
        backend.requests.single['stateDir'],
        p.join(bisync, 'guard', 'pair_1'),
      );
    });

    test('takes the encrypted destination from the engine', () async {
      final calls = <String, Map<String, dynamic>>{};
      FFIBridge.debugSyncCallOverride = (name, input) {
        calls[name] = Map<String, dynamic>.from(jsonDecode(input) as Map);
        return {
          'success': true,
          'data': {'remote': 'pair_crypt_abc'},
        };
      };
      await pairs.save(
        _pair(
          encryptionMode: 'required',
          destinations: const [
            SyncEndpoint(kind: 'remote', remoteName: 's3', path: 'bucket/docs'),
          ],
        ),
      );
      await runner.start('pair-1');

      expect(calls.keys, ['FolderSyncCryptRemote']);
      expect(calls['FolderSyncCryptRemote'], {
        'pairId': 'pair-1',
        'index': 0,
        'remote': 's3',
        'path': 'bucket/docs',
        'firstRun': true,
      });
      expect(backend.requests.single['destinations'], [
        {'remote': 'pair_crypt_abc', 'path': ''},
      ]);

      // A pair that ran has a key already: the engine must not make another.
      backend.end('success');
      await waitForEnd();
      await runner.start('pair-1');
      expect(calls['FolderSyncCryptRemote']!['firstRun'], isFalse);
    });

    test('stops when the engine cannot give the encryption key', () async {
      FFIBridge.debugSyncCallOverride = (name, input) => {
        'success': false,
        'code': 'VAULT_LOCKED',
        'error': 'Unlock Syncter first.',
      };
      await pairs.save(
        _pair(
          encryptionMode: 'required',
          destinations: const [
            SyncEndpoint(kind: 'remote', remoteName: 's3', path: 'bucket/docs'),
          ],
        ),
      );
      await expectLater(
        runner.start('pair-1'),
        throwsA(
          isA<FolderSyncException>().having(
            (error) => error.code,
            'code',
            'VAULT_LOCKED',
          ),
        ),
      );
      expect(backend.requests, isEmpty);
    });
  });

  group('cancel', () {
    test('returns when the engine has stopped', () async {
      await pairs.save(_pair());
      await runner.start('pair-1');
      backend.stopsAfter = 3;
      await runner.cancel('pair-1');

      expect(runner.isRunning('pair-1'), isFalse);
      expect(
        (await pairs.latestRun('pair-1'))!.status,
        SyncRunStatus.cancelled,
      );
      expect((await pairs.get('pair-1'))!.status, SyncPairStatus.paused);
    });

    test('keeps the pair taken while a slow engine still runs', () async {
      FolderSyncRunner.cancelWait = const Duration(milliseconds: 20);
      await pairs.save(_pair());
      await runner.start('pair-1');
      backend.stopsAfter = 20;
      await runner.cancel('pair-1');
      expect(runner.isRunning('pair-1'), isTrue);
      await waitForEnd();
    });

    test('stops a run the scheduler started', () async {
      await pairs.save(_pair());
      await addRun(age: Duration.zero);
      scheduler.on(
        'SyncterSchedulerCancel',
        (_) => schedulerOk({'cancelled': true}),
      );
      await runner.cancel('pair-1');
      expect(
        scheduler.callsFor('SyncterSchedulerCancel').single.input,
        contains('pair-1'),
      );
    });

    test('says so when another program runs the sync', () async {
      await pairs.save(_pair());
      await addRun(age: Duration.zero);
      scheduler.on(
        'SyncterSchedulerCancel',
        (_) => schedulerError('NOT_FOUND'),
      );
      await expectLater(
        runner.cancel('pair-1'),
        throwsA(
          isA<FolderSyncException>().having(
            (error) => error.message,
            'message',
            'This sync was started outside the app. '
                'Stop it where it was started.',
          ),
        ),
      );
    });

    test('frees a pair whose run was killed', () async {
      await pairs.save(_pair().copyWith(status: SyncPairStatus.syncing));
      await addRun(age: const Duration(minutes: 5));
      await runner.cancel('pair-1');

      expect(scheduler.calls, isEmpty);
      expect((await pairs.get('pair-1'))!.status, SyncPairStatus.idle);
      expect(
        (await pairs.latestRun('pair-1'))!.status,
        SyncRunStatus.interrupted,
      );
    });
  });

  group('conflicts', () {
    final first = [
      _copy('a.txt..syncter-conflict1'),
      _copy('a.txt..syncter-conflict2', side: 'remote'),
      _copy('a.txt..syncter-conflict1', side: 'remote'),
      _copy('a.txt..syncter-conflict2'),
    ];

    Future<void> run(List<Map<String, dynamic>> found) async {
      backend.data = {'status': 'running'};
      await runner.start('pair-1');
      backend.end('success', both: found);
      await waitForEnd();
    }

    Future<List<String>> open() async => [
      for (final row in await pairs.conflicts('pair-1'))
        if (row.resolution == 'unresolved') row.path,
    ];

    setUp(() => pairs.save(_pair(mode: SyncMode.twoWay)));

    test('are one row for one file', () async {
      await run(first);
      final rows = await pairs.conflicts('pair-1');
      expect(rows.single.id, 'pair-1:a.txt');
      expect(rows.single.path, 'a.txt..syncter-conflict2');
    });

    test('stay dismissed until the file changes on both sides again', () async {
      await run(first);
      final row = (await pairs.conflicts('pair-1')).single;
      await pairs.resolveConflict(row.id, 'dismissed');

      await run(first);
      expect(await open(), isEmpty);

      await run([
        ...first,
        _copy('a.txt..syncter-conflict3'),
        _copy('a.txt..syncter-conflict4', side: 'remote'),
      ]);
      expect(await open(), ['a.txt..syncter-conflict4']);
    });

    test('close when their copies are gone', () async {
      await run(first);
      await run(const []);
      expect(await open(), isEmpty);
    });

    test('are resolved in the folders a two-way run uses', () async {
      await pairs.save(
        _pair(mode: SyncMode.twoWay)
            .copyWith(includeSourceFolder: true, trashPath: '_old'),
      );
      await run(first);
      final calls = <Map<String, dynamic>>[];
      FFIBridge.debugSyncCallOverride = (name, input) {
        expect(name, 'SyncResolveConflict');
        calls.add(Map<String, dynamic>.from(jsonDecode(input) as Map));
        return {'success': true, 'data': <String, dynamic>{}};
      };
      final row = (await pairs.conflicts('pair-1')).single;
      await runner.resolveConflict('pair-1', row, 'both');

      expect(calls.single['destination'], {'remote': '', 'path': '/data/Copy'});
      expect(calls.single['choice'], 'both');
      expect(calls.single['trashPath'], '_old');
      expect((await pairs.conflicts('pair-1')).single.resolution, 'both');
    });

    test('are not resolved while the pair syncs', () async {
      await run(first);
      final row = (await pairs.conflicts('pair-1')).single;
      backend.data = {'status': 'running'};
      await runner.start('pair-1');
      FFIBridge.debugSyncCallOverride = (name, _) => fail('called $name');
      await expectLater(
        runner.resolveConflict('pair-1', row, 'local'),
        throwsA(
          isA<FolderSyncException>().having(
            (error) => error.message,
            'message',
            'This pair is syncing. Choose again when it is done.',
          ),
        ),
      );
    });
  });
}
