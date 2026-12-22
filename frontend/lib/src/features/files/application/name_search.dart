import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../dashboard/application/repository_browser_controller.dart';
import '../../dashboard/domain/repository_config.dart';
import '../data/backup_versions_service.dart';
import '../data/name_index_service.dart';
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

/// The places whose names are being read now, each with the request that reads
/// it. A large storage takes minutes, so a read goes on when its page closes.
@Riverpod(keepAlive: true)
class IndexBuilds extends _$IndexBuilds {
  @override
  Map<String, String> build() => const {};

  NameIndexService get _service => ref.read(nameIndexServiceProvider);

  /// Reads [place] and turns its index on. Does nothing while it is read.
  Future<void> turnOn(String place) => _read(place, _service.turnOn);

  /// Reads [place] again. Returns how many names it holds.
  Future<int> rebuild(String place) async =>
      await _read(place, _service.rebuild) ?? 0;

  /// Stops the read of [place]. Its call then fails as cancelled.
  Future<void> stop(String place) async {
    final requestId = state[place];
    if (requestId != null) await _service.cancel(requestId);
  }

  Future<void> turnOff(String place) async {
    try {
      await _service.turnOff(place);
    } finally {
      _changed();
    }
  }

  Future<T?> _read<T>(
    String place,
    Future<T> Function(String place, {required String requestId}) read,
  ) async {
    if (state.containsKey(place)) return null;
    final requestId = 'index-${DateTime.now().microsecondsSinceEpoch}';
    state = {...state, place: requestId};
    try {
      return await read(place, requestId: requestId);
    } finally {
      state = {...state}..remove(place);
      _changed();
    }
  }

  void _changed() {
    ref
      ..invalidate(indexedPlacesProvider)
      ..invalidate(nameSearchProvider);
  }
}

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
