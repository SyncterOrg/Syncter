import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_button_pair.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../folder_sync/domain/sync_enums.dart';
import '../application/files_clock.dart';
import '../application/files_providers.dart';
import '../application/sync_pair_place.dart';
import '../application/transfer_queue.dart';
import '../domain/transfer_job.dart';
import 'files_errors.dart';

/// The header of a sync pair's merged list: its mode, and Sync now and Dry
/// run. While a sync runs, only Cancel shows.
class PairPlaceHeader extends ConsumerWidget {
  const PairPlaceHeader({super.key, required this.pairId});

  final String pairId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mode = ref.watch(syncPairPlaceProvider(pairId)).asData?.value?.mode;
    final jobs =
        ref.watch(transferQueueProvider).asData?.value ?? const <TransferJob>[];
    final running = _runningSync(jobs);
    final lastSynced = ref
        .watch(syncPairLastSyncedProvider(pairId))
        .asData
        ?.value;
    final subtitle = [
      if (mode != null) _modeLabel(mode),
      if (running != null)
        'Syncing now'
      else if (lastSynced != null)
        'Last synced ${_ago(lastSynced, ref.read(filesClockProvider)())}',
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (subtitle.isNotEmpty) Text(subtitle, style: context.toneCaption),
          const SizedBox(height: 12),
          if (running == null)
            ToneButtonPair(
              first: ToneButton(
                label: 'Sync now',
                onPressed: () => _sync(context, ref, dryRun: false),
              ),
              second: ToneButton(
                label: 'Dry run',
                kind: ToneButtonKind.secondary,
                onPressed: () => _sync(context, ref, dryRun: true),
              ),
            )
          else
            ToneButton(
              label: 'Cancel',
              kind: ToneButtonKind.secondary,
              expand: true,
              onPressed: () => _cancel(context, ref, running.id),
            ),
        ],
      ),
    );
  }

  TransferJob? _runningSync(List<TransferJob> jobs) {
    final source = 'pair:$pairId/a';
    for (final job in jobs) {
      final active =
          job.state == TransferState.queued ||
          job.state == TransferState.running;
      if (job.kind == TransferKind.sync && job.source == source && active) {
        return job;
      }
    }
    return null;
  }

  Future<void> _sync(
    BuildContext context,
    WidgetRef ref, {
    required bool dryRun,
  }) async {
    // Kept here: the page may be left before the engine answers.
    final queue = ref.read(transferQueueProvider.notifier);
    try {
      await ref
          .read(transfersServiceProvider)
          .addSync(pair: pairId, dryRun: dryRun);
    } catch (error) {
      debugPrint('[FilesSync] failed: ${error.runtimeType}');
      showFilesError(context.mounted ? context : null, error);
    }
    await queue.refresh();
  }

  Future<void> _cancel(
    BuildContext context,
    WidgetRef ref,
    String jobId,
  ) async {
    try {
      await ref.read(transferQueueProvider.notifier).cancel(jobId);
    } catch (error) {
      debugPrint('[FilesSync] cancel failed: ${error.runtimeType}');
      showFilesError(context.mounted ? context : null, error);
    }
  }
}

String _modeLabel(SyncMode mode) => switch (mode) {
  SyncMode.copy => 'Copy',
  SyncMode.mirror => 'Mirror',
  SyncMode.move => 'Move',
  SyncMode.twoWay => 'Two-way',
};

/// "2 min ago", the time since a sync pair last finished a run.
String _ago(DateTime time, DateTime now) {
  final diff = now.difference(time.toLocal());
  if (diff.inMinutes < 1) return 'just now';
  if (diff.inMinutes < 60) return '${diff.inMinutes} min ago';
  if (diff.inHours < 24) return '${diff.inHours} h ago';
  return '${diff.inDays} d ago';
}
