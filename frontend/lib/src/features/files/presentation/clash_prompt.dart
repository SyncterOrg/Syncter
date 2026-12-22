import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_checkbox.dart';
import '../../../core/widgets/tone/tone_sheet.dart';
import '../application/files_providers.dart';
import '../application/transfer_queue.dart';
import '../domain/file_actions.dart';
import '../domain/transfer_job.dart';
import 'files_errors.dart';

/// Key of the clash sheet (tests).
const clashSheetKey = ValueKey<String>('files.clash-sheet');

typedef _Choice = ({ClashAnswer action, bool applyToRest});

/// Asks what to do with a file that already has the name in the
/// destination, then answers the job.
Future<void> answerClashFlow(
  BuildContext context,
  WidgetRef ref,
  TransferJob job,
) async {
  final clash = job.clash;
  if (clash == null) return;
  // An engine that does not say what Replace does: ask the place. With no
  // capabilities known, Replace is labelled as unrecoverable.
  final losesOld =
      clash.replaceLosesOld ??
      await ref
          .read(locationsServiceProvider)
          .resolve(job.dest)
          .then((location) => replaceLosesOld(location.capabilities))
          .catchError((Object _) => true);
  if (!context.mounted) return;
  final places = ref.read(transferQueueProvider.notifier).placesOf(job.id);
  final subtitle = places == null
      ? '“${clash.name}” is already in this folder.'
      : '“${clash.name}” from ${places.from} is already in ${places.to}.';
  final choice = await showToneSheet<_Choice>(
    context,
    title: 'File already exists',
    subtitle: subtitle,
    builder: (_) => _ClashBody(
      key: clashSheetKey,
      replaceLabel: replaceLabel(losesOld: losesOld),
      more: clash.more,
    ),
  );
  if (choice == null || !context.mounted) return;
  try {
    await ref
        .read(transferQueueProvider.notifier)
        .answer(
          job.id,
          choice.action,
          target: clash.target,
          applyToRest: choice.applyToRest,
        );
  } catch (error) {
    debugPrint('[FilesClash] answer failed: ${error.runtimeType}');
    if (context.mounted) showFilesError(context, error);
  }
}

/// Replace, Skip, Keep both (the highlighted default), and the apply-to-rest
/// checkbox when more files clash in the same job.
class _ClashBody extends StatefulWidget {
  const _ClashBody({super.key, required this.replaceLabel, required this.more});

  final String replaceLabel;
  final int more;

  @override
  State<_ClashBody> createState() => _ClashBodyState();
}

class _ClashBodyState extends State<_ClashBody> {
  bool _applyToRest = false;

  void _answer(ClashAnswer action) {
    Navigator.of(context)
        .pop((action: action, applyToRest: _applyToRest && widget.more > 0));
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ToneButton(
          label: widget.replaceLabel,
          kind: ToneButtonKind.secondary,
          expand: true,
          onPressed: () => _answer(ClashAnswer.replace),
        ),
        const SizedBox(height: 8),
        ToneButton(
          label: 'Skip',
          kind: ToneButtonKind.secondary,
          expand: true,
          onPressed: () => _answer(ClashAnswer.skip),
        ),
        const SizedBox(height: 8),
        ToneButton(
          label: 'Keep both',
          expand: true,
          onPressed: () => _answer(ClashAnswer.keep),
        ),
        if (widget.more > 0) ...[
          const SizedBox(height: 16),
          ToneCheckboxRow(
            label: 'Do this for the other ${widget.more} files',
            value: _applyToRest,
            onChanged: (value) => setState(() => _applyToRest = value),
          ),
        ],
      ],
    );
  }
}

/// Asks at the first clash of each job while the Files tab is open. A
/// dismissed prompt stays answerable from the Transfers list.
class TransferClashHost extends ConsumerStatefulWidget {
  const TransferClashHost({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<TransferClashHost> createState() => _TransferClashHostState();
}

class _TransferClashHostState extends ConsumerState<TransferClashHost> {
  final Set<String> _asked = {};
  bool _open = false;
  ProviderSubscription<AsyncValue<List<TransferJob>>>? _subscription;

  @override
  void initState() {
    super.initState();
    _subscription = ref.listenManual<AsyncValue<List<TransferJob>>>(
      transferQueueProvider,
      (_, next) => unawaited(_check(next.value ?? const [])),
      fireImmediately: true,
    );
  }

  @override
  void dispose() {
    _subscription?.close();
    super.dispose();
  }

  Future<void> _check(List<TransferJob> jobs) async {
    if (_open) return;
    for (final job in jobs) {
      final clash = job.clash;
      if (job.state != TransferState.needsAnswer || clash == null) continue;
      if (!_asked.add('${job.id}:${clash.target}')) continue;
      _open = true;
      try {
        await answerClashFlow(context, ref, job);
      } finally {
        _open = false;
      }
      return;
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
