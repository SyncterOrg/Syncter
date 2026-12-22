import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/database/app_database.dart';
import '../../../core/ffi/scheduler.dart';
import '../../../core/ffi/scheduler_state_controller.dart';
import '../../../core/ffi/scheduler_transport.dart';
import '../../../core/ffi/transfer_journal.dart';
import '../../../core/platform/folder_display.dart';
import '../../../core/platform_detection.dart';
import '../../../core/utils/transfer_formatters.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../backup/application/backup_queue_controller.dart';
import '../../dashboard/application/repository_browser_controller.dart';
import '../../dashboard/application/snapshot_version_controller.dart';
import '../../dashboard/domain/extract_progress.dart';
import '../../dashboard/domain/repository_config.dart';
import '../../folder_sync/application/folder_sync_runner.dart';
import '../../folder_sync/data/sync_pair_service.dart';
import '../../folder_sync/domain/sync_enums.dart';
import '../../restore/application/restore_controller.dart';
import '../../sync/application/maintenance_runner.dart';

part 'activity_jobs.g.dart';

/// One running or queued job, as the job pill, the job list and the Activity
/// screen draw it.
@immutable
class ActivityJob {
  const ActivityJob({
    required this.id,
    required this.role,
    required this.icon,
    required this.title,
    required this.subtitle,
    this.fraction,
    this.queued = false,
    this.paused = false,
    this.onPause,
    this.onResume,
    this.onCancel,
  });

  /// Stable identity across rebuilds and the job list.
  final String id;

  /// Role colour and glyph tile.
  final ToneRole role;

  /// Glyph name in `assets/icons/ui/`.
  final String icon;

  /// First line, e.g. "Backing up MacBook Pro".
  final String title;

  /// Second line, e.g. "214 of 1,180 files · 6 min left".
  final String subtitle;

  /// 0..1 progress; null when indeterminate or queued.
  final double? fraction;

  /// True when the job is waiting for an earlier one.
  final bool queued;

  /// True when the user paused the job. Resume continues it; Cancel drops it.
  final bool paused;

  /// Pause action, where the engine supports it.
  final Future<void> Function()? onPause;

  /// Resume action for a paused job.
  final Future<void> Function()? onResume;

  /// Cancel action, where the job can be stopped. Cancel drops the job.
  final Future<void> Function()? onCancel;

  bool get running => !queued && !paused;

  bool get canPause => onPause != null;

  bool get canResume => onResume != null;

  bool get canCancel => onCancel != null;

  ActivityJob copyWith({
    String? title,
    String? subtitle,
    double? fraction,
    bool clearFraction = false,
    bool? queued,
    bool? paused,
    Future<void> Function()? onPause,
    Future<void> Function()? onResume,
    Future<void> Function()? onCancel,
  }) {
    return ActivityJob(
      id: id,
      role: role,
      icon: icon,
      title: title ?? this.title,
      subtitle: subtitle ?? this.subtitle,
      fraction: clearFraction ? null : (fraction ?? this.fraction),
      queued: queued ?? this.queued,
      paused: paused ?? this.paused,
      onPause: onPause ?? this.onPause,
      onResume: onResume ?? this.onResume,
      onCancel: onCancel ?? this.onCancel,
    );
  }
}

/// Jobs registered directly by long operations (such as
/// `showCancellableProgress`) and by runners without a Riverpod state.
@Riverpod(keepAlive: true)
class RegisteredActivityJobs extends _$RegisteredActivityJobs {
  @override
  List<ActivityJob> build() => const [];

  void upsert(ActivityJob job) {
    final existing = state.indexWhere((item) => item.id == job.id);
    if (existing < 0) {
      state = [...state, job];
    } else {
      final next = [...state];
      next[existing] = job;
      state = next;
    }
  }

  void update(String id, ActivityJob Function(ActivityJob job) change) {
    final existing = state.indexWhere((item) => item.id == id);
    if (existing < 0) return;
    final next = [...state];
    next[existing] = change(next[existing]);
    state = next;
  }

  void remove(String id) {
    state = state.where((item) => item.id != id).toList(growable: false);
  }
}

/// Folder sync pairs are tracked by [FolderSyncRunner] without a state
/// provider. Watch the run ledger for a running run; only while one exists
/// sample it on a 2 s tick and keep the active pairs as jobs. The scheduler
/// and the command line write the same ledger, so their runs show here too.
/// A run whose heartbeat stopped was killed: it is closed, not shown.
@Riverpod(keepAlive: true)
class FolderSyncActivityJobs extends _$FolderSyncActivityJobs {
  Timer? _timer;
  StreamSubscription<dynamic>? _runsSubscription;
  bool _polling = false;
  bool _loggedFailure = false;
  bool _disposed = false;

  @override
  List<ActivityJob> build() {
    // Only watch the run ledger once the app database exists. Startup creates
    // it before the shell mounts; bare widget tests have no database, so no
    // platform channel is touched there.
    if (ref.exists(appDatabaseProvider)) {
      try {
        final database = ref.read(appDatabaseProvider);
        final query = database.select(database.syncRuns)
          ..where((table) => table.status.equals('running'));
        _runsSubscription = query.watch().listen(
          (rows) {
            if (rows.isEmpty) {
              _stopSampling();
            } else {
              _startSampling();
            }
          },
          onError: (Object error, StackTrace stackTrace) {
            // The database may not be ready yet (shell tests, startup).
            if (!_loggedFailure) {
              _loggedFailure = true;
              debugPrint(
                '[ActivityJobs] folder sync status unavailable: $error',
              );
            }
          },
          cancelOnError: true,
        );
        // A pair can also be left as syncing without a running run.
        Future.microtask(_poll);
      } on Object catch (error) {
        if (!_loggedFailure) {
          _loggedFailure = true;
          debugPrint('[ActivityJobs] folder sync status unavailable: $error');
        }
      }
    }
    ref.onDispose(() {
      _disposed = true;
      _timer?.cancel();
      _timer = null;
      final subscription = _runsSubscription;
      _runsSubscription = null;
      if (subscription != null) unawaited(subscription.cancel());
    });
    return const [];
  }

  void _startSampling() {
    if (_disposed || _timer != null) return;
    unawaited(_poll());
    _timer = Timer.periodic(
      const Duration(seconds: 2),
      (_) => unawaited(_poll()),
    );
  }

  void _stopSampling() {
    _timer?.cancel();
    _timer = null;
    if (_disposed) return;
    if (state.isNotEmpty) state = const [];
  }

  Future<void> _poll() async {
    if (_disposed || _polling) return;
    _polling = true;
    try {
      final service = ref.read(syncPairServiceProvider);
      final pairs = await service.all();
      final stored = await service.runningRuns();
      final runner = ref.read(folderSyncRunnerProvider);
      final live = {
        for (final run in stored)
          if (run.isLive) run.pairId,
      };
      final withRun = {for (final run in stored) run.pairId};
      for (final pair in pairs) {
        if (runner.isRunning(pair.id) || live.contains(pair.id)) continue;
        if (withRun.contains(pair.id) ||
            pair.status == SyncPairStatus.syncing ||
            pair.status == SyncPairStatus.scanning) {
          await service.settleKilledRuns(pair.id);
        }
      }
      final active = <ActivityJob>[
        for (final pair in pairs)
          if (runner.isRunning(pair.id) || live.contains(pair.id))
            ActivityJob(
              id: 'folder-sync-${pair.id}',
              role: ToneRole.violet,
              icon: 'arrow-left-right',
              title: pair.name,
              subtitle: 'Folder sync running',
              onCancel: () => runner.cancel(pair.id),
            ),
      ];
      _loggedFailure = false;
      if (_disposed) return;
      if (!_sameJobs(state, active)) state = active;
      if (active.isEmpty) _stopSampling();
    } on Object catch (error) {
      // The database or vault may not be ready yet (shell tests, startup).
      if (!_loggedFailure) {
        _loggedFailure = true;
        debugPrint('[ActivityJobs] folder sync sample skipped: $error');
      }
    } finally {
      _polling = false;
    }
  }

  static bool _sameJobs(List<ActivityJob> a, List<ActivityJob> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].id != b[i].id || a[i].title != b[i].title) return false;
    }
    return true;
  }
}

/// The maintenance step currently running, observed from the runner's
/// notifier so a check or cleanup appears in the pill, list and Activity screen while it runs.
@Riverpod(keepAlive: true)
class MaintenanceActivity extends _$MaintenanceActivity {
  @override
  MaintenanceJob? build() {
    final MaintenanceRunner runner;
    try {
      runner = ref.watch(maintenanceRunnerProvider);
    } on Object {
      // The vault or database is not ready yet (gate, startup, bare tests).
      return null;
    }
    void onChange() => state = runner.currentJob.value;
    runner.currentJob.addListener(onChange);
    ref.onDispose(() => runner.currentJob.removeListener(onChange));
    return runner.currentJob.value;
  }
}

/// Desktop reads waiting cleanups from the Go scheduler state: the scheduler
/// holds scheduler.lock there, so the Dart MaintenanceRunner never runs. Phones
/// keep the runner. One source per platform.
final waitingCleanupsFromSchedulerProvider = Provider<bool>(
  (ref) => !kIsWeb && isDesktopPlatform(),
);

/// Cleanups waiting for a backup or sync of their storage, shown in the Backup
/// queue and Activity until they run.
@Riverpod(keepAlive: true)
class WaitingCleanups extends _$WaitingCleanups {
  @override
  List<WaitingCleanup> build() {
    if (ref.watch(waitingCleanupsFromSchedulerProvider)) {
      final waiting = ref.watch(
        schedulerStateControllerProvider.select(
          (state) => state.waitingCleanups,
        ),
      );
      return [
        for (final entry in waiting)
          WaitingCleanup(id: entry.repositoryId, name: entry.name),
      ];
    }
    final MaintenanceRunner runner;
    try {
      runner = ref.watch(maintenanceRunnerProvider);
    } on Object {
      // The vault or database is not ready yet (gate, startup, bare tests).
      return const [];
    }
    void onChange() => state = _fromRunner(runner.waitingCleanups.value);
    runner.waitingCleanups.addListener(onChange);
    ref.onDispose(() => runner.waitingCleanups.removeListener(onChange));
    return _fromRunner(runner.waitingCleanups.value);
  }

  static List<WaitingCleanup> _fromRunner(List<RepositoryConfig> waiting) => [
    for (final config in waiting) WaitingCleanup.fromRepository(config),
  ];

  /// The × on a waiting cleanup: drops only that cleanup, at once.
  Future<void> cancel(WaitingCleanup cleanup) async {
    if (ref.read(waitingCleanupsFromSchedulerProvider)) {
      try {
        ref.read(schedulerTransportProvider).cancelWaitingCleanup(cleanup.id);
      } on SchedulerException catch (error) {
        debugPrint('[WaitingCleanups] cancel failed: ${error.code}');
        return;
      }
      await ref.read(schedulerStateControllerProvider.notifier).refresh();
      return;
    }
    final runner = ref.read(maintenanceRunnerProvider);
    for (final config in runner.waitingCleanups.value) {
      if (config.id == cleanup.id) {
        await runner.cancelWaitingCleanup(config);
      }
    }
  }
}

/// All running and queued jobs, running ones first.
@Riverpod(keepAlive: true)
class ActivityJobs extends _$ActivityJobs {
  @override
  List<ActivityJob> build() {
    final backupState = ref.watch(backupQueueControllerProvider);
    final restoreState = ref.watch(restoreControllerProvider);
    final restorePaused = ref.watch(restorePausedProvider);
    final extract = ref.watch(extractProgressControllerProvider);
    final extractPaused = ref.watch(extractPausedProvider);
    final registered = ref.watch(registeredActivityJobsProvider);
    final folderSync = ref.watch(folderSyncActivityJobsProvider);
    final maintenance = ref.watch(maintenanceActivityProvider);
    final waitingCleanups = ref.watch(waitingCleanupsProvider);

    final jobs = <ActivityJob>[];

    // Backups: the active run first, then queues and retry waitlist.
    final backupQueue = ref.read(backupQueueControllerProvider.notifier);
    final backupJobs = [
      for (final job in backupState.jobs)
        if (!job.isTerminal) job,
    ];
    backupJobs.sort((a, b) {
      if (a.id == backupState.activeJobId) return -1;
      if (b.id == backupState.activeJobId) return 1;
      return a.createdAt.compareTo(b.createdAt);
    });
    for (final job in backupJobs) {
      final progress = job.progress;
      final progressDetail = _progressDetail(
        filesDone: progress.filesDone,
        filesTotal: progress.totalFiles,
        bytesDone: progress.bytesDone,
        bytesTotal: progress.totalBytes,
      );
      final remaining = progress.secondsRemaining > 0
          ? '${(progress.secondsRemaining / 60).ceil()} min left'
          : null;
      final runningDetail = [
        if (progressDetail != null) progressDetail,
        if (remaining != null) remaining,
      ].join(' · ');
      final subtitle = job.isPending && !job.isPaused
          ? (job.status == BackupQueueJobStatus.waitingToRetry
                ? 'Waiting to retry'
                : 'Queued · starts after the current backup')
          : runningDetail;
      jobs.add(
        ActivityJob(
          id: 'backup-${job.id}',
          role: job.isActive || job.isPaused ? ToneRole.device : ToneRole.amber,
          icon: job.isActive || job.isPaused
              ? 'hard-drive-upload'
              : 'brush-cleaning',
          title: 'Backing up ${job.repository.name}',
          subtitle: subtitle.isEmpty ? job.status.label : subtitle,
          fraction: job.isActive || job.isPaused
              ? job.activeProgressValue
              : null,
          queued: job.isPending,
          paused: job.isPaused,
          onPause: job.isPaused ? null : () async => backupQueue.pause(job.id),
          onResume: job.isPaused
              ? () async => backupQueue.resume(job.id)
              : null,
          onCancel: () => Future<void>.sync(() => backupQueue.cancel(job.id)),
        ),
      );
    }

    // Restores and downloads: extract progress is richer than the controller
    // loading state, so prefer it and fall back to a generic restore job.
    // Paused states win over a last poll that still says active.
    if (extractPaused != null) {
      final count = extractPaused.paths.length;
      final detail = _transferDetail(extract);
      jobs.add(
        ActivityJob(
          id: 'extract',
          role: ToneRole.device,
          icon: 'download',
          title: count > 0
              ? 'Downloading $count ${count == 1 ? 'file' : 'files'}'
              : 'Downloading files',
          subtitle: detail ?? 'Paused',
          fraction: extract.bytesTotal > 0 ? extract.fraction : null,
          paused: true,
          onResume: () =>
              ref.read(extractProgressControllerProvider.notifier).resume(),
          onCancel: () =>
              ref.read(extractProgressControllerProvider.notifier).cancel(),
        ),
      );
    }
    if (restorePaused != null) {
      final archive =
          restorePaused.kind == TransferKinds.downloadArchive ||
          restorePaused.kind == TransferKinds.exportArchive;
      final detail = _transferDetail(extract);
      jobs.add(
        ActivityJob(
          id: 'restore',
          role: archive ? ToneRole.device : ToneRole.teal,
          icon: archive ? 'download' : 'rotate-ccw',
          title: archive
              ? 'Downloading version archive'
              : _restoreTitle(
                  repositoryId: restorePaused.repositoryId,
                  path: restorePaused.path,
                  paths: restorePaused.paths,
                ),
          subtitle: detail ?? 'Paused',
          fraction: extract.bytesTotal > 0 ? extract.fraction : null,
          paused: true,
          onResume: () => ref.read(restoreControllerProvider.notifier).resume(),
          onCancel: () => ref.read(restoreControllerProvider.notifier).cancel(),
        ),
      );
    }
    if (extractPaused == null && extract.active) {
      final filesText = extract.filesTotal > 0
          ? '${extract.filesFinished} of ${extract.filesTotal} files'
          : (extract.currentPath.isNotEmpty ? extract.currentPath : null);
      // Restores run through the restore controller; file-browser downloads
      // use extract alone and read as "Downloading N files".
      final downloading = !restoreState.isLoading;
      final count = extract.filesTotal;
      final restoreRequest = downloading ? null : _latestRestoreRequest();
      final archiveRestore =
          restoreRequest?.kind == TransferKinds.downloadArchive ||
          restoreRequest?.kind == TransferKinds.exportArchive;
      jobs.add(
        ActivityJob(
          id: 'extract',
          role: downloading || archiveRestore ? ToneRole.device : ToneRole.teal,
          icon: downloading || archiveRestore ? 'download' : 'rotate-ccw',
          title: !downloading
              ? archiveRestore
                    ? 'Downloading version archive'
                    : _restoreTitle(
                        repositoryId: restoreRequest?.repositoryId,
                        path: restoreRequest?.path ?? '',
                        paths: restoreRequest?.paths ?? const [],
                      )
              : count > 0
              ? 'Downloading $count ${count == 1 ? 'file' : 'files'}'
              : 'Downloading files',
          subtitle: filesText ?? 'Extracting files',
          fraction: extract.bytesTotal > 0 ? extract.fraction : null,
          onPause: downloading
              ? _selectionDownloadRunning()
                    ? () => ref
                          .read(extractProgressControllerProvider.notifier)
                          .pause()
                    : null
              : (restoreRequest?.pausable ?? false)
              ? () => ref.read(restoreControllerProvider.notifier).pause()
              : null,
          onCancel: downloading
              ? () => ref
                    .read(extractProgressControllerProvider.notifier)
                    .cancel()
              : () => ref.read(restoreControllerProvider.notifier).cancel(),
        ),
      );
    } else if (restorePaused == null && restoreState.isLoading) {
      final request = _latestRestoreRequest();
      final archiveRestore =
          request?.kind == TransferKinds.downloadArchive ||
          request?.kind == TransferKinds.exportArchive;
      jobs.add(
        ActivityJob(
          id: 'restore',
          role: archiveRestore ? ToneRole.device : ToneRole.teal,
          icon: archiveRestore ? 'download' : 'rotate-ccw',
          title: archiveRestore
              ? 'Downloading version archive'
              : _restoreTitle(
                  repositoryId: request?.repositoryId,
                  path: request?.path ?? '',
                  paths: request?.paths ?? const [],
                ),
          subtitle: 'Running in the background',
          onPause: (request?.pausable ?? false)
              ? () => ref.read(restoreControllerProvider.notifier).pause()
              : null,
          onCancel: () => ref.read(restoreControllerProvider.notifier).cancel(),
        ),
      );
    }

    if (maintenance != null) {
      final config = maintenance.repository;
      final (role, icon, title, subtitle) = switch (maintenance.kind) {
        MaintenanceJobKind.check => (
          ToneRole.cloud,
          'shield-check',
          'Health check · ${config.name}',
          'Checking…',
        ),
        MaintenanceJobKind.cleanup => (
          ToneRole.amber,
          'brush-cleaning',
          'Cleanup · ${config.name}',
          'Removing old versions…',
        ),
        MaintenanceJobKind.prune => (
          ToneRole.amber,
          'brush-cleaning',
          'Cleanup · ${config.name}',
          'Freeing space…',
        ),
        MaintenanceJobKind.unlock => (
          ToneRole.cloud,
          'shield-check',
          'Unlock backup · ${config.name}',
          'Removing locks…',
        ),
      };
      jobs.add(
        ActivityJob(
          id: 'maintenance-${maintenance.kind.name}-${config.id}',
          role: role,
          icon: icon,
          title: title,
          subtitle: subtitle,
          onCancel: maintenance.cancellable
              ? () => ref.read(maintenanceRunnerProvider).cancelCurrent()
              : null,
        ),
      );
    }

    for (final cleanup in waitingCleanups) {
      jobs.add(
        ActivityJob(
          id: 'cleanup-waiting-${cleanup.id}',
          role: ToneRole.amber,
          icon: 'brush-cleaning',
          title: 'Cleanup · ${cleanup.name}',
          subtitle: 'Queued · starts after the backup',
          queued: true,
          onCancel: () =>
              ref.read(waitingCleanupsProvider.notifier).cancel(cleanup),
        ),
      );
    }

    jobs.addAll(registered);
    jobs.addAll(folderSync);

    // Running jobs first, then paused, then queued (stable within a group).
    final ordered = [
      ...jobs.where((job) => job.running),
      ...jobs.where((job) => job.paused),
      ...jobs.where((job) => job.queued),
    ];
    return List.unmodifiable(ordered);
  }

  /// How far a transfer is, for the paused or running job line: the served
  /// file count when known, otherwise the copied bytes (for example
  /// "2.1 GB of 4.1 GB"). Null when the engine has reported nothing yet.
  String? _transferDetail(ExtractProgress progress) => _progressDetail(
    filesDone: progress.filesFinished,
    filesTotal: progress.filesTotal,
    bytesDone: progress.bytesWritten,
    bytesTotal: progress.bytesTotal,
  );

  static String? _progressDetail({
    required int filesDone,
    required int filesTotal,
    required int bytesDone,
    required int bytesTotal,
  }) {
    if (filesTotal > 0) return '$filesDone of $filesTotal files';
    if (bytesTotal > 0) {
      return '${TransferFormatters.formatBytes(bytesDone)} of '
          '${TransferFormatters.formatBytes(bytesTotal)}';
    }
    return null;
  }

  /// Opening or sharing one file has no journal entry and cannot pause.
  bool _selectionDownloadRunning() => TransferJournal.active.any(
    (entry) => entry.kind == TransferKinds.extractSelection,
  );

  TransferRequest? _latestRestoreRequest() {
    TransferRequest? found;
    for (final entry in TransferJournal.active) {
      if (entry.kind != TransferKinds.restore &&
          entry.kind != TransferKinds.restoreToDirectory &&
          entry.kind != TransferKinds.downloadArchive &&
          entry.kind != TransferKinds.exportArchive) {
        continue;
      }
      if (found == null || entry.createdAtMillis >= found.createdAtMillis) {
        found = entry;
      }
    }
    return found;
  }

  String _restoreTitle({
    required String? repositoryId,
    required String path,
    required List<String> paths,
  }) {
    if (paths.length == 1) {
      final folder = friendlyFolderName(paths.first);
      if (folder.isNotEmpty) return 'Restoring $folder';
    }
    final repositories =
        ref.watch(repositoriesProvider).asData?.value ??
        const <RepositoryConfig>[];
    RepositoryConfig? match;
    for (final repository in repositories) {
      if (repository.id == repositoryId ||
          (path.isNotEmpty && repository.path == path)) {
        match = repository;
        break;
      }
    }
    match ??= ref.watch(selectedRepositoryProvider).asData?.value;
    final name = match?.name.trim() ?? '';
    return 'Restoring ${name.isEmpty ? 'files' : name}';
  }

  /// Registers a long operation (e.g. repair or upgrade) as an activity job.
  void register(ActivityJob job) {
    ref.read(registeredActivityJobsProvider.notifier).upsert(job);
  }

  /// Replaces the registered job's fields while keeping its identity.
  void updateJob(String id, ActivityJob Function(ActivityJob job) change) {
    ref.read(registeredActivityJobsProvider.notifier).update(id, change);
  }

  /// Removes a registered job.
  void remove(String id) {
    ref.read(registeredActivityJobsProvider.notifier).remove(id);
  }
}

/// Number of running and queued jobs, for the Activity badge.
@Riverpod(keepAlive: true)
int activeJobCount(Ref ref) => ref.watch(activityJobsProvider).length;
