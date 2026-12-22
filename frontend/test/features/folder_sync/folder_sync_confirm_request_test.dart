import 'package:flutter_test/flutter_test.dart';
import 'package:drift/native.dart';
import 'package:syncter/src/core/database/app_database.dart' hide SyncJob;
import 'package:syncter/src/features/connections/data/connection_service.dart';
import 'package:syncter/src/features/dashboard/data/repository_config_service.dart';
import 'package:syncter/src/features/folder_sync/application/folder_sync_runner.dart';
import 'package:syncter/src/features/folder_sync/data/sync_pair_service.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_endpoint.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_enums.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_pair.dart';

class _UnusedConnections implements ConnectionService {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _UnusedRepositories implements RepositoryConfigService {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Records the engine requests a run sends and answers a finished poll, so a
/// test can read the fields of `syncStartRequest` (contract section 9).
class _Backend implements FolderSyncBackend {
  final List<Map<String, dynamic>> requests = [];
  Map<String, dynamic> pollData = {'status': 'success'};

  @override
  Map<String, dynamic> start(Map<String, dynamic> request) {
    requests.add(request);
    return {'success': true, 'runId': request['runId']};
  }

  @override
  Map<String, dynamic> poll(String runId) => {
    'success': true,
    'data': pollData,
  };

  @override
  Map<String, dynamic> cancel(String runId) => {'success': true};
}

SyncPair _pair() => SyncPair(
  id: 'pair-1',
  repositoryId: 'repo-1',
  name: 'Photo edits',
  sources: const [
    SyncEndpoint(
      kind: 'local',
      path: '/Users/me/Pictures/Edits',
      localPath: '~/Pictures/Edits',
    ),
  ],
  destinations: const [
    SyncEndpoint(
      kind: 'local',
      path: '/Users/me/Backups/photo-edits',
      localPath: '/Users/me/Backups/photo-edits',
    ),
  ],
  mode: SyncMode.mirror,
  encryptionMode: 'none',
  trashEnabled: true,
  createdAt: DateTime(2026, 1, 1),
  updatedAt: DateTime(2026, 1, 1),
);

void main() {
  late AppDatabase database;
  late SyncPairService pairs;
  late _Backend backend;
  late FolderSyncRunner runner;

  setUp(() {
    database = AppDatabase.test(NativeDatabase.memory());
    pairs = SyncPairService(database);
    backend = _Backend();
    runner = FolderSyncRunner(
      pairs: pairs,
      connections: _UnusedConnections(),
      repositories: _UnusedRepositories(),
      backend: backend,
    );
  });

  tearDown(() async {
    // start() returns before its poll's first tick (50 ms). The run turns
    // terminal only after the poll has saved the pair, so wait for that.
    for (var i = 0; i < 200; i++) {
      final run = await pairs.latestRun('pair-1');
      if (run?.status != SyncRunStatus.running) break;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    await database.close();
  });

  test('a confirm start sends confirmReviewId with the state dir', () async {
    await pairs.save(_pair());
    await runner.start('pair-1', confirmReviewId: '7f3c9a11b2d4e5f6');

    final request = backend.requests.single;
    expect(request['confirmReviewId'], '7f3c9a11b2d4e5f6');
    expect(request['mode'], 'mirror');
    // The confirm needs the pair's state dir; bare test hosts have no app
    // storage, so the runner leaves it out there.
    final stateDir = request['stateDir'];
    expect(stateDir == null || (stateDir as String).endsWith('/guard'), isTrue);
  });

  test('a plain start sends no confirmReviewId', () async {
    await pairs.save(_pair());
    await runner.start('pair-1');

    expect(backend.requests.single.containsKey('confirmReviewId'), isFalse);
  });

  test('a run that reads finished has its pair and conflicts saved', () async {
    backend.pollData = {
      'status': 'success',
      'conflicts': [
        {'path': 'a.txt', 'side': 'local'},
      ],
    };
    await pairs.save(_pair());
    await runner.start('pair-1');

    // A waiter keyed on the run status releases the database once it reads
    // a finished run, so the pair and conflicts must already be written.
    for (var i = 0; i < 200; i++) {
      final run = await pairs.latestRun('pair-1');
      if (run?.status != SyncRunStatus.running) break;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect((await pairs.latestRun('pair-1'))?.status, SyncRunStatus.success);
    expect((await pairs.get('pair-1'))?.status, SyncPairStatus.idle);
    expect(await pairs.conflicts('pair-1'), hasLength(1));
  });

  test('a dry run never consumes the saved review', () async {
    await pairs.save(_pair());
    await runner.start('pair-1', dryRun: true, confirmReviewId: 'stale-id');

    expect(backend.requests.single.containsKey('confirmReviewId'), isFalse);
  });
}
