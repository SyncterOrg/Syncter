import 'dart:async';

import 'package:drift/drift.dart' as drift;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/app_database.dart' as db;
import '../../dashboard/data/repository_config_service.dart';
import '../data/sync_engine.dart';
import '../data/sync_policy_service.dart';
import '../domain/sync_types.dart';

final syncJobQueueProvider = Provider<_SyncJobQueue>((ref) {
  final queue = _SyncJobQueue(
    database: ref.watch(db.appDatabaseProvider),
    syncPolicyService: ref.watch(syncPolicyServiceProvider),
    syncEngine: ref.watch(syncEngineProvider),
    repositoryConfigService: ref.watch(repositoryConfigServiceProvider),
  );
  ref.onDispose(queue.dispose);
  return queue;
});

class _SyncJobQueue {
  final db.AppDatabase _database;
  final SyncPolicyService _syncPolicyService;
  final SyncEngine _syncEngine;
  final RepositoryConfigService _repositoryConfigService;

  Timer? _evaluationTimer;
  bool _disposed = false;
  int _activeJobs = 0;

  static const _maxConcurrentJobs = 2;

  _SyncJobQueue({
    required db.AppDatabase database,
    required SyncPolicyService syncPolicyService,
    required SyncEngine syncEngine,
    required RepositoryConfigService repositoryConfigService,
  }) : _database = database,
       _syncPolicyService = syncPolicyService,
       _syncEngine = syncEngine,
       _repositoryConfigService = repositoryConfigService;

  void startPeriodicEvaluation() {
    _evaluationTimer?.cancel();
    _evaluationTimer = Timer.periodic(
      const Duration(seconds: 60),
      (_) => evaluateAllPolicies(),
    );
    evaluateAllPolicies();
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
    if (_disposed) return;
    try {
      final repos = await _syncPolicyService.getRepositoriesWithScheduledSync();
      for (final entry in repos) {
        if (_activeJobs >= _maxConcurrentJobs) break;
        final policy = entry.$2;
        if (policy.trigger != SyncTrigger.scheduled &&
            policy.trigger != SyncTrigger.onAppOpen) {
          continue;
        }
        if (_syncPolicyService.shouldSkipForBattery(policy)) continue;
        if (_syncPolicyService.shouldSkipForNetwork(policy)) continue;
        if (await _isJobActiveForRepository(entry.$1)) continue;
        if (policy.trigger == SyncTrigger.scheduled) {
          final lastJob = await _getLastJob(entry.$1);
          if (lastJob != null &&
              DateTime.now().difference(lastJob.createdAt).inMinutes < 15) {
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
    await _executeJob(job);
  }

  Future<void> _executeJob(SyncJob job) async {
    _activeJobs++;
    try {
      final repositories = await _repositoryConfigService.getRepositories();
      final repo = repositories
          .where((r) => r.id == job.repositoryId)
          .firstOrNull;
      final policy = await _syncPolicyService.getPolicy(job.repositoryId);

      SyncResult result;
      switch (job.syncMode) {
        case SyncMode.backup:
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
    } catch (e) {
      debugPrint('[SyncJobQueue] job ${job.id} failed: $e');
      await _markJobFailed(job.id, e.toString());
    } finally {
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
              ..limit(1))
            .get();
    return rows.isEmpty ? null : _toDomain(rows.first);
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

  Future<void> _markJobFailed(String id, String errorMessage) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final job = await _getJob(id);
    final retryCount = (job?.retryCount ?? 0) + 1;
    final isDead = retryCount >= 3;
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
      await (_database.update(_database.syncJobs)
            ..where((t) => t.id.equals(id)))
          .write(const db.SyncJobsCompanion(status: drift.Value('queued')));
      await _processNextJob();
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
