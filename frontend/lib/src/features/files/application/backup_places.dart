import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/ffi/locations_bridge.dart';
import '../../../core/ffi/repository.dart' show FfiException;
import '../../../core/ffi/selected_repository_session.dart';
import '../../dashboard/application/repository_browser_controller.dart';
import '../../dashboard/domain/repository_config.dart';
import '../../dashboard/domain/snapshot_summary.dart';
import '../data/backup_versions_service.dart';
import '../domain/backup_versions.dart';
import '../domain/location_models.dart';

part 'backup_places.g.dart';

@riverpod
BackupVersionsService backupVersionsService(Ref ref) =>
    BackupVersionsService(invokeLocations);

/// The backups the engine can open, keyed by their `snap:` token. A backup the
/// engine cannot open is left out.
@riverpod
Future<Map<String, RepositoryConfig>> backupsByToken(Ref ref) async {
  // Every watch comes before the first wait: a provider that nobody listens to
  // can end during it.
  final service = ref.watch(backupVersionsServiceProvider);
  final repositories = await ref.watch(repositoriesProvider.future);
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

/// Reads one file of a backup version into a copy on this device and returns
/// its path, as the version browser does. The engine keeps the copy, so the
/// next read of the same file is immediate.
@Riverpod(keepAlive: true)
Future<String> Function(FileEntry entry) backupItemCopy(Ref ref) =>
    (entry) async {
      final parts = snapshotParts(entry.id);
      final repository = parts == null
          ? null
          // ignore: riverpod_lint/only_use_keep_alive_inside_keep_alive, read once per call.
          : (await ref.read(backupsByTokenProvider.future))[parts.token];
      if (repository == null) {
        throw const LocationsException('UNKNOWN_LOCATION', '');
      }
      try {
        final session = await ref
            .read(selectedRepositorySessionFacadeProvider)
            .connectRepository(repository);
        return await session.ffiRepository.extractFile(
          parts!.snapshot,
          snapshotItemPath(entry.id),
          repository.id,
        );
      } on FfiException catch (error) {
        // Files words its errors by the engine's code.
        throw LocationsException(error.code ?? '', error.message);
      }
    };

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
