import '../../dashboard/domain/snapshot_summary.dart';
import 'folder_path.dart';
import 'typed_path.dart';

/// A backup opened in Files is a `snap:` Location: `snap:<token>/<snapshot>/<rel>`.
const snapshotPrefix = 'snap:';

bool isSnapshotLocationId(String id) => id.startsWith(snapshotPrefix);

/// The backup token and snapshot ID in a snapshot Location, or null when [id]
/// is not one.
({String token, String snapshot})? snapshotParts(String id) {
  if (!isSnapshotLocationId(id)) return null;
  final segments = id.substring(snapshotPrefix.length).split('/');
  if (segments.length < 2) return null;
  return (token: segments[0], snapshot: segments[1]);
}

/// The path of a backup item inside its version, as a person reads it, or an
/// empty string for the version itself.
String snapshotItemPath(String id) {
  final rest = id.split('/').skip(2).where((part) => part.isNotEmpty);
  return [for (final part in rest) '/${locationKey(part)}'].join();
}

/// The folder that holds the Location [id], such as `local:home/` for
/// `local:home/a.txt`.
String parentLocationId(String id) {
  final slash = id.lastIndexOf('/');
  if (slash <= 0) return id;
  final parent = id.substring(0, slash);
  return parent.contains('/') ? parent : '$parent/';
}

/// The root of one snapshot of a backup.
String snapshotRootId(String token, String snapshot) =>
    '$snapshotPrefix$token/$snapshot/';

/// [path] with every snapshot crumb moved to [snapshot], so the same folder
/// opens at that version.
FolderPath pathAtSnapshot(FolderPath path, String snapshot) {
  return FolderPath([
    for (final crumb in path.crumbs)
      if (snapshotParts(crumb.id) case final parts?)
        FolderRef(
          id: _withSnapshot(crumb.id, parts.token, snapshot),
          title: crumb.title,
        )
      else
        crumb,
  ]);
}

String _withSnapshot(String id, String token, String snapshot) {
  final rest = id.substring(snapshotPrefix.length).split('/').skip(2).join('/');
  return '$snapshotPrefix$token/$snapshot/$rest';
}

/// Index of [snapshot] in [snapshots] (newest first), or -1. A short ID
/// matches the full ID it starts.
int snapshotIndex(List<SnapshotSummary> snapshots, String snapshot) {
  if (snapshot.isEmpty) return -1;
  return snapshots.indexWhere(
    (item) => item.id == snapshot || item.id.startsWith(snapshot),
  );
}

/// Status of a version in the Find all versions list. [index] counts from the
/// newest version (0) to the oldest.
String versionStatus(int index, int count) =>
    index == count - 1 ? 'First seen' : 'Changed';

/// What a restore does with the item.
enum RestoreChoice {
  next('next'),
  folder('folder'),
  replace('replace');

  const RestoreChoice(this.wire);

  /// The value the engine takes in `TransfersAddRestore`.
  final String wire;
}
