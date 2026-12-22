import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../dashboard/application/repository_browser_controller.dart';
import '../../dashboard/domain/repository_config.dart';
import '../data/backup_versions_service.dart';
import '../domain/location_models.dart';
import '../domain/places.dart';
import 'backup_places.dart';
import 'files_providers.dart';
import 'place_sections.dart';

part 'name_search.g.dart';

/// A failed search shows its message at once: a retry would keep the list on
/// its loader while the index answers the same error again.
Duration? _noRetry(int retryCount, Object error) => null;

/// Names that match [query] across the indexed places. Throws
/// [LocationsException] when the index is off.
@Riverpod(retry: _noRetry)
Future<List<SearchHit>> nameSearch(Ref ref, String query) =>
    ref.watch(nameIndexServiceProvider).search(query);

/// Every place that may join the name index, with its toggle.
@riverpod
Future<List<IndexedPlace>> indexedPlaces(Ref ref) =>
    ref.watch(nameIndexServiceProvider).places();

/// One place a name index can cover: a connection or a backup, by the ID the
/// index takes.
class IndexRow {
  const IndexRow({
    required this.title,
    required this.place,
    required this.backup,
  });

  final String title;

  /// `conn:<token>` or `snap:<repoTok>`.
  final String place;
  final bool backup;
}

/// The connections and backups that the search index settings list. Local
/// folders are left out: the OS search covers them.
@riverpod
Future<List<IndexRow>> indexSettingsRows(Ref ref) async {
  if (kIsWeb) return const [];
  final sections = await ref.watch(placeSectionsProvider.future);
  final repositories = await ref.watch(repositoriesProvider.future);
  final service = ref.watch(backupVersionsServiceProvider);
  return [
    for (final section in sections)
      if (section.group == PlaceGroup.connections)
        for (final item in section.items)
          if (item.target case FolderTarget(:final path))
            IndexRow(
              title: item.title,
              place: _connectionPlace(path.place.id),
              backup: false,
            ),
    for (final repository in repositories)
      if (await _backupRow(service, repository) case final row?) row,
  ];
}

/// A connection's place ID: the Location ID without the trailing slash.
String _connectionPlace(String rootId) =>
    rootId.endsWith('/') ? rootId.substring(0, rootId.length - 1) : rootId;

Future<IndexRow?> _backupRow(
  BackupVersionsService service,
  RepositoryConfig repository,
) async {
  try {
    final token = await service.backupToken(repository.id);
    return IndexRow(title: repository.name, place: 'snap:$token', backup: true);
  } catch (error) {
    debugPrint('[FilesIndex] skipped a backup: ${error.runtimeType}');
    return null;
  }
}
