import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/ffi/repository.dart';
import '../../../core/ffi/scheduler.dart';
import '../../../core/ffi/scheduler_transport.dart';
import '../../../core/ffi/selected_repository_session.dart';
import '../../../core/ignore/ignore_problem.dart';
import '../../../core/notifications/local_notification_service.dart';
import '../../../core/platform/folder_display.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../dashboard/application/repository_browser_controller.dart';
import '../../dashboard/data/activity_ledger_service.dart';
import '../../dashboard/data/repository_config_service.dart';
import '../../dashboard/data/repository_metadata_cache_service.dart';
import '../../dashboard/domain/repository_config.dart';
import '../../dashboard/domain/snapshot_summary.dart';
import '../../permissions/application/folder_permissions_controller.dart';
import '../../permissions/application/notification_permission_controller.dart';
import '../../permissions/data/folder_permission_service.dart';
import '../../permissions/data/storage_access_service.dart';
import '../../permissions/domain/folder_access.dart';
import '../data/pending_backup_store.dart';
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

  /// Files the engine skipped inside readable sources, and the chosen folders
  /// that were empty (kept in the version when other folders had files).
  final int skippedCount;
  final List<BackupPathIssue> skipped;
  final List<String> emptySources;
  final bool allExcluded;
  final List<IgnoreProblem> ignoreProblems;

  /// Exact problem total when [ignoreProblems] is capped (contract section 5).
  final int? ignoreProblemsCount;

  /// Retry temporary failures on its own. Scheduled backups leave retries
  /// to the sync job queue, which owns their schedule.
  final bool autoRetry;

  /// True while the user paused the job. Its status stays
  /// [BackupQueueJobStatus.cancelled] as the closest existing UI state; the
  /// separate flag keeps pause distinct from Cancel, which drops the job.
  final bool paused;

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
    this.paused = false,
    this.error,
    this.skippedCount = 0,
    this.skipped = const [],
    this.emptySources = const [],
    this.allExcluded = false,
    this.ignoreProblems = const [],
    this.ignoreProblemsCount,
  });

  bool get hasSkippedFiles => skippedCount > 0;

  BackupQueueJob copyWith({
    BackupQueueJobStatus? status,
    BackupProgress? progress,
    String? snapshotId,
    Map<String, dynamic>? resultData,
    String? errorMessage,
    DateTime? finishedAt,
    int? attempt,
    DateTime? retryAt,
    bool? paused,
    Object? error,
    bool clearError = false,
    int? skippedCount,
    List<BackupPathIssue>? skipped,
    List<String>? emptySources,
    bool? allExcluded,
    List<IgnoreProblem>? ignoreProblems,
    int? ignoreProblemsCount,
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
    paused: paused ?? this.paused,
    error: error ?? this.error,
    skippedCount: skippedCount ?? this.skippedCount,
    skipped: skipped ?? this.skipped,
    emptySources: emptySources ?? this.emptySources,
    allExcluded: allExcluded ?? this.allExcluded,
    ignoreProblems: ignoreProblems ?? this.ignoreProblems,
    ignoreProblemsCount: ignoreProblemsCount ?? this.ignoreProblemsCount,
  );

  bool get isActive =>
      status == BackupQueueJobStatus.connecting ||
      status == BackupQueueJobStatus.archiving ||
      status == BackupQueueJobStatus.finalizing;

  bool get isTerminal =>
      !paused &&
      (status == BackupQueueJobStatus.succeeded ||
          status == BackupQueueJobStatus.failed ||
          status == BackupQueueJobStatus.cancelled);

  bool get isQueued => status == BackupQueueJobStatus.queued;

  /// Paused by the user; resumes on Resume or the next app launch.
  bool get isPaused => paused;

  /// Not started yet, or waiting out a retry: pausing or cancelling needs no
  /// engine.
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
    if (paused) {
      return 'Paused. Resume to continue; most data already uploaded is reused.';
    }
    if (status == BackupQueueJobStatus.cancelled) {
      return 'Cancelled. The next backup reuses what was already uploaded.';
    }
    if (errorMessage?.trim().isNotEmpty == true) {
      return errorMessage!.trim();
    }
    if (hasSkippedFiles && status == BackupQueueJobStatus.succeeded) {
      return 'Backed up, $skippedCount ${skippedCount == 1 ? 'file' : 'files'} skipped';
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

/// How often a manual backup waiting for the shared backup slot tries again.
@visibleForTesting
Duration backupSlotRetryInterval = const Duration(milliseconds: 200);

/// Wait before the first automatic retry.
@visibleForTesting
Duration backupFirstRetryDelay = const Duration(seconds: 30);

/// Wait before automatic retry [attempt] (1-based): 30 s, 1, 2, 4, 8 min.
Duration backupRetryDelay(int attempt) =>
    backupFirstRetryDelay * (1 << (attempt - 1).clamp(0, 4));

/// Thrown by [BackupQueueController.runAndWait] when the backup was cancelled
/// or dropped.
class BackupCancelledException implements Exception {
  const BackupCancelledException();

  @override
  String toString() => 'Backup cancelled';
}

/// Thrown by [BackupQueueController.runAndWait] when the backup was paused.
class BackupPausedException implements Exception {
  const BackupPausedException([this.jobId]);

  /// The paused job, to follow it with [BackupQueueController.waitFor] once
  /// it is resumed.
  final String? jobId;

  @override
  String toString() => 'Backup paused';
}

class BackupQueueController extends Notifier<BackupQueueState> {
  Timer? _progressTimer;
  Timer? _retryTimer;
  bool _processing = false;
  DateTime? _lastNotificationUpdateAt;
  FFIRepository? _activeRepo;
  final _cancelRequested = <String>{};
  final _pauseRequested = <String>{};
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
      await _recordPending(
        PendingBackup(
          id: id,
          repositoryId: repository.id,
          request: _jobById(id)?.request ?? request,
        ),
      );
    }
    return id;
  }

  /// Writes a job's resume record. The job may have settled while the record
  /// was being written, before the record existed; it is removed again then,
  /// so a finished or cancelled backup cannot resume.
  Future<void> _recordPending(PendingBackup backup) async {
    // A scheduled backup that was already open comes back through its own job.
    if (_jobById(backup.id)?.autoRetry == false) return;
    await _pending((store) => store.put(backup));
    final job = _jobById(backup.id);
    if (job == null || job.isTerminal) {
      await _pending((store) => store.remove(backup.id));
    }
  }

  /// Queues a backup and completes when it ends: with the finished job, or
  /// by throwing its error ([BackupCancelledException] once cancelled).
  /// Completing [cancelWhen] cancels it.
  Future<BackupQueueJob> runAndWait(
    BackupRequest request, {
    required RepositoryConfig repository,
    Future<void>? cancelWhen,
  }) async {
    final id = await _enqueue(request, repository, autoRetry: false);
    return waitFor(id, cancelWhen: cancelWhen);
  }

  /// Completes when the job ends, like [runAndWait].
  Future<BackupQueueJob> waitFor(
    String jobId, {
    Future<void>? cancelWhen,
  }) async {
    unawaited(cancelWhen?.then((_) => cancel(jobId)));
    final current = _jobById(jobId);
    if (current == null) throw const BackupCancelledException();
    final job = current.isTerminal || current.isPaused
        ? current
        : await _waiters
              .putIfAbsent(jobId, Completer<BackupQueueJob>.new)
              .future;
    if (job.isPaused) throw BackupPausedException(jobId);
    if (job.status == BackupQueueJobStatus.cancelled) {
      throw const BackupCancelledException();
    }
    if (job.status == BackupQueueJobStatus.failed) {
      throw job.error ?? StateError(job.statusMessage);
    }
    return job;
  }

  /// Pauses a job. The engine stops gracefully and keeps what it uploaded, so
  /// Resume (or the next app launch) continues cheaply.
  void pause(String jobId) {
    final job = _jobById(jobId);
    if (job == null || job.isTerminal || job.isPaused) return;
    // A user pause must not count towards the crash-loop guard.
    unawaited(_pending((store) => store.resetLaunches(jobId)));
    if (job.isPending) {
      final paused = _updateJob(
        jobId,
        status: BackupQueueJobStatus.cancelled,
        paused: true,
      );
      _completeWaiter(jobId, paused);
      return;
    }
    _pauseRequested.add(jobId);
    _cancelRequested.remove(jobId);
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
      unawaited(ref.read(icloudDownloadControllerProvider.notifier).cancel());
    }
    unawaited(_cancelEngineJob(jobId));
  }

  /// Pauses every pausable job (Pause all).
  void pauseAll() {
    for (final job in [...state.jobs]) {
      if (!job.isTerminal && !job.isPaused) pause(job.id);
    }
  }

  /// Resumes a paused job where it stopped.
  void resume(String jobId) {
    final job = _jobById(jobId);
    if (job == null || !job.isPaused) return;
    _updateJob(
      jobId,
      status: BackupQueueJobStatus.queued,
      paused: false,
      clearError: true,
      retryAt: null,
    );
    _ensureProcessing();
  }

  /// Drops a job: a pending or paused one at once, a running one through the
  /// engine. It never resumes; the next backup still reuses what it uploaded.
  void cancel(String jobId) {
    final job = _jobById(jobId);
    if (job == null || job.isTerminal) return;
    if (job.isPending || job.isPaused) {
      _updateJob(
        jobId,
        status: BackupQueueJobStatus.cancelled,
        paused: false,
        finishedAt: DateTime.now(),
      );
      unawaited(_settle(jobId));
      return;
    }
    _cancelRequested.add(jobId);
    _pauseRequested.remove(jobId);
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
      unawaited(ref.read(icloudDownloadControllerProvider.notifier).cancel());
    }
    unawaited(_cancelEngineJob(jobId));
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
        entry.request.copyWith(backupId: repository.id),
        repository,
        autoRetry: true,
      );
      await _recordPending(
        PendingBackup(
          id: id,
          repositoryId: repository.id,
          request: entry.request,
          launches: entry.launches + 1,
        ),
      );
    }
  }

  /// Adds a job and returns its id. An open job of the same backup and
  /// folders is returned instead of adding a second one, and resumed if it
  /// was paused.
  Future<String> _enqueue(
    BackupRequest request,
    RepositoryConfig repository, {
    required bool autoRetry,
  }) async {
    // Every runner sends the saved rules: Backup now, Retry, the manual queue
    // and the web Dart scheduler all pass through here.
    final effectiveRequest = request.copyWith(
      excludeRules: repository.excludeRules,
    );
    if (effectiveRequest.sources
        .map((path) => path.trim())
        .where((path) => path.isNotEmpty)
        .isEmpty) {
      throw const FfiException(
        'Select at least one source path',
        code: 'INVALID_INPUT',
      );
    }

    if (effectiveRequest.backupId.trim().isEmpty) {
      throw const FfiException(
        'No backup configured. Please choose a backup first.',
        code: 'INVALID_INPUT',
      );
    }

    final same = _requestKey(effectiveRequest);
    for (final open in state.jobs) {
      if (open.isTerminal ||
          open.repository.id != repository.id ||
          _cancelRequested.contains(open.id) ||
          _requestKey(open.request) != same) {
        continue;
      }
      if (open.isPaused) resume(open.id);
      return open.id;
    }

    final job = BackupQueueJob(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      repository: repository,
      request: effectiveRequest,
      status: BackupQueueJobStatus.queued,
      createdAt: DateTime.now(),
      autoRetry: autoRetry,
    );

    state = state.copyWith(jobs: [...state.jobs, job]);

    final notifications = ref.read(localNotificationServiceProvider);
    await notifications.showQueued(
      notificationId: _notificationIdFor(job.id),
      title: 'Backup queued',
      body: '${job.title} is waiting to run.',
    );

    _ensureProcessing();
    return job.id;
  }

  /// What makes two backups of one location the same work. Whether an
  /// unchanged backup saves a version does not.
  static String _requestKey(BackupRequest request) => jsonEncode(
    request.copyWith(skipIfUnchanged: false, jobId: '', backupId: '').toMap(),
  );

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
    try {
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
        // Only a queued job may take the backup slot. A due retry left as it is
        // would be picked again at once, forever.
        _updateJob(nextJob.id, status: BackupQueueJobStatus.queued);
        await _runJob(nextJob.id);
      }
    } finally {
      // Also after an error nobody expected: left set, no backup would start
      // again until the app restarts.
      _processing = false;
      if (ref.mounted) _scheduleRetryWakeup();
    }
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

  void _completeWaiter(String jobId, BackupQueueJob job) {
    final waiter = _waiters.remove(jobId);
    if (waiter != null && !waiter.isCompleted) waiter.complete(job);
  }

  /// A job reached a final state: wake its waiter, forget it for resume.
  Future<void> _settle(String jobId) async {
    _cancelRequested.remove(jobId);
    _pauseRequested.remove(jobId);
    final job = _jobById(jobId);
    if (job != null) _completeWaiter(jobId, job);
    await _removePending(jobId);
  }

  /// A finished backup must leave the resume list, or the next launch runs it
  /// again. One retry covers a failed write; a second failure is logged only.
  Future<void> _removePending(String jobId) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        await ref.read(pendingBackupStoreProvider).remove(jobId);
        return;
      } on Object catch (error) {
        if (attempt == 1) {
          debugPrint(
            '[BackupQueue] finished backup not removed from resume list: '
            '${error.runtimeType}',
          );
        }
      }
    }
  }

  Future<void> _pending(Future<void> Function(PendingBackupStore) op) async {
    try {
      await op(ref.read(pendingBackupStoreProvider));
    } on Object catch (error) {
      // Resume after a restart is best effort; the backup itself goes on. The
      // error type only: its text may name a path.
      debugPrint(
        '[BackupQueue] pending backup record skipped: ${error.runtimeType}',
      );
    }
  }

  Future<void> _runJob(String jobId) async {
    final scheduler = kIsWeb ? null : ref.read(schedulerTransportProvider);
    final repositoryId = _jobById(jobId)?.repository.id ?? '';
    var slotHeld = false;
    if (scheduler != null) {
      final bool acquired;
      try {
        acquired = await _acquireBackupSlot(scheduler, jobId);
      } on Object catch (error) {
        if (!ref.mounted) return;
        await _handleFailure(jobId, error, repositoryId);
        if (_jobById(jobId)?.isTerminal ?? true) await _settle(jobId);
        return;
      }
      if (!acquired) {
        if (!ref.mounted) return;
        final latest = _jobById(jobId);
        if (latest != null) {
          _completeWaiter(jobId, latest);
          if (latest.isTerminal) await _settle(jobId);
        }
        return;
      }
      slotHeld = true;
      if (!ref.mounted) {
        await _releaseBackupSlot(scheduler, jobId);
        return;
      }
    }
    try {
      await _runJobWithSlot(jobId);
    } finally {
      if (slotHeld && scheduler != null) {
        await _releaseBackupSlot(scheduler, jobId);
      }
    }
  }

  /// Waits for the shared Go backup slot without blocking the UI isolate.
  /// The job stays `queued` while waiting, and pause/cancel stops the wait
  /// before any engine call is made.
  Future<bool> _acquireBackupSlot(
    SchedulerTransport scheduler,
    String jobId,
  ) async {
    while (true) {
      if (!ref.mounted) return false;
      final job = _jobById(jobId);
      if (job == null ||
          job.isPaused ||
          job.status != BackupQueueJobStatus.queued ||
          _cancelRequested.contains(jobId) ||
          _pauseRequested.contains(jobId)) {
        return false;
      }
      try {
        final result = scheduler.acquireBackupSlot(jobId: jobId);
        if (result.acquired) return true;
      } on SchedulerException catch (error) {
        if (!error.isBackupBusy) rethrow;
      }
      await Future<void>.delayed(backupSlotRetryInterval);
    }
  }

  Future<void> _releaseBackupSlot(
    SchedulerTransport scheduler,
    String jobId,
  ) async {
    try {
      scheduler.releaseBackupSlot(jobId);
    } on SchedulerException catch (error) {
      if (!error.isNotOwner) {
        debugPrint('[BackupQueue] release slot failed: ${error.code}');
      }
    } on Object catch (error) {
      debugPrint('[BackupQueue] release slot failed: ${error.runtimeType}');
    }
  }

  Future<void> _cancelEngineJob(String jobId) async {
    if (kIsWeb) {
      await _activeRepo?.cancelBackup();
      return;
    }
    try {
      ref.read(schedulerTransportProvider).cancelBackupJob(jobId);
    } on SchedulerException catch (error) {
      if (error.code != SchedulerErrorCodes.notRunning) {
        debugPrint('[BackupQueue] cancel job failed: ${error.code}');
      }
    } on Object catch (error) {
      debugPrint('[BackupQueue] cancel job failed: ${error.runtimeType}');
    }
  }

  Future<void> _runJobWithSlot(String jobId) async {
    final repositorySessionFacade = ref.read(
      selectedRepositorySessionFacadeProvider,
    );
    final notificationService = ref.read(localNotificationServiceProvider);
    FFIRepository? connectedRepository;
    final repositoryId = _jobById(jobId)?.repository.id ?? '';
    final grantedAccess = <String>[];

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
      if (_pauseRequested.contains(jobId)) {
        throw const FfiException('backup paused', code: 'CANCELLED');
      }

      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
        final storage = await ref.read(storageAccessServiceProvider).status();
        if (!storage.isAllowed) {
          final folder = job.request.sources.isEmpty
              ? null
              : friendlyFolderName(job.request.sources.first);
          throw FfiException(
            'Allow access to your files to back up ${folder ?? 'your folders'}.',
            code: 'PERMISSION_DENIED',
          );
        }
      }

      var backupRequest = job.request.copyWith(
        jobId: jobId,
        excludePaths: excludeBackupLocation(
          job.request.excludePaths,
          backupPath: repoConfig.path,
          backupType: repoConfig.type,
        ),
      );
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
        final permissions = ref.read(
          folderPermissionsControllerProvider.notifier,
        );
        for (final source in job.request.sources) {
          if (await permissions.beginAccess(source)) {
            grantedAccess.add(source);
          }
        }
        if (_pauseRequested.contains(jobId) ||
            _cancelRequested.contains(jobId)) {
          throw const FfiException('backup cancelled', code: 'CANCELLED');
        }
        final IcloudDownloadResult downloaded;
        try {
          downloaded = await ref
              .read(icloudDownloadControllerProvider.notifier)
              .download(job.request.sources);
        } on IcloudDownloadException catch (error) {
          debugPrint('[BackupQueue] iCloud download failed: ${error.code}');
          throw const FfiException(
            'A chosen folder could not be read before the backup.',
            code: 'SOURCE_UNREADABLE',
          );
        }
        if (downloaded.cancelled ||
            _pauseRequested.contains(jobId) ||
            _cancelRequested.contains(jobId)) {
          throw const FfiException('backup cancelled', code: 'CANCELLED');
        }
        if (downloaded.failedPaths.isNotEmpty) {
          backupRequest = backupRequest.copyWith(
            preSkipped: [
              ...backupRequest.preSkipped,
              for (final path in downloaded.failedPaths)
                BackupPathIssue(path: path, reason: 'other'),
            ],
          );
        }
      }
      if (_pauseRequested.contains(jobId) || _cancelRequested.contains(jobId)) {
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

      final result = await repo.backup(backupRequest);
      final data = result.data;
      await _refreshProgress(jobId, repo, forceNotification: true);
      _stopProgressPolling();

      final snapshotId = result.snapshotId;
      final store = ref.read(repositoryMetadataStoreProvider);

      final postSteps = <({String label, Future<void> Function() action})>[];

      if (snapshotId != null &&
          snapshotId.isNotEmpty &&
          !result.snapshotSkipped) {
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
              ], repoConfig.id);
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

      for (var index = 0; index < postSteps.length; index++) {
        final step = postSteps[index];
        await _setManualProgressPhase(
          jobId,
          status: BackupQueueJobStatus.finalizing,
          phase: '${step.label} (${index + 1}/${postSteps.length})',
          notificationTitle: 'Finalizing backup',
        );
        // The version is saved. A local step that fails must not report the
        // backup as failed, or upload it again.
        try {
          await step.action();
        } on Object catch (error) {
          debugPrint(
            '[BackupQueue] "${step.label}" skipped: ${error.runtimeType}',
          );
        }
      }

      final progress = _jobById(jobId)?.progress ?? const BackupProgress();
      final finishedJob = _updateJob(
        jobId,
        status: BackupQueueJobStatus.succeeded,
        snapshotId: snapshotId,
        resultData: data,
        skippedCount: result.skippedCount,
        skipped: result.skipped,
        emptySources: result.emptySources,
        allExcluded: result.allExcluded,
        ignoreProblems: result.ignoreProblems,
        ignoreProblemsCount: result.ignoreProblemsCount,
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
      // The permission service records that the prompt was shown, so a
      // refusal reaches Settings' refused row.
      unawaited(
        ref
            .read(notificationPermissionControllerProvider.notifier)
            .requestPermission(),
      );
      final skippedFiles = finishedJob.hasSkippedFiles;
      final successTitle = skippedFiles
          ? 'Backed up, ${finishedJob.skippedCount} '
                '${finishedJob.skippedCount == 1 ? 'file' : 'files'} skipped'
          : finishedJob.snapshotSkipped
          ? 'Backup skipped'
          : 'Backup completed';
      final successDetail = skippedFiles
          ? finishedJob.repository.name
          : finishedJob.statusMessage;
      await notificationService.showResult(
        notificationId: _notificationIdFor(jobId),
        title: successTitle,
        body: successDetail,
        success: true,
      );
      await ref
          .read(activityLedgerServiceProvider)
          .record(
            repositoryId: repositoryId,
            kind: 'backup',
            status: skippedFiles || finishedJob.snapshotSkipped
                ? 'info'
                : 'success',
            title: successTitle,
            detail: successDetail,
            runComplete: true,
            ignoreProblems: finishedJob.ignoreProblems,
            ignoreProblemsCount: finishedJob.ignoreProblemsCount,
            skippedCount: finishedJob.skippedCount,
            skipped: finishedJob.skipped,
            emptySources: finishedJob.emptySources,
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
      if (grantedAccess.isNotEmpty && ref.mounted) {
        final permissions = ref.read(
          folderPermissionsControllerProvider.notifier,
        );
        for (final path in grantedAccess) {
          await permissions.endAccess(path);
        }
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
    final logDetail = error is FfiException
        ? '${error.code ?? 'FFI_ERROR'}${error.exitCode == null ? '' : ' (exit ${error.exitCode})'}'
        : error.runtimeType.toString();
    debugPrint('[BackupQueue] backup failed: $logDetail');
    final notificationService = ref.read(localNotificationServiceProvider);
    final job = _jobById(jobId)!;
    if (_pauseRequested.contains(jobId) && !_cancelRequested.contains(jobId)) {
      _pauseRequested.remove(jobId);
      final paused = _updateJob(
        jobId,
        status: BackupQueueJobStatus.cancelled,
        paused: true,
      );
      _completeWaiter(jobId, paused);
      await notificationService.showResult(
        notificationId: _notificationIdFor(jobId),
        title: 'Backup paused',
        body: '${job.title} is paused. Resume it to continue.',
        success: false,
      );
      return;
    }
    if (_cancelRequested.contains(jobId) ||
        (error is FfiException && error.isCancelled)) {
      _updateJob(
        jobId,
        status: BackupQueueJobStatus.cancelled,
        paused: false,
        finishedAt: DateTime.now(),
      );
      await notificationService.showResult(
        notificationId: _notificationIdFor(jobId),
        title: 'Backup cancelled',
        body:
            '${job.title} cancelled. The next backup reuses what was uploaded.',
        success: false,
      );
      return;
    }
    final attempt = job.attempt + 1;
    final sourceUnavailable =
        error is FfiException &&
        (error.code == 'SOURCE_UNREADABLE' || error.code == 'SOURCE_EMPTY');
    if (job.autoRetry &&
        !sourceUnavailable &&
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
    final failureCopy = uiErrorCopy(error);
    final permissionDenied =
        error is FfiException && error.code == 'PERMISSION_DENIED';
    final failureTitle = permissionDenied
        ? 'Backup stopped'
        : failureCopy.label ?? 'Backup failed';
    final failureBody = permissionDenied
        ? backupStoppedFileAccessNotificationCopy().message
        : failureCopy.title == null
        ? failedJob.statusMessage
        : failureCopy.message;
    final stopReason = error is FfiException
        ? switch (error.code) {
            'SOURCE_UNREADABLE' => "A folder can't be read",
            'SOURCE_EMPTY' =>
              error.allExcluded
                  ? 'No files left to back up'
                  : 'This folder has no files',
            'PERMISSION_DENIED' => 'File access is off',
            _ => failureCopy.title,
          }
        : failureCopy.title;
    await notificationService.showResult(
      notificationId: _notificationIdFor(jobId),
      title: failureTitle,
      body: failureBody,
      success: false,
    );
    await ref
        .read(activityLedgerServiceProvider)
        .record(
          repositoryId: repositoryId,
          kind: 'backup',
          status: 'error',
          title: failureTitle,
          detail: stopReason == null
              ? failedJob.statusMessage
              : '${job.repository.name} · $stopReason',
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
      if (_cancelRequested.contains(jobId) || _pauseRequested.contains(jobId)) {
        unawaited(_cancelEngineJob(jobId));
      }
      final progress = await repo.getBackupProgress();
      // Never attribute a scheduled or other job's engine progress to this
      // manual job.
      if (!kIsWeb && progress.jobId.isNotEmpty && progress.jobId != jobId) {
        return;
      }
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
    bool? paused,
    Object? error,
    bool clearError = false,
    int? skippedCount,
    List<BackupPathIssue>? skipped,
    List<String>? emptySources,
    bool? allExcluded,
    List<IgnoreProblem>? ignoreProblems,
    int? ignoreProblemsCount,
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
        paused: paused,
        error: error,
        clearError: clearError,
        skippedCount: skippedCount,
        skipped: skipped,
        emptySources: emptySources,
        allExcluded: allExcluded,
        ignoreProblems: ignoreProblems,
        ignoreProblemsCount: ignoreProblemsCount,
      );
      return updatedJob;
    }).toList();

    state = state.copyWith(jobs: jobs);
    return updatedJob;
  }

  int _notificationIdFor(String jobId) => jobId.hashCode & 0x7fffffff;
}
