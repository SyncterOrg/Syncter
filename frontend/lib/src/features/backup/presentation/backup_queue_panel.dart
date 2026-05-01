import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/transfer_formatters.dart';
import '../application/backup_queue_controller.dart';

class BackupQueuePanel extends ConsumerWidget {
  final bool compact;
  final String? repositoryId;

  const BackupQueuePanel({super.key, this.compact = false, this.repositoryId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final queueState = ref.watch(backupQueueControllerProvider);
    final jobs = repositoryId == null
        ? queueState.jobs
        : queueState.jobs
              .where((job) => job.repository.id == repositoryId)
              .toList();
    if (jobs.isEmpty) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final queuedCount = jobs.where((job) => job.isQueued).length;
    final hasTerminalJobs = jobs.any((job) => job.isTerminal);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: cs.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.queue_rounded, color: cs.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  repositoryId == null ? 'Backup Queue' : 'Backup Progress',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (hasTerminalJobs)
                TextButton(
                  onPressed: () => ref
                      .read(backupQueueControllerProvider.notifier)
                      .clearFinished(),
                  child: const Text('Clear finished'),
                ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '${jobs.length} total • $queuedCount waiting',
            style: theme.textTheme.bodySmall?.copyWith(
              color: cs.onSurface.withValues(alpha: 0.65),
            ),
          ),
          const SizedBox(height: 12),
          ...jobs.map(
            (job) => Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _BackupQueueJobTile(job: job, compact: compact),
            ),
          ),
        ],
      ),
    );
  }
}

class _BackupQueueJobTile extends StatelessWidget {
  final BackupQueueJob job;
  final bool compact;

  const _BackupQueueJobTile({required this.job, required this.compact});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final appTheme = context.appTheme;
    final cs = theme.colorScheme;
    final statusColor = _statusColor(cs, appTheme);
    final percent = job.activeProgressPercent;
    final hasProgress =
        job.progress.totalBytes > 0 || job.progress.totalFiles > 0;
    final elapsed = _formatElapsed(job.progress.secondsElapsed);
    final detailParts = <String>[];
    final transferParts = <String>[];
    if (job.progress.phase.isNotEmpty) {
      detailParts.add(job.progress.phase);
    }
    if (hasProgress) {
      detailParts.add('$percent%');
    }
    if (job.progress.totalFiles > 0) {
      detailParts.add(
        '${job.progress.filesDone}/${job.progress.totalFiles} files',
      );
    }
    if (job.progress.hasByteProgress) {
      if (job.progress.totalBytes > 0) {
        transferParts.add(
          '${TransferFormatters.formatBytes(job.progress.bytesDone)} / ${TransferFormatters.formatBytes(job.progress.totalBytes)}',
        );
      } else {
        transferParts.add(
          TransferFormatters.formatBytes(job.progress.bytesDone),
        );
      }
    }
    if (job.progress.bytesPerSecond > 0) {
      transferParts.add(
        TransferFormatters.formatRate(job.progress.bytesPerSecond),
      );
    }
    if (job.progress.secondsRemaining > 0) {
      transferParts.add(
        'eta ${TransferFormatters.formatDurationSeconds(job.progress.secondsRemaining)}',
      );
    }
    if (elapsed.isNotEmpty) {
      detailParts.add(elapsed);
    }

    return Container(
      padding: EdgeInsets.all(compact ? 12 : 14),
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: statusColor.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      job.title,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      job.request.sources.join(' • '),
                      maxLines: compact ? 1 : 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: cs.onSurface.withValues(alpha: 0.65),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  job.status.label,
                  style: TextStyle(
                    color: statusColor,
                    fontWeight: FontWeight.w600,
                    fontSize: 12,
                  ),
                ),
              ),
            ],
          ),
          if (job.isActive) ...[
            const SizedBox(height: 10),
            LinearProgressIndicator(
              value: hasProgress ? job.activeProgressValue : null,
              minHeight: 8,
              borderRadius: BorderRadius.circular(999),
            ),
            const SizedBox(height: 8),
            Text(
              detailParts.isNotEmpty
                  ? detailParts.join(' • ')
                  : 'Preparing backup…',
              style: theme.textTheme.bodySmall?.copyWith(
                color: cs.onSurface.withValues(alpha: 0.7),
              ),
            ),
            if (transferParts.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                transferParts.join(' • '),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: cs.onSurface.withValues(alpha: 0.62),
                ),
              ),
            ],
          ] else ...[
            const SizedBox(height: 8),
            Text(
              job.statusMessage,
              style: theme.textTheme.bodySmall?.copyWith(
                color: cs.onSurface.withValues(alpha: 0.75),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Color _statusColor(ColorScheme cs, AppThemeTokens appTheme) {
    switch (job.status) {
      case BackupQueueJobStatus.queued:
        return cs.tertiary;
      case BackupQueueJobStatus.connecting:
      case BackupQueueJobStatus.archiving:
      case BackupQueueJobStatus.finalizing:
        return cs.primary;
      case BackupQueueJobStatus.succeeded:
        return appTheme.success;
      case BackupQueueJobStatus.failed:
        return cs.error;
    }
  }

  String _formatElapsed(int secondsElapsed) {
    if (secondsElapsed <= 0) return '';
    final duration = Duration(seconds: secondsElapsed);
    if (duration.inHours > 0) {
      final minutes = duration.inMinutes
          .remainder(60)
          .toString()
          .padLeft(2, '0');
      final seconds = duration.inSeconds
          .remainder(60)
          .toString()
          .padLeft(2, '0');
      return 'elapsed ${duration.inHours}:$minutes:$seconds';
    }
    if (duration.inMinutes > 0) {
      final seconds = duration.inSeconds
          .remainder(60)
          .toString()
          .padLeft(2, '0');
      return 'elapsed ${duration.inMinutes}:$seconds';
    }
    return 'elapsed ${duration.inSeconds}s';
  }
}
