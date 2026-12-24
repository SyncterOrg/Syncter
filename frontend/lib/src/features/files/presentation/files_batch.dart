import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/notifications/root_navigator_key.dart';
import '../../../core/widgets/tone/tone_toast.dart';
import '../application/file_actions_controller.dart';
import '../application/files_providers.dart';
import '../domain/backup_versions.dart';
import '../domain/folder_path.dart';
import '../domain/location_models.dart';
import 'backup_copy_out.dart';
import 'files_errors.dart';

/// Failures that the next item would meet too: nothing is tried after one.
const _nothingWorks = {
  'REPOSITORY_NOT_CONNECTED',
  'NOT_SIGNED_IN',
  'VAULT_LOCKED',
};

/// Runs [work] for every item and goes on past the ones that fail. Then it
/// says how many are [done] ("deleted"), why the first one failed, and which
/// ones are left. Returns the items that failed.
Future<List<T>> runForEach<T>(
  BuildContext context,
  List<T> items, {
  required String Function(T item) nameOf,
  required String done,
  required Future<void> Function(T item) work,
}) async {
  final failed = <T>[];
  Object? reason;
  var stopped = false;
  for (final item in items) {
    if (stopped) {
      failed.add(item);
      continue;
    }
    try {
      await work(item);
    } catch (error) {
      debugPrint('[FilesBatch] an item failed: ${error.runtimeType}');
      reason ??= error;
      failed.add(item);
      stopped =
          error is LocationsException && _nothingWorks.contains(error.code);
    }
  }
  if (reason == null) return failed;
  // The person may be in another folder by now. They still have to know.
  final place = context.mounted ? context : rootToastAnchorKey.currentContext;
  if (place == null || !place.mounted) return failed;
  if (items.length == 1) {
    showFilesError(place, reason);
    return failed;
  }
  final names = failed.take(3).map(nameOf).join(', ');
  final more = failed.length > 3 ? ' and ${failed.length - 3} more' : '';
  showToneToast(
    place,
    message:
        '${items.length - failed.length} of ${items.length} $done. '
        '${filesErrorMessage(reason)}',
    sub: 'Not $done: $names$more',
    type: ToneToastType.error,
  );
  return failed;
}

/// Starts a copy or move of [entries] into [dest], one job each. Returns the
/// entries whose job did not start.
///
/// An approval to take items out of a workspace backup is asked last, once
/// the places allow the copy: a one-time approval is spent when it is given.
Future<List<FileEntry>> startTransfers(
  BuildContext context,
  WidgetRef ref, {
  required List<FileEntry> entries,
  required FolderPath dest,
  required bool move,
  required String fromPlace,
}) async {
  if (entries.isEmpty || dest.isThisDeviceRoot) return entries;
  final controller = ref.read(fileActionsControllerProvider.notifier);
  if (isSnapshotLocationId(entries.first.id)) {
    try {
      await controller.checkTransfer(
        entry: entries.first,
        destFolderId: dest.locationId,
        move: move,
      );
    } catch (error) {
      showFilesError(context.mounted ? context : null, error);
      return entries;
    }
    if (!context.mounted) return entries;
    final transfers = ref.read(transfersServiceProvider);
    final approved = await approveCopyOut(
      context,
      ref,
      entries: entries,
      check: () async {
        for (final entry in entries) {
          await transfers.checkRestore(
            id: entry.id,
            dest: dest.locationId,
            choice: RestoreChoice.folder,
          );
        }
      },
    );
    if (!approved) return entries;
  }
  if (!context.mounted) return entries;
  return runForEach(
    context,
    entries,
    nameOf: (entry) => entry.name,
    done: 'added to Transfers',
    work: (entry) => controller.transfer(
      entry: entry,
      destFolderId: dest.locationId,
      move: move,
      places: (from: fromPlace, to: dest.place.title),
    ),
  );
}
