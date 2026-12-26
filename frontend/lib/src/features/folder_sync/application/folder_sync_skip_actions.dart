import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/tone/tone_toast.dart';
import '../../activity/application/job_results.dart';
import '../data/sync_pair_service.dart';
import 'folder_sync_runner.dart';

/// The two actions a skipped-files list offers, shared by the
/// pair detail and the Sync activity rows.
///
/// "Try again" reruns the pair; "Always skip these files" appends the listed
/// paths to the pair's Never sync list as path entries, deduped, and saves
/// the pair at once.
Future<void> rerunFolderSyncPair(WidgetRef ref, String pairId) async {
  // The list may be closed before the start fails.
  final results = ref.read(jobResultsProvider.notifier);
  try {
    await ref.read(folderSyncRunnerProvider).start(pairId);
  } on Object catch (error) {
    debugPrint('[FolderSyncSkip] try again failed: $error');
    await results.report(
      message: error is FolderSyncException
          ? error.message
          : uiErrorMessage(
              error,
              fallback: 'The folder sync could not be started. Try again.',
            ),
      type: ToneToastType.error,
    );
  }
}

Future<bool> alwaysSkipFolderSyncPaths(
  WidgetRef ref,
  String pairId,
  List<String> paths,
) async {
  final clean = paths
      .where((path) => path.trim().isNotEmpty)
      .toList(growable: false);
  if (clean.isEmpty) return false;
  try {
    final service = ref.read(syncPairServiceProvider);
    final pair = await service.get(pairId);
    if (pair == null) return false;
    final rules = pair.excludeRules.addSkippedPaths(clean);
    if (rules.rules == pair.excludeRules) return true;
    await service.save(
      pair.copyWith(excludeRules: rules.rules, updatedAt: DateTime.now()),
    );
    return true;
  } on Object catch (error) {
    debugPrint('[FolderSyncSkip] always skip failed: $error');
    return false;
  }
}
