import 'dart:async';

import 'package:drift/drift.dart' as drift;
import 'package:drift/drift.dart' show QueryExecutor, QueryInterceptor;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/core/ffi/scheduler_transport.dart';
import 'package:syncter/src/core/ffi/selected_repository_session.dart';
import 'package:syncter/src/core/ignore/ignore_problem.dart';
import 'package:syncter/src/core/platform/app_runtime.dart';
import 'package:syncter/src/core/utils/retry_write.dart';
import 'package:syncter/src/features/backup/application/backup_queue_controller.dart';
import 'package:syncter/src/features/dashboard/data/activity_ledger_service.dart';
import 'package:syncter/src/features/dashboard/data/repository_config_service.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/folder_sync/application/folder_sync_watcher.dart';
import 'package:syncter/src/features/sync/application/backup_file_trigger.dart';
import 'package:syncter/src/features/sync/application/maintenance_runner.dart';
import 'package:syncter/src/features/sync/application/sync_job_queue.dart';
import 'package:syncter/src/features/sync/data/device_conditions.dart';
import 'package:syncter/src/features/sync/data/sync_policy_service.dart';
import 'package:syncter/src/features/sync/domain/sync_types.dart';

import '../../support/fake_scheduler_ffi.dart';

/// Lets a test decide when automatic runs are blocked.
class _AllowConditions implements DeviceConditions {
  String? reason;

  @override
  Future<String?> blockedReason({
    required bool batteryAware,
    required bool chargingOnly,
    required NetworkConstraint network,
  }) async => reason;
}

class _OneRepository implements RepositoryConfigService {

  @override
  Future<List<RepositoryConfig>> getRepositories() async => const [
    RepositoryConfig(id: 'repo-1', name: 'Home', path: '/r'),
  ];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Never reaches the native library: these tests are about job scheduling.
class _QuietMaintenance extends MaintenanceRunner {
  _QuietMaintenance(AppDatabase database, DeviceConditions conditions)
    : super(
        database: database,
        syncPolicyService: SyncPolicyService(database: database),
        repositoryConfigService: _OneRepository(),
        sessions: SelectedRepositorySessionFacade(
          _QuietFfi(),
          _OneRepository(),
        ),
        activityLedger: ActivityLedgerService(database),
        conditions: conditions,
      );

  @override
  Future<void> evaluateMaintenance({bool listOnly = false}) async {}
}

class _QuietFfi implements FFIRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('maintenance connected: ${invocation.memberName}');
}

class _RecordingBackupQueue extends BackupQueueController {
  final requests = <BackupRequest>[];

  /// Runs instead of a successful backup when set.
  Future<void> Function(Future<void>? cancelWhen)? onRun;

  int skippedCount = 0;
  List<BackupPathIssue> skipped = const [];
  List<String> emptySources = const [];
  List<IgnoreProblem> ignoreProblems = const [];
  int? ignoreProblemsCount;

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
      snapshotId: 'snap-1',
      skippedCount: skippedCount,
      skipped: skipped,
      emptySources: emptySources,
      ignoreProblems: ignoreProblems,
      ignoreProblemsCount: ignoreProblemsCount,
    );
  }
}

/// A folder watcher the test fires by hand.
class _FakeWatcher implements FolderSyncWatcher {
  void Function()? onChange;

  @override
  Future<void> start({
    required String path,
    required Duration debounce,
    required void Function() onChange,
  }) async => this.onChange = onChange;

  @override
  Future<void> stop() async => onChange = null;
}

/// Pauses the job right before a failure update lands, as another process
/// (`syncter jobs pause`) would in the window between the read and the write.
class _PauseBeforeFailureUpdate extends QueryInterceptor {
  bool triggered = false;

  @override
  Future<int> runUpdate(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) async {
    if (!triggered &&
        statement.contains('sync_jobs') &&
        statement.contains('error_message')) {
      triggered = true;
      await executor.runCustom(
        "UPDATE sync_jobs SET status = 'paused' WHERE status = 'active'",
        const [],
      );
    }
    return super.runUpdate(executor, statement, args);
  }
}

/// Fails the first writes of a finished job, like a locked database.
class _FailFirstOutcomes extends QueryInterceptor {
  _FailFirstOutcomes(this.left);

  int left;

  @override
  Future<int> runUpdate(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) async {
    if (left > 0 && args.contains('done')) {
      left--;
      throw StateError('database is locked');
    }
    return super.runUpdate(executor, statement, args);
  }
}

Future<void> _until(bool Function() condition) async {
  for (var i = 0; i < 200 && !condition(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

void main() {
  late AppDatabase database;
  late _RecordingBackupQueue backups;
  late _AllowConditions conditions;
  late Completer<void> gate;
  late ProviderContainer container;

  setUp(() async {
    database = AppDatabase.test(NativeDatabase.memory());
    backups = _RecordingBackupQueue();
    conditions = _AllowConditions();
    gate = Completer<void>();
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        repositoryConfigServiceProvider.overrideWithValue(_OneRepository()),
        backupQueueControllerProvider.overrideWith(() => backups),
        maintenanceRunnerProvider.overrideWith(
          (ref) => _QuietMaintenance(database, conditions),
        ),
        deviceConditionsProvider.overrideWithValue(conditions),
      ],
    );
    await container
        .read(syncPolicyServiceProvider)
        .savePolicy(
          'repo-1',
          const SyncPolicy(
            trigger: SyncTrigger.manual,
            syncSources: ['/Users/me/Documents'],
          ),
        );
  });

  tearDown(() async {
    if (!gate.isCompleted) gate.complete();
    container.dispose();
    await database.close();
  });

  Future<List<String>> statuses() async {
    final rows = await database.select(database.syncJobs).get();
    return rows.map((row) => row.status).toList();
  }

  Future<void> untilDone() async {
    for (var i = 0; i < 200; i++) {
      if ((await statuses()).every((status) => status != 'active')) return;
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  test('a running job is not picked up again by a later evaluation', () async {
    backups.onRun = (_) => gate.future;
    final queue = container.read(syncJobQueueProvider);

    final running = queue.triggerManualJob(repositoryId: 'repo-1');
    await _until(() => backups.requests.length == 1);
    expect(await statuses(), ['active']);

    // A periodic tick while the backup is still running must not start the
    // same job a second time.
    await queue.evaluateAllPolicies();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(backups.requests, hasLength(1));

    gate.complete();
    await running;
    expect(await statuses(), ['done']);
  });

  test('"Back up now" runs its own backup, not an older waiting one', () async {
    await database
        .into(database.syncJobs)
        .insert(
          SyncJobsCompanion.insert(
            id: 'other',
            repositoryId: 'repo-2',
            syncMode: const drift.Value('backup'),
            createdAt: 1,
          ),
        );
    final job = await container
        .read(syncJobQueueProvider)
        .triggerManualJob(repositoryId: 'repo-1');
    expect(job.repositoryId, 'repo-1');
    expect(job.status, SyncJobStatus.done);
    expect(backups.requests.map((r) => r.backupId), ['repo-1']);
    final other = await (database.select(
      database.syncJobs,
    )..where((t) => t.id.equals('other'))).getSingle();
    expect(other.status, 'queued');
  });

  test('a second "Back up now" joins the running one', () async {
    backups.onRun = (_) => gate.future;
    final queue = container.read(syncJobQueueProvider);
    final first = queue.triggerManualJob(repositoryId: 'repo-1');
    await _until(() => backups.requests.length == 1);
    final second = queue.triggerManualJob(repositoryId: 'repo-1');
    gate.complete();
    expect((await second).id, (await first).id);
    expect(backups.requests, hasLength(1));
    expect(await statuses(), ['done']);
  });

  test('"Back up now" runs the waiting backup of the same location', () async {
    await database
        .into(database.syncJobs)
        .insert(
          SyncJobsCompanion.insert(
            id: 'waiting',
            repositoryId: 'repo-1',
            syncMode: const drift.Value('backup'),
            createdAt: 1,
            retryCount: const drift.Value(2),
            errorMessage: const drift.Value('offline'),
          ),
        );
    final job = await container
        .read(syncJobQueueProvider)
        .triggerManualJob(repositoryId: 'repo-1');
    expect(job.id, 'waiting');
    expect(job.status, SyncJobStatus.done);
    expect(job.errorMessage, isNull);
    expect(backups.requests, hasLength(1));
    expect(await statuses(), ['done']);
  });

  test('a backup the scheduler runs is not started again', () async {
    await database
        .into(database.syncJobs)
        .insert(
          SyncJobsCompanion.insert(
            id: 'scheduled',
            repositoryId: 'repo-1',
            syncMode: const drift.Value('backup'),
            status: const drift.Value('active'),
            createdAt: 1,
          ),
        );
    final ffi = FakeSchedulerFfi()
      ..on(
        'SyncterSchedulerState',
        (_) => schedulerOk({
          'running': true,
          'active': {
            'kind': 'backup',
            'jobId': 'scheduled',
            'repositoryId': 'repo-1',
            'startedAt': 1,
          },
        }),
      );
    final local = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        repositoryConfigServiceProvider.overrideWithValue(_OneRepository()),
        backupQueueControllerProvider.overrideWith(() => backups),
        schedulerTransportProvider.overrideWithValue(SchedulerTransport(ffi)),
      ],
    );
    addTearDown(local.dispose);
    final job = await local
        .read(syncJobQueueProvider)
        .triggerManualJob(repositoryId: 'repo-1');
    expect(job.id, 'scheduled');
    expect(job.status.manualRunMessage, 'This backup is already running.');
    expect(backups.requests, isEmpty);
  });

  test('the outcome of a backup is written again after a failed write', () async {
    final previous = retryWriteDelay;
    retryWriteDelay = Duration.zero;
    addTearDown(() => retryWriteDelay = previous);
    final failing = AppDatabase.test(
      NativeDatabase.memory().interceptWith(_FailFirstOutcomes(2)),
    );
    final local = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(failing),
        repositoryConfigServiceProvider.overrideWithValue(_OneRepository()),
        backupQueueControllerProvider.overrideWith(() => backups),
      ],
    );
    addTearDown(() async {
      local.dispose();
      await failing.close();
    });
    await local
        .read(syncPolicyServiceProvider)
        .savePolicy('repo-1', const SyncPolicy(syncSources: ['/docs']));
    final job = await local
        .read(syncJobQueueProvider)
        .triggerManualJob(repositoryId: 'repo-1');
    expect(job.status, SyncJobStatus.done);
  });

  test('jobs orphaned as active by a previous run are re-queued', () async {
    await database
        .into(database.syncJobs)
        .insert(
          SyncJobsCompanion.insert(
            id: 'orphan',
            repositoryId: 'repo-1',
            syncMode: const drift.Value('backup'),
            status: const drift.Value('active'),
            createdAt: DateTime.now().millisecondsSinceEpoch,
          ),
        );

    container.read(syncJobQueueProvider).startPeriodicEvaluation();
    await _until(() => backups.requests.length == 1);
    expect(
      backups.requests,
      hasLength(1),
      reason:
          'the orphaned job should '
          'run again',
    );
    await untilDone();
    expect(await statuses(), ['done']);
  });

  test('retry delays grow exponentially and are capped', () {
    expect(syncJobRetryDelay(0), Duration.zero);
    expect(syncJobRetryDelay(1), const Duration(minutes: 1));
    expect(syncJobRetryDelay(2), const Duration(minutes: 2));
    expect(syncJobRetryDelay(3), const Duration(minutes: 4));
    expect(syncJobRetryDelay(10), const Duration(minutes: 30));
  });

  test('skipped files are stored with the scheduled job', () async {
    backups
      ..skippedCount = 2
      ..skipped = const [
        BackupPathIssue(path: '/data/locked', reason: 'permission'),
        BackupPathIssue(path: '/data/open.db', reason: 'in_use'),
      ]
      ..emptySources = const ['/data/empty']
      ..ignoreProblems = const [
        IgnoreProblem(file: '/data/.gitignore', kind: IgnoreProblemKind.unreadable),
      ]
      ..ignoreProblemsCount = 340;
    final queue = container.read(syncJobQueueProvider);
    await queue.triggerManualJob(repositoryId: 'repo-1');
    final row = (await database.select(database.syncJobs).get()).single;
    expect(row.status, 'done');
    expect(row.snapshotId, 'snap-1');
    expect(row.skippedJson, contains('"skipped_count":2'));
    expect(row.skippedJson, contains('/data/locked'));
    expect(row.skippedJson, contains('"ignore_problems_count":340'));

    final history = await queue.getJobHistory(limit: 1);
    expect(history.single.status, SyncJobStatus.done);
    expect(history.single.skippedCount, 2);
    expect(history.single.hasSkippedFiles, isTrue);
    expect(history.single.skipped.map((entry) => entry.path), [
      '/data/locked',
      '/data/open.db',
    ]);
    expect(history.single.skipped.last.reason, 'in_use');
    expect(history.single.emptySources, ['/data/empty']);
  });

  test('unreadable and empty sources are not retried in a loop', () async {
    for (final code in ['SOURCE_UNREADABLE', 'SOURCE_EMPTY']) {
      backups.requests.clear();
      await database.delete(database.syncJobs).go();
      await container
          .read(syncPolicyServiceProvider)
          .savePolicy(
            'repo-1',
            const SyncPolicy(
              trigger: SyncTrigger.scheduled,
              cronExpression: '@hourly',
              syncSources: ['/Users/me/Documents'],
            ),
          );
      backups.onRun = (_) async =>
          throw FfiException('backup stopped: $code', code: code);
      final queue = container.read(syncJobQueueProvider);
      await queue.evaluateAllPolicies();
      await untilDone();
      final job = (await database.select(database.syncJobs).get()).single;
      expect(job.status, 'dead', reason: code);
      expect(job.retryCount, 1, reason: code);
      expect(backups.requests, hasLength(1), reason: code);
    }
  });

  test('a failed job waits for its backoff before retrying', () async {
    backups.onRun = (_) async => throw const FfiException(
      'dial tcp: lookup s3: no such host',
      code: 'BACKUP_ERROR',
      retryable: true,
    );
    final queue = container.read(syncJobQueueProvider);
    await expectLater(
      queue.triggerManualJob(repositoryId: 'repo-1'),
      throwsA(isA<FfiException>()),
      reason: 'the caller learns that its backup failed',
    );
    expect(
      backups.requests,
      hasLength(1),
      reason:
          'no immediate retry after '
          'a failure',
    );

    final job = (await database.select(database.syncJobs).get()).single;
    expect(job.status, 'queued');
    expect(job.retryCount, 1);

    await queue.evaluateAllPolicies();
    expect(backups.requests, hasLength(1), reason: 'backoff has not elapsed');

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
    expect(
      backups.requests,
      hasLength(2),
      reason: 'retried once the backoff elapsed',
    );
  });

  test('schedule intervals follow the cron macros the app writes', () {
    expect(scheduleInterval('@hourly'), const Duration(hours: 1));
    expect(scheduleInterval('@daily'), const Duration(days: 1));
    expect(scheduleInterval('@weekly'), const Duration(days: 7));
    expect(scheduleInterval(null), const Duration(days: 1));
    expect(scheduleInterval('0 3 * * *'), const Duration(days: 1));
  });

  test('a daily backup schedule backs up its folders once a day', () async {
    final backups = _RecordingBackupQueue();
    final scheduled = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        repositoryConfigServiceProvider.overrideWithValue(_OneRepository()),
        backupQueueControllerProvider.overrideWith(() => backups),
        maintenanceRunnerProvider.overrideWith(
          (ref) => _QuietMaintenance(database, conditions),
        ),
        deviceConditionsProvider.overrideWithValue(conditions),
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
    expect(backups.requests.single.backupId, 'repo-1');
    expect(await statuses(), ['done']);

    // The next tick inside the same day does not back up again.
    await queue.evaluateAllPolicies();
    expect(backups.requests, hasLength(1));
  });

  test('an app-open policy backs up once per launch', () async {
    final backups = _RecordingBackupQueue();
    final appOpen = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        repositoryConfigServiceProvider.overrideWithValue(_OneRepository()),
        backupQueueControllerProvider.overrideWith(() => backups),
        maintenanceRunnerProvider.overrideWith(
          (ref) => _QuietMaintenance(database, conditions),
        ),
        deviceConditionsProvider.overrideWithValue(conditions),
      ],
    );
    addTearDown(appOpen.dispose);
    await appOpen
        .read(syncPolicyServiceProvider)
        .savePolicy(
          'repo-1',
          const SyncPolicy(
            trigger: SyncTrigger.onAppOpen,
            syncSources: ['/Users/me/Documents'],
          ),
        );
    final queue = appOpen.read(syncJobQueueProvider);

    await queue.evaluateAllPolicies();
    expect(backups.requests, hasLength(1));

    // The same launch must not back up a second time.
    await queue.evaluateAllPolicies();
    expect(backups.requests, hasLength(1));
    expect(await statuses(), ['done']);
  });

  test('a file-change policy backs up once after its folder changes', () async {
    final backups = _RecordingBackupQueue();
    final watchers = <_FakeWatcher>[];
    final onChange = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        repositoryConfigServiceProvider.overrideWithValue(_OneRepository()),
        backupQueueControllerProvider.overrideWith(() => backups),
        maintenanceRunnerProvider.overrideWith(
          (ref) => _QuietMaintenance(database, conditions),
        ),
        deviceConditionsProvider.overrideWithValue(conditions),
        backupFileWatchersEnabledProvider.overrideWithValue(true),
        backupFolderWatcherFactoryProvider.overrideWithValue(() {
          final watcher = _FakeWatcher();
          watchers.add(watcher);
          return watcher;
        }),
      ],
    );
    addTearDown(onChange.dispose);
    await onChange
        .read(syncPolicyServiceProvider)
        .savePolicy(
          'repo-1',
          const SyncPolicy(
            trigger: SyncTrigger.onFileChange,
            syncSources: ['/Users/me/Documents'],
          ),
        );
    final queue = onChange.read(syncJobQueueProvider);

    // Watching starts, but nothing changed yet.
    await queue.evaluateAllPolicies();
    expect(watchers, hasLength(1));
    expect(backups.requests, isEmpty);

    watchers.single.onChange!();
    await _until(() => backups.requests.isNotEmpty);
    await untilDone();
    expect(backups.requests, hasLength(1));
    final jobs = await database.select(database.syncJobs).get();
    expect(jobs.single.triggerType, 'onFileChange');

    // No new change: the next evaluation leaves it alone.
    await queue.evaluateAllPolicies();
    expect(backups.requests, hasLength(1));
    expect(watchers, hasLength(1));
  });

  test('native file-change policies start no Dart watcher', () async {
    final backups = _RecordingBackupQueue();
    final watchers = <_FakeWatcher>[];
    final native = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        repositoryConfigServiceProvider.overrideWithValue(_OneRepository()),
        backupQueueControllerProvider.overrideWith(() => backups),
        maintenanceRunnerProvider.overrideWith(
          (ref) => _QuietMaintenance(database, conditions),
        ),
        deviceConditionsProvider.overrideWithValue(conditions),
        backupFolderWatcherFactoryProvider.overrideWithValue(() {
          final watcher = _FakeWatcher();
          watchers.add(watcher);
          return watcher;
        }),
      ],
    );
    addTearDown(native.dispose);
    await native
        .read(syncPolicyServiceProvider)
        .savePolicy(
          'repo-1',
          const SyncPolicy(
            trigger: SyncTrigger.onFileChange,
            syncSources: ['/Users/me/Documents'],
          ),
        );
    await native.read(syncJobQueueProvider).evaluateAllPolicies();
    expect(watchers, isEmpty);
    expect(backups.requests, isEmpty);
  });

  test('a scheduled backup waits while device conditions block it', () async {
    final blocked = _AllowConditions();
    final waiting = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        repositoryConfigServiceProvider.overrideWithValue(_OneRepository()),
        backupQueueControllerProvider.overrideWith(() => backups),
        maintenanceRunnerProvider.overrideWith(
          (ref) => _QuietMaintenance(database, blocked),
        ),
        deviceConditionsProvider.overrideWithValue(blocked),
      ],
    );
    addTearDown(waiting.dispose);
    await waiting
        .read(syncPolicyServiceProvider)
        .savePolicy(
          'repo-1',
          const SyncPolicy(
            trigger: SyncTrigger.scheduled,
            cronExpression: '@hourly',
            syncSources: ['/Users/me/Documents'],
          ),
        );
    final queue = waiting.read(syncJobQueueProvider);

    blocked.reason = 'battery below 20%';
    await queue.evaluateAllPolicies();
    expect(await statuses(), isEmpty, reason: 'a blocked run enqueues nothing');
    expect(backups.requests, isEmpty);

    blocked.reason = null;
    await queue.evaluateAllPolicies();
    expect(await statuses(), ['done']);
    expect(backups.requests, hasLength(1));
  });

  test('a removed location\'s schedule queues no backups', () async {
    final backups = _RecordingBackupQueue();
    final scheduled = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        repositoryConfigServiceProvider.overrideWithValue(_OneRepository()),
        backupQueueControllerProvider.overrideWith(() => backups),
        maintenanceRunnerProvider.overrideWith(
          (ref) => _QuietMaintenance(database, conditions),
        ),
        deviceConditionsProvider.overrideWithValue(conditions),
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

  test('the web app never starts the schedule of a local folder', () async {
    for (final (variant, expected) in [
      (AppVariant.webEmbedded, const <String>[]),
      (AppVariant.webStandalone, const <String>[]),
      (AppVariant.native, const ['done']),
    ]) {
      final backups = _RecordingBackupQueue();
      final scheduled = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          appRuntimeProfileProvider.overrideWithValue(
            AppRuntime.profileForVariant(variant),
          ),
          repositoryConfigServiceProvider.overrideWithValue(_OneRepository()),
          backupQueueControllerProvider.overrideWith(() => backups),
          maintenanceRunnerProvider.overrideWith(
            (ref) => _QuietMaintenance(database, conditions),
          ),
          deviceConditionsProvider.overrideWithValue(conditions),
        ],
      );
      addTearDown(scheduled.dispose);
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

      await scheduled.read(syncJobQueueProvider).evaluateAllPolicies();
      expect(await statuses(), expected, reason: '$variant');
      expect(backups.requests, hasLength(expected.length), reason: '$variant');
    }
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
    expect(backups.requests, isEmpty);
  });

  test('a leftover one-way job dies with a folder-sync hint', () async {
    await database
        .into(database.syncJobs)
        .insert(
          SyncJobsCompanion.insert(
            id: 'legacy',
            repositoryId: 'repo-1',
            syncMode: const drift.Value('oneWay'),
            status: const drift.Value('queued'),
            createdAt: DateTime.now().millisecondsSinceEpoch,
          ),
        );

    await container.read(syncJobQueueProvider).evaluateAllPolicies();
    final row = (await database.select(database.syncJobs).get()).single;
    expect(row.status, 'dead');
    expect(row.errorMessage, contains('folder sync'));
    expect(backups.requests, isEmpty, reason: 'nothing may sync a repository');
  });

  group('scheduled backups', () {
    late _RecordingBackupQueue backups;
    late ProviderContainer scheduled;

    setUp(() async {
      backups = _RecordingBackupQueue();
      scheduled = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          repositoryConfigServiceProvider.overrideWithValue(_OneRepository()),
          backupQueueControllerProvider.overrideWith(() => backups),
          maintenanceRunnerProvider.overrideWith(
            (ref) => _QuietMaintenance(database, conditions),
          ),
          deviceConditionsProvider.overrideWithValue(conditions),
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

    test('`syncter jobs pause` pauses a running backup', () async {
      final previous = syncJobPauseCheckInterval;
      syncJobPauseCheckInterval = const Duration(milliseconds: 5);
      addTearDown(() => syncJobPauseCheckInterval = previous);
      backups.onRun = (cancelWhen) async {
        // Another process pauses the running job.
        await (database.update(database.syncJobs))
            .write(const SyncJobsCompanion(status: drift.Value('paused')));
        await cancelWhen;
        throw const BackupPausedException();
      };
      await scheduled.read(syncJobQueueProvider).evaluateAllPolicies();
      final job = await onlyJob();
      expect(job.status, 'paused');
      expect(job.retryCount, 0);
    });

    test('`syncter jobs cancel` drops a running backup for good', () async {
      final previous = syncJobPauseCheckInterval;
      syncJobPauseCheckInterval = const Duration(milliseconds: 5);
      addTearDown(() => syncJobPauseCheckInterval = previous);
      backups.onRun = (cancelWhen) async {
        await (database.update(database.syncJobs))
            .write(const SyncJobsCompanion(status: drift.Value('cancelled')));
        await cancelWhen;
        throw const BackupCancelledException();
      };
      await scheduled.read(syncJobQueueProvider).evaluateAllPolicies();
      final job = await onlyJob();
      expect(job.status, 'cancelled');
      expect(job.retryCount, 0);

      // A new app launch does not resume a cancelled job.
      final next = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          repositoryConfigServiceProvider.overrideWithValue(_OneRepository()),
          backupQueueControllerProvider.overrideWith(() => backups),
          maintenanceRunnerProvider.overrideWith(
            (ref) => _QuietMaintenance(database, conditions),
          ),
          deviceConditionsProvider.overrideWithValue(conditions),
        ],
      );
      addTearDown(next.dispose);
      await next.read(syncJobQueueProvider).evaluateAllPolicies();
      expect((await onlyJob()).status, 'cancelled');
    });

    test('done after pause becomes done', () async {
      backups.onRun = (_) async {
        await (database.update(database.syncJobs))
            .write(const SyncJobsCompanion(status: drift.Value('paused')));
      };
      await scheduled.read(syncJobQueueProvider).evaluateAllPolicies();
      final job = await onlyJob();
      expect(job.status, 'done');
    });

    test('done after cancel leaves the cancelled job alone', () async {
      backups.onRun = (_) async {
        await (database.update(database.syncJobs))
            .write(const SyncJobsCompanion(status: drift.Value('cancelled')));
      };
      await scheduled.read(syncJobQueueProvider).evaluateAllPolicies();
      final job = await onlyJob();
      expect(job.status, 'cancelled');
      expect(job.retryCount, 0);
    });

    test('a late failure does not overwrite a pause that lands while it is '
        'being written', () async {
      final interceptor = _PauseBeforeFailureUpdate();
      final intercepted = AppDatabase.test(
        NativeDatabase.memory().interceptWith(interceptor),
      );
      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(intercepted),
          repositoryConfigServiceProvider.overrideWithValue(_OneRepository()),
          backupQueueControllerProvider.overrideWith(() => backups),
          maintenanceRunnerProvider.overrideWith(
            (ref) => _QuietMaintenance(intercepted, conditions),
          ),
          deviceConditionsProvider.overrideWithValue(conditions),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await intercepted.close();
      });
      await container
          .read(syncPolicyServiceProvider)
          .savePolicy(
            'repo-1',
            const SyncPolicy(
              trigger: SyncTrigger.manual,
              syncSources: ['/Users/me/Documents'],
            ),
          );
      backups.onRun = (_) async => throw const FfiException(
        'dial tcp: lookup s3: no such host',
        code: 'BACKUP_ERROR',
        retryable: true,
      );
      await expectLater(
        container
            .read(syncJobQueueProvider)
            .triggerManualJob(repositoryId: 'repo-1'),
        throwsA(isA<FfiException>()),
      );
      final job = (await intercepted.select(intercepted.syncJobs).get()).single;
      expect(interceptor.triggered, isTrue);
      expect(job.status, 'paused');
      expect(job.retryCount, 0);
    });

    test('a paused scheduled job resumes on the next app launch', () async {
      await database
          .into(database.syncJobs)
          .insert(
            SyncJobsCompanion.insert(
              id: 'paused-job',
              repositoryId: 'repo-1',
              syncMode: const drift.Value('backup'),
              status: const drift.Value('paused'),
              createdAt: DateTime.now().millisecondsSinceEpoch,
            ),
          );
      await scheduled.read(syncJobQueueProvider).evaluateAllPolicies();
      final job = await onlyJob();
      expect(job.status, 'done');
      expect(backups.requests, hasLength(1));
    });
  });
}
