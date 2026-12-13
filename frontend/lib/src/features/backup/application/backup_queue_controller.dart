import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/ffi/repository.dart';
import '../../../core/ffi/selected_repository_session.dart';
import '../../../core/platform/folder_display.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/notifications/local_notification_service.dart';
import '../../dashboard/application/repository_browser_controller.dart';
import '../../dashboard/data/activity_ledger_service.dart';
import '../../dashboard/data/repository_config_service.dart';
import '../../dashboard/data/repository_metadata_cache_service.dart';
import '../../dashboard/domain/repository_config.dart';
import '../../dashboard/domain/snapshot_summary.dart';
import '../../settings/data/sync_preferences_service.dart';
import '../data/pending_backup_store.dart';
import '../../sync/data/mirrored_repository_sync_service.dart';
import '../domain/backup_plan.dart';

enum BackupQueueJobStatus {
  queued,
  connecting,
  archiving,
  finalizing,
  waitingToRetry,
  succeeded,
  failed,
  cancelled,
}

extension BackupQueueJobStatusX on BackupQueueJobStatus {
  String get label {
    switch (this) {
      case BackupQueueJobStatus.queued:
        return 'Queued';
      case BackupQueueJobStatus.connecting:
        return 'Preparing';
      case BackupQueueJobStatus.archiving:
        return 'Running';
      case BackupQueueJobStatus.finalizing:
        return 'Finalizing';
      case BackupQueueJobStatus.waitingToRetry:
        return 'Waiting to retry';
      case BackupQueueJobStatus.succeeded:
        return 'Completed';
      case BackupQueueJobStatus.failed:
        return 'Failed';
      case BackupQueueJobStatus.cancelled:
        return 'Cancelled';
    }
  }
}

class BackupQueueJob {
  final String id;
  final RepositoryConfig repository;
  final BackupRequest request;
  final BackupQueueJobStatus status;
  final BackupProgress progress;
  final DateTime createdAt;
  final String? snapshotId;
  final Map<String, dynamic>? resultData;
  final String? errorMessage;
  final DateTime? finishedAt;

  /// Retry temporary failures on its own. Scheduled backups leave retries
  /// to the sync job queue, which owns their schedule.
  final bool autoRetry;

  /// Failed attempts so far.
  final int attempt;

  /// When a [BackupQueueJobStatus.waitingToRetry] job runs again.
  final DateTime? retryAt;

  /// The last failure, for callers of [BackupQueueController.runAndWait].
  final Object? error;

  const BackupQueueJob({
    required this.id,
    required this.repository,
    required this.request,
    required this.status,
    this.progress = const BackupProgress(),
    required this.createdAt,
    this.snapshotId,
    this.resultData,
    this.errorMessage,
    this.finishedAt,
    this.autoRetry = true,
    this.attempt = 0,
    this.retryAt,
    this.error,
  });

  BackupQueueJob copyWith({
    BackupQueueJobStatus? status,
    BackupProgress? progress,
    String? snapshotId,
    Map<String, dynamic>? resultData,
    String? errorMessage,
    DateTime? finishedAt,
    int? attempt,
    DateTime? retryAt,
    Object? error,
    bool clearError = false,
  }) => BackupQueueJob(
    id: id,
    repository: repository,
    request: request,
    status: status ?? this.status,
    progress: progress ?? this.progress,
    createdAt: createdAt,
    snapshotId: snapshotId ?? this.snapshotId,
    resultData: resultData ?? this.resultData,
    errorMessage: clearError ? null : errorMessage ?? this.errorMessage,
    finishedAt: finishedAt ?? this.finishedAt,
    autoRetry: autoRetry,
    attempt: attempt ?? this.attempt,
    retryAt: retryAt ?? this.retryAt,
    error: error ?? this.error,
  );

  bool get isActive =>
      status == BackupQueueJobStatus.connecting ||
      status == BackupQueueJobStatus.archiving ||
      status == BackupQueueJobStatus.finalizing;

  bool get isTerminal =>
      status == BackupQueueJobStatus.succeeded ||
      status == BackupQueueJobStatus.failed ||
      status == BackupQueueJobStatus.cancelled;

  bool get isQueued => status == BackupQueueJobStatus.queued;

  /// Not started yet, or waiting out a retry: cancelling needs no engine.
  bool get isPending =>
      isQueued || status == BackupQueueJobStatus.waitingToRetry;

  double get activeProgressValue {
    final value = progress.percentDone.clamp(0, 1).toDouble();
    if (!isActive) return value;
    return value >= 1 ? 0.99 : value;
  }

  int get activeProgressPercent {
    final maxPercent = isActive ? 99 : 100;
    return (activeProgressValue * 100).round().clamp(0, maxPercent);
  }

  bool get snapshotSkipped => resultData?['snapshot_skipped'] == true;

  bool get dryRun => resultData?['dry_run'] == true;

  String get title {
    if (request.sources.isEmpty) return 'Backup job';
    final first = request.sources.first;
    final base = friendlyFolderName(first);
    if (request.sources.length == 1) {
      return base.isEmpty ? first : base;
    }
    return '${base.isEmpty ? first : base} +${request.sources.length - 1}';
  }

  String get statusMessage {
    if (status == BackupQueueJobStatus.cancelled) {
      return 'Stopped before it finished. Resume to continue; '
          'most data already uploaded is reused.';
    }
    if (errorMessage?.trim().isNotEmpty == true) {
      return errorMessage!.trim();
    }
    if (dryRun && isTerminal && status == BackupQueueJobStatus.succeeded) {
      return 'Dry run finished. No version was created.';
    }
    if (snapshotSkipped && isTerminal) {
      return 'No changes detected. Version creation was skipped.';
    }
    if (snapshotId?.isNotEmpty == true) {
      // Versions are named by date elsewhere; a hex id means nothing here.
      return 'New version saved.';
    }
    return status.label;
  }
}

class BackupQueueState {
  final List<BackupQueueJob> jobs;
  final String? activeJobId;

  const BackupQueueState({this.jobs = const [], this.activeJobId});

  BackupQueueState copyWith({
    List<BackupQueueJob>? jobs,
    String? activeJobId,
  }) => BackupQueueState(jobs: jobs ?? this.jobs, activeJobId: activeJobId);

  BackupQueueJob? get activeJob {
    if (activeJobId == null) return null;
    for (final job in jobs) {
      if (job.id == activeJobId) return job;
    }
    return null;
  }

  int get queuedCount => jobs.where((job) => job.isQueued).length;
}

final backupQueueControllerProvider =
    NotifierProvider<BackupQueueController, BackupQueueState>(
      BackupQueueController.new,
    );

/// Automatic retries of a temporary failure before a manual backup fails.
const backupAutoRetries = 5;

/// Wait before automatic retry [attempt] (1-based): 30 s, 1, 2, 4, 8 min.
Duration backupRetryDelay(int attempt) =>
    Duration(seconds: 30 * (1 << (attempt - 1).clamp(0, 4)));

/// Thrown by [BackupQueueController.runAndWait] when the backup was cancelled.
class BackupCancelledException implements Exception {
  const BackupCancelledException();

  @override
  String toString() => 'Backup cancelled';
}

class BackupQueueController extends Notifier<BackupQueueState> {
  Timer? _progressTimer;
  Timer? _retryTimer;
  bool _processing = false;
  DateTime? _lastNotificationUpdateAt;
  FFIRepository? _activeRepo;
  final _cancelRequested = <String>{};
  final _waiters = <String, Completer<BackupQueueJob>>{};

  @override
  BackupQueueState build() {
    ref.onDispose(() {
      _progressTimer?.cancel();
      _retryTimer?.cancel();
    });
    return const BackupQueueState();
  }

  /// Queues a backup the user started. It retries temporary failures on its
  /// own and, if the app quits first, resumes on the next launch.
  Future<String> enqueue(
    BackupRequest request, {
    required RepositoryConfig repository,
  }) async {
    final id = await _enqueue(request, repository, autoRetry: true);
    if (!kIsWeb &&
        !request.dryRun &&
        request.browserUploadSessionId.trim().isEmpty) {
      await _pending(
        (store) => store.put(
          PendingBackup(id: id, repositoryId: repository.id, request: request),
        ),
      );
    }
    return id;
  }

  /// Queues a backup and completes when it ends: with the finished job, or
  /// by throwing its error ([BackupCancelledException] once cancelled).
  /// Completing [cancelWhen] cancels it.
  Future<BackupQueueJob> runAndWait(
    BackupRequest request, {
    required RepositoryConfig repository,
    Future<void>? cancelWhen,
  }) async {
    final done = Completer<BackupQueueJob>();
    final id = await _enqueue(
      request,
      repository,
      autoRetry: false,
      waiter: done,
    );
    unawaited(cancelWhen?.then((_) => cancel(id)));
    final job = await done.future;
    if (job.status == BackupQueueJobStatus.cancelled) {
      throw const BackupCancelledException();
    }
    if (job.status == BackupQueueJobStatus.failed) {
      throw job.error ?? StateError(job.statusMessage);
    }
    return job;
  }

  /// Stops a job: a pending one at once, a running one through the engine.
  /// The partial upload is kept, so running it again resumes cheaply.
  void cancel(String jobId) {
    final job = _jobById(jobId);
    if (job == null || job.isTerminal) return;
    if (job.isPending) {
      _updateJob(
        jobId,
        status: BackupQueueJobStatus.cancelled,
        finishedAt: DateTime.now(),
      );
      unawaited(_settle(jobId));
      return;
    }
    _cancelRequested.add(jobId);
    unawaited(_activeRepo?.cancelBackup());
  }

  /// Re-queues manual backups that had not finished when the app last ran.
  /// One that never got through three launches is dropped: it may be what
  /// stopped the app.
  Future<void> resumeInterrupted() async {
    if (kIsWeb) return;
    final store = ref.read(pendingBackupStoreProvider);
    final pending = await store.load();
    if (pending.isEmpty) return;
    final repositories = {
      for (final repo
          in await ref.read(repositoryConfigServiceProvider).getRepositories())
        repo.id: repo,
    };
    for (final entry in pending) {
      await store.remove(entry.id);
      final repository = repositories[entry.repositoryId];
      if (repository == null || entry.launches >= 2) continue;
      final id = await _enqueue(
        entry.request.copyWith(password: repository.password),
        repository,
        autoRetry: true,
      );
      await store.put(
        PendingBackup(
          id: id,
          repositoryId: repository.id,
          request: entry.request,
          launches: entry.launches + 1,
        ),
      );
    }
  }

  Future<String> _enqueue(
    BackupRequest request,
    RepositoryConfig repository, {
    required bool autoRetry,
    Completer<BackupQueueJob>? waiter,
  }) async {
    if (request.sources
        .map((path) => path.trim())
        .where((path) => path.isNotEmpty)
        .isEmpty) {
      throw const FfiException(
        'Select at least one source path',
        code: 'INVALID_INPUT',
      );
    }

    if (request.password.trim().isEmpty) {
      throw const FfiException(
        'Password must not be empty',
        code: 'INVALID_INPUT',
      );
    }

    final job = BackupQueueJob(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      repository: repository,
      request: request,
      status: BackupQueueJobStatus.queued,
      createdAt: DateTime.now(),
      autoRetry: autoRetry,
    );

    state = state.copyWith(jobs: [...state.jobs, job]);
    if (waiter != null) _waiters[job.id] = waiter;

    final notifications = ref.read(localNotificationServiceProvider);
    await notifications.showQueued(
      notificationId: _notificationIdFor(job.id),
      title: 'Backup queued',
      body: '${job.title} is waiting to run.',
    );

    _ensureProcessing();
    return job.id;
  }

  void clearFinished() {
    state = state.copyWith(
      jobs: state.jobs.where((job) => !job.isTerminal).toList(),
    );
  }

  /// Remove a queued job if it hasn't started processing yet.
  void cancelQueuedJob(String jobId) {
    final index = state.jobs.indexWhere((item) => item.id == jobId);
    if (index < 0) return;
    if (state.jobs[index].status != BackupQueueJobStatus.queued) return;
    state = state.copyWith(jobs: [...state.jobs]..removeAt(index));
  }

  void _ensureProcessing() {
    if (_processing) return;
    _processing = true;
    unawaited(_processQueue());
  }

  Future<void> _processQueue() async {
    while (true) {
      if (!ref.mounted) return;
      final now = DateTime.now();
      BackupQueueJob? nextJob;
      for (final job in state.jobs) {
        if (job.isQueued ||
            (job.status == BackupQueueJobStatus.waitingToRetry &&
                !job.retryAt!.isAfter(now))) {
          nextJob = job;
          break;
        }
      }

      if (nextJob == null) break;
      await _runJob(nextJob.id);
    }

    _processing = false;
    if (ref.mounted) _scheduleRetryWakeup();
  }

  /// One timer for the earliest waiting retry; no polling.
  void _scheduleRetryWakeup() {
    _retryTimer?.cancel();
    final waiting = state.jobs
        .where((job) => job.status == BackupQueueJobStatus.waitingToRetry)
        .map((job) => job.retryAt!)
        .toList();
    if (waiting.isEmpty) return;
    final next = waiting.reduce((a, b) => a.isBefore(b) ? a : b);
    _retryTimer = Timer(next.difference(DateTime.now()), _ensureProcessing);
  }

  /// A job reached a final state: wake its waiter, forget it for resume.
  Future<void> _settle(String jobId) async {
    _cancelRequested.remove(jobId);
    final job = _jobById(jobId);
    final waiter = _waiters.remove(jobId);
    if (job != null && waiter != null && !waiter.isCompleted) {
      waiter.complete(job);
    }
    await _pending((store) => store.remove(jobId));
  }

  Future<void> _pending(Future<void> Function(PendingBackupStore) op) async {
    try {
      await op(ref.read(pendingBackupStoreProvider));
    } on Object catch (error) {
      // Resume after a restart is best effort; the backup itself goes on.
      debugPrint('[BackupQueue] pending backup record skipped: $error');
    }
  }

  Future<void> _runJob(String jobId) async {
    final repositorySessionFacade = ref.read(
      selectedRepositorySessionFacadeProvider,
    );
    final notificationService = ref.read(localNotificationServiceProvider);
    FFIRepository? connectedRepository;
    final repositoryId = _jobById(jobId)?.repository.id ?? '';

    _setActiveJob(jobId);
    _updateJob(jobId, clearError: true);
    await _setManualProgressPhase(
      jobId,
      status: BackupQueueJobStatus.connecting,
      phase: 'Connecting to backup',
      notificationTitle: 'Preparing backup',
    );

    try {
      final job = _jobById(jobId)!;
      final session = await repositorySessionFacade.connectRepository(
        job.repository,
      );
      final repo = session.ffiRepository;
      connectedRepository = repo;
      _activeRepo = repo;
      final repoConfig = session.repository;
      if (_cancelRequested.contains(jobId)) {
        throw const FfiException('backup cancelled', code: 'CANCELLED');
      }

      await _setManualProgressPhase(
        jobId,
        status: BackupQueueJobStatus.archiving,
        phase: 'Starting backup',
        notificationTitle: 'Backing up ${job.title}',
      );
      await _refreshProgress(jobId, repo, forceNotification: true);
      _startProgressPolling(jobId, repo);

      final data = await repo.backup(
        job.request.copyWith(
          excludePaths: excludeBackupLocation(
            job.request.excludePaths,
            backupPath: repoConfig.path,
            backupType: repoConfig.type,
          ),
        ),
      );
      await _refreshProgress(jobId, repo, forceNotification: true);
      _stopProgressPolling();

      final snapshotId = data['snapshot_id'] as String?;
      final store = ref.read(repositoryMetadataStoreProvider);

      final postSteps = <({String label, Future<void> Function() action})>[];

      if (snapshotId != null &&
          snapshotId.isNotEmpty &&
          data['snapshot_skipped'] != true) {
        // Fetch only the new snapshot's summary while the connection is still
        // open, then append it to the store so the next provider reload sees
        // the correct fingerprint and returns from the store with zero
        // additional network summary fetches.
        postSteps.add((
          label: 'Upload finished. Saving version summary',
          action: () async {
            try {
              final rawEntries = await repo.getSnapshotSummariesBatch([
                snapshotId,
              ], repoConfig.password);
              if (rawEntries.isNotEmpty) {
                final newSummary = SnapshotSummary.fromJson(rawEntries.first);
                await store.appendSnapshotToStore(
                  repoConfig.id,
                  snapshotId,
                  newSummary,
                );
              }
            } on Exception catch (e) {
              debugPrint('[BackupQueue] appendSnapshotToStore failed: $e');
              // Fallback: drop stored data so the next load re-fetches cleanly.
              await store.removeRepositorySnapshotData(repoConfig.id);
            }
          },
        ));

        // Store the full directory tree metadata for every path in the snapshot
        // so the browser can navigate any directory instantly without FFI calls.
        // tree_by_path is a map of path → {tree_id, entries}. This lets Drift
        // store empty directories and reuse immutable tree payloads across
        // snapshots instead of rewriting per-path JSON blobs everywhere.
        // Only metadata is stored — no file content.
        // Native builds pre-encode the tree in the backup isolate
        // (tree_by_path_json); web and embedded transports return the
        // decoded map.
        final encodedTreeByPath = data['tree_by_path_json'];
        final rawTreeByPath = data['tree_by_path'];
        if (encodedTreeByPath is Map && encodedTreeByPath.isNotEmpty) {
          postSteps.add((
            label: 'Caching version file list',
            action: () async {
              final entriesByPath = <String, StoredDirectoryEntries>{
                for (final entry in encodedTreeByPath.entries)
                  if (entry.key is String && entry.value is List)
                    entry.key as String: StoredDirectoryEntries(
                      treeId: (entry.value as List)[0] as String,
                      entriesJson: (entry.value as List)[1] as String,
                    ),
              };
              await store.writeDirectoryEntriesBatch(
                repoConfig.id,
                snapshotId,
                entriesByPath,
              );
            },
          ));
        } else if (rawTreeByPath is Map) {
          postSteps.add((
            label: 'Caching version file list',
            action: () async {
              final entriesByPath = <String, StoredDirectoryEntries>{};
              for (final entry in rawTreeByPath.entries) {
                final path = entry.key as String?;
                final rawDirectory = entry.value;
                if (path == null || rawDirectory is! Map) continue;

                final treeId =
                    (rawDirectory['tree_id'] as String?)?.trim() ?? '';
                final rawEntries = rawDirectory['entries'];
                final entries = (rawEntries as List? ?? const [])
                    .map((value) => Map<String, dynamic>.from(value as Map))
                    .toList();
                if (treeId.isNotEmpty) {
                  entriesByPath[path] = StoredDirectoryEntries(
                    treeId: treeId,
                    entries: entries,
                  );
                }
              }
              if (entriesByPath.isNotEmpty) {
                await store.writeDirectoryEntriesBatch(
                  repoConfig.id,
                  snapshotId,
                  entriesByPath,
                );
                debugPrint(
                  '[BackupQueue] stored tree: ${entriesByPath.length} paths for snapshot $snapshotId',
                );
              }
            },
          ));
        }

        // Increment stats in-place so the stats provider returns immediately
        // from the store without triggering a full FFI recomputation.
        final dataAdded = (data['data_added'] as num?)?.toInt() ?? 0;
        postSteps.add((
          label: 'Updating backup stats',
          action: () async {
            await store.incrementStatsAfterBackup(
              repoConfig.id,
              dataAddedBytes: dataAdded,
            );
          },
        ));
      }

      postSteps.add((
        label: 'Refreshing dashboard data',
        action: () async {
          ref.invalidate(repositoriesProvider);
          // Invalidating these providers will re-run them; they now read from the
          // updated store and skip the expensive network summary / stats fetches.
          ref.invalidate(repositorySnapshotsProvider);
          ref.invalidate(repositoryStatsProvider);
        },
      ));

      final syncPreferences = await ref
          .read(syncPreferencesServiceProvider)
          .getSettings();
      if (syncPreferences.syncAfterBackup &&
          !job.dryRun &&
          !job.snapshotSkipped) {
        postSteps.add((
          label: 'Syncing backup details',
          action: () async {
            try {
              await ref
                  .read(mirroredRepositorySyncServiceProvider)
                  .pushLocalRepositories(
                    onlyRepository: repoConfig,
                    backupConfig: {
                      'snapshotId': snapshotId,
                      'snapshotSkipped': job.snapshotSkipped,
                      'dryRun': job.dryRun,
                      'completedAt': DateTime.now().toUtc().toIso8601String(),
                      if (data['data_added'] != null)
                        'dataAdded': data['data_added'],
                      if (data['files_new'] != null)
                        'filesNew': data['files_new'],
                      if (data['files_changed'] != null)
                        'filesChanged': data['files_changed'],
                      if (data['files_unmodified'] != null)
                        'filesUnmodified': data['files_unmodified'],
                    },
                  );
            } catch (error) {
              debugPrint(
                '[BackupQueue] mirrored post-backup sync skipped: $error',
              );
            }
          },
        ));
      }

      for (var index = 0; index < postSteps.length; index++) {
        final step = postSteps[index];
        await _setManualProgressPhase(
          jobId,
          status: BackupQueueJobStatus.finalizing,
          phase: '${step.label} (${index + 1}/${postSteps.length})',
          notificationTitle: 'Finalizing backup',
        );
        await step.action();
      }

      final progress = _jobById(jobId)?.progress ?? const BackupProgress();
      final finishedJob = _updateJob(
        jobId,
        status: BackupQueueJobStatus.succeeded,
        snapshotId: snapshotId,
        resultData: data,
        progress: progress.copyWith(
          running: false,
          phase: 'done',
          percentDone: 1,
        ),
        finishedAt: DateTime.now(),
      );

      // Ask for notification permission once a backup has finished, when
      // the user has seen what they would be told about — not when they
      // tap "Start first backup" (an unexplained prompt reads as spam).
      unawaited(notificationService.requestPermission());
      await notificationService.showResult(
        notificationId: _notificationIdFor(jobId),
        title: finishedJob.snapshotSkipped
            ? 'Backup skipped'
            : 'Backup completed',
        body: finishedJob.statusMessage,
        success: true,
      );
      await ref
          .read(activityLedgerServiceProvider)
          .record(
            repositoryId: repositoryId,
            kind: 'backup',
            status: finishedJob.snapshotSkipped ? 'info' : 'success',
            title: finishedJob.snapshotSkipped
                ? 'Backup skipped'
                : 'Backup completed',
            detail: finishedJob.statusMessage,
          )
          .catchError((Object error) {
            debugPrint('[BackupQueue] activity ledger skipped: $error');
          });
    } catch (error) {
      if (ref.mounted) await _handleFailure(jobId, error, repositoryId);
    } finally {
      _stopProgressPolling();
      _activeRepo = null;
      if (ref.mounted) _setActiveJob(null);
      if (connectedRepository != null) {
        await connectedRepository.disconnect();
      }
    }
    if (!ref.mounted) return;
    if (_jobById(jobId)?.isTerminal ?? true) await _settle(jobId);
  }

  /// Sorts a failed run into cancelled, waiting to retry, or failed.
  Future<void> _handleFailure(
    String jobId,
    Object error,
    String repositoryId,
  ) async {
    debugPrint('[BackupQueue] backup failed: $error');
    final notificationService = ref.read(localNotificationServiceProvider);
    final job = _jobById(jobId)!;
    if (_cancelRequested.contains(jobId) ||
        (error is FfiException && error.isCancelled)) {
      _updateJob(
        jobId,
        status: BackupQueueJobStatus.cancelled,
        finishedAt: DateTime.now(),
      );
      await notificationService.showResult(
        notificationId: _notificationIdFor(jobId),
        title: 'Backup cancelled',
        body: '${job.title} stopped. Resume it to continue.',
        success: false,
      );
      return;
    }
    final attempt = job.attempt + 1;
    if (job.autoRetry &&
        isRetryableError(error) &&
        attempt <= backupAutoRetries) {
      final delay = backupRetryDelay(attempt);
      _updateJob(
        jobId,
        status: BackupQueueJobStatus.waitingToRetry,
        attempt: attempt,
        retryAt: DateTime.now().add(delay),
        error: error,
        errorMessage:
            '${uiErrorMessage(error)} Retrying automatically in '
            '${delay.inSeconds < 60 ? '${delay.inSeconds} seconds' : '${delay.inMinutes} min'}.',
      );
      await notificationService.showQueued(
        notificationId: _notificationIdFor(jobId),
        title: 'Backup will retry',
        body: '${job.title}: ${uiErrorMessage(error)}',
      );
      return;
    }
    final failedJob = _updateJob(
      jobId,
      status: BackupQueueJobStatus.failed,
      attempt: attempt,
      error: error,
      errorMessage: uiErrorMessage(error),
      finishedAt: DateTime.now(),
    );
    await notificationService.showResult(
      notificationId: _notificationIdFor(jobId),
      title: 'Backup failed',
      body: failedJob.statusMessage,
      success: false,
    );
    await ref
        .read(activityLedgerServiceProvider)
        .record(
          repositoryId: repositoryId,
          kind: 'backup',
          status: 'error',
          title: 'Backup failed',
          detail: failedJob.statusMessage,
        )
        .catchError((Object error) {
          debugPrint('[BackupQueue] activity ledger skipped: $error');
        });
  }

  void _startProgressPolling(String jobId, FFIRepository repo) {
    _progressTimer?.cancel();
    _progressTimer = Timer.periodic(const Duration(milliseconds: 500), (_) {
      unawaited(_refreshProgress(jobId, repo));
    });
  }

  void _stopProgressPolling() {
    _progressTimer?.cancel();
    _progressTimer = null;
  }

  Future<void> _refreshProgress(
    String jobId,
    FFIRepository repo, {
    bool forceNotification = false,
  }) async {
    try {
      final currentJob = _jobById(jobId);
      if (currentJob == null ||
          currentJob.status != BackupQueueJobStatus.archiving) {
        return;
      }

      // A cancel sent before the engine registered the backup is lost;
      // repeat it until the backup stops.
      if (_cancelRequested.contains(jobId)) unawaited(repo.cancelBackup());
      final progress = await repo.getBackupProgress();
      final latestJob = _jobById(jobId);
      if (latestJob == null ||
          latestJob.status != BackupQueueJobStatus.archiving) {
        return;
      }
      final job = _updateJob(jobId, progress: progress);
      if (!job.isActive) return;

      final now = DateTime.now();
      final shouldNotify =
          forceNotification ||
          _lastNotificationUpdateAt == null ||
          now.difference(_lastNotificationUpdateAt!) >=
              const Duration(seconds: 1);
      if (!shouldNotify) return;
      _lastNotificationUpdateAt = now;

      await _showProgressNotification(job, title: 'Backing up ${job.title}');
    } catch (_) {
      // Ignore transient polling errors while the background backup is active.
    }
  }

  Future<BackupQueueJob> _setManualProgressPhase(
    String jobId, {
    required BackupQueueJobStatus status,
    required String phase,
    required String notificationTitle,
  }) async {
    final currentJob = _jobById(jobId);
    if (currentJob == null) {
      throw StateError('Missing backup job $jobId');
    }

    final updatedJob = _updateJob(
      jobId,
      status: status,
      progress: currentJob.progress.copyWith(
        running: true,
        phase: phase,
        percentDone: currentJob.activeProgressValue,
        secondsRemaining: 0,
      ),
    );
    await _showProgressNotification(updatedJob, title: notificationTitle);
    return updatedJob;
  }

  Future<void> _showProgressNotification(
    BackupQueueJob job, {
    required String title,
  }) async {
    _lastNotificationUpdateAt = DateTime.now();
    await ref
        .read(localNotificationServiceProvider)
        .showProgress(
          notificationId: _notificationIdFor(job.id),
          title: title,
          body: job.progress.phase.isNotEmpty
              ? '${job.progress.phase} • ${job.activeProgressPercent}%'
              : '${job.activeProgressPercent}%',
          indeterminate:
              job.progress.totalBytes == 0 &&
              job.progress.totalFiles == 0 &&
              job.status != BackupQueueJobStatus.finalizing,
          progress: job.activeProgressPercent,
        );
  }

  void _setActiveJob(String? jobId) {
    state = state.copyWith(activeJobId: jobId);
  }

  BackupQueueJob? _jobById(String id) {
    for (final job in state.jobs) {
      if (job.id == id) return job;
    }
    return null;
  }

  BackupQueueJob _updateJob(
    String jobId, {
    BackupQueueJobStatus? status,
    BackupProgress? progress,
    String? snapshotId,
    Map<String, dynamic>? resultData,
    String? errorMessage,
    DateTime? finishedAt,
    int? attempt,
    DateTime? retryAt,
    Object? error,
    bool clearError = false,
  }) {
    late BackupQueueJob updatedJob;

    final jobs = state.jobs.map((job) {
      if (job.id != jobId) return job;
      updatedJob = job.copyWith(
        status: status,
        progress: progress,
        snapshotId: snapshotId,
        resultData: resultData,
        errorMessage: errorMessage,
        finishedAt: finishedAt,
        attempt: attempt,
        retryAt: retryAt,
        error: error,
        clearError: clearError,
      );
      return updatedJob;
    }).toList();

    state = state.copyWith(jobs: jobs);
    return updatedJob;
  }

  int _notificationIdFor(String jobId) => jobId.hashCode & 0x7fffffff;
}
