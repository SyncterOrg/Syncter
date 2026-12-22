import 'backup_versions.dart';
import 'location_models.dart';

/// One action on an entry or a folder. Which ones a place offers follows its
/// capabilities; the engine checks every call again.
enum FileAction {
  open,
  favourite,
  copyTo,
  moveTo,
  rename,
  newFolder,
  delete,
  preview,
  download,
  findVersions,
  restore,
  keepOnDevice,
}

/// Largest connection file that opens here. Above it the app offers a
/// download instead.
const openLimitBytes = 200 * 1024 * 1024;

/// Largest image that gets a thumbnail.
const thumbnailLimitBytes = 8 * 1024 * 1024;

/// Image types the in-app preview draws. HEIC is not in the list: it opens in
/// the system app.
const previewExtensions = {'jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp', 'svg'};

/// Image types a thumbnail is drawn from. HEIC keeps the file icon.
const thumbnailExtensions = {'jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp', 'svg'};

/// Types a tap or Space hands to the system app instead of a preview.
const systemOpenExtensions = {'heic'};

/// Lower-case extension of [name], without the dot; empty when none.
String extensionOf(String name) {
  final dot = name.lastIndexOf('.');
  if (dot <= 0 || dot == name.length - 1) return '';
  return name.substring(dot + 1).toLowerCase();
}

/// Whether the preview opens [name] (a file, not a folder).
bool isPreviewable(String name) =>
    previewExtensions.contains(extensionOf(name));

/// Whether a tap or Space opens [name] with the system app.
bool opensInSystemApp(String name) =>
    systemOpenExtensions.contains(extensionOf(name));

/// Whether a thumbnail is drawn for [name].
bool hasThumbnail(String name) =>
    thumbnailExtensions.contains(extensionOf(name));

/// Actions an entry's menu offers in [location].
List<FileAction> entryActions(FileLocation location, {required bool isFolder}) {
  final caps = location.capabilities;
  return [
    if (isFolder && caps.read) FileAction.open,
    if (caps.read) FileAction.copyTo,
    if (caps.read && caps.move && caps.delete) FileAction.moveTo,
    if (caps.rename) FileAction.rename,
    if (caps.delete) FileAction.delete,
    if (location.isConnection &&
        caps.read &&
        !isSnapshotLocationId(location.id))
      FileAction.keepOnDevice,
    // A backup item keeps its versions and restores; the place itself is read-only.
    if (isSnapshotLocationId(location.id)) ...[
      FileAction.findVersions,
      FileAction.restore,
    ],
  ];
}

/// Whether a folder in [location] takes new items (New folder, a transfer
/// into it).
bool canWriteInto(FileLocation location) => location.capabilities.write;

/// Whether a copy or move from [source] into [dest] may start.
bool canTransfer({
  required bool move,
  required FileLocation source,
  required FileLocation dest,
}) {
  if (!source.capabilities.read || !canWriteInto(dest)) return false;
  if (!move) return true;
  final caps = source.capabilities;
  return caps.move && caps.delete;
}

/// How a delete reaches the person. The dialog wording follows it.
enum DeleteStyle { systemTrash, ownTrash, versioned, forever }

DeleteStyle deleteStyleFor(LocationCapabilities caps) {
  if (caps.systemTrash) return DeleteStyle.systemTrash;
  if (caps.ownTrash) return DeleteStyle.ownTrash;
  if (caps.versioning) return DeleteStyle.versioned;
  return DeleteStyle.forever;
}

/// The answer to a name clash.
enum ClashAnswer {
  replace('replace'),
  skip('skip'),
  keep('keep');

  const ClashAnswer(this.wire);

  /// The value the engine takes in `TransfersAnswer`.
  final String wire;
}

/// Replace keeps the old file only where the storage has a trash or
/// versions. Otherwise the label says it is lost.
String replaceLabel({required bool losesOld}) =>
    losesOld ? "Replace (the old file can't be recovered)" : 'Replace';

/// Whether a file replaced in a place with [caps] is gone for good.
bool replaceLosesOld(LocationCapabilities caps) =>
    !(caps.systemTrash || caps.ownTrash || caps.versioning);

/// Whether [action] may run on an entry, or on the folder itself for
/// [FileAction.newFolder].
bool allows(
  FileLocation location,
  FileAction action, {
  required bool isFolder,
}) {
  if (action == FileAction.newFolder) return canWriteInto(location);
  return entryActions(location, isFolder: isFolder).contains(action);
}

/// Label of an action. Delete names the place's own behaviour. [pinned] is
/// whether a folder is in Favourites; [kept] whether an item is kept on this
/// device.
String actionLabel(
  FileAction action, {
  DeleteStyle? style,
  bool pinned = false,
  bool kept = false,
}) => switch (action) {
  FileAction.open => 'Open',
  FileAction.favourite =>
    pinned ? 'Remove from Favourites' : 'Add to Favourites',
  FileAction.copyTo => 'Copy to…',
  FileAction.moveTo => 'Move to…',
  FileAction.rename => 'Rename',
  FileAction.newFolder => 'New folder',
  FileAction.delete => switch (style) {
    DeleteStyle.systemTrash => 'Move to Trash',
    _ => 'Delete',
  },
  FileAction.preview => 'Preview',
  FileAction.download => 'Download',
  FileAction.findVersions => 'Find all versions',
  FileAction.restore => 'Restore',
  FileAction.keepOnDevice =>
    kept ? 'Stop keeping on this device' : 'Keep on this device',
};

String actionIcon(FileAction action) => switch (action) {
  FileAction.open => 'folder-open',
  FileAction.favourite => 'circle-plus',
  FileAction.copyTo => 'copy',
  FileAction.moveTo => 'arrow-right',
  FileAction.rename => 'pencil',
  FileAction.newFolder => 'folder-plus',
  FileAction.delete => 'trash',
  FileAction.preview => 'eye',
  FileAction.download => 'download',
  FileAction.findVersions => 'history',
  FileAction.restore => 'rotate-ccw',
  FileAction.keepOnDevice => 'cloud-download',
};

/// The place's capabilities, or null when the engine cannot resolve the
/// item. The caller shows the error when it has a context.
