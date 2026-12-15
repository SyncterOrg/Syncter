import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/database/app_database.dart';
import '../../../core/ffi/repository.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../backup/application/backup_queue_controller.dart';
import '../../dashboard/application/snapshot_version_controller.dart';
import '../../folder_sync/application/folder_sync_runner.dart';
import '../../folder_sync/data/sync_pair_service.dart';
import '../../restore/application/restore_controller.dart';
import '../../sync/application/maintenance_runner.dart';

part 'activity_jobs.g.dart';

/// One running or queued job, as the N1 pill, the N1+ list and the Activity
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
    this.onPause,
    this.onCancel,
  });

  /// Stable identity across rebuilds and the N1+ list.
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

  /// Pause action, where the engine supports it.
  final Future<void> Function()? onPause;

  /// Cancel action, where the job can be stopped.
  final Future<void> Function()? onCancel;

  bool get running => !queued;

  bool get canPause => onPause != null;

  bool get canCancel => onCancel != null;

  ActivityJob copyWith({
    String? title,
    String? subtitle,
    double? fraction,
    bool clearFraction = false,
    bool? queued,
    Future<void> Function()? onPause,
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
      onPause: onPause ?? this.onPause,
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
/// sample the runner on a 2 s tick and keep the active pairs as jobs.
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
      final pairs = await ref.read(syncPairServiceProvider).all();
      final runner = ref.read(folderSyncRunnerProvider);
      final active = <ActivityJob>[
        for (final pair in pairs)
          if (runner.isRunning(pair.id))
            ActivityJob(
              id: 'folder-sync-${pair.id}',
              role: ToneRole.violet,
              icon: 'arrow-left-right',
              title: pair.name,
              subtitle: 'Folder sync running',
              onCancel: () async {
                try {
                  await runner.cancel(pair.id);
                } on FolderSyncException catch (error) {
                  debugPrint(
                    '[ActivityJobs] folder sync cancel failed: ${error.message}',
                  );
                }
              },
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
/// notifier so a check or cleanup appears in N1/N1+/N3 while it runs.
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

/// All running and queued jobs, running ones first.
@Riverpod(keepAlive: true)
class ActivityJobs extends _$ActivityJobs {
  @override
  List<ActivityJob> build() {
    final backupState = ref.watch(backupQueueControllerProvider);
    final restoreState = ref.watch(restoreControllerProvider);
    final extract = ref.watch(extractProgressControllerProvider);
    final registered = ref.watch(registeredActivityJobsProvider);
    final folderSync = ref.watch(folderSyncActivityJobsProvider);
    final maintenance = ref.watch(maintenanceActivityProvider);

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
      final filesText = progress.totalFiles > 0
          ? '${progress.filesDone} of ${progress.totalFiles} files'
          : null;
      final subtitle = job.isPending
          ? (job.status == BackupQueueJobStatus.waitingToRetry
                ? 'Waiting to retry'
                : 'Queued · starts after the current backup')
          : [
              if (filesText != null) filesText,
              if (progress.secondsRemaining > 0)
                '${(progress.secondsRemaining / 60).ceil()} min left',
            ].join(' · ');
      jobs.add(
        ActivityJob(
          id: 'backup-${job.id}',
          role: job.isActive ? ToneRole.device : ToneRole.amber,
          icon: job.isActive ? 'hard-drive-upload' : 'brush-cleaning',
          title: 'Backing up ${job.repository.name}',
          subtitle: subtitle.isEmpty ? job.status.label : subtitle,
          fraction: job.isActive ? job.activeProgressValue : null,
          queued: job.isPending,
          onCancel: () => Future<void>.sync(() => backupQueue.cancel(job.id)),
        ),
      );
    }

    // Restores and downloads: extract progress is richer than the controller
    // loading state, so prefer it and fall back to a generic restore job.
    if (extract.active) {
      final filesText = extract.filesTotal > 0
          ? '${extract.filesFinished} of ${extract.filesTotal} files'
          : (extract.currentPath.isNotEmpty ? extract.currentPath : null);
      // Restores run through the restore controller; file-browser downloads
      // use extract alone and read as "Downloading N files" (HO-6).
      final downloading = !restoreState.isLoading;
      final count = extract.filesTotal;
      jobs.add(
        ActivityJob(
          id: 'extract',
          role: downloading ? ToneRole.device : ToneRole.teal,
          icon: downloading ? 'download' : 'rotate-ccw',
          title: !downloading
              ? 'Restoring files'
              : count > 0
              ? 'Downloading $count ${count == 1 ? 'file' : 'files'}'
              : 'Downloading files',
          subtitle: filesText ?? 'Extracting files',
          fraction: extract.bytesTotal > 0 ? extract.fraction : null,
          onCancel: () async {
            await ref
                .read(ffiRepositoryProvider)
                .cancelOperation(EngineOperation.extract);
          },
        ),
      );
    } else if (restoreState.isLoading) {
      jobs.add(
        ActivityJob(
          id: 'restore',
          role: ToneRole.teal,
          icon: 'rotate-ccw',
          title: 'Restoring files',
          subtitle: 'Running in the background',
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

    jobs.addAll(registered);
    jobs.addAll(folderSync);

    // Running jobs first (stable within each group).
    final ordered = [
      ...jobs.where((job) => job.running),
      ...jobs.where((job) => job.queued),
    ];
    return List.unmodifiable(ordered);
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
