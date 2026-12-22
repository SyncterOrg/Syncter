import '../../dashboard/domain/repository_config.dart';
import 'folder_path.dart';
import 'typed_path.dart';

/// Places sidebar groups, in display order. Empty groups are not shown.
enum PlaceGroup {
  favourites,
  recent,
  thisDevice,
  connections,
  backups,
  syncPairs,
}

String placeGroupLabel(PlaceGroup group) => switch (group) {
  PlaceGroup.favourites => 'Favourites',
  PlaceGroup.recent => 'Recent',
  PlaceGroup.thisDevice => 'This device',
  PlaceGroup.connections => 'Connections',
  PlaceGroup.backups => 'Backups',
  PlaceGroup.syncPairs => 'Sync pairs',
};

/// Where a place item leads.
sealed class PlaceTarget {
  const PlaceTarget();
}

/// A folder in a live Location (local folder or connection).
class FolderTarget extends PlaceTarget {
  const FolderTarget(this.path);

  final FolderPath path;
}

/// A standard folder of this device that the system keeps closed to the app
/// until the person picks it. [root] is its path.
class ClosedTarget extends PlaceTarget {
  const ClosedTarget(this.root);

  final String root;
}

/// A backup repository, browsed as its latest version.
class BackupTarget extends PlaceTarget {
  const BackupTarget(this.repository);

  final RepositoryConfig repository;
}

/// A live place on web, which shows the desktop or mobile app fallback.
class UnbrowsableTarget extends PlaceTarget {
  const UnbrowsableTarget();
}

class PlaceItem {
  const PlaceItem({
    required this.key,
    required this.title,
    required this.target,
    this.subtitle,
  });

  /// Stable within the sidebar; used to keep rows apart.
  final String key;
  final String title;
  final String? subtitle;
  final PlaceTarget target;
}

class PlaceSection {
  const PlaceSection({required this.group, required this.items});

  final PlaceGroup group;
  final List<PlaceItem> items;
}

/// Orders the groups and drops the empty ones. Callers pass items already
/// built for each group.
List<PlaceSection> groupPlaces(Map<PlaceGroup, List<PlaceItem>> itemsByGroup) {
  return [
    for (final group in PlaceGroup.values)
      if ((itemsByGroup[group] ?? const []).isNotEmpty)
        PlaceSection(group: group, items: itemsByGroup[group]!),
  ];
}

/// Whether a local place is a folder the person added. The others are the
/// system's own folders, which the engine always lists.
bool isAddedFolder(String locationId) => !const {
  'local:home',
  'local:desktop',
  'local:documents',
  'local:downloads',
  'local:pictures',
}.contains(locationKey(locationId));

/// Display name for a local place key from the engine.
String localPlaceTitle(String key) => switch (key) {
  'home' => 'Home',
  'desktop' => 'Desktop',
  'documents' => 'Documents',
  'downloads' => 'Downloads',
  'pictures' => 'Pictures',
  _ => key,
};
