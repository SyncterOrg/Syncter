import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/folder_display.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/transfer_formatters.dart';
import '../../../core/widgets/tone/tone_banner.dart';
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_icon.dart';
import '../../../core/widgets/tone/tone_icon_button.dart';
import '../../../core/widgets/tone/tone_illustration.dart';
import '../../../core/widgets/tone/tone_progress.dart';
import '../../../core/widgets/tone/tone_section_header.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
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

  /// Draw the "Backup queue" section label with Clear finished. The queue
  /// sheet itself supplies its title in the sheet header.
  final bool showHeader;

  const BackupQueuePanel({
    super.key,
    this.compact = false,
    this.repositoryId,
    this.showEmptyState = false,
    this.onRetryJob,
    this.showHeader = true,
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
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 8),
        child: ToneEmptyState(
          subject: ToneIllustrationSubject.paused,
          title: 'Queue is empty',
          body: 'Backups you add to the queue appear here with live progress and failure details.',
        ),
      );
    }

    final hasTerminalJobs = jobs.any((job) => job.isTerminal);
    void clearFinished() =>
        ref.read(backupQueueControllerProvider.notifier).clearFinished();

    final rows = ToneGroupCard(
      children: [
        for (final job in jobs)
          _BackupQueueJobRow(
            job: job,
            compact: compact,
            onRetry: onRetryJob == null ? null : () => onRetryJob!(job),
            onCancel: () =>
                ref.read(backupQueueControllerProvider.notifier).cancel(job.id),
          ),
      ],
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showHeader)
          Padding(
            padding: EdgeInsets.only(bottom: compact ? 8 : 12),
            child: ToneSectionHeader(
              'Backup queue',
              actionLabel: hasTerminalJobs ? 'Clear finished' : null,
              onAction: hasTerminalJobs ? clearFinished : null,
            ),
          )
        else if (hasTerminalJobs)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Align(
              alignment: Alignment.centerRight,
              child: ToneButton(
                label: 'Clear finished',
                kind: ToneButtonKind.quiet,
                compact: true,
                onPressed: clearFinished,
              ),
            ),
          ),
        rows,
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
    final mono = context.mono;
    final brightness = Theme.of(context).brightness;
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

    final role = switch (job.status) {
      BackupQueueJobStatus.connecting ||
      BackupQueueJobStatus.archiving ||
      BackupQueueJobStatus.finalizing => ToneRole.device,
      BackupQueueJobStatus.queued ||
      BackupQueueJobStatus.waitingToRetry ||
      BackupQueueJobStatus.cancelled => ToneRole.amber,
      BackupQueueJobStatus.failed => ToneRole.rose,
      BackupQueueJobStatus.succeeded => ToneRole.green,
    };
    final icon = switch (job.status) {
      BackupQueueJobStatus.failed => 'circle-alert',
      BackupQueueJobStatus.succeeded => 'circle-check',
      BackupQueueJobStatus.cancelled => 'x',
      BackupQueueJobStatus.queued ||
      BackupQueueJobStatus.waitingToRetry => 'history',
      _ => 'hard-drive-upload',
    };
    final title = job.repository.name == job.title
        ? job.title
        : '${job.repository.name} · ${job.title}';

    final detailLines = <Widget>[];
    if (job.status == BackupQueueJobStatus.failed) {
      detailLines.add(
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            job.statusMessage,
            style: context.toneBody.copyWith(
              fontSize: 12,
              color: Theme.of(context).brightness == Brightness.dark
                  ? ToneRole.rose.start
                  : ToneRole.rose.end,
            ),
          ),
        ),
      );
      if (onRetry != null) {
        detailLines.add(
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: ToneButton(
                label: 'Retry backup',
                kind: ToneButtonKind.quiet,
                compact: true,
                onPressed: onRetry,
              ),
            ),
          ),
        );
      }
    } else if (job.isActive) {
      detailLines.add(
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: ToneProgressBar(
            value: hasProgress ? job.activeProgressValue : 0,
            indeterminate: !hasProgress,
            role: role,
            height: 4,
            backgroundColor: compact ? mono.surface : mono.sheet,
            semanticLabel: 'Backup progress for ${job.title}',
          ),
        ),
      );
      detailLines.add(
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            detailParts.isNotEmpty
                ? detailParts.join(' · ')
                : 'Preparing backup…',
            style: context.toneCaption.copyWith(color: mono.muted),
          ),
        ),
      );
      if (transferParts.isNotEmpty) {
        detailLines.add(
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(transferParts.join(' · '), style: context.toneCaption),
          ),
        );
      }
    } else if (job.status == BackupQueueJobStatus.waitingToRetry) {
      detailLines.add(
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            job.statusMessage,
            style: context.toneBody.copyWith(fontSize: 12.5),
          ),
        ),
      );
    } else if (job.isTerminal) {
      detailLines.add(
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(
            job.statusMessage,
            style: context.toneCaption.copyWith(
              color: job.status == BackupQueueJobStatus.succeeded
                  ? (brightness == Brightness.dark
                        ? ToneRole.green.start
                        : ToneRole.green.end)
                  : mono.muted,
            ),
          ),
        ),
      );
      if (job.status == BackupQueueJobStatus.cancelled && onRetry != null) {
        detailLines.add(
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Align(
              alignment: Alignment.centerLeft,
              child: ToneButton(
                label: 'Resume backup',
                kind: ToneButtonKind.quiet,
                compact: true,
                onPressed: onRetry,
              ),
            ),
          ),
        );
      }
    }

    final canCancel =
        job.isPending && job.status != BackupQueueJobStatus.finalizing ||
        (job.isActive && job.status != BackupQueueJobStatus.finalizing);

    final cancelButton = Semantics(
      button: true,
      label: 'Cancel',
      onTap: onCancel,
      excludeSemantics: true,
      child: ToneIconButton(
        icon: 'x',
        tooltip: 'Cancel',
        semanticLabel: 'Cancel',
        size: 30,
        iconSize: 14,
        onPressed: onCancel,
      ),
    );

    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (compact) ...[
              ToneTile(role: role, icon: icon, size: 40),
              const SizedBox(width: 12),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      title,
                      maxLines: compact ? 1 : 2,
                      overflow: TextOverflow.ellipsis,
                      style: context.toneRowTitle.copyWith(fontSize: 15),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${job.status.label} · ${_repositoryLocationLabel(job.repository)}',
                    maxLines: compact ? 1 : 2,
                    overflow: TextOverflow.ellipsis,
                    style: context.toneBody.copyWith(fontSize: 12.5),
                  ),
                ],
              ),
            ),
            if (canCancel) ...[const SizedBox(width: 8), cancelButton],
          ],
        ),
        ...detailLines,
      ],
    );

    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: 16,
        vertical: compact ? 12 : 14,
      ),
      child: content,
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
