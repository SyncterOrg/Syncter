import 'dart:async';

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/ffi/repository.dart';
import '../../files/application/files_providers.dart';
import '../../files/data/locations_service.dart';
import '../../files/domain/location_models.dart';
import '../domain/cloud_folder.dart';

part 'engine_cloud_folders.g.dart';

/// Lists a connection's top-level folders through the engine.
///
/// The engine holds the login for [remoteName], so the app sends no provider
/// token. The remote must already be registered before these calls run.
class EngineCloudFolders {
  const EngineCloudFolders(this._locations);

  final LocationsService _locations;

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

  /// Opens the top of the connection once, to prove that its login works.
  ///
  /// A login that may not list the top, such as a key for a single bucket, did
  /// sign in and passes.
  Future<void> checkAccess(String remoteName) async {
    final listingId = await _locations.startListing(
      await _locations.connectionId(remoteName),
      refresh: true,
    );
    Future<void> firstEntries() async {
      LocationsBatch batch;
      do {
        batch = await _locations.next(listingId);
      } while (!batch.done && batch.items.isEmpty);
    }

    try {
      await firstEntries().timeout(const Duration(seconds: 60));
    } on LocationsException catch (error) {
      if (_listingRefused(error.message)) return;
      // The message names the cause; the listing's own code does not.
      throw FfiException(error.message, code: error.code);
    } finally {
      await _locations.cancel(listingId).catchError((_) {});
    }
  }

  static bool _listingRefused(String message) {
    final text = message.toLowerCase();
    return text.contains('accessdenied') ||
        text.contains('access denied') ||
        text.contains('access_denied') ||
        text.contains('permission denied');
  }

  static CloudFolder _folder(String id, String name, String path) =>
      CloudFolder(id: id, name: name, path: path.isEmpty ? name : path);
}

@riverpod
EngineCloudFolders engineCloudFolders(Ref ref) =>
    EngineCloudFolders(ref.watch(locationsServiceProvider));
