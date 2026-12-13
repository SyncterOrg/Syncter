import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/folder_display.dart';
import '../../../core/utils/transfer_formatters.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../dashboard/domain/repository_config.dart';
import '../application/backup_queue_controller.dart';

class BackupQueuePanel extends ConsumerWidget {
  final bool compact;
  final String? repositoryId;

  /// Render a friendly empty state instead of collapsing to zero height.
  final bool showEmptyState;

  /// Optional retry handler for failed jobs. Repository detail leaves this
  /// unset; the backup screen wires it to re-queue the same request.
  final ValueChanged<BackupQueueJob>? onRetryJob;

  const BackupQueuePanel({
    super.key,
    this.compact = false,
    this.repositoryId,
    this.showEmptyState = false,
    this.onRetryJob,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final queueState = ref.watch(backupQueueControllerProvider);
    final jobs = repositoryId == null
        ? queueState.jobs
        : queueState.jobs
              .where((job) => job.repository.id == repositoryId)
              .toList();
    if (jobs.isEmpty) {
      if (!showEmptyState) return const SizedBox.shrink();
      return const QuietEmptyState(
        title: 'Queue is empty',
        body: 'Backups you add to the queue appear here with live progress and failure details.',
      );
    }

    final hasTerminalJobs = jobs.any((job) => job.isTerminal);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Room under the button above; label and link share one baseline.
        if (compact) const SizedBox(height: 18),
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Text(
                repositoryId == null ? 'Backup queue' : 'Backup progress',
                style: context.quietLabel.copyWith(
                  fontSize: 12,
                  color: context.quietFaint,
                ),
              ),
            ),
            if (hasTerminalJobs)
              QuietLink(
                label: 'Clear finished',
                onTap: () => ref
                    .read(backupQueueControllerProvider.notifier)
                    .clearFinished(),
              ),
          ],
        ),
        const SizedBox(height: 4),
        Container(
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: context.quietHair)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: jobs
                .map(
                  (job) => _BackupQueueJobRow(
                    job: job,
                    compact: compact,
                    onRetry: onRetryJob == null ? null : () => onRetryJob!(job),
                    onCancel: () => ref
                        .read(backupQueueControllerProvider.notifier)
                        .cancel(job.id),
                  ),
                )
                .toList(),
          ),
        ),
      ],
    );
  }
}

class _BackupQueueJobRow extends StatelessWidget {
  final BackupQueueJob job;
  final bool compact;
  final VoidCallback? onRetry;
  final VoidCallback onCancel;

  const _BackupQueueJobRow({
    required this.job,
    required this.compact,
    this.onRetry,
    required this.onCancel,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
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
      padding: EdgeInsets.symmetric(vertical: compact ? 12 : 14),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: context.quietHair)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            job.repository.name == job.title
                ? job.title
                : '${job.repository.name} · ${job.title}',
            style: context.quietTitle,
          ),
          const SizedBox(height: 4),
          Text(
            '${job.status.label} · ${_repositoryLocationLabel(job.repository)}',
            maxLines: compact ? 1 : 2,
            overflow: TextOverflow.ellipsis,
            style: context.quietBodySm,
          ),
          if (job.status == BackupQueueJobStatus.failed) ...[
            const SizedBox(height: 8),
            Text(
              job.statusMessage,
              style: context.quietBodySm.copyWith(color: colorScheme.error),
            ),
            if (onRetry != null) ...[
              const SizedBox(height: 4),
              Align(
                alignment: Alignment.centerLeft,
                child: QuietLink(label: 'Retry backup', onTap: onRetry),
              ),
            ],
          ] else if (job.isActive) ...[
            const SizedBox(height: 12),
            LinearProgressIndicator(
              value: hasProgress ? job.activeProgressValue : null,
              minHeight: 2,
              semanticsLabel: 'Backup progress for ${job.title}',
              semanticsValue: hasProgress ? '$percent%' : 'In progress',
            ),
            const SizedBox(height: 8),
            Text(
              detailParts.isNotEmpty
                  ? detailParts.join(' · ')
                  : 'Preparing backup…',
              style: context.quietBodySm,
            ),
            if (transferParts.isNotEmpty) ...[
              const SizedBox(height: 2),
              Text(transferParts.join(' · '), style: context.quietHint),
            ],
          ] else if (job.status == BackupQueueJobStatus.waitingToRetry) ...[
            const SizedBox(height: 8),
            Text(job.statusMessage, style: context.quietBodySm),
          ] else if (job.isTerminal) ...[
            const SizedBox(height: 6),
            Text(job.statusMessage, style: context.quietHint),
            if (job.status == BackupQueueJobStatus.cancelled &&
                onRetry != null) ...[
              const SizedBox(height: 4),
              Align(
                alignment: Alignment.centerLeft,
                child: QuietLink(label: 'Resume backup', onTap: onRetry),
              ),
            ],
          ],
          // Finalizing only saves the new version; stopping it then would
          // waste a finished upload.
          if (job.isPending ||
              (job.isActive &&
                  job.status != BackupQueueJobStatus.finalizing)) ...[
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerLeft,
              child: QuietLink(label: 'Cancel', onTap: onCancel),
            ),
          ],
        ],
      ),
    );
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

String _repositoryLocationLabel(RepositoryConfig repository) {
  final path = repository.path.trim();
  if (repository.type == 'local') return friendlyFolderPath(path);
  final remote = repository.remoteName.trim().isNotEmpty
      ? repository.remoteName.trim()
      : repository.type;
  return path.isEmpty ? remote : '$remote:$path';
}
