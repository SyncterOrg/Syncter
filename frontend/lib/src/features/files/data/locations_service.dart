import 'dart:convert';

import '../domain/location_models.dart';
import 'engine_call.dart';

class LocationsBatch {
  const LocationsBatch({required this.items, required this.done});

  final List<FileEntry> items;
  final bool done;
}

/// A listing that has started. [cachedAt] is set when the engine answers from
/// its memory: the time that list was read from the place.
typedef StartedListing = ({String id, DateTime? cachedAt});

/// Typed wrapper over the Locations exports. Throws [LocationsException] for
/// every failed envelope.
class LocationsService {
  const LocationsService(this._invoke);

  final LocationsInvoker _invoke;

  Future<List<FileLocation>> list() async {
    final data = await _call('list', '');
    return [
      for (final entry in data['locations'] as List? ?? const [])
        FileLocation.fromJson(Map<String, dynamic>.from(entry as Map)),
    ];
  }

  /// The Location ID of a connection, from the rclone remote name the app
  /// registered for it.
  Future<String> connectionId(String remoteName) async {
    final data = await _call(
      'connectionId',
      jsonEncode({'remoteName': remoteName}),
    );
    return data['id'] as String;
  }

  /// A Location's capabilities, for a Location ID not in the place list.
  Future<FileLocation> resolve(String id) async {
    final data = await _call('resolve', jsonEncode({'id': id}));
    return FileLocation.fromJson(data);
  }

  /// Adds a folder on this device as a place. The folder itself is not
  /// changed.
  Future<FileLocation> addLocal(String path) async {
    final data = await _call('addLocal', jsonEncode({'path': path}));
    return FileLocation.fromJson(data);
  }

  /// Removes an added folder from the places. The folder itself stays.
  Future<void> removeLocal(String id) async {
    await _call('removeLocal', jsonEncode({'id': id}));
  }

  /// Starts a listing and returns its listing ID.
  Future<String> startListing(
    String locationId, {
    bool refresh = false,
  }) async => (await openListing(locationId, refresh: refresh)).id;

  /// Like [startListing], and says whether the answer comes from memory.
  Future<StartedListing> openListing(
    String locationId, {
    bool refresh = false,
  }) async {
    final data = await _call(
      'listStart',
      jsonEncode({'id': locationId, 'recursive': false, 'refresh': refresh}),
    );
    return (
      id: data['listing_id'] as String,
      cachedAt: data['cached'] == true
          ? DateTime.tryParse(data['listed_at'] as String? ?? '')
          : null,
    );
  }

  Future<LocationsBatch> next(String listingId) async {
    final data = await _call('listNext', listingId);
    return LocationsBatch(
      items: [
        for (final item in data['items'] as List? ?? const [])
          FileEntry.fromJson(Map<String, dynamic>.from(item as Map)),
      ],
      done: data['done'] == true,
    );
  }

  Future<void> cancel(String listingId) async {
    await _call('listCancel', listingId);
  }

  /// A local path for a file: its own path for a file on this device, or a
  /// cached copy for a file on a connection. [maxBytes] 0 means no cap; the
  /// cap applies to connection copies only. [requestId] names the call for
  /// [cancelLocalCopy].
  Future<LocalCopy> localCopy({
    required String id,
    required String requestId,
    int maxBytes = 0,
  }) async {
    final data = await _call(
      'localCopy',
      jsonEncode({'id': id, 'max_bytes': maxBytes, 'request_id': requestId}),
    );
    return LocalCopy.fromJson(data);
  }

  /// Stops a [localCopy] that is still running. An unknown ID does nothing.
  Future<void> cancelLocalCopy(String requestId) async {
    await _call('localCopyCancel', requestId);
  }

  /// Web only: the bytes of a file on a connection, for a browser download.
  /// Returns the base64 text the engine sends in `bytes`.
  Future<String> readFile({required String id, int maxBytes = 0}) async {
    final data = await _call(
      'readFile',
      jsonEncode({'id': id, 'max_bytes': maxBytes}),
    );
    return data['bytes'] as String? ?? '';
  }

  Future<Map<String, dynamic>> _call(String method, String payload) =>
      callEngine(_invoke, method, payload);
}
