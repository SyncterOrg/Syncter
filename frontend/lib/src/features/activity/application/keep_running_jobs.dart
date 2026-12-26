import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/ffi/scheduler_state_controller.dart';
import '../../../core/platform/keep_running.dart';
import '../../backup/application/backup_queue_controller.dart';
import '../../files/application/transfer_activity.dart';
import 'activity_jobs.dart';

part 'keep_running_jobs.g.dart';

/// The next job of a queue starts within this time. Android does not let an app
/// in the background ask again.
const _betweenJobs = Duration(seconds: 5);

/// Tells the phone about the running job, so that it does not stop Syncter
/// halfway. Lives as long as somebody listens.
@riverpod
void keepRunningJobs(Ref ref) {
  final phone = ref.watch(keepRunningProvider);
  (String, int?)? told;
  Timer? ending;
  ref.onDispose(() => ending?.cancel());

  (String, double?)? work() {
    final jobs = [
      ...ref.read(activityJobsProvider),
      ...ref.read(transferActivityJobsProvider),
    ];
    // A backup that tries again in a few minutes must not be stopped until then.
    final waiting = {
      for (final job in ref.read(backupQueueControllerProvider).jobs)
        if (job.status == BackupQueueJobStatus.waitingToRetry)
          'backup-${job.id}',
    };
    final job =
        jobs.where((job) => job.running && !job.needsAnswer).firstOrNull ??
        jobs.where((job) => waiting.contains(job.id)).firstOrNull;
    if (job != null) return (job.title, job.fraction);
    // Scheduled work runs in the engine. The app's own backup has no title here.
    final scheduled = ref.read(schedulerStateControllerProvider).active;
    if (scheduled == null || scheduled.paused || scheduled.title.isEmpty) {
      return null;
    }
    return (
      scheduled.isBackup ? 'Backing up ${scheduled.title}' : scheduled.title,
      scheduled.progress > 0 ? scheduled.progress : null,
    );
  }

  void tell() {
    final job = work();
    final fraction = job?.$2;
    final now = job == null
        ? null
        : (job.$1, fraction == null ? null : (fraction * 100).round());
    if (now == told) return;
    told = now;
    ending?.cancel();
    if (now == null) {
      ending = Timer(_betweenJobs, () => unawaited(phone.set(null)));
    } else {
      unawaited(phone.set(now.$1, percent: now.$2));
    }
  }

  ref.listen(activityJobsProvider, (_, _) => tell());
  ref.listen(transferActivityJobsProvider, (_, _) => tell());
  ref.listen(schedulerStateControllerProvider, (_, _) => tell());
  // Android may have refused or ended it. With the app open it can start again.
  final lifecycle = AppLifecycleListener(
    onResume: () {
      told = null;
      tell();
    },
  );
  ref.onDispose(lifecycle.dispose);
  tell();
}
