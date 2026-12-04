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
import '../../dashboard/data/repository_metadata_cache_service.dart';
import '../../dashboard/domain/repository_config.dart';
import '../../dashboard/domain/snapshot_summary.dart';
import '../../settings/data/sync_preferences_service.dart';
import '../../sync/data/mirrored_repository_sync_service.dart';
import '../domain/backup_plan.dart';

enum BackupQueueJobStatus {
  queued,
  connecting,
  archiving,
  finalizing,
  succeeded,
  failed,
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
      case BackupQueueJobStatus.succeeded:
        return 'Completed';
      case BackupQueueJobStatus.failed:
        return 'Failed';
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
  });

  BackupQueueJob copyWith({
    BackupQueueJobStatus? status,
    BackupProgress? progress,
    String? snapshotId,
    Map<String, dynamic>? resultData,
    String? errorMessage,
    DateTime? finishedAt,
  }) => BackupQueueJob(
    id: id,
    repository: repository,
    request: request,
    status: status ?? this.status,
    progress: progress ?? this.progress,
    createdAt: createdAt,
    snapshotId: snapshotId ?? this.snapshotId,
    resultData: resultData ?? this.resultData,
    errorMessage: errorMessage ?? this.errorMessage,
    finishedAt: finishedAt ?? this.finishedAt,
  );

  bool get isActive =>
      status == BackupQueueJobStatus.connecting ||
      status == BackupQueueJobStatus.archiving ||
      status == BackupQueueJobStatus.finalizing;

  bool get isTerminal =>
      status == BackupQueueJobStatus.succeeded ||
      status == BackupQueueJobStatus.failed;

  bool get isQueued => status == BackupQueueJobStatus.queued;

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

class BackupQueueController extends Notifier<BackupQueueState> {
  Timer? _progressTimer;
  bool _processing = false;
  DateTime? _lastNotificationUpdateAt;

  @override
  BackupQueueState build() {
    ref.onDispose(() {
      _progressTimer?.cancel();
    });
    return const BackupQueueState();
  }

  Future<String> enqueue(
    BackupRequest request, {
    required RepositoryConfig repository,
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
      BackupQueueJob? nextJob;
      for (final job in state.jobs) {
        if (job.status == BackupQueueJobStatus.queued) {
          nextJob = job;
          break;
        }
      }

      if (nextJob == null) break;
      await _runJob(nextJob.id);
    }

    _processing = false;
  }

  Future<void> _runJob(String jobId) async {
    final repositorySessionFacade = ref.read(
      selectedRepositorySessionFacadeProvider,
    );
    final notificationService = ref.read(localNotificationServiceProvider);
    FFIRepository? connectedRepository;
    final repositoryId = _jobById(jobId)?.repository.id ?? '';

    _setActiveJob(jobId);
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
      final repoConfig = session.repository;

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
    } on FfiException catch (error) {
      debugPrint('[BackupQueue] backup failed: $error');
      final failedJob = _updateJob(
        jobId,
        status: BackupQueueJobStatus.failed,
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
    } catch (error) {
      debugPrint('[BackupQueue] backup failed: $error');
      final failedJob = _updateJob(
        jobId,
        status: BackupQueueJobStatus.failed,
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
    } finally {
      _stopProgressPolling();
      _setActiveJob(null);
      if (connectedRepository != null) {
        await connectedRepository.disconnect();
      }
    }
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
      );
      return updatedJob;
    }).toList();

    state = state.copyWith(jobs: jobs);
    return updatedJob;
  }

  int _notificationIdFor(String jobId) => jobId.hashCode & 0x7fffffff;
}
