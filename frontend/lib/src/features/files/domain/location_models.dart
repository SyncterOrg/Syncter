/// What a Location allows, from the engine capability table.
class LocationCapabilities {
  const LocationCapabilities({
    this.read = false,
    this.write = false,
    this.rename = false,
    this.move = false,
    this.delete = false,
    this.deleteForever = false,
    this.serverCopy = false,
    this.systemTrash = false,
    this.ownTrash = false,
    this.versioning = false,
    this.publicLink = false,
    this.needsNetwork = false,
  });

  factory LocationCapabilities.fromJson(Map<String, dynamic> json) {
    bool flag(String key) => json[key] == true;
    return LocationCapabilities(
      read: flag('read'),
      write: flag('write'),
      rename: flag('rename'),
      move: flag('move'),
      delete: flag('delete'),
      deleteForever: flag('delete_forever'),
      serverCopy: flag('server_copy'),
      systemTrash: flag('system_trash'),
      ownTrash: flag('own_trash'),
      versioning: flag('versioning'),
      publicLink: flag('public_link'),
      needsNetwork: flag('needs_network'),
    );
  }

  final bool read;
  final bool write;
  final bool rename;
  final bool move;
  final bool delete;
  final bool deleteForever;
  final bool serverCopy;
  final bool systemTrash;
  final bool ownTrash;
  final bool versioning;
  final bool publicLink;
  final bool needsNetwork;
}

/// One place the engine knows: a local folder or a connection.
class FileLocation {
  const FileLocation({
    required this.id,
    required this.kind,
    required this.backend,
    required this.capabilities,
    this.root,
  });

  factory FileLocation.fromJson(Map<String, dynamic> json) {
    return FileLocation(
      id: json['id'] as String,
      kind: json['kind'] as String? ?? '',
      backend: json['backend'] as String? ?? '',
      capabilities: LocationCapabilities.fromJson(
        Map<String, dynamic>.from(json['capabilities'] as Map? ?? const {}),
      ),
      root: json['root'] as String?,
    );
  }

  final String id;
  final String kind;
  final String backend;
  final LocationCapabilities capabilities;

  /// Absolute folder on this device, for local places only.
  final String? root;

  /// Whether the place is a connection (its files need a fetch to open).
  bool get isConnection => kind == 'conn';
}

/// A file as the app can read it: a path on this device. For a file on a
/// connection, [cached] says the copy was already there.
class LocalCopy {
  const LocalCopy({
    required this.path,
    required this.size,
    this.cached = false,
  });

  factory LocalCopy.fromJson(Map<String, dynamic> json) => LocalCopy(
    path: json['path'] as String? ?? '',
    size: (json['size'] as num?)?.toInt() ?? 0,
    cached: json['cached'] == true,
  );

  final String path;
  final int size;
  final bool cached;
}

/// One entry in a folder listing. [id] is the canonical Location ID.
class FileEntry {
  const FileEntry({
    required this.id,
    required this.name,
    required this.path,
    required this.isFolder,
    required this.size,
    this.modified,
    this.deletedSince = false,
    this.pinned = false,
    this.present = false,
    this.status = '',
    this.error = '',
  });

  factory FileEntry.fromJson(Map<String, dynamic> json) {
    final modified = DateTime.tryParse(json['modified'] as String? ?? '');
    return FileEntry(
      id: json['id'] as String,
      name: json['name'] as String,
      path: json['path'] as String? ?? '',
      isFolder: json['is_folder'] == true,
      size: (json['size'] as num?)?.toInt() ?? 0,
      modified: modified?.toLocal(),
      deletedSince: json['deleted_since'] == true,
      pinned: json['pinned'] == true,
      present: json['present'] == true,
      status: json['status'] as String? ?? '',
      error: json['error'] as String? ?? '',
    );
  }

  final String id;
  final String name;
  final String path;
  final bool isFolder;
  final int size;
  final DateTime? modified;

  /// In a backup version: the item was in that snapshot but not in the latest
  /// backup, so it was deleted since.
  final bool deletedSince;

  /// On a connection: the item is kept on this device (see [KeptPins]).
  final bool pinned;

  /// On a connection: the kept copy is on this device now. A pinned item that
  /// is not present is still downloading.
  final bool present;

  /// In a sync pair: `synced`, `syncing`, `conflict`, `pending`, or `error`
  /// for a file the storage refused. Empty outside a pair.
  final String status;

  /// With `status: error`: the storage's reason class, such as `too_large` or
  /// `quota_exceeded`. Empty otherwise.
  final String error;
}

/// The live file on this device that a backup item came from, from
/// `LocationsLiveItem`. [size] is 0 for a folder.
class LiveItem {
  const LiveItem({
    required this.id,
    required this.isFolder,
    required this.size,
    this.modified,
  });

  factory LiveItem.fromJson(Map<String, dynamic> json) => LiveItem(
    id: json['id'] as String? ?? '',
    isFolder: json['is_folder'] == true,
    size: (json['size'] as num?)?.toInt() ?? 0,
    modified: DateTime.tryParse(json['modified'] as String? ?? '')?.toLocal(),
  );

  final String id;
  final bool isFolder;
  final int size;
  final DateTime? modified;
}

/// One snapshot of a backup that holds an item, from `FilesVersions`.
class BackupVersion {
  const BackupVersion({
    required this.snapshot,
    required this.time,
    required this.id,
    required this.isFolder,
    required this.size,
    this.modified,
  });

  factory BackupVersion.fromJson(Map<String, dynamic> json) {
    final modified = DateTime.tryParse(json['modified'] as String? ?? '');
    return BackupVersion(
      snapshot: json['snapshot'] as String,
      time: (DateTime.tryParse(json['time'] as String? ?? '') ?? DateTime.now())
          .toLocal(),
      id: json['id'] as String,
      isFolder: json['is_folder'] == true,
      size: (json['size'] as num?)?.toInt() ?? 0,
      modified: modified?.toLocal(),
    );
  }

  final String snapshot;
  final DateTime time;

  /// The item's Location ID in this snapshot.
  final String id;
  final bool isFolder;
  final int size;
  final DateTime? modified;
}

/// What a Find all versions scan found: the item's versions, and how many
/// versions of the backup could not be read.
typedef FoundVersions = ({List<BackupVersion> versions, int unreadable});

/// Progress of the running Find all versions scan.
class VersionsProgress {
  const VersionsProgress({
    this.active = false,
    this.scanned = 0,
    this.total = 0,
  });

  factory VersionsProgress.fromJson(Map<String, dynamic> json) =>
      VersionsProgress(
        active: json['active'] == true,
        scanned: (json['scanned'] as num?)?.toInt() ?? 0,
        total: (json['total'] as num?)?.toInt() ?? 0,
      );

  final bool active;
  final int scanned;
  final int total;
}

/// A failed engine call. [code] is the engine error code; [message] is for
/// logs only and never shown to the person.
class LocationsException implements Exception {
  const LocationsException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => 'LocationsException($code)';
}

/// Entries collected so far for one folder. [done] is true once the
/// engine has sent the last batch.
class FolderListing {
  const FolderListing({
    this.items = const [],
    this.done = false,
    this.offline = false,
  });

  final List<FileEntry> items;
  final bool done;

  /// The storage could not be reached: only kept items are in [items].
  final bool offline;
}

/// A kept copy on this device, from `FilesPins`.
class KeptPin {
  const KeptPin({
    required this.id,
    required this.location,
    required this.isFolder,
    required this.state,
    required this.bytes,
  });

  factory KeptPin.fromJson(Map<String, dynamic> json) => KeptPin(
    id: json['id'] as String? ?? '',
    location: json['location'] as String? ?? '',
    isFolder: json['kind'] == 'folder',
    state: json['state'] as String? ?? '',
    bytes: (json['bytes'] as num?)?.toInt() ?? 0,
  );

  final String id;

  /// The connection item's Location ID.
  final String location;
  final bool isFolder;

  /// `pending`, `running`, `pinned` or `failed`.
  final String state;
  final int bytes;

  bool get failed => state == 'failed';
}

/// Every kept item and the device's space for them. [limitBytes] is 0 when no
/// limit is set.
class KeptPins {
  const KeptPins({
    this.pins = const [],
    this.usedBytes = 0,
    this.limitBytes = 0,
    this.freeBytes = 0,
    this.lowSpace = false,
  });

  factory KeptPins.fromJson(Map<String, dynamic> json) => KeptPins(
    pins: [
      for (final pin in json['pins'] as List? ?? const [])
        KeptPin.fromJson(Map<String, dynamic>.from(pin as Map)),
    ],
    usedBytes: (json['used_bytes'] as num?)?.toInt() ?? 0,
    limitBytes: (json['limit_bytes'] as num?)?.toInt() ?? 0,
    freeBytes: (json['free_bytes'] as num?)?.toInt() ?? 0,
    lowSpace: json['low_space'] == true,
  );

  final List<KeptPin> pins;
  final int usedBytes;
  final int limitBytes;
  final int freeBytes;

  /// Under 5 GB free on the device.
  final bool lowSpace;

  /// The pin of a connection item, or null when it is not kept.
  KeptPin? forLocation(String id) {
    for (final pin in pins) {
      if (pin.location == id) return pin;
    }
    return null;
  }

  /// Waits because the item is bigger than the whole limit, so no free space
  /// can ever let it in.
  bool isBiggerThanLimit(KeptPin pin) =>
      limitBytes > 0 && pin.state == 'pending' && pin.bytes > limitBytes;
}

/// A name-index hit from `FilesSearch`.
class SearchHit {
  const SearchHit({
    required this.id,
    required this.name,
    required this.path,
    required this.isFolder,
    required this.place,
  });

  factory SearchHit.fromJson(Map<String, dynamic> json) => SearchHit(
    id: json['id'] as String,
    name: json['name'] as String? ?? '',
    path: json['path'] as String? ?? '',
    isFolder: json['is_folder'] == true,
    place: json['place'] as String? ?? '',
  );

  /// The item's Location ID.
  final String id;
  final String name;

  /// The item's path from the place's top folder, joined with `/`, with its
  /// own name at the end.
  final String path;
  final bool isFolder;

  /// The place the item is in: `conn:<token>` or `snap:<repoTok>`.
  final String place;
}

/// One place that may join the name index, with whether it is on.
class IndexedPlace {
  const IndexedPlace({required this.place, required this.indexed});

  factory IndexedPlace.fromJson(Map<String, dynamic> json) => IndexedPlace(
    place: json['place'] as String? ?? '',
    indexed: json['indexed'] == true,
  );

  final String place;
  final bool indexed;
}
