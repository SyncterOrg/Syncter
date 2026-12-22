import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/ffi/locations_bridge.dart';
import '../../dashboard/application/repository_browser_controller.dart';
import '../../dashboard/domain/repository_config.dart';
import '../../dashboard/domain/snapshot_summary.dart';
import '../data/backup_versions_service.dart';
import '../domain/location_models.dart';

part 'backup_places.g.dart';

@riverpod
BackupVersionsService backupVersionsService(Ref ref) =>
    BackupVersionsService(invokeLocations);

/// The backups the engine can open, keyed by their `snap:` token. A backup the
/// engine cannot open is left out.
@riverpod
Future<Map<String, RepositoryConfig>> backupsByToken(Ref ref) async {
  final repositories = await ref.watch(repositoriesProvider.future);
  final service = ref.watch(backupVersionsServiceProvider);
  final byToken = <String, RepositoryConfig>{};
  for (final repository in repositories) {
    try {
      byToken[await service.backupToken(repository.id)] = repository;
    } catch (error) {
      debugPrint('[BackupPlaces] skipped a backup: ${error.runtimeType}');
    }
  }
  return byToken;
}

/// The live file a backup item came from on this device, or null. An engine
/// error reads as "not live": the restore sheet then offers only a folder.
@riverpod
Future<LiveItem?> backupLiveItem(Ref ref, String id) async {
  try {
    return await ref.watch(backupVersionsServiceProvider).liveItem(id);
  } catch (error) {
    debugPrint('[BackupPlaces] live item unknown: ${error.runtimeType}');
    return null;
  }
}

/// One backup's snapshots, newest first, for the time strip.
class BackupTimeline {
  const BackupTimeline({required this.repository, required this.snapshots});

  final RepositoryConfig repository;
  final List<SnapshotSummary> snapshots;
}

/// The backup behind [token] with its snapshots. Null when the engine does not
/// know the backup.
@riverpod
Future<BackupTimeline?> backupTimeline(Ref ref, String token) async {
  final byToken = await ref.watch(backupsByTokenProvider.future);
  final repository = byToken[token];
  if (repository == null) return null;
  final snapshots = await ref.watch(
    repositorySnapshotsProvider(repository).future,
  );
  return BackupTimeline(repository: repository, snapshots: snapshots);
}
