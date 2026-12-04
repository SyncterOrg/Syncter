import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/ffi/selected_repository_session.dart';
import '../data/repository_metadata_cache_service.dart';
import '../domain/recent_file.dart';
import '../domain/repository_config.dart';
import 'repository_browser_controller.dart';

part 'recent_files_controller.g.dart';

/// Reads the first three files from the selected backup's latest version.
///
/// Recent-file cards are a consumer affordance, not a metadata cache. The
/// provider is auto-disposed and is only requested while the home screen is
/// visible. Failures are allowed to bubble so the home screen can omit the
/// section without blocking the primary backup status.
@riverpod
Future<List<RecentFile>> recentFiles(
  Ref ref,
  RepositoryConfig repository,
) async {
  final snapshots = await ref.watch(
    repositorySnapshotsProvider(repository).future,
  );
  if (snapshots.isEmpty) return const [];

  final snapshot = snapshots.first;
  // The listing a backup stored makes this a database read. Listing through
  // the native side opens the repository (key derivation and index load)
  // whenever the dashboard is shown.
  final stored = await ref
      .read(repositoryMetadataStoreProvider)
      .readDirectoryEntries(repository.id, snapshot.id, '/');
  final List<Map<String, dynamic>> entries;
  if (stored != null) {
    entries = stored;
  } else {
    final session = await ref
        .read(selectedRepositorySessionFacadeProvider)
        .connectRepository(repository);
    entries = (await session.ffiRepository.listDir(
      snapshot.id,
      '/',
      repository.password,
    )).entries;
  }

  final files = <RecentFile>[];
  for (final entry in entries) {
    if ((entry['type'] as String? ?? '') == 'dir') continue;
    final name = (entry['name'] as String? ?? '').trim();
    if (name.isEmpty) continue;
    final mod = entry['mtime'];
    files.add(
      RecentFile(
        name: name,
        path: '/$name',
        snapshotId: snapshot.id,
        sizeBytes: (entry['size'] as num?)?.toInt() ?? 0,
        modifiedAt: mod is String ? DateTime.tryParse(mod) : null,
        snapshotTime: snapshot.time,
      ),
    );
  }

  files.sort((a, b) {
    final aTime = a.modifiedAt;
    final bTime = b.modifiedAt;
    if (aTime == null && bTime == null) return a.name.compareTo(b.name);
    if (aTime == null) return 1;
    if (bTime == null) return -1;
    return bTime.compareTo(aTime);
  });

  if (files.length > 3) files.removeRange(3, files.length);
  debugPrint(
    '[RecentFiles] repo=${repository.name} snapshot=${snapshot.id} count=${files.length}',
  );
  return files;
}
