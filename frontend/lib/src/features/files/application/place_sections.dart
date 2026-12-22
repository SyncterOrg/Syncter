import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../connections/data/connection_service.dart';
import '../../dashboard/application/repository_browser_controller.dart';
import '../../dashboard/domain/repository_config.dart';
import '../../folder_sync/data/sync_pair_service.dart';
import '../../folder_sync/domain/sync_pair.dart';
import '../domain/folder_path.dart';
import '../domain/location_models.dart';
import '../domain/places.dart';
import 'files_preferences.dart';
import 'files_providers.dart';

part 'place_sections.g.dart';

/// The places sidebar: local folders, connections, backups, sync pairs, and
/// the person's Favourites and Recent.
@riverpod
Future<List<PlaceSection>> placeSections(Ref ref) async {
  final saved = await ref.watch(filesPreferencesProvider.future);
  final repositories = await ref.watch(repositoriesProvider.future);
  final pairs = await ref.watch(syncPairServiceProvider).all();
  final connections = await ref
      .watch(connectionServiceProvider)
      .getAllConnections();

  var locations = const <FileLocation>[];
  var closed = const <({String id, String root})>[];
  // Web has no engine: connections show the fallback, backups browse as today.
  if (!kIsWeb) {
    (:locations, :closed) = await ref.watch(locationsServiceProvider).read();
  }

  final thisDevice = [
    for (final location in locations)
      if (location.kind == 'local')
        _folderItem(
          key: location.id,
          title: _localTitle(location.id, saved.folderNames),
          path: FolderPath([
            FolderRef(
              id: location.id,
              title: _localTitle(location.id, saved.folderNames),
            ),
          ]),
        ),
    for (final place in closed)
      PlaceItem(
        key: place.id,
        title: localPlaceTitle(_localKey(place.id)),
        subtitle: 'Choose this folder to open it here',
        target: ClosedTarget(place.root),
      ),
  ];

  final connectionItems = <PlaceItem>[];
  for (final connection in connections) {
    if (kIsWeb) {
      connectionItems.add(
        PlaceItem(
          key: 'connection:${connection.id}',
          title: connection.displayName,
          target: const UnbrowsableTarget(),
        ),
      );
      continue;
    }
    try {
      final id = await ref
          .read(locationsServiceProvider)
          .connectionId(connection.id);
      connectionItems.add(
        _folderItem(
          key: id,
          title: connection.displayName,
          path: FolderPath([
            FolderRef(id: '$id/', title: connection.displayName),
          ]),
        ),
      );
    } on LocationsException catch (error) {
      debugPrint('[FilesPlaces] connection not registered: ${error.code}');
    }
  }

  return groupPlaces({
    PlaceGroup.favourites: [
      for (final path in saved.favourites)
        _folderItem(
          key: 'favourite:${path.locationId}',
          title: path.current.title,
          path: path,
          subtitle: path.place.title,
        ),
    ],
    PlaceGroup.recent: [
      for (final path in saved.recent)
        _folderItem(
          key: 'recent:${path.locationId}',
          title: path.current.title,
          path: path,
          subtitle: path.place.title,
        ),
    ],
    PlaceGroup.thisDevice: thisDevice,
    PlaceGroup.connections: connectionItems,
    PlaceGroup.backups: [
      for (final repository in repositories)
        PlaceItem(
          key: 'backup:${repository.id}',
          title: repository.name,
          target: BackupTarget(repository),
        ),
    ],
    PlaceGroup.syncPairs: [
      for (final pair in pairs)
        if (_repositoryFor(repositories, pair) != null)
          PlaceItem(
            key: 'pair:${pair.id}',
            title: pair.name,
            // A pair is a folder in Files: side a, merged. The web has no engine.
            target: kIsWeb
                ? const UnbrowsableTarget()
                : FolderTarget(
                    FolderPath([
                      FolderRef(id: 'pair:${pair.id}/a', title: pair.name),
                    ]),
                  ),
          ),
    ],
  });
}

PlaceItem _folderItem({
  required String key,
  required String title,
  required FolderPath path,
  String? subtitle,
}) {
  return PlaceItem(
    key: key,
    title: title,
    subtitle: subtitle,
    target: FolderTarget(path),
  );
}

RepositoryConfig? _repositoryFor(
  List<RepositoryConfig> repositories,
  SyncPair pair,
) {
  for (final repository in repositories) {
    if (repository.id == pair.repositoryId) return repository;
  }
  return null;
}

/// A folder the person added is named by its folder name; the default places
/// use their key.
String _localTitle(String id, Map<String, String> folderNames) {
  final name = folderNames[id];
  if (name != null) return name;
  return localPlaceTitle(_localKey(id));
}

String _localKey(String id) {
  const prefix = 'local:';
  final rest = id.startsWith(prefix) ? id.substring(prefix.length) : id;
  final slash = rest.indexOf('/');
  return slash < 0 ? rest : rest.substring(0, slash);
}
