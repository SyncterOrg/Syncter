import 'dart:async';

import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/features/dashboard/data/repository_config_service.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/sync/application/sync_job_queue.dart';
import 'package:syncter/src/features/sync/data/sync_engine.dart';
import 'package:syncter/src/features/sync/domain/sync_types.dart';

class _BlockingSyncEngine implements SyncEngine {
  int runs = 0;
  bool fail = false;
  final gate = Completer<void>();

  @override
  Future<SyncResult> runSync({
    required String sourcePath,
    required String destPath,
    bool deleteAtDest = true,
    bool copyEmptyDirs = false,
  }) async {
    runs++;
    if (fail) throw StateError('provider unavailable');
    await gate.future;
    return const SyncResult(mode: SyncMode.oneWay, success: true);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NoRepositories implements RepositoryConfigService {
  @override
  Future<List<RepositoryConfig>> getRepositories() async => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _until(bool Function() condition) async {
  for (var i = 0; i < 200 && !condition(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

void main() {
  late AppDatabase database;
  late _BlockingSyncEngine engine;
  late ProviderContainer container;

  setUp(() {
    database = AppDatabase.test(NativeDatabase.memory());
    engine = _BlockingSyncEngine();
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        syncEngineProvider.overrideWithValue(engine),
        repositoryConfigServiceProvider.overrideWithValue(_NoRepositories()),
      ],
    );
  });

  tearDown(() async {
    if (!engine.gate.isCompleted) engine.gate.complete();
    container.dispose();
    await database.close();
  });

  Future<List<String>> statuses() async {
    final rows = await database.select(database.syncJobs).get();
    return rows.map((row) => row.status).toList();
  }

  test('a running job is not picked up again by a later evaluation', () async {
    final queue = container.read(syncJobQueueProvider);

    unawaited(
      queue.triggerManualJob(repositoryId: 'repo-1', mode: SyncMode.oneWay),
    );
    await _until(() => engine.runs == 1);
    expect(engine.runs, 1);
    expect(await statuses(), ['active']);

    // A periodic tick while the sync is still running must not start the same
    // job a second time.
    await queue.evaluateAllPolicies();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(engine.runs, 1);

    engine.gate.complete();
    await _until(() => engine.runs == 1);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(await statuses(), ['done']);
  });

  test('jobs orphaned as active by a previous run are re-queued', () async {
    await database
        .into(database.syncJobs)
        .insert(
          SyncJobsCompanion.insert(
            id: 'orphan',
            repositoryId: 'repo-1',
            syncMode: const drift.Value('oneWay'),
            status: const drift.Value('active'),
            createdAt: DateTime.now().millisecondsSinceEpoch,
          ),
        );

    container.read(syncJobQueueProvider).startPeriodicEvaluation();
    await _until(() => engine.runs == 1);
    expect(engine.runs, 1, reason: 'the orphaned job should run again');
  });

  test('retry delays grow exponentially and are capped', () {
    expect(syncJobRetryDelay(0), Duration.zero);
    expect(syncJobRetryDelay(1), const Duration(minutes: 1));
    expect(syncJobRetryDelay(2), const Duration(minutes: 2));
    expect(syncJobRetryDelay(3), const Duration(minutes: 4));
    expect(syncJobRetryDelay(10), const Duration(minutes: 30));
  });

  test('a failed job waits for its backoff before retrying', () async {
    engine.fail = true;
    final queue = container.read(syncJobQueueProvider);
    await queue.triggerManualJob(repositoryId: 'repo-1', mode: SyncMode.oneWay);
    expect(engine.runs, 1, reason: 'no immediate retry after a failure');

    final job = (await database.select(database.syncJobs).get()).single;
    expect(job.status, 'queued');
    expect(job.retryCount, 1);

    await queue.evaluateAllPolicies();
    expect(engine.runs, 1, reason: 'backoff has not elapsed');

    // Pretend the failure happened two minutes ago.
    await (database.update(
      database.syncJobs,
    )..where((t) => t.id.equals(job.id))).write(
      SyncJobsCompanion(
        finishedAt: drift.Value(
          DateTime.now()
              .subtract(const Duration(minutes: 2))
              .millisecondsSinceEpoch,
        ),
      ),
    );
    await queue.evaluateAllPolicies();
    expect(engine.runs, 2, reason: 'retried once the backoff elapsed');
  });
}
