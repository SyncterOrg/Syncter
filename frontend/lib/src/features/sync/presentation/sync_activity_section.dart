import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_icon.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_sidebar.dart';
import '../../../core/widgets/tone/tone_skeleton.dart';
import '../../../core/widgets/tone/tone_text.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../application/sync_job_queue.dart';
import '../domain/sync_types.dart';

/// The jobs this device has run, newest first, for Sync activity (S-29) and
/// the desktop Sync home / Folder sync "Sync activity" groups.
final syncJobHistoryProvider = FutureProvider<List<SyncJob>>((ref) {
  return ref.watch(syncJobQueueProvider).getJobHistory(limit: 50);
});

/// One readable sync job row: mode · trigger, outcome or percentage, and N2
/// progress while it runs.
class SyncJobRow extends StatelessWidget {
  const SyncJobRow({super.key, required this.job});

  final SyncJob job;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final failed =
        job.status == SyncJobStatus.failed || job.status == SyncJobStatus.dead;
    final active = job.status == SyncJobStatus.active;
    final status = _statusLabel(job);
    final detail = job.status == SyncJobStatus.done
        ? 'Completed${job.duration != null ? ' in ${job.duration!.inSeconds}s' : ''}'
        : active
        ? '${(job.progress * 100).clamp(0, 99).round()}%'
        : status;
    final icon = switch (job.status) {
      SyncJobStatus.failed || SyncJobStatus.dead => 'circle-alert',
      SyncJobStatus.done => 'circle-check',
      SyncJobStatus.paused => 'pause',
      SyncJobStatus.queued => 'clock',
      SyncJobStatus.active => 'refresh-ccw',
    };

    return ToneListRow(
      title: '${_modeLabel(job.syncMode)} · ${_triggerLabel(job.triggerType)}',
      subtitle: detail,
      leading: ToneIcon(
        icon,
        size: 24,
        role: failed ? ToneRole.rose : ToneRole.device,
        color: failed ? ToneRole.rose.accent(brightness) : context.mono.ink,
      ),
      danger: failed,
      progress: active ? job.progress.clamp(0.0, 1.0).toDouble() : null,
      height: 64,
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

/// The "Sync activity" section used on the desktop Sync home and Folder sync
/// boards: up to [limit] recent jobs from [syncJobHistoryProvider].
class SyncActivitySection extends ConsumerWidget {
  const SyncActivitySection({super.key, this.limit = 4});

  final int limit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final jobsAsync = ref.watch(syncJobHistoryProvider);
    return jobsAsync.when(
      loading: () => const ToneSidebarSection(
        title: 'Sync activity',
        child: ToneSkeleton(rows: 3),
      ),
      error: (_, _) => const ToneSidebarSection(
        title: 'Sync activity',
        child: ToneNote(
          'Sync activity could not be loaded. Check your connection and try again.',
        ),
      ),
      data: (jobs) => ToneSidebarSection(
        title: 'Sync activity',
        child: jobs.isEmpty
            ? const ToneNote('No sync jobs yet')
            : ToneGroupCard(
                children: [
                  for (final job in jobs.take(limit)) SyncJobRow(job: job),
                ],
              ),
      ),
    );
  }
}
