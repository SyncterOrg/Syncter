import 'dart:async';

import 'package:drift/drift.dart' as drift;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/app_database.dart' as db;
import '../../../core/ffi/bridge_platform.dart';
import '../../../core/ffi/repository.dart';
import '../../../core/ffi/scheduler_transport.dart';
import '../../../core/notifications/local_notification_service.dart';
import '../../../core/platform/app_runtime.dart';
import '../../../core/platform/repository_capabilities.dart';
import '../../../core/platform_detection.dart';
import '../../../core/utils/retry_write.dart';
import '../../backup/application/backup_queue_controller.dart';
import '../../backup/domain/backup_plan.dart';
import '../../dashboard/data/repository_config_service.dart';
import '../../dashboard/domain/repository_config.dart';
import '../../folder_sync/application/folder_sync_stop_watcher.dart';
import '../../folder_sync/application/folder_sync_watcher.dart';
import '../../folder_sync/data/sync_pair_service.dart';
import '../data/device_conditions.dart';
import '../data/sync_policy_service.dart';
import '../domain/sync_types.dart';
import 'backup_file_trigger.dart';
import 'maintenance_runner.dart';

/// Delay before retry attempt [retryCount] of a failed sync job: 1, 2, 4 …
/// minutes, capped at 30. Retrying immediately would hammer a provider or
/// network that just failed.
Duration syncJobRetryDelay(int retryCount) {
  if (retryCount <= 0) return Duration.zero;
  final minutes = 1 << (retryCount - 1).clamp(0, 5);
  return Duration(minutes: minutes > 30 ? 30 : minutes);
}

/// How often a scheduled policy runs. Only the cron macros the app writes are
/// understood; any other expression runs daily.
Duration scheduleInterval(String? cronExpression) =>
    switch (BackupFrequency.ofCron(cronExpression)) {
      BackupFrequency.hourly => const Duration(hours: 1),
      BackupFrequency.weekly => const Duration(days: 7),
      _ => const Duration(days: 1),
    };

/// Attempts before a failed job is given up ('dead'); mirrors
/// go/internal/store/jobs.go. A temporary failure (network, busy or
/// unplugged repository) keeps retrying for about four hours.
const syncJobAttempts = 3;
const syncJobTransientAttempts = 12;

/// How often a running scheduled backup checks whether `syncter jobs pause`
/// or `syncter jobs cancel` stopped it: one primary-key lookup.
@visibleForTesting
Duration syncJobPauseCheckInterval = const Duration(seconds: 3);

/// Runs one backup of [policy]'s folders into [repository] and completes when
/// it ends, throwing its error. Completing [cancelled] stops it.
typedef ScheduledBackupRunner = Future<BackupQueueJob> Function(
  RepositoryConfig repository,
  SyncPolicy policy,
  Future<void> cancelled,
);

final syncJobQueueProvider = Provider<_SyncJobQueue>((ref) {
  final queue = _SyncJobQueue(
    database: ref.watch(db.appDatabaseProvider),
    syncPolicyService: ref.watch(syncPolicyServiceProvider),
    repositoryConfigService: ref.watch(repositoryConfigServiceProvider),
    maintenance: ref.watch(maintenanceRunnerProvider),
    runtime: ref.watch(appRuntimeProfileProvider),
    conditions: ref.watch(deviceConditionsProvider),
    folderWatcherFactory: ref.watch(backupFolderWatcherFactoryProvider),
    watchFiles: ref.watch(backupFileWatchersEnabledProvider),
    // Scheduled backups go through the same queue as "Back up now", so they
    // show progress and notifications.
    runBackup: (repository, policy, cancelled) {
      return ref
          .read(backupQueueControllerProvider.notifier)
          .runAndWait(
            BackupRequest(
              sources: policy.syncSources,
              backupId: repository.id,
              skipIfUnchanged: true,
            ),
            repository: repository,
            cancelWhen: cancelled,
          );
    },
    waitForBackup: (jobId, cancelled) => ref
        .read(backupQueueControllerProvider.notifier)
        .waitFor(jobId, cancelWhen: cancelled),
    backups: () => ref.read(backupQueueControllerProvider).jobs,
    schedulerRuns: (repositoryId) async {
      if (kIsWeb) return false;
      try {
        final active =
            (await ref.read(schedulerTransportProvider).readState()).active;
        return active != null &&
            active.isBackup &&
            active.repositoryId == repositoryId;
      } on Object {
        // No scheduler in this process: nothing runs there.
        return false;
      }
    },
  );
  ref.onDispose(queue.dispose);
  // A running manual backup that ends or pauses releases a cleanup that waited
  // for it (queued and paused backups hold nothing). On a computer the Go
  // scheduler owns the schedules and cleanups.
  ref.listen(
    backupQueueControllerProvider.select(
      (state) => state.jobs.any((job) => job.isActive),
    ),
    (wasBusy, busy) {
      if (wasBusy == true && !busy && !isDesktopPlatform()) {
        unawaited(queue.evaluateAllPolicies());
      }
    },
  );
  ref.listen(
    backupQueueControllerProvider.select((state) => state.jobs),
    (_, jobs) => queue.followPausedBackups(jobs),
  );
  // A manual backup that starts holds the shared slot: cleanups of other
  // storages show as waiting at once.
  ref.listen(
    backupQueueControllerProvider.select(
      (state) => state.jobs.any((job) => job.isActive),
    ),
    (wasActive, active) {
      if (active == true && wasActive != true) {
        unawaited(
          ref
              .read(maintenanceRunnerProvider)
              .evaluateMaintenance(listOnly: true),
        );
      }
    },
  );
  // The queue is created once the app shows its first screen,
  // which is also when the "Sync stopped" notification watcher must run.
  ref.onDispose(
    startFolderSyncStopWatcher(
      database: ref.read(db.appDatabaseProvider),
      pairs: ref.read(syncPairServiceProvider),
      notifications: ref.read(localNotificationServiceProvider),
    ),
  );
  return queue;
});

class _SyncJobQueue {
  final db.AppDatabase _database;
  final SyncPolicyService _syncPolicyService;
  final RepositoryConfigService _repositoryConfigService;
  final MaintenanceRunner? _maintenance;
  final ScheduledBackupRunner? _runBackup;
  final Future<BackupQueueJob> Function(String jobId, Future<void> cancelled)?
  _waitForBackup;
  final List<BackupQueueJob> Function()? _backups;
  final Future<bool> Function(String repositoryId)? _schedulerRuns;
  final DeviceConditions _conditions;

  /// Rows older than this were left by an earlier launch.
  final DateTime _launchedAt = DateTime.now();

  /// "Back up now" runs in progress, by backup. A second tap joins the first.
  final Map<String, Future<SyncJob>> _manualRuns = {};

  /// Ids of the rows this process is running.
  final Set<String> _runningRows = {};

  /// Rows of backups paused in the app, by backup queue job. Resume carries
  /// the row on and Cancel closes it.
  final Map<String, SyncJob> _pausedRows = {};

  Timer? _evaluationTimer;
  bool _disposed = false;
  bool _evaluating = false;
  // An evaluation requested while one runs (a manual backup ended, a watched
  // folder changed) runs again once it ends, instead of being dropped.
  bool _evaluateAgain = false;
  bool _recovered = false;
  int _activeJobs = 0;

  /// Why an automatic enqueue was last blocked per repository, so a
  /// condition that does not change is logged once instead of every tick.
  final Map<String, String> _blockedReasons = {};

  /// Repositories whose "App open" backup already ran this launch: the queue
  /// is created once per app run, so the set covers the whole session.
  final Set<String> _appOpenDone = {};

  /// Repositories whose watched folders changed since their last enqueue.
  final Set<String> _changedRepositories = {};
  final FolderSyncWatcher Function()? _folderWatcherFactory;
  final bool _watchFiles;
  final AppRuntimeProfile _runtime;

  /// Watches the folders of "File change" policies while this process holds
  /// the schedules; the Go scheduler watches them on native platforms.
  late final BackupFileTrigger _fileTrigger = BackupFileTrigger(
    onChange: _onFilesChanged,
    createWatcher: _folderWatcherFactory,
    watchFiles: _watchFiles,
  );

  static const _maxConcurrentJobs = 2;

  _SyncJobQueue({
    required db.AppDatabase database,
    required SyncPolicyService syncPolicyService,
    required RepositoryConfigService repositoryConfigService,
    MaintenanceRunner? maintenance,
    ScheduledBackupRunner? runBackup,
    Future<BackupQueueJob> Function(String jobId, Future<void> cancelled)?
    waitForBackup,
    List<BackupQueueJob> Function()? backups,
    Future<bool> Function(String repositoryId)? schedulerRuns,
    DeviceConditions? conditions,
    FolderSyncWatcher Function()? folderWatcherFactory,
    Future<bool> Function()? schedulerLease,
    bool? watchFiles,
    required AppRuntimeProfile runtime,
  }) : _database = database,
       _syncPolicyService = syncPolicyService,
       _repositoryConfigService = repositoryConfigService,
       _maintenance = maintenance,
       _runBackup = runBackup,
       _waitForBackup = waitForBackup,
       _backups = backups,
       _schedulerRuns = schedulerRuns,
       _conditions = conditions ?? DeviceConditions(),
       _folderWatcherFactory = folderWatcherFactory,
       _lease = schedulerLease ?? FFIBridge.holdSchedulerLock,
       _watchFiles = watchFiles ?? kIsWeb,
       _runtime = runtime;

  final Future<bool> Function() _lease;

  void startPeriodicEvaluation() {
    _evaluationTimer?.cancel();
    _evaluationTimer = Timer.periodic(
      const Duration(seconds: 60),
      (_) => unawaited(evaluateAllPolicies()),
    );
    unawaited(evaluateAllPolicies());
  }

  /// Jobs are claimed ('active') only by this process, so an 'active' job from
  /// before this launch was orphaned by a run that crashed or was killed.
  /// Re-queue it; otherwise it would block its repository forever.
  Future<void> _recoverOrphanedJobs() async {
    try {
      await (_database.update(_database.syncJobs)..where(
            (t) => t.status.equals('active') & _beforeLaunch(t.startedAt),
          ))
          .write(const db.SyncJobsCompanion(status: drift.Value('queued')));
    } catch (e, st) {
      debugPrint('[SyncJobQueue] orphaned job recovery failed: $e\n$st');
    }
  }

  drift.Expression<bool> _beforeLaunch(drift.Expression<int> time) =>
      time.isNull() |
      time.isSmallerThanValue(_launchedAt.millisecondsSinceEpoch);

  /// Paused jobs resume automatically on the next app launch, so one paused
  /// since this launch stays paused.
  Future<void> _resumePausedJobs() async {
    try {
      await (_database.update(_database.syncJobs)..where(
            (t) => t.status.equals('paused') & _beforeLaunch(t.finishedAt),
          ))
          .write(
        const db.SyncJobsCompanion(
          status: drift.Value('queued'),
          retryCount: drift.Value(0),
          errorMessage: drift.Value(null),
          finishedAt: drift.Value(null),
        ),
      );
    } catch (e, st) {
      debugPrint('[SyncJobQueue] paused job resume failed: $e\n$st');
    }
  }

  void stopPeriodicEvaluation() {
    _evaluationTimer?.cancel();
    _evaluationTimer = null;
  }

  void dispose() {
    _disposed = true;
    stopPeriodicEvaluation();
    unawaited(_fileTrigger.stop());
  }

  void _onFilesChanged(String repositoryId) {
    _changedRepositories.add(repositoryId);
    // Runs now, or on the next tick when an evaluation is in progress.
    unawaited(evaluateAllPolicies());
  }

  Future<void> evaluateAllPolicies() async {
    // Evaluation awaits job execution, which can outlast the 60 s timer;
    // overlapping evaluations would race on enqueue and job selection.
    if (_disposed) return;
    if (_evaluating) {
      _evaluateAgain = true;
      return;
    }
    _evaluating = true;
    try {
      if (!await _lease()) {
        // The daemon holds the schedules and watches the folders itself.
        await _fileTrigger.reconcile(const []);
        return;
      }
      // The daemon may own 'active' jobs until the app holds the scheduler
      // lock, so orphan recovery waits for the first successful lease. It
      // never runs while this process is executing a job: recovery would
      // re-queue that job and start it a second time.
      if (!_recovered && _activeJobs == 0) {
        _recovered = true;
        await _recoverOrphanedJobs();
        await _resumePausedJobs();
      }
      final repos = await _syncPolicyService.getRepositoriesWithAutomaticSync();
      // Lists locations even while the vault is locked. A browser cannot open a
      // backup in a local folder, so its schedule would only fail here.
      final locations = {
        for (final repo in await _repositoryConfigService.getRepositories())
          if (RepositoryCapabilities.describeForProfile(
            repo,
            _runtime,
          ).isAvailable)
            repo.id,
      };
      await _fileTrigger.reconcile([
        for (final entry in repos)
          if (locations.contains(entry.$1)) entry,
      ]);
      for (final entry in repos) {
        if (_activeJobs >= _maxConcurrentJobs) break;
        final policy = entry.$2;
        // "File change" runs only after a watched folder changed.
        final isFileChange =
            policy.trigger == SyncTrigger.onFileChange &&
            _changedRepositories.contains(entry.$1);
        if (policy.trigger != SyncTrigger.scheduled &&
            policy.trigger != SyncTrigger.onAppOpen &&
            !isFileChange) {
          continue;
        }
        // "App open" backs up once per launch, not on every evaluation.
        final isAppOpen = policy.trigger == SyncTrigger.onAppOpen;
        if (isAppOpen && _appOpenDone.contains(entry.$1)) continue;
        // Only backups run for a backup location; folder sync pairs cover
        // one-way and two-way sync.
        if (policy.mode != SyncMode.backup || policy.syncSources.isEmpty) {
          continue;
        }
        // A removed location's schedule would queue a failing job every
        // interval, forever.
        if (!locations.contains(entry.$1)) continue;
        if (await _isJobActiveForRepository(entry.$1)) continue;
        final lastJob = await _getLastJob(entry.$1);
        // A job still queued (waiting out a retry backoff) or paused already
        // covers this schedule; another would only run the same backup twice.
        if (lastJob?.status == SyncJobStatus.queued ||
            lastJob?.status == SyncJobStatus.paused) {
          if (isFileChange) _changedRepositories.remove(entry.$1);
          continue;
        }
        if (policy.trigger == SyncTrigger.scheduled) {
          if (lastJob != null &&
              DateTime.now().difference(lastJob.createdAt) <
                  scheduleInterval(policy.cronExpression)) {
            continue;
          }
        }
        // Reading power and connectivity costs a platform call, so it comes
        // after the cheap checks, and only for automatic enqueues: manual
        // "Back up now" is never gated.
        final blocked = await _conditions.blockedReason(
          batteryAware: policy.batteryAware,
          chargingOnly: policy.chargingOnly,
          network: policy.network,
        );
        if (blocked != null) {
          if (_blockedReasons[entry.$1] != blocked) {
            _blockedReasons[entry.$1] = blocked;
            debugPrint('[SyncJobQueue] skipping ${entry.$1}: $blocked');
          }
          continue;
        }
        _blockedReasons.remove(entry.$1);
        await enqueueJob(
          repositoryId: entry.$1,
          mode: policy.mode,
          triggerType: policy.trigger.name,
        );
        if (isAppOpen) _appOpenDone.add(entry.$1);
        if (isFileChange) _changedRepositories.remove(entry.$1);
      }
      // The runner waits per storage for running backups and syncs, so it runs
      // on every tick. It runs before the next job, so a cleanup of a free
      // storage does not wait for another storage's long job, and again after
      // a job, so a cleanup that waited for it starts now.
      await _maintenance?.evaluateMaintenance();
      if (await _processNextJob()) {
        await _maintenance?.evaluateMaintenance();
      }
    } catch (e, st) {
      debugPrint('[SyncJobQueue] evaluateAllPolicies error: $e\n$st');
    } finally {
      _evaluating = false;
      if (_evaluateAgain && !_disposed) {
        _evaluateAgain = false;
        unawaited(evaluateAllPolicies());
      }
    }
  }

  Future<String> enqueueJob({
    required String repositoryId,
    required SyncMode mode,
    required String triggerType,
    String? pairId,
  }) async {
    final id = const Uuid().v4();
    await _database
        .into(_database.syncJobs)
        .insert(
          db.SyncJobsCompanion.insert(
            id: id,
            repositoryId: repositoryId,
            syncMode: drift.Value(mode.name),
            triggerType: drift.Value(triggerType),
            status: const drift.Value('queued'),
            createdAt: DateTime.now().millisecondsSinceEpoch,
            skippedJson: drift.Value(
              pairId == null
                  ? null
                  : encodeSyncJobSkippedJson(
                      count: 0,
                      skipped: const [],
                      emptySources: const [],
                      pairId: pairId,
                    ),
            ),
          ),
        );
    return id;
  }

  /// Runs the next queued job, if any. Returns true when a job ran.
  Future<bool> _processNextJob() async {
    if (_disposed || _activeJobs >= _maxConcurrentJobs) return false;
    final job = await _getNextQueuedJob();
    if (job == null) return false;
    // Claim the job atomically before running it. Previously a running job
    // stayed 'queued', so the next timer tick or a manual trigger picked the
    // same job again and ran a second, concurrent sync of the same pair.
    if (!await _claimJob(job.id)) return false;
    // While this job runs, cleanups of other storages show as waiting.
    unawaited(_maintenance?.evaluateMaintenance(listOnly: true));
    await _executeJob(job);
    await _processNextJob();
    return true;
  }

  /// Moves a job from 'queued' to 'active'. Returns false if another caller
  /// claimed it first.
  Future<bool> _claimJob(String id) async {
    final claimed =
        await (_database.update(
          _database.syncJobs,
        )..where((t) => t.id.equals(id) & t.status.equals('queued'))).write(
          db.SyncJobsCompanion(
            status: const drift.Value('active'),
            startedAt: drift.Value(DateTime.now().millisecondsSinceEpoch),
          ),
        );
    return claimed == 1;
  }

  /// Runs the backup of [job], a row this process claimed. [resumed] is the
  /// queue job to wait for when the backup was paused and goes on. Returns the
  /// error of a failed run; the row holds the outcome either way.
  Future<Object?> _executeJob(SyncJob job, {String? resumed}) async {
    _activeJobs++;
    _runningRows.add(job.id);
    final cancelled = Completer<void>();
    final pauseWatch = Timer.periodic(syncJobPauseCheckInterval, (_) async {
      if (cancelled.isCompleted) return;
      try {
        final status = await _rawStatus(job.id);
        if ((status == 'paused' || status == 'cancelled') &&
            !cancelled.isCompleted) {
          cancelled.complete();
        }
      } on Object catch (error) {
        debugPrint('[SyncJobQueue] pause check failed: ${error.runtimeType}');
      }
    });
    try {
      final repositories = await _repositoryConfigService.getRepositories();
      final repo = repositories
          .where((r) => r.id == job.repositoryId)
          .firstOrNull;
      final policy = await _syncPolicyService.getPolicy(job.repositoryId);

      final BackupQueueJob backupJob;
      switch (job.syncMode) {
        case SyncMode.backup:
          final runBackup = _runBackup;
          final waitForBackup = _waitForBackup;
          if (repo == null || runBackup == null) {
            throw const _LocationGone();
          }
          if (resumed != null && waitForBackup != null) {
            backupJob = await waitForBackup(resumed, cancelled.future);
            break;
          }
          if (policy.syncSources.isEmpty) {
            throw StateError('Choose folders to back up first.');
          }
          backupJob = await runBackup(repo, policy, cancelled.future);
        case SyncMode.oneWay:
        case SyncMode.twoWay:
          throw const _ModeRetired();
      }
      await _writeOutcome(() => _markJobDone(job.id, backupJob));
    } on BackupPausedException catch (paused) {
      // Paused here or by `syncter jobs pause`: it stays paused until Resume
      // or the next app launch, and is never retried on its own.
      await _writeOutcome(() async {
        final status = await _rawStatus(job.id);
        if (status != 'paused' && status != 'cancelled') {
          await _markJobPaused(job.id);
        }
      });
      final jobId = paused.jobId;
      final backups = _backups;
      if (jobId != null && backups != null) {
        _pausedRows[jobId] = job;
        // Resume or Cancel may have come while the row was being written.
        followPausedBackups(backups());
      }
    } on BackupCancelledException {
      // Cancel drops the job. An external `syncter jobs cancel` already
      // marked the row cancelled; never overwrite it.
      await _writeOutcome(() async {
        final status = await _rawStatus(job.id);
        if (status != 'cancelled' && status != 'paused') {
          await _markJobCancelled(job.id);
        }
      });
    } catch (e) {
      final logDetail = e is FfiException
          ? '${e.code ?? 'FFI_ERROR'}${e.exitCode == null ? '' : ' (exit ${e.exitCode})'}'
          : e.runtimeType.toString();
      debugPrint('[SyncJobQueue] job ${job.id} failed: $logDetail');
      // Retrying cannot bring a removed location back, and a retired sync
      // mode would fail the same way forever. Unreadable or empty sources are
      // retried only at the schedule's next normal time.
      final permanentSource = _isPermanentSourceFailure(e);
      await _writeOutcome(
        () => _markJobFailed(
          job.id,
          e.toString(),
          retry: e is! _LocationGone && e is! _ModeRetired && !permanentSource,
          transient: !permanentSource && isRetryableError(e),
        ),
      );
      return e;
    } finally {
      pauseWatch.cancel();
      _runningRows.remove(job.id);
      _activeJobs--;
    }
    return null;
  }

  /// Writes how a job ended. A row left 'active' keeps its backup's schedule
  /// off, so a failed write is tried again.
  Future<void> _writeOutcome(Future<void> Function() write) =>
      retryWrite('[SyncJobQueue] job outcome', write, stopped: () => _disposed);

  /// Carries on or closes the rows of backups that were paused in the app.
  void followPausedBackups(List<BackupQueueJob> backups) {
    for (final jobId in [..._pausedRows.keys]) {
      final backup = backups.where((job) => job.id == jobId).firstOrNull;
      if (backup != null && backup.isPaused) continue;
      final row = _pausedRows.remove(jobId)!;
      unawaited(
        backup == null || backup.status == BackupQueueJobStatus.cancelled
            ? _writeOutcome(() => _markJobCancelled(row.id))
            : _resumeRow(row, jobId),
      );
    }
  }

  Future<void> _resumeRow(SyncJob row, String jobId) async {
    await _writeOutcome(() => _takeRow(row.id));
    await _executeJob(row, resumed: jobId);
  }

  /// Makes a waiting or paused row this process's running one. Returns false
  /// if another runner took it first.
  Future<bool> _takeRow(String id) async {
    final taken =
        await (_database.update(_database.syncJobs)..where(
              (t) => t.id.equals(id) & t.status.isIn(['queued', 'paused']),
            ))
            .write(
              db.SyncJobsCompanion(
                status: const drift.Value('active'),
                startedAt: drift.Value(DateTime.now().millisecondsSinceEpoch),
                finishedAt: const drift.Value(null),
                retryCount: const drift.Value(0),
                errorMessage: const drift.Value(null),
              ),
            );
    return taken == 1;
  }

  /// Backs [repositoryId] up now and completes with its job when it ends, or
  /// with the error of a failed run.
  ///
  /// The job is claimed before anything else can see it, so no other runner
  /// starts it too. A backup that already runs is not started twice: a second
  /// call completes with the first one, and one the scheduler runs is returned
  /// as it is. A waiting or paused one runs now.
  Future<SyncJob> triggerManualJob({required String repositoryId}) =>
      _manualRuns[repositoryId] ??= _runManualJob(repositoryId).whenComplete(
        () {
          _manualRuns.remove(repositoryId);
        },
      );

  Future<SyncJob> _runManualJob(String repositoryId) async {
    final elsewhere = await _schedulerRuns?.call(repositoryId) ?? false;
    final open =
        await (_database.select(_database.syncJobs)
              ..where(
                (t) =>
                    t.repositoryId.equals(repositoryId) &
                    t.syncMode.equals(SyncMode.backup.name) &
                    t.status.isIn(['active', 'queued', 'paused']),
              )
              ..orderBy([(t) => drift.OrderingTerm.desc(t.createdAt)]))
            .get();
    for (final row in open) {
      if (row.status == 'active' &&
          (elsewhere || _runningRows.contains(row.id))) {
        return _toDomain(row);
      }
    }
    // An active row that nobody is known to run stays as it is: the next
    // launch queues it again.
    final waiting = open.where((row) => row.status != 'active').firstOrNull;
    final SyncJob job;
    if (waiting != null) {
      if (!await _takeRow(waiting.id)) {
        return await _getJob(waiting.id) ?? _toDomain(waiting);
      }
      _pausedRows.removeWhere((_, row) => row.id == waiting.id);
      job = _toDomain(waiting);
    } else {
      final now = DateTime.now().millisecondsSinceEpoch;
      job = _toDomain(
        await _database
            .into(_database.syncJobs)
            .insertReturning(
              db.SyncJobsCompanion.insert(
                id: const Uuid().v4(),
                repositoryId: repositoryId,
                syncMode: drift.Value(SyncMode.backup.name),
                triggerType: const drift.Value('manual'),
                status: const drift.Value('active'),
                createdAt: now,
                startedAt: drift.Value(now),
              ),
            ),
      );
    }
    final error = await _executeJob(job);
    // ignore: only_throw_errors, the error the backup itself threw
    if (error != null) throw error;
    return await _getJob(job.id) ?? job;
  }

  /// Pauses a queued or active scheduled job from the app. A running job
  /// stops gracefully and stays paused until resumed or the next launch.
  Future<bool> pauseJob(String id) async {
    final updated =
        await (_database.update(_database.syncJobs)..where(
              (t) => t.id.equals(id) & t.status.isIn(['queued', 'active']),
            ))
            .write(
              db.SyncJobsCompanion(
                status: const drift.Value('paused'),
                finishedAt: drift.Value(DateTime.now().millisecondsSinceEpoch),
              ),
            );
    return updated == 1;
  }

  /// Cancels a job for good. It never resumes on its own.
  Future<bool> cancelJob(String id) async {
    final updated =
        await (_database.update(_database.syncJobs)..where(
              (t) =>
                  t.id.equals(id) &
                  t.status.isIn(['queued', 'active', 'paused']),
            ))
            .write(
              db.SyncJobsCompanion(
                status: const drift.Value('cancelled'),
                finishedAt: drift.Value(DateTime.now().millisecondsSinceEpoch),
              ),
            );
    return updated == 1;
  }

  /// Resumes a paused, failed or dead job. Cancelled jobs never return.
  Future<bool> resumeJob(String id) async {
    final existing = await _getJob(id);
    final pairId = existing?.pairId;
    final updated =
        await (_database.update(_database.syncJobs)..where(
              (t) =>
                  t.id.equals(id) & t.status.isIn(['paused', 'failed', 'dead']),
            ))
            .write(
              db.SyncJobsCompanion(
                status: const drift.Value('queued'),
                retryCount: const drift.Value(0),
                errorMessage: const drift.Value(null),
                finishedAt: const drift.Value(null),
                skippedJson: drift.Value(
                  pairId == null
                      ? null
                      : encodeSyncJobSkippedJson(
                          count: 0,
                          skipped: const [],
                          emptySources: const [],
                          pairId: pairId,
                        ),
                ),
              ),
            );
    if (updated == 1) await _processNextJob();
    return updated == 1;
  }

  Future<String?> _rawStatus(String id) async {
    final rows = await (_database.select(
      _database.syncJobs,
    )..where((t) => t.id.equals(id))).get();
    return rows.isEmpty ? null : rows.first.status;
  }

  Future<bool> _isJobActiveForRepository(String repositoryId) async {
    final rows =
        await (_database.select(_database.syncJobs)..where(
              (t) =>
                  t.repositoryId.equals(repositoryId) &
                  t.status.equals('active'),
            ))
            .get();
    return rows.isNotEmpty;
  }

  Future<SyncJob?> _getNextQueuedJob() async {
    final rows =
        await (_database.select(_database.syncJobs)
              ..where((t) => t.status.equals('queued'))
              ..orderBy([
                (t) => drift.OrderingTerm(
                  expression: t.createdAt,
                  mode: drift.OrderingMode.asc,
                ),
              ])
              ..limit(50))
            .get();
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final row in rows) {
      // A failed job is re-queued with finishedAt set to the failure time;
      // it becomes eligible once its backoff has elapsed (the periodic
      // evaluation picks it up then).
      final failedAt = row.finishedAt;
      if (row.retryCount > 0 &&
          failedAt != null &&
          now < failedAt + syncJobRetryDelay(row.retryCount).inMilliseconds) {
        continue;
      }
      return _toDomain(row);
    }
    return null;
  }

  Future<SyncJob?> _getLastJob(String repositoryId) async {
    final rows =
        await (_database.select(_database.syncJobs)
              ..where((t) => t.repositoryId.equals(repositoryId))
              ..orderBy([
                (t) => drift.OrderingTerm(
                  expression: t.createdAt,
                  mode: drift.OrderingMode.desc,
                ),
              ])
              ..limit(1))
            .get();
    return rows.isEmpty ? null : _toDomain(rows.first);
  }

  /// The newest [limit] jobs. With [notableFor], only those of that backup
  /// that say more than "a new version exists", see [_plainBackup].
  Future<List<SyncJob>> getJobHistory({
    int limit = 50,
    String? notableFor,
  }) async {
    final rows =
        await (_database.select(_database.syncJobs)
              ..where(
                (t) => notableFor == null
                    ? const drift.Constant(true)
                    : t.repositoryId.equals(notableFor) & _plainBackup(t).not(),
              )
              ..orderBy([
                (t) => drift.OrderingTerm(
                  expression: t.createdAt,
                  mode: drift.OrderingMode.desc,
                ),
              ])
              ..limit(limit))
            .get();
    return rows.map(_toDomain).toList();
  }

  /// A finished backup that skipped nothing and had no ignore-file problem.
  static drift.Expression<bool> _plainBackup(db.$SyncJobsTable t) {
    final skipped = drift.coalesce([
      t.skippedJson,
      const drift.Constant(''),
    ]);
    return t.syncMode.equals(SyncMode.backup.name) &
        t.status.equals(SyncJobStatus.done.name) &
        (skipped.equals('') |
            (skipped.like('%"skipped_count":0,%') &
                skipped.like('%"ignore_problems":%').not()));
  }

  Future<List<SyncJob>> getActiveJobs() async {
    final rows =
        await (_database.select(_database.syncJobs)..where(
              (t) => t.status.equals('active') | t.status.equals('queued'),
            ))
            .get();
    return rows.map(_toDomain).toList();
  }

  static bool _isPermanentSourceFailure(Object error) {
    if (error is FfiException) {
      return error.code == 'SOURCE_UNREADABLE' || error.code == 'SOURCE_EMPTY';
    }
    final text = error.toString();
    return text.contains('SOURCE_UNREADABLE') || text.contains('SOURCE_EMPTY');
  }

  Future<void> _markJobDone(String id, BackupQueueJob backup) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final pairId = (await _getJob(id))?.pairId;
    String? skippedJson;
    if (pairId != null ||
        backup.skippedCount > 0 ||
        backup.skipped.isNotEmpty ||
        backup.emptySources.isNotEmpty ||
        backup.ignoreProblems.isNotEmpty) {
      skippedJson = encodeSyncJobSkippedJson(
        count: backup.skippedCount,
        skipped: backup.skipped,
        emptySources: backup.emptySources,
        ignoreProblems: backup.ignoreProblems,
        ignoreProblemsCount: backup.ignoreProblemsCount,
        pairId: pairId,
      );
    }
    // Done may replace paused: the work completed and must not run again.
    // Cancelled stays cancelled; nothing overwrites it.
    await (_database.update(
      _database.syncJobs,
    )..where((t) => t.id.equals(id) & t.status.isNotValue('cancelled'))).write(
      db.SyncJobsCompanion(
        status: drift.Value('done'),
        finishedAt: drift.Value(now),
        progress: drift.Value(1.0),
        snapshotId: drift.Value(backup.snapshotId),
        skippedJson: drift.Value(skippedJson),
      ),
    );
  }

  Future<void> _markJobPaused(String id) async {
    await (_database.update(_database.syncJobs)
          ..where((t) => t.id.equals(id) & t.status.isIn(['queued', 'active'])))
        .write(
          db.SyncJobsCompanion(
            status: const drift.Value('paused'),
            finishedAt: drift.Value(DateTime.now().millisecondsSinceEpoch),
          ),
        );
  }

  Future<void> _markJobCancelled(String id) async {
    await (_database.update(
      _database.syncJobs,
    )..where((t) => t.id.equals(id) & t.status.isNotValue('cancelled'))).write(
      db.SyncJobsCompanion(
        status: const drift.Value('cancelled'),
        finishedAt: drift.Value(DateTime.now().millisecondsSinceEpoch),
      ),
    );
  }

  Future<void> _markJobFailed(
    String id,
    String errorMessage, {
    bool retry = true,
    bool transient = false,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final job = await _getJob(id);
    final pairId = job?.pairId;
    final retryCount = (job?.retryCount ?? 0) + 1;
    final isDead =
        !retry ||
        retryCount >= (transient ? syncJobTransientAttempts : syncJobAttempts);
    // A pause or cancel wins over a failure reported after it. The status
    // guard is part of the update itself so a pause or cancel that lands
    // between the read above and this write is never overwritten.
    final updated =
        await (_database.update(_database.syncJobs)..where(
              (t) =>
                  t.id.equals(id) & t.status.isNotIn(['paused', 'cancelled']),
            ))
            .write(
              db.SyncJobsCompanion(
                // _executeJob picks up the next queued job (possibly this
                // retry) once it has released its slot; starting it here
                // would nest executions.
                status: drift.Value(isDead ? 'dead' : 'queued'),
                finishedAt: drift.Value(now),
                errorMessage: drift.Value(errorMessage),
                retryCount: drift.Value(retryCount),
                skippedJson: drift.Value(
                  pairId == null
                      ? null
                      : encodeSyncJobSkippedJson(
                          count: 0,
                          skipped: const [],
                          emptySources: const [],
                          pairId: pairId,
                        ),
                ),
              ),
            );
    if (updated == 0) return;
  }

  Future<SyncJob?> _getJob(String id) async {
    final rows = await (_database.select(
      _database.syncJobs,
    )..where((t) => t.id.equals(id))).get();
    return rows.isEmpty ? null : _toDomain(rows.first);
  }

  static SyncJob _toDomain(db.SyncJob row) {
    final report = parseSyncJobSkippedJson(row.skippedJson);
    return SyncJob(
      id: row.id,
      repositoryId: row.repositoryId,
      pairId: report.pairId,
      syncMode: _parseMode(row.syncMode),
      triggerType: row.triggerType,
      status: _parseStatus(row.status),
      progress: row.progress,
      filesChecked: row.filesChecked,
      filesChanged: row.filesChanged,
      bytesTransferred: row.bytesTransferred,
      snapshotId: row.snapshotId,
      errorMessage: row.errorMessage,
      retryCount: row.retryCount,
      startedAt: row.startedAt != null
          ? DateTime.fromMillisecondsSinceEpoch(row.startedAt!)
          : null,
      finishedAt: row.finishedAt != null
          ? DateTime.fromMillisecondsSinceEpoch(row.finishedAt!)
          : null,
      createdAt: DateTime.fromMillisecondsSinceEpoch(row.createdAt),
      skippedCount: report.count,
      skipped: report.skipped,
      emptySources: report.emptySources,
      ignoreProblems: report.ignoreProblems,
    );
  }

  static SyncMode _parseMode(String? v) {
    switch (v) {
      case 'oneWay':
        return SyncMode.oneWay;
      case 'twoWay':
        return SyncMode.twoWay;
      default:
        return SyncMode.backup;
    }
  }

  static SyncJobStatus _parseStatus(String? v) {
    switch (v) {
      case 'active':
        return SyncJobStatus.active;
      case 'done':
        return SyncJobStatus.done;
      case 'failed':
        return SyncJobStatus.failed;
      case 'dead':
        return SyncJobStatus.dead;
      case 'cancelled':
        return SyncJobStatus.cancelled;
      case 'interrupted':
        return SyncJobStatus.interrupted;
      case 'paused':
        return SyncJobStatus.paused;
      default:
        return SyncJobStatus.queued;
    }
  }
}

class _LocationGone implements Exception {
  const _LocationGone();

  @override
  String toString() => 'This backup location is no longer available.';
}

class _ModeRetired implements Exception {
  const _ModeRetired();

  @override
  String toString() =>
      'One-way and two-way sync of a backup location is no longer supported. Use folder sync instead.';
}
