import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/widgets/tone/tone_tokens.dart';
import '../../activity/application/activity_jobs.dart';
import '../domain/transfer_job.dart';
import '../domain/transfer_labels.dart';
import 'transfer_queue.dart';

part 'transfer_activity.g.dart';

/// Active transfer jobs as activity pill rows, so the pill shows them next to
/// backups and syncs.
@riverpod
List<ActivityJob> transferActivityJobs(Ref ref) {
  final jobs = ref.watch(transferQueueProvider).value ?? const [];
  final queue = ref.read(transferQueueProvider.notifier);
  return [
    for (final job in jobs)
      if (job.state.isActive)
        ActivityJob(
          id: 'transfer-${job.id}',
          role: job.state == TransferState.needsAnswer
              ? ToneRole.amber
              : ToneRole.device,
          icon: 'arrow-left-right',
          title: transferTitle(job),
          subtitle: transferStatusLine(job, pausing: queue.isPausing(job.id)),
          fraction:
              job.state == TransferState.running ||
                  job.state == TransferState.paused
              ? job.fraction
              : null,
          queued: job.state == TransferState.queued,
          paused: job.state == TransferState.paused,
          needsAnswer: job.state == TransferState.needsAnswer,
          onPause:
              job.kind.canPause &&
                  (job.state == TransferState.running ||
                      job.state == TransferState.queued)
              ? () => queue.pause(job.id)
              : null,
          onResume: job.state == TransferState.paused
              ? () => queue.resume(job.id)
              : null,
          onCancel: () => queue.cancel(job.id),
        ),
  ];
}
