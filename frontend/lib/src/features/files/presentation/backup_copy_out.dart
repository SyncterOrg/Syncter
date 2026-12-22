import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../account/presentation/restore_approval_screens.dart';
import '../application/backup_places.dart';
import '../domain/backup_versions.dart';
import '../domain/location_models.dart';
import 'files_errors.dart';

/// Asks an admin before items leave a workspace backup version. Items outside a
/// backup pass at once, and so do personal backups.
Future<bool> approveCopyOut(
  BuildContext context,
  WidgetRef ref, {
  required List<FileEntry> entries,
}) async {
  if (entries.isEmpty || !isSnapshotLocationId(entries.first.id)) return true;
  final parts = snapshotParts(entries.first.id);
  final byToken = await ref.read(backupsByTokenProvider.future);
  final repository = parts == null ? null : byToken[parts.token];
  if (repository == null) {
    if (context.mounted) {
      showFilesError(context, const LocationsException('UNKNOWN_LOCATION', ''));
    }
    return false;
  }
  if (!context.mounted) return false;
  return requireCopyOutApproval(
    context,
    ref,
    backupId: repository.id,
    backupName: repository.name,
    paths: [for (final entry in entries) entry.name],
  );
}
