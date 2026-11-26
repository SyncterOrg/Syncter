import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../application/sync_job_queue.dart';
import '../domain/sync_types.dart';

/// A quiet, read-only view of the jobs this device has run.
///
/// The policy itself lives in [SyncPolicyScreen]; this screen answers "what
/// happened?" without the legacy AppBar and dead background-sync switch.
class SyncSettingsScreen extends ConsumerWidget {
  const SyncSettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final jobsAsync = ref.watch(_jobHistoryProvider);

    return QuietPage(
      maxWidth: 720,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          QuietHeader(
            title: 'Sync activity',
            subtitle: 'Recent jobs from this device.',
            onBack: () => Navigator.of(context).maybePop(),
          ),
          const SizedBox(height: 32),
          jobsAsync.when(
            data: (jobs) => jobs.isEmpty
                ? const QuietEmptyState(
                    title: 'No sync jobs yet',
                    body:
                        'Run a sync from a backup\'s sync policy. Recent '
                        'jobs will appear here.',
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const QuietSectionLabel('Recent jobs'),
                      for (final job in jobs.take(10)) _SyncJobRow(job: job),
                    ],
                  ),
            loading: () => const _SyncJobsSkeleton(),
            error: (error, _) => QuietEmptyState(
              title: 'Could not load sync jobs',
              body: uiErrorMessage(
                error,
                fallback:
                    'Sync activity could not be loaded. Check your connection '
                    'and try again.',
              ),
              action: QuietLink(
                label: 'Try again',
                onTap: () => ref.invalidate(_jobHistoryProvider),
              ),
            ),
          ),
          const SizedBox(height: 48),
        ],
      ),
    );
  }
}

class _SyncJobRow extends StatelessWidget {
  const _SyncJobRow({required this.job});

  final SyncJob job;

  @override
  Widget build(BuildContext context) {
    final status = _statusLabel(job);
    final detail = job.status == SyncJobStatus.done
        ? 'Completed${job.duration != null ? ' in ${job.duration!.inSeconds}s' : ''}'
        : job.status == SyncJobStatus.active
        ? '${(job.progress * 100).clamp(0, 99).round()}%'
        : status;

    return QuietRow(
      title: '${_modeLabel(job.syncMode)} · ${_triggerLabel(job.triggerType)}',
      subtitle: detail,
      leading: QuietIcon(
        job.status == SyncJobStatus.failed || job.status == SyncJobStatus.dead
            ? 'circle-alert'
            : job.status == SyncJobStatus.done
            ? 'circle-check'
            : 'refresh-ccw',
        size: 20,
        color:
            job.status == SyncJobStatus.failed ||
                job.status == SyncJobStatus.dead
            ? Theme.of(context).colorScheme.error
            : context.quietMuted,
      ),
      trailing: job.status == SyncJobStatus.active
          ? SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(
                value: job.progress.clamp(0.0, 1.0).toDouble(),
                strokeWidth: 2,
                semanticsLabel: 'Sync job progress',
              ),
            )
          : null,
      onTap: null,
    );
  }

  static String _modeLabel(SyncMode mode) => switch (mode) {
    SyncMode.backup => 'Backup',
    SyncMode.oneWay => 'One-way',
    SyncMode.twoWay => 'Two-way',
  };

  static String _triggerLabel(String trigger) => switch (trigger) {
    'scheduled' => 'Scheduled',
    'onFileChange' => 'File change',
    'onAppOpen' => 'App open',
    _ => 'Manual',
  };

  static String _statusLabel(SyncJob job) => switch (job.status) {
    SyncJobStatus.queued => 'Queued',
    SyncJobStatus.active => 'Running',
    SyncJobStatus.done => 'Completed',
    SyncJobStatus.failed => 'Failed',
    SyncJobStatus.dead => 'Failed permanently',
    SyncJobStatus.paused => 'Paused',
  };
}

class _SyncJobsSkeleton extends StatelessWidget {
  const _SyncJobsSkeleton();

  @override
  Widget build(BuildContext context) {
    final hair = context.quietHair;
    return Column(
      children: [
        for (var index = 0; index < 3; index++)
          Container(
            constraints: const BoxConstraints(minHeight: 56),
            padding: const EdgeInsets.symmetric(vertical: 14),
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: hair)),
            ),
            child: Row(
              children: [
                Container(
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(
                    color: hair,
                    borderRadius: BorderRadius.circular(6),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: index.isEven ? 156 : 128,
                        height: 12,
                        decoration: BoxDecoration(
                          color: hair,
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Container(
                        width: 84,
                        height: 10,
                        decoration: BoxDecoration(
                          color: hair,
                          borderRadius: BorderRadius.circular(5),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

final _jobHistoryProvider = FutureProvider<List<SyncJob>>((ref) {
  return ref.watch(syncJobQueueProvider).getJobHistory(limit: 50);
});
