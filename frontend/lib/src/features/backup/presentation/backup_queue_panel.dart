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
import '../../../core/widgets/tone/tone_sheet.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../activity/application/activity_jobs.dart';
import '../../dashboard/domain/repository_config.dart';
import '../../sync/application/maintenance_runner.dart';
import '../application/backup_queue_controller.dart';
import '../../activity/application/inline_jobs.dart';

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
    final waitingCleanups = [
      for (final cleanup in ref.watch(waitingCleanupsProvider))
        if (repositoryId == null || cleanup.id == repositoryId) cleanup,
    ];
    final jobs = repositoryId == null
        ? queueState.jobs
        : queueState.jobs
              .where((job) => job.repository.id == repositoryId)
              .toList();
    if (jobs.isEmpty && waitingCleanups.isEmpty) {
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

    // A waiting cleanup sits under the last unfinished backup of its storage,
    // or at the end when only a sync holds the storage.
    int lastActiveIndexOf(String repositoryId) => jobs.lastIndexWhere(
      (job) => !job.isTerminal && job.repository.id == repositoryId,
    );
    final rows = ToneGroupCard(
      children: [
        for (final (index, job) in jobs.indexed) ...[
          _BackupQueueJobRow(
            job: job,
            compact: compact,
            onRetry: onRetryJob == null ? null : () => onRetryJob!(job),
            onResume: () =>
                ref.read(backupQueueControllerProvider.notifier).resume(job.id),
            onCancel: () =>
                ref.read(backupQueueControllerProvider.notifier).cancel(job.id),
          ),
          for (final cleanup in waitingCleanups)
            if (lastActiveIndexOf(cleanup.id) == index)
              _WaitingCleanupRow(
                cleanup: cleanup,
                onCancel: () =>
                    ref.read(waitingCleanupsProvider.notifier).cancel(cleanup),
              ),
        ],
        for (final cleanup in waitingCleanups)
          if (lastActiveIndexOf(cleanup.id) < 0)
            _WaitingCleanupRow(
              cleanup: cleanup,
              onCancel: () =>
                  ref.read(waitingCleanupsProvider.notifier).cancel(cleanup),
            ),
      ],
    );

    final inlineIds = <String>[
      for (final job in jobs)
        if (!job.isTerminal) 'backup-${job.id}',
    ];
    return InlineJobRegistration(
      jobIds: inlineIds,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (showHeader)
            Padding(
              padding: EdgeInsets.only(bottom: hasTerminalJobs ? 2 : 8),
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
                  height: 32,
                  onPressed: clearFinished,
                ),
              ),
            ),
          rows,
        ],
      ),
    );
  }
}

/// The queued cleanup row: amber tile, "Cleanup · {backup}",
/// and the same small Cancel as a running backup row. Cancel
/// removes only this cleanup, at once.
class _WaitingCleanupRow extends StatelessWidget {
  final WaitingCleanup cleanup;
  final VoidCallback onCancel;

  const _WaitingCleanupRow({required this.cleanup, required this.onCancel});

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final wide = MediaQuery.sizeOf(context).width >= toneSheetBreakpoint;
    return Padding(
      // 56 px on phones, 64 px on desktop, as the design draws the row.
      padding: EdgeInsets.fromLTRB(16, wide ? 12 : 8, 16, wide ? 12 : 8),
      child: Row(
        children: [
          ToneTile(role: ToneRole.amber, icon: 'brush-cleaning', size: 40),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Cleanup · ${cleanup.name}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: 'Inter',
                    fontSize: 15,
                    height: 20 / 15,
                    fontWeight: FontWeight.w600,
                    color: mono.ink,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  'Queued · starts after the backup',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: 'Inter',
                    fontSize: 12.5,
                    height: 17 / 12.5,
                    color: mono.muted,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Semantics(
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
          ),
        ],
      ),
    );
  }
}

class _BackupQueueJobRow extends StatelessWidget {
  final BackupQueueJob job;
  final bool compact;
  final VoidCallback? onRetry;
  final VoidCallback onResume;
  final VoidCallback onCancel;

  const _BackupQueueJobRow({
    required this.job,
    required this.compact,
    this.onRetry,
    required this.onResume,
    required this.onCancel,
  });

  @override
  Widget build(BuildContext context) {
    if (compact) return _compactRow(context);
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

    final role = job.isPaused
        ? ToneRole.amber
        : switch (job.status) {
            BackupQueueJobStatus.connecting ||
            BackupQueueJobStatus.archiving ||
            BackupQueueJobStatus.finalizing => ToneRole.device,
            BackupQueueJobStatus.queued ||
            BackupQueueJobStatus.waitingToRetry ||
            BackupQueueJobStatus.cancelled => ToneRole.amber,
            BackupQueueJobStatus.failed => ToneRole.rose,
            BackupQueueJobStatus.succeeded => ToneRole.green,
          };
    final icon = job.isPaused
        ? 'pause'
        : switch (job.status) {
            BackupQueueJobStatus.failed => 'circle-alert',
            BackupQueueJobStatus.succeeded => 'circle-check',
            BackupQueueJobStatus.cancelled => 'x',
            BackupQueueJobStatus.queued ||
            BackupQueueJobStatus.waitingToRetry => 'history',
            _ => 'hard-drive-upload',
          };
    final statusLabel = job.isPaused ? 'Paused' : job.status.label;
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
                height: 34,
                onPressed: onRetry,
              ),
            ),
          ),
        );
      }
    } else if (job.isPaused) {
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
            job.statusMessage,
            style: context.toneCaption.copyWith(color: mono.muted),
          ),
        ),
      );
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
                height: 34,
                onPressed: onRetry,
              ),
            ),
          ),
        );
      }
    }

    final canCancel =
        job.isPaused ||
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
    final resumeButton = Semantics(
      button: true,
      label: 'Resume backup',
      onTap: onResume,
      excludeSemantics: true,
      child: ToneIconButton(
        icon: 'play',
        tooltip: 'Resume backup',
        semanticLabel: 'Resume backup',
        size: 30,
        iconSize: 14,
        onPressed: onResume,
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
                    '$statusLabel · ${_repositoryLocationLabel(job.repository)}',
                    maxLines: compact ? 1 : 2,
                    overflow: TextOverflow.ellipsis,
                    style: context.toneBody.copyWith(fontSize: 12.5),
                  ),
                ],
              ),
            ),
            if (job.isPaused) ...[
              const SizedBox(width: 8),
              resumeButton,
              const SizedBox(width: 4),
              cancelButton,
            ] else if (canCancel) ...[
              const SizedBox(width: 8),
              cancelButton,
            ],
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

  /// The design's queue row: tile, title, the files-and-time
  /// line, progress beneath it and Cancel at the right — 56 px on phones,
  /// 64 px on desktop.
  Widget _compactRow(BuildContext context) {
    final mono = context.mono;
    final wide = MediaQuery.sizeOf(context).width >= toneSheetBreakpoint;
    final role = job.isPaused
        ? ToneRole.amber
        : switch (job.status) {
            BackupQueueJobStatus.connecting ||
            BackupQueueJobStatus.archiving ||
            BackupQueueJobStatus.finalizing => ToneRole.device,
            BackupQueueJobStatus.queued ||
            BackupQueueJobStatus.waitingToRetry ||
            BackupQueueJobStatus.cancelled => ToneRole.amber,
            BackupQueueJobStatus.failed => ToneRole.rose,
            BackupQueueJobStatus.succeeded => ToneRole.green,
          };
    final icon = job.isPaused
        ? 'pause'
        : switch (job.status) {
            BackupQueueJobStatus.failed => 'circle-alert',
            BackupQueueJobStatus.succeeded => 'circle-check',
            BackupQueueJobStatus.cancelled => 'x',
            BackupQueueJobStatus.queued ||
            BackupQueueJobStatus.waitingToRetry => 'history',
            _ => 'hard-drive-upload',
          };
    final active = job.isActive;
    final title = active
        ? 'Backing up ${job.repository.name}'
        : '${job.repository.name} · ${job.title}';
    final sub = active
        ? _activeSub(job)
        : job.status == BackupQueueJobStatus.queued
        ? 'Queued · starts after the backup'
        : job.statusMessage;
    final hasProgress =
        job.progress.totalBytes > 0 || job.progress.totalFiles > 0;
    final showBar = active || job.isPaused;
    final canCancel =
        job.isPaused ||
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
    final resumeButton = Semantics(
      button: true,
      label: 'Resume backup',
      onTap: onResume,
      excludeSemantics: true,
      child: ToneIconButton(
        icon: 'play',
        tooltip: 'Resume backup',
        semanticLabel: 'Resume backup',
        size: 30,
        iconSize: 14,
        onPressed: onResume,
      ),
    );
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            ToneTile(role: role, icon: icon, size: 40),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: 'Inter',
                      fontSize: 15,
                      height: 20 / 15,
                      fontWeight: FontWeight.w600,
                      color: mono.ink,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    sub,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: 'Inter',
                      fontSize: 12.5,
                      height: 17 / 12.5,
                      color: mono.muted,
                    ),
                  ),
                ],
              ),
            ),
            if (job.isPaused) ...[
              const SizedBox(width: 8),
              resumeButton,
              const SizedBox(width: 4),
              cancelButton,
            ] else if (canCancel) ...[
              const SizedBox(width: 8),
              cancelButton,
            ],
          ],
        ),
        if (showBar) ...[
          SizedBox(height: wide ? 3 : 0),
          ToneProgressBar(
            value: hasProgress ? job.activeProgressValue : 0,
            indeterminate: !hasProgress,
            role: role,
            height: 4,
            backgroundColor: mono.surface,
            semanticLabel: 'Backup progress for ${job.title}',
          ),
        ],
      ],
    );
    return Padding(
      // Rows without a bar (queued) fill the same height with padding.
      padding: EdgeInsets.fromLTRB(
        16,
        wide ? 12 : 8,
        16,
        showBar ? (wide ? 5 : 4) : (wide ? 12 : 8),
      ),
      child: content,
    );
  }

  /// Design line for a running backup: "214 of 1,180 files · 6 min left".
  static String _activeSub(BackupQueueJob job) {
    final parts = <String>[
      if (job.progress.totalFiles > 0)
        '${_grouped(job.progress.filesDone)} of '
            '${_grouped(job.progress.totalFiles)} files',
      if (job.progress.secondsRemaining > 0)
        '${(job.progress.secondsRemaining / 60).ceil()} min left',
    ];
    if (parts.isNotEmpty) return parts.join(' · ');
    if (job.progress.phase.isNotEmpty) return job.progress.phase;
    return 'Preparing backup…';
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

/// Design copy groups thousands: "214 of 1,180 files".
String _grouped(int value) => value.toString().replaceAllMapped(
  RegExp(r'\B(?=(\d{3})+(?!\d))'),
  (match) => ',',
);

String _repositoryLocationLabel(RepositoryConfig repository) {
  final path = repository.path.trim();
  if (repository.type == 'local') return friendlyFolderPath(path);
  final remote = repository.remoteName.trim().isNotEmpty
      ? repository.remoteName.trim()
      : repository.type;
  return path.isEmpty ? remote : '$remote:$path';
}
