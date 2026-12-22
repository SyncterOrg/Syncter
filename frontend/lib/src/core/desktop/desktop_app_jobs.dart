import '../../features/activity/application/activity_jobs.dart';
import '../../features/backup/application/backup_queue_controller.dart';
import '../ffi/scheduler.dart';
import 'desktop_shell.dart';

/// [state] with the backups a person started in the app. The scheduler knows
/// only that they hold its slot: their names, progress and pauses live in the
/// app's own queue.
SchedulerState withAppBackups(SchedulerState state, BackupQueueState queue) {
  final job = queue.activeJob;
  final paused = queue.jobs.where((job) => job.isPaused);
  if (job == null && paused.isEmpty) return state;
  return SchedulerState(
    running: state.running,
    mode: state.mode,
    lease: state.lease,
    vault: state.vault,
    active: job == null
        ? state.active
        : SchedulerActive(
            kind: 'backup',
            jobId: job.id,
            pairId: '',
            repositoryId: job.repository.id,
            title: job.repository.name,
            status: job.isPaused ? 'paused' : 'active',
            progress: job.activeProgressValue,
            filesDone: job.progress.filesDone,
            filesTotal: job.progress.totalFiles,
            bytesDone: job.progress.bytesDone,
            bytesTotal: job.progress.totalBytes,
            paused: job.isPaused,
          ),
    queued: state.queued,
    paused: [
      ...state.paused,
      for (final job in paused)
        SchedulerJobSummary(
          jobId: job.id,
          repositoryId: job.repository.id,
          repositoryName: job.repository.name,
          triggerType: 'manual',
          status: 'paused',
          progress: job.activeProgressValue,
          createdAt: job.createdAt.millisecondsSinceEpoch,
          errorMessage: '',
        ),
    ],
    permissionBlocked: state.permissionBlocked,
    lastError: state.lastError,
    waitingCleanups: state.waitingCleanups,
  );
}

/// What a quit would interrupt in the app itself: a recovery, a download, a
/// sync or another long job. Null when none runs.
RunningWork? runningWorkFromJobs(List<ActivityJob> jobs) {
  final running = jobs.where((job) => job.running).firstOrNull;
  if (running == null) return null;
  final fraction = running.fraction;
  final at = fraction == null
      ? running.title
      : '${running.title.replaceFirst('Restoring ', '')} is at '
            '${(fraction * 100).round()}%';
  if (running.icon == 'rotate-ccw') {
    return RunningWork(
      headline: 'A recovery is running',
      body:
          "$at. If you quit, it stops now. You'll need to start the recovery "
          'again.',
    );
  }
  if (running.icon == 'download') {
    return RunningWork(
      headline: 'A download is running',
      body:
          "$at. If you quit, it stops now. You'll need to start the download "
          'again.',
    );
  }
  if (running.id.startsWith('folder-sync-')) {
    return RunningWork(
      headline: 'A folder sync is running',
      body:
          '${running.title} is syncing. If you quit, it stops now and goes on '
          'when you start Syncter again.',
    );
  }
  return RunningWork(
    headline: 'A job is running',
    body: '$at. If you quit, it stops now.',
  );
}
