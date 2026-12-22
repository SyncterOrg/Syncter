import 'dart:convert';

import '../domain/location_models.dart';
import 'engine_call.dart';

class LocationsBatch {
  const LocationsBatch({
    required this.items,
    required this.done,
    this.offline = false,
  });

  final List<FileEntry> items;
  final bool done;

  /// The storage could not be reached: the listing holds only the items that
  /// are kept on this device.
  final bool offline;
}

/// The places of this device and its connections. [closed] are standard folders
/// that the system keeps closed to the app until the person picks them.
typedef LocationsRead = ({
  List<FileLocation> locations,
  List<({String id, String root})> closed,
});

/// A listing that has started. [cachedAt] is set when the engine answers from
/// its memory: the time that list was read from the place.
typedef StartedListing = ({String id, DateTime? cachedAt});

/// Typed wrapper over the Locations exports. Throws [LocationsException] for
/// every failed envelope.
class LocationsService {
  const LocationsService(this._invoke);

  final LocationsInvoker _invoke;

  Future<List<FileLocation>> list() async => (await read()).locations;

  /// [list], with the folders that are still closed to the app.
  Future<LocationsRead> read() async {
    final data = await _call('list', '');
    return (
      locations: [
        for (final entry in data['locations'] as List? ?? const [])
          FileLocation.fromJson(Map<String, dynamic>.from(entry as Map)),
      ],
      closed: [
        for (final entry in data['needs_access'] as List? ?? const [])
          (
            id: (entry as Map)['id'] as String,
            root: entry['root'] as String? ?? '',
          ),
      ],
    );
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

  /// Removes the names this device remembers from backups and connections, and
  /// the copies of opened files. Items kept on this device stay.
  Future<void> forgetAll() async {
    await _call('forget', jsonEncode({'all': true}));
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

  /// Removes what this device remembers of the names in one backup
  /// (`snap:<token>`) or connection (`conn:<token>`): its folders, versions and
  /// name index. Items kept on this device stay.
  Future<void> forgetPlace(String place) async {
    await _call('forget', jsonEncode({'place': place}));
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
      offline: data['offline'] == true,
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

  Future<Map<String, dynamic>> _call(String method, String payload) =>
      callEngine(_invoke, method, payload);
}
