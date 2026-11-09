import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/sync_types.dart';
import '../application/sync_job_queue.dart';

class SyncSettingsScreen extends ConsumerWidget {
  const SyncSettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final jobsAsync = ref.watch(_jobHistoryProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Sync Settings')),
      body: ListView(
        children: [
          _section(
            context,
            'Background Sync',
            SwitchListTile(
              title: const Text('Enable background sync'),
              subtitle: const Text(
                'Automatically sync repositories in the background',
              ),
              value: true,
              onChanged: (_) {},
            ),
          ),
          _section(
            context,
            'Recent Sync Jobs',
            jobsAsync.when(
              data: (jobs) {
                if (jobs.isEmpty) {
                  return const Padding(
                    padding: EdgeInsets.all(16),
                    child: Text(
                      'No sync jobs yet. Configure a policy and tap "Sync Now".',
                    ),
                  );
                }
                final colorScheme = Theme.of(context).colorScheme;
                return Column(
                  children: jobs
                      .take(10)
                      .map((job) => _jobTile(job, colorScheme))
                      .toList(),
                );
              },
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => Center(child: Text('Error: $e')),
            ),
          ),
          _section(
            context,
            'Repositories',
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'Repository sync policies can be configured from the dashboard.',
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _section(BuildContext context, String title, Widget child) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
          child: Text(
            title,
            style: Theme.of(context).textTheme.titleMedium
                ?.copyWith(fontWeight: FontWeight.w600),
          ),
        ),
        child,
        const Divider(),
      ],
    );
  }

  Widget _jobTile(SyncJob job, ColorScheme colorScheme) {
    final statusColor = switch (job.status) {
      SyncJobStatus.done => colorScheme.onSurfaceVariant,
      SyncJobStatus.failed => colorScheme.error,
      SyncJobStatus.active => colorScheme.primary,
      SyncJobStatus.queued => colorScheme.onSurfaceVariant,
      SyncJobStatus.dead => colorScheme.error,
      SyncJobStatus.paused => colorScheme.outline,
    };

    return ListTile(
      leading: Icon(
        job.status == SyncJobStatus.done ? Icons.check_circle : Icons.sync,
        color: statusColor,
      ),
      title: Text('${job.syncMode.name} - ${job.triggerType}'),
      subtitle: Text(
        job.status == SyncJobStatus.done
            ? 'Completed${job.duration != null ? ' in ${job.duration!.inSeconds}s' : ''}'
            : job.status.name,
      ),
      trailing: job.progress > 0 && job.progress < 1
          ? SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(
                value: job.progress,
                strokeWidth: 2,
              ),
            )
          : null,
    );
  }
}

final _jobHistoryProvider = FutureProvider<List<SyncJob>>((ref) {
  return ref.watch(syncJobQueueProvider).getJobHistory(limit: 50);
});
