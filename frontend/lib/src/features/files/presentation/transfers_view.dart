import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/widgets/quiet_ui.dart';
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_icon_button.dart';
import '../../../core/widgets/tone/tone_illustration.dart';
import '../../../core/widgets/tone/tone_pushed_header.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../application/transfer_queue.dart';
import '../domain/transfer_job.dart';
import '../domain/transfer_labels.dart';
import 'clash_prompt.dart';
import 'files_errors.dart';
import 'files_widgets.dart';

/// Key of the Transfers list (tests).
const transfersListKey = ValueKey<String>('files.transfers');

/// Transfers: every job with its progress and controls, plus Pause all,
/// Resume all and Clear finished.
class TransfersView extends ConsumerWidget {
  const TransfersView({super.key, required this.desktop});

  /// Desktop shows the title in the header; phones use [TransfersScreen]'s
  /// pushed header.
  final bool desktop;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final jobs = ref.watch(transferQueueProvider).value ?? const [];
    final counts = TransferCounts.of(jobs);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (desktop)
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
            child: Text('Transfers', style: context.tonePushedTitle),
          ),
        if (desktop)
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 4, 24, 0),
            child: Text(counts.headerLine, style: context.toneCaption),
          ),
        if (jobs.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _HeaderAction(
                  label: 'Pause all',
                  onPressed: () => _run(
                    context,
                    () => ref.read(transferQueueProvider.notifier).pauseAll(),
                  ),
                ),
                _HeaderAction(
                  label: 'Resume all',
                  onPressed: () => _run(
                    context,
                    () => ref.read(transferQueueProvider.notifier).resumeAll(),
                  ),
                ),
                _HeaderAction(
                  label: 'Clear finished',
                  onPressed: () => _run(context, () async {
                    await ref
                        .read(transferQueueProvider.notifier)
                        .clearFinished();
                  }),
                ),
              ],
            ),
          ),
        Expanded(
          child: jobs.isEmpty
              ? const FilesMessage(
                  subject: ToneIllustrationSubject.done,
                  title: 'Nothing running',
                  body:
                      'Copies, uploads and restores show here while they run.',
                )
              : ListView(
                  key: transfersListKey,
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 104),
                  children: [
                    ToneGroupCard(
                      children: [
                        for (final job in jobs.reversed) _TransferRow(job: job),
                      ],
                    ),
                  ],
                ),
        ),
      ],
    );
  }

  Future<void> _run(BuildContext context, Future<void> Function() call) async {
    try {
      await call();
    } catch (error) {
      debugPrint('[Transfers] action failed: ${error.runtimeType}');
      showFilesError(context.mounted ? context : null, error);
    }
  }
}

/// The phone Transfers page: pushed header, then the list.
class TransfersScreen extends ConsumerWidget {
  const TransfersScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final jobs = ref.watch(transferQueueProvider).value ?? const [];
    return Scaffold(
      backgroundColor: context.quietCanvas,
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
              child: TonePushedHeader(
                title: 'Transfers',
                subtitle: TransferCounts.of(jobs).headerLine,
                onBack: () => Navigator.of(context).maybePop(),
              ),
            ),
            const Expanded(child: TransfersView(desktop: false)),
          ],
        ),
      ),
    );
  }
}

class _HeaderAction extends StatelessWidget {
  const _HeaderAction({required this.label, required this.onPressed});

  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return ToneButton(
      label: label,
      kind: ToneButtonKind.secondary,
      compact: true,
      onPressed: onPressed,
    );
  }
}

class _TransferRow extends ConsumerWidget {
  const _TransferRow({required this.job});

  final TransferJob job;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final queue = ref.read(transferQueueProvider.notifier);
    final places = queue.placesOf(job.id);
    final pausing = queue.isPausing(job.id);
    final state = job.state;
    final moving = job.kind == TransferKind.move;
    final showsProgress =
        state == TransferState.running || state == TransferState.paused;
    return ToneListRow(
      title: transferTitle(job),
      subtitle: [
        transferStatusLine(job, to: places?.to, pausing: pausing),
        ...transferNotes(job),
      ].join(' · '),
      leading: ToneRowGlyph(moving ? 'arrow-right' : 'arrow-left-right'),
      progress: showsProgress ? job.fraction : null,
      progressRole: state == TransferState.paused
          ? ToneRole.teal
          : ToneRole.device,
      trailingChevron: false,
      minHeight: 72,
      onTap: state == TransferState.needsAnswer
          ? () => answerClashFlow(context, ref, job)
          : null,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (job.kind.canPause &&
              (state == TransferState.running || state == TransferState.queued))
            _RowControl(
              icon: 'pause',
              tooltip: 'Pause',
              onPressed: () => queue.pause(job.id),
            ),
          if (state == TransferState.paused)
            _RowControl(
              icon: 'play',
              tooltip: 'Resume',
              onPressed: () => queue.resume(job.id),
            ),
          if (state == TransferState.failed)
            _RowControl(
              icon: 'refresh-cw',
              tooltip: 'Retry',
              onPressed: () => queue.retry(job.id),
            ),
          if (state == TransferState.needsAnswer)
            _RowControl(
              icon: 'circle-alert',
              tooltip: 'Answer',
              onPressed: () => answerClashFlow(context, ref, job),
            ),
          if (state.isActive || state == TransferState.failed)
            _RowControl(
              icon: 'x',
              tooltip: 'Cancel',
              onPressed: () => queue.cancel(job.id),
            ),
        ],
      ),
    );
  }
}

class _RowControl extends StatelessWidget {
  const _RowControl({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final String icon;
  final String tooltip;
  final Future<void> Function() onPressed;

  @override
  Widget build(BuildContext context) {
    return ToneIconButton(
      icon: icon,
      tooltip: tooltip,
      onPressed: () async {
        try {
          await onPressed();
        } catch (error) {
          debugPrint('[Transfers] control failed: ${error.runtimeType}');
          showFilesError(context.mounted ? context : null, error);
        }
      },
    );
  }
}
