import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../account/presentation/restore_approval_screens.dart';
import '../application/backup_places.dart';
import '../domain/backup_versions.dart';
import '../domain/location_models.dart';
import 'files_errors.dart';

/// Asks an admin before items leave a workspace backup version. Items outside a
/// backup pass at once, and so do personal backups.
///
/// Call it as the last step before the items leave: a one-time approval is
/// spent when it is given. False, after telling the person, when it could not
/// be asked for.
Future<bool> approveCopyOut(
  BuildContext context,
  WidgetRef ref, {
  required List<FileEntry> entries,
}) async {
  if (entries.isEmpty || !isSnapshotLocationId(entries.first.id)) return true;
  final parts = snapshotParts(entries.first.id);
  try {
    final byToken = await ref.read(backupsByTokenProvider.future);
    final repository = parts == null ? null : byToken[parts.token];
    if (repository == null) {
      throw const LocationsException('UNKNOWN_LOCATION', '');
    }
    if (!context.mounted) return false;
    return await requireCopyOutApproval(
      context,
      ref,
      backupId: repository.id,
      backupName: repository.name,
      // The whole path: the approver must be able to tell two files with the
      // same name apart.
      paths: [for (final entry in entries) snapshotItemPath(entry.id)],
    );
  } catch (error) {
    debugPrint('[FilesApproval] failed: ${error.runtimeType}');
    if (context.mounted) showFilesError(context, error);
    return false;
  }
}
