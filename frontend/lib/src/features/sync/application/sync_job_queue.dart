import 'dart:async';

import 'package:drift/drift.dart' as drift;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/app_database.dart' as db;
import '../../../core/ffi/bridge_platform.dart';
import '../../../core/ffi/repository.dart';
import '../../backup/application/backup_queue_controller.dart';
import '../../dashboard/data/repository_config_service.dart';
import '../../dashboard/domain/repository_config.dart';
import '../data/sync_engine.dart';
import '../data/sync_policy_service.dart';
import '../domain/sync_types.dart';

/// Delay before retry attempt [retryCount] of a failed sync job: 1, 2, 4 …
/// minutes, capped at 30. Retrying immediately would hammer a provider or
/// network that just failed.
Duration syncJobRetryDelay(int retryCount) {
  if (retryCount <= 0) return Duration.zero;
  final minutes = 1 << (retryCount - 1).clamp(0, 5);
  return Duration(minutes: minutes > 30 ? 30 : minutes);
}

/// How often a scheduled policy runs. Only the cron macros the app writes are
/// understood; any other expression keeps the old 15-minute floor.
Duration scheduleInterval(String? cronExpression) =>
    switch (cronExpression?.trim()) {
      '@hourly' => const Duration(hours: 1),
      '@daily' => const Duration(days: 1),
      '@weekly' => const Duration(days: 7),
      _ => const Duration(minutes: 15),
    };

/// Attempts before a failed job is given up ('dead'); mirrors
/// go/internal/store/jobs.go. A temporary failure (network, busy or
/// unplugged repository) keeps retrying for about four hours.
const syncJobAttempts = 3;
const syncJobTransientAttempts = 12;

/// How often a running scheduled backup checks whether `syncter jobs cancel`
/// paused it: one primary-key lookup.
@visibleForTesting
Duration syncJobPauseCheckInterval = const Duration(seconds: 3);

/// Runs one backup of [policy]'s folders into [repository] and completes when
/// it ends, throwing its error. Completing [cancelled] stops it.
typedef ScheduledBackupRunner = Future<void> Function(
  RepositoryConfig repository,
  SyncPolicy policy,
  Future<void> cancelled,
);

final syncJobQueueProvider = Provider<_SyncJobQueue>((ref) {
  final queue = _SyncJobQueue(
    database: ref.watch(db.appDatabaseProvider),
    syncPolicyService: ref.watch(syncPolicyServiceProvider),
    syncEngine: ref.watch(syncEngineProvider),
    repositoryConfigService: ref.watch(repositoryConfigServiceProvider),
    // Scheduled backups go through the same queue as "Back up now", so they
    // show progress and notifications.
    runBackup: (repository, policy, cancelled) async {
      await ref
          .read(backupQueueControllerProvider.notifier)
          .runAndWait(
            BackupRequest(
              sources: policy.syncSources,
              password: repository.password,
              skipIfUnchanged: true,
            ),
            repository: repository,
            cancelWhen: cancelled,
          );
    },
  );
  ref.onDispose(queue.dispose);
  return queue;
});

class _SyncJobQueue {
  final db.AppDatabase _database;
  final SyncPolicyService _syncPolicyService;
  final SyncEngine _syncEngine;
  final RepositoryConfigService _repositoryConfigService;
  final ScheduledBackupRunner? _runBackup;

  Timer? _evaluationTimer;
  bool _disposed = false;
  bool _evaluating = false;
  bool _recovered = false;
  int _activeJobs = 0;

  static const _maxConcurrentJobs = 2;

  _SyncJobQueue({
    required db.AppDatabase database,
    required SyncPolicyService syncPolicyService,
    required SyncEngine syncEngine,
    required RepositoryConfigService repositoryConfigService,
    ScheduledBackupRunner? runBackup,
    Future<bool> Function()? schedulerLease,
  }) : _database = database,
       _syncPolicyService = syncPolicyService,
       _syncEngine = syncEngine,
       _repositoryConfigService = repositoryConfigService,
       _runBackup = runBackup,
       _lease = schedulerLease ?? FFIBridge.holdSchedulerLock;

  final Future<bool> Function() _lease;

  void startPeriodicEvaluation() {
    _evaluationTimer?.cancel();
    _evaluationTimer = Timer.periodic(
      const Duration(seconds: 60),
      (_) => unawaited(evaluateAllPolicies()),
    );
    unawaited(evaluateAllPolicies());
  }

  /// Jobs are claimed ('active') only by this process, so any 'active' job at
  /// startup was orphaned by a previous run that crashed or was killed.
  /// Re-queue it; otherwise it would block its repository forever.
  Future<void> _recoverOrphanedJobs() async {
    try {
      await (_database.update(_database.syncJobs)
            ..where((t) => t.status.equals('active')))
          .write(const db.SyncJobsCompanion(status: drift.Value('queued')));
    } catch (e, st) {
      debugPrint('[SyncJobQueue] orphaned job recovery failed: $e\n$st');
    }
  }

  void stopPeriodicEvaluation() {
    _evaluationTimer?.cancel();
    _evaluationTimer = null;
  }

  void dispose() {
    _disposed = true;
    stopPeriodicEvaluation();
  }

  Future<void> evaluateAllPolicies() async {
    // Evaluation awaits job execution, which can outlast the 60 s timer;
    // overlapping evaluations would race on enqueue and job selection.
    if (_disposed || _evaluating) return;
    _evaluating = true;
    try {
      if (!await _lease()) return;
      // The daemon may own 'active' jobs until the app holds the scheduler
      // lock, so orphan recovery waits for the first successful lease. It
      // never runs while this process is executing a job: recovery would
      // re-queue that job and start it a second time.
      if (!_recovered && _activeJobs == 0) {
        _recovered = true;
        await _recoverOrphanedJobs();
      }
      final repos = await _syncPolicyService.getRepositoriesWithScheduledSync();
      // Lists locations even while the vault is locked.
      final locations = {
        for (final repo in await _repositoryConfigService.getRepositories())
          repo.id,
      };
      for (final entry in repos) {
        if (_activeJobs >= _maxConcurrentJobs) break;
        final policy = entry.$2;
        if (policy.trigger != SyncTrigger.scheduled &&
            policy.trigger != SyncTrigger.onAppOpen) {
          continue;
        }
        // shortcut: only backup schedules run on their own. One-way and
        // two-way schedules never ran before and stay manual until that path
        // is reviewed.
        if (policy.mode != SyncMode.backup || policy.syncSources.isEmpty) {
          continue;
        }
        // A removed location's schedule would queue a failing job every
        // interval, forever.
        if (!locations.contains(entry.$1)) continue;
        if (_syncPolicyService.shouldSkipForBattery(policy)) continue;
        if (_syncPolicyService.shouldSkipForNetwork(policy)) continue;
        if (await _isJobActiveForRepository(entry.$1)) continue;
        final lastJob = await _getLastJob(entry.$1);
        // A job still queued (waiting out a retry backoff) already covers
        // this schedule; another would only run the same backup twice.
        if (lastJob?.status == SyncJobStatus.queued) continue;
        if (policy.trigger == SyncTrigger.scheduled) {
          if (lastJob != null &&
              DateTime.now().difference(lastJob.createdAt) <
                  scheduleInterval(policy.cronExpression)) {
            continue;
          }
        }
        await enqueueJob(
          repositoryId: entry.$1,
          mode: policy.mode,
          triggerType: policy.trigger.name,
        );
      }
      await _processNextJob();
    } catch (e, st) {
      debugPrint('[SyncJobQueue] evaluateAllPolicies error: $e\n$st');
    } finally {
      _evaluating = false;
    }
  }

  Future<String> enqueueJob({
    required String repositoryId,
    required SyncMode mode,
    required String triggerType,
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
          ),
        );
    return id;
  }

  Future<void> _processNextJob() async {
    if (_disposed || _activeJobs >= _maxConcurrentJobs) return;
    final job = await _getNextQueuedJob();
    if (job == null) return;
    // Claim the job atomically before running it. Previously a running job
    // stayed 'queued', so the next timer tick or a manual trigger picked the
    // same job again and ran a second, concurrent sync of the same pair.
    if (!await _claimJob(job.id)) return;
    await _executeJob(job);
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

  Future<void> _executeJob(SyncJob job) async {
    _activeJobs++;
    final cancelled = Completer<void>();
    final pauseWatch = Timer.periodic(syncJobPauseCheckInterval, (_) async {
      if (cancelled.isCompleted) return;
      if ((await _getJob(job.id))?.status == SyncJobStatus.paused &&
          !cancelled.isCompleted) {
        cancelled.complete();
      }
    });
    try {
      final repositories = await _repositoryConfigService.getRepositories();
      final repo = repositories
          .where((r) => r.id == job.repositoryId)
          .firstOrNull;
      final policy = await _syncPolicyService.getPolicy(job.repositoryId);

      SyncResult result;
      switch (job.syncMode) {
        case SyncMode.backup:
          final runBackup = _runBackup;
          if (repo == null || runBackup == null) {
            throw const _LocationGone();
          }
          if (policy.syncSources.isEmpty) {
            throw StateError('Choose folders to back up first.');
          }
          await runBackup(repo, policy, cancelled.future);
          result = const SyncResult(mode: SyncMode.backup, success: true);
          break;
        case SyncMode.oneWay:
          final srcPath = policy.syncSources.isNotEmpty
              ? policy.syncSources.first
              : (repo?.path ?? '');
          final destPath = repo?.path ?? '';
          result = policy.direction == SyncDirection.remoteToLocal
              ? await _syncEngine.runSync(
                  sourcePath: destPath,
                  destPath: srcPath,
                  deleteAtDest: policy.deleteAtDest,
                )
              : await _syncEngine.runSync(
                  sourcePath: srcPath,
                  destPath: destPath,
                  deleteAtDest: policy.deleteAtDest,
                );
          break;
        case SyncMode.twoWay:
          result = await _syncEngine.runBisync(
            path1: policy.syncSources.isNotEmpty
                ? policy.syncSources.first
                : (repo?.path ?? ''),
            path2: repo?.path ?? '',
            conflictResolve: policy.conflictResolution,
          );
          break;
      }
      await _markJobDone(job.id, result);
    } on BackupCancelledException {
      // Cancelled here or by `syncter jobs cancel`: it stays paused until
      // resumed, and is never retried on its own.
      await _markJobPaused(job.id);
    } catch (e) {
      debugPrint('[SyncJobQueue] job ${job.id} failed: $e');
      // Retrying cannot bring a removed location back.
      await _markJobFailed(
        job.id,
        e.toString(),
        retry: e is! _LocationGone,
        transient: isRetryableError(e),
      );
    } finally {
      pauseWatch.cancel();
      _activeJobs--;
    }
    await _processNextJob();
  }

  Future<void> triggerManualJob({
    required String repositoryId,
    required SyncMode mode,
  }) async {
    await enqueueJob(
      repositoryId: repositoryId,
      mode: mode,
      triggerType: 'manual',
    );
    await _processNextJob();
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

  Future<List<SyncJob>> getJobHistory({int limit = 50}) async {
    final rows =
        await (_database.select(_database.syncJobs)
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

  Future<List<SyncJob>> getActiveJobs() async {
    final rows =
        await (_database.select(_database.syncJobs)..where(
              (t) => t.status.equals('active') | t.status.equals('queued'),
            ))
            .get();
    return rows.map(_toDomain).toList();
  }

  Future<void> _markJobDone(String id, SyncResult result) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    await (_database.update(
      _database.syncJobs,
    )..where((t) => t.id.equals(id))).write(
      db.SyncJobsCompanion(
        status: drift.Value('done'),
        finishedAt: drift.Value(now),
        progress: drift.Value(1.0),
        filesChanged: drift.Value(result.filesSynced),
        bytesTransferred: drift.Value(result.totalBytes),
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

  Future<void> _markJobFailed(
    String id,
    String errorMessage, {
    bool retry = true,
    bool transient = false,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final job = await _getJob(id);
    // A cancel wins over a failure reported after it.
    if (job?.status == SyncJobStatus.paused) return;
    final retryCount = (job?.retryCount ?? 0) + 1;
    final isDead =
        !retry ||
        retryCount >= (transient ? syncJobTransientAttempts : syncJobAttempts);
    await (_database.update(
      _database.syncJobs,
    )..where((t) => t.id.equals(id))).write(
      db.SyncJobsCompanion(
        status: drift.Value(isDead ? 'dead' : 'failed'),
        finishedAt: drift.Value(now),
        errorMessage: drift.Value(errorMessage),
        retryCount: drift.Value(retryCount),
      ),
    );
    if (!isDead) {
      // _executeJob picks up the next queued job (possibly this retry) once
      // it has released its slot; starting it here would nest executions.
      await (_database.update(_database.syncJobs)
            ..where((t) => t.id.equals(id)))
          .write(const db.SyncJobsCompanion(status: drift.Value('queued')));
    }
  }

  Future<SyncJob?> _getJob(String id) async {
    final rows = await (_database.select(
      _database.syncJobs,
    )..where((t) => t.id.equals(id))).get();
    return rows.isEmpty ? null : _toDomain(rows.first);
  }

  static SyncJob _toDomain(db.SyncJob row) {
    return SyncJob(
      id: row.id,
      repositoryId: row.repositoryId,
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
