import 'dart:async';

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../files/application/files_providers.dart';
import '../../files/data/file_actions_service.dart';
import '../../files/data/locations_service.dart';
import '../domain/cloud_folder.dart';

part 'engine_cloud_folders.g.dart';

/// Lists and creates a connection's top-level folders through the engine.
///
/// The engine holds the login for [remoteName], so the app sends no provider
/// token. The remote must already be registered before these calls run.
class EngineCloudFolders {
  const EngineCloudFolders(this._locations, this._actions);

  final LocationsService _locations;
  final FileActionsService _actions;

  /// The folders at the top of the connection, sorted by name.
  Future<List<CloudFolder>> listFolders(String remoteName) async {
    final connectionId = await _locations.connectionId(remoteName);
    final listingId = await _locations.startListing(
      connectionId,
      refresh: true,
    );
    final folders = <CloudFolder>[];
    try {
      var done = false;
      while (!done) {
        final batch = await _locations.next(listingId);
        for (final entry in batch.items) {
          if (!entry.isFolder) continue;
          folders.add(_folder(entry.id, entry.name, entry.path));
        }
        done = batch.done;
      }
    } catch (_) {
      await _locations.cancel(listingId).catchError((_) {});
      rethrow;
    }
    folders.sort(
      (left, right) =>
          left.name.toLowerCase().compareTo(right.name.toLowerCase()),
    );
    return folders;
  }

  /// Creates a folder at the top of the connection.
  Future<CloudFolder> createFolder(String remoteName, String name) async {
    final connectionId = await _locations.connectionId(remoteName);
    final entry = await _actions.newFolder(parent: connectionId, name: name);
    return _folder(entry.id, entry.name, entry.path);
  }

  static CloudFolder _folder(String id, String name, String path) =>
      CloudFolder(id: id, name: name, path: path.isEmpty ? name : path);
}

@riverpod
EngineCloudFolders engineCloudFolders(Ref ref) => EngineCloudFolders(
  ref.watch(locationsServiceProvider),
  ref.watch(fileActionsServiceProvider),
);
