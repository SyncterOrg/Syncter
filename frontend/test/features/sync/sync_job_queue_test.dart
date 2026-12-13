import 'dart:async';

import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/features/backup/application/backup_queue_controller.dart';
import 'package:syncter/src/features/dashboard/data/repository_config_service.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/sync/application/sync_job_queue.dart';
import 'package:syncter/src/features/sync/data/sync_engine.dart';
import 'package:syncter/src/features/sync/data/sync_policy_service.dart';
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

class _OneRepository implements RepositoryConfigService {
  @override
  Future<List<RepositoryConfig>> getRepositories() async => const [
    RepositoryConfig(id: 'repo-1', name: 'Home', path: '/r', password: 'pw'),
  ];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RecordingBackupQueue extends BackupQueueController {
  final requests = <BackupRequest>[];

  /// Runs instead of a successful backup when set.
  Future<void> Function(Future<void>? cancelWhen)? onRun;

  @override
  BackupQueueState build() => const BackupQueueState();

  @override
  Future<BackupQueueJob> runAndWait(
    BackupRequest request, {
    required RepositoryConfig repository,
    Future<void>? cancelWhen,
  }) async {
    requests.add(request);
    await onRun?.call(cancelWhen);
    return BackupQueueJob(
      id: 'job-${requests.length}',
      repository: repository,
      request: request,
      status: BackupQueueJobStatus.succeeded,
      createdAt: DateTime.now(),
    );
  }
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

  test('schedule intervals follow the cron macros the app writes', () {
    expect(scheduleInterval('@hourly'), const Duration(hours: 1));
    expect(scheduleInterval('@daily'), const Duration(days: 1));
    expect(scheduleInterval('@weekly'), const Duration(days: 7));
    expect(scheduleInterval(null), const Duration(minutes: 15));
    expect(scheduleInterval('0 3 * * *'), const Duration(minutes: 15));
  });

  test('a daily backup schedule backs up its folders once a day', () async {
    final backups = _RecordingBackupQueue();
    final scheduled = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        syncEngineProvider.overrideWithValue(engine),
        repositoryConfigServiceProvider.overrideWithValue(_OneRepository()),
        backupQueueControllerProvider.overrideWith(() => backups),
      ],
    );
    addTearDown(scheduled.dispose);
    await scheduled
        .read(syncPolicyServiceProvider)
        .savePolicy(
          'repo-1',
          const SyncPolicy(
            trigger: SyncTrigger.scheduled,
            cronExpression: '@daily',
            syncSources: ['/Users/me/Documents'],
          ),
        );
    final queue = scheduled.read(syncJobQueueProvider);

    await queue.evaluateAllPolicies();
    expect(backups.requests, hasLength(1));
    expect(backups.requests.single.sources, ['/Users/me/Documents']);
    expect(backups.requests.single.password, 'pw');
    expect(await statuses(), ['done']);

    // The next tick inside the same day does not back up again.
    await queue.evaluateAllPolicies();
    expect(backups.requests, hasLength(1));
  });

  test('a removed location\'s schedule queues no backups', () async {
    final backups = _RecordingBackupQueue();
    final scheduled = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        syncEngineProvider.overrideWithValue(engine),
        repositoryConfigServiceProvider.overrideWithValue(_OneRepository()),
        backupQueueControllerProvider.overrideWith(() => backups),
      ],
    );
    addTearDown(scheduled.dispose);
    await scheduled
        .read(syncPolicyServiceProvider)
        .savePolicy(
          'removed-repo',
          const SyncPolicy(
            trigger: SyncTrigger.scheduled,
            cronExpression: '@hourly',
            syncSources: ['/Users/me/Documents'],
          ),
        );

    await scheduled.read(syncJobQueueProvider).evaluateAllPolicies();
    expect(await statuses(), isEmpty);
    expect(backups.requests, isEmpty);
  });

  test(
    'a queued backup for a removed location is dropped, not retried',
    () async {
      await database
          .into(database.syncJobs)
          .insert(
            SyncJobsCompanion.insert(
              id: 'stale',
              repositoryId: 'removed-repo',
              syncMode: const drift.Value('backup'),
              status: const drift.Value('queued'),
              createdAt: DateTime.now().millisecondsSinceEpoch,
            ),
          );

      await container.read(syncJobQueueProvider).evaluateAllPolicies();
      expect(await statuses(), ['dead']);
    },
  );

  test('one-way sync schedules stay manual', () async {
    await container
        .read(syncPolicyServiceProvider)
        .savePolicy(
          'repo-1',
          const SyncPolicy(
            mode: SyncMode.oneWay,
            trigger: SyncTrigger.scheduled,
            syncSources: ['/a'],
          ),
        );
    await container.read(syncJobQueueProvider).evaluateAllPolicies();
    expect(await statuses(), isEmpty);
    expect(engine.runs, 0);
  });

  group('scheduled backups', () {
    late _RecordingBackupQueue backups;
    late ProviderContainer scheduled;

    setUp(() async {
      backups = _RecordingBackupQueue();
      scheduled = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          syncEngineProvider.overrideWithValue(engine),
          repositoryConfigServiceProvider.overrideWithValue(_OneRepository()),
          backupQueueControllerProvider.overrideWith(() => backups),
        ],
      );
      await scheduled
          .read(syncPolicyServiceProvider)
          .savePolicy(
            'repo-1',
            const SyncPolicy(
              trigger: SyncTrigger.scheduled,
              cronExpression: '@hourly',
              syncSources: ['/Users/me/Documents'],
            ),
          );
    });

    tearDown(() => scheduled.dispose());

    Future<({String status, int retryCount})> onlyJob() async {
      final row = (await database.select(database.syncJobs).get()).single;
      return (status: row.status, retryCount: row.retryCount);
    }

    test('a temporary failure keeps retrying past the normal limit, '
        'without duplicate jobs', () async {
      backups.onRun = (_) async => throw const FfiException(
        'dial tcp: lookup s3: no such host',
        code: 'BACKUP_ERROR',
        retryable: true,
      );
      final queue = scheduled.read(syncJobQueueProvider);
      for (var i = 0; i < syncJobAttempts + 1; i++) {
        // Skip the backoff and the hourly schedule: the queued retry must
        // stay the only job.
        await (database.update(database.syncJobs)).write(
          SyncJobsCompanion(
            finishedAt: const drift.Value(0),
            createdAt: drift.Value(
              DateTime.now()
                  .subtract(const Duration(hours: 2))
                  .millisecondsSinceEpoch,
            ),
          ),
        );
        await queue.evaluateAllPolicies();
      }
      final job = await onlyJob();
      expect(job.status, 'queued');
      expect(job.retryCount, syncJobAttempts + 1);
    });

    test('`syncter jobs cancel` pauses a running backup', () async {
      final previous = syncJobPauseCheckInterval;
      syncJobPauseCheckInterval = const Duration(milliseconds: 5);
      addTearDown(() => syncJobPauseCheckInterval = previous);
      backups.onRun = (cancelWhen) async {
        // Another process pauses the running job.
        await (database.update(database.syncJobs))
            .write(const SyncJobsCompanion(status: drift.Value('paused')));
        await cancelWhen;
        throw const BackupCancelledException();
      };
      await scheduled.read(syncJobQueueProvider).evaluateAllPolicies();
      final job = await onlyJob();
      expect(job.status, 'paused');
      expect(job.retryCount, 0);
    });
  });
}
